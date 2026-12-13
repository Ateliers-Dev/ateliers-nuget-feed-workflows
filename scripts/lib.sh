#!/usr/bin/env bash
# shellcheck shell=bash
# R2 + Sleet フィード操作の共通関数。各スクリプトから source して使う。
#
# 必要な環境変数
#   FEED_MODE             r2（本番）か local（CI の試験用）
#   FEED_CONFIG           feed.config.json のパス
#   FEED_PUBLIC_BASE_URI  公開 URL の根（末尾 /、フォルダ名なし）。本番では Secret
#   R2_ACCOUNT_ID         FEED_MODE=r2 のとき
#   FEED_LOCAL_ROOT       FEED_MODE=local のとき。フォルダを置く親ディレクトリ
#   AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY  書き込みを伴う操作で FEED_MODE=r2 のとき

set -euo pipefail

SLEET_VERSION_REQUIRED="8.0.0"

log() { printf '%s\n' "$*" >&2; }

die() {
  printf '::error::%s\n' "$*" >&2
  exit 1
}

require_env() {
  local name
  for name in "$@"; do
    [ -n "${!name:-}" ] || die "環境変数 ${name} が設定されていません。"
  done
}

config_get() {
  jq -er "$1" "$FEED_CONFIG" 2>/dev/null || die "${FEED_CONFIG} に $1 がありません。"
}

# feed.config.json を読み、フィードの場所を決める。
load_config() {
  require_env FEED_MODE FEED_CONFIG FEED_PUBLIC_BASE_URI
  [ -f "$FEED_CONFIG" ] || die "設定ファイル ${FEED_CONFIG} が見つかりません。"

  FEED_FOLDER=$(config_get '.folder')
  FEED_BUCKET=$(config_get '.bucket')
  FEED_BACKUP_BUCKET=$(config_get '.backupBucket')
  SMOKE_PACKAGE_ID=$(config_get '.smokePackageId')
  mapfile -t ALLOWED_PREFIXES < <(config_get '.allowedPrefixes[]')
  mapfile -t OTHER_FEED_FOLDERS < <(jq -r '.otherFeedFolders // [] | .[]' "$FEED_CONFIG")

  [[ "$FEED_FOLDER" =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "folder は英小文字・数字・ハイフンだけにしてください。"
  [ "${#ALLOWED_PREFIXES[@]}" -gt 0 ] || die "allowedPrefixes が空です。"
  id_allowed "$SMOKE_PACKAGE_ID" || die "smokePackageId ${SMOKE_PACKAGE_ID} が allowedPrefixes に合いません。"

  FEED_ROOT_URI="${FEED_PUBLIC_BASE_URI%/}/"
  FEED_URI="${FEED_ROOT_URI}${FEED_FOLDER}/"
  FEED_INDEX="${FEED_URI}index.json"
  export FEED_FOLDER FEED_BUCKET FEED_BACKUP_BUCKET SMOKE_PACKAGE_ID FEED_ROOT_URI FEED_URI FEED_INDEX
}

# Sleet を環境変数だけで動かす設定（--config none と組み合わせる）。
configure_sleet() {
  export SLEET_FEED_BASEURI="$FEED_URI"
  case "$FEED_MODE" in
    r2)
      require_env R2_ACCOUNT_ID
      export SLEET_FEED_TYPE=s3
      export SLEET_FEED_PROVIDER=r2
      export SLEET_FEED_BUCKETNAME="$FEED_BUCKET"
      export SLEET_FEED_SERVICEURL="https://${R2_ACCOUNT_ID}.r2.cloudflarestorage.com"
      export SLEET_FEED_PATH="$FEED_URI"
      export SLEET_FEED_FEEDSUBPATH="$FEED_FOLDER"
      export SLEET_FEED_DISABLEPAYLOADSIGNING=true
      export AWS_REQUEST_CHECKSUM_CALCULATION=WHEN_REQUIRED
      export AWS_RESPONSE_CHECKSUM_VALIDATION=WHEN_REQUIRED
      ;;
    local)
      require_env FEED_LOCAL_ROOT
      export SLEET_FEED_TYPE=local
      export SLEET_FEED_PATH="${FEED_LOCAL_ROOT%/}/${FEED_FOLDER}"
      mkdir -p "$SLEET_FEED_PATH"
      ;;
    *) die "FEED_MODE は r2 か local にしてください。" ;;
  esac
}

check_sleet_version() {
  local version
  version=$(sleet --version 2>/dev/null | tail -n 1 | tr -d '[:space:]') || die "sleet が見つかりません。"
  case "$version" in
    "${SLEET_VERSION_REQUIRED}"*) ;;
    *) die "Sleet ${SLEET_VERSION_REQUIRED} が必要です（今は ${version}）。" ;;
  esac
}

sleet_run() {
  sleet "$@" --config none --verbosity minimal
}

# 匿名で URL を取り、HTTP ステータスだけ返す。
http_status() {
  curl --silent --show-error --location --output /dev/null --write-out '%{http_code}' \
    --retry 3 --retry-all-errors --max-time 60 "$1"
}

lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# フィードがなければ、ギャラリーなしで作る。
ensure_feed() {
  local status
  status=$(http_status "$FEED_INDEX")
  case "$status" in
    200) ;;
    404 | 403)
      log "フィード ${FEED_FOLDER}/ がまだないので作ります。"
      sleet_run init --set galleryenabled:false
      ;;
    *) die "フィードの index.json を確かめられません（HTTP ${status}）。" ;;
  esac
}

validate_feed() {
  sleet_run validate
}

# nupkg の中の nuspec から「ID<TAB>バージョン」を出す。
package_identity() {
  python3 -I - "$1" <<'PY'
import sys
import zipfile
import xml.etree.ElementTree as ET

path = sys.argv[1]
with zipfile.ZipFile(path) as z:
    names = [n for n in z.namelist() if n.endswith(".nuspec") and "/" not in n]
    if len(names) != 1:
        sys.exit(f"nuspec が1つではありません: {path}")
    root = ET.fromstring(z.read(names[0]))
meta = next((c for c in root if c.tag.split("}")[-1] == "metadata"), None)
if meta is None:
    sys.exit(f"metadata がありません: {path}")
values = {c.tag.split("}")[-1]: (c.text or "").strip() for c in meta}
pid, ver = values.get("id", ""), values.get("version", "")
if not pid or not ver:
    sys.exit(f"id か version がありません: {path}")
print(f"{pid}\t{ver}")
PY
}

id_allowed() {
  local id prefix
  id=$(lower "$1")
  for prefix in "${ALLOWED_PREFIXES[@]}"; do
    case "$id" in
      "$(lower "$prefix")"?*) return 0 ;;
    esac
  done
  return 1
}

# flatcontainer の版一覧（小文字）を出す。ID がなければ何も出さない。
feed_versions() {
  local uri="$1" id="$2" body status
  body=$(mktemp)
  status=$(curl --silent --show-error --location --output "$body" --write-out '%{http_code}' \
    --retry 3 --retry-all-errors --max-time 60 "${uri}flatcontainer/$(lower "$id")/index.json")
  case "$status" in
    200) jq -r '.versions[]' "$body" | tr '[:upper:]' '[:lower:]' ;;
    404 | 403) ;;
    *)
      rm -f "$body"
      die "${id} の版一覧を確かめられません（HTTP ${status}）。"
      ;;
  esac
  rm -f "$body"
}

# 公開してよいパッケージか確かめる: 接頭辞、ほかのフィードとの重複、同じ版の再公開。
check_package() {
  local file="$1" identity id version other
  identity=$(package_identity "$file") || die "パッケージ情報を読めません: $(basename "$file")"
  id=${identity%%$'\t'*}
  version=${identity#*$'\t'}

  id_allowed "$id" || die "${id} はこのフィードに載せられない ID です（許可する接頭辞: ${ALLOWED_PREFIXES[*]}）。"

  for other in "${OTHER_FEED_FOLDERS[@]}"; do
    if [ -n "$(feed_versions "${FEED_ROOT_URI}${other}/" "$id")" ]; then
      die "${id} はほかのフィード（${other}/）にすでにあります。同じ ID を両方に載せないでください。"
    fi
  done

  if feed_versions "$FEED_URI" "$id" | grep -Fxq "$(lower "$version")"; then
    die "${id} ${version} はすでに公開済みです。上書きはしないので、新しいバージョンで出してください。"
  fi

  printf '%s\t%s\n' "$id" "$version"
}

# 書き込み。同じ版があれば Sleet が失敗する（--skip-existing も --force も使わない）。
push_packages() {
  ensure_feed
  sleet_run push "$@"
  validate_feed
}

delete_package() {
  sleet_run delete --id "$1" --version "$2"
  validate_feed
}

# 書き込み用の資格情報を外したうえで、匿名で restore できるか確かめる。
# expect: present なら成功、absent なら対象の ID とバージョンの NU1101/NU1102 だけで失敗すること。
restore_check() {
  local id="$1" version="$2" expect="$3" work prefix status output
  work=$(mktemp -d)
  {
    printf '<?xml version="1.0" encoding="utf-8"?>\n<configuration>\n  <packageSources>\n    <clear />\n'
    if [ "$FEED_MODE" = local ]; then
      printf '    <add key="feed" value="%s" allowInsecureConnections="true" />\n' "$FEED_INDEX"
    else
      printf '    <add key="feed" value="%s" />\n' "$FEED_INDEX"
    fi
    printf '    <add key="nuget.org" value="https://api.nuget.org/v3/index.json" protocolVersion="3" />\n'
    printf '  </packageSources>\n  <packageSourceMapping>\n    <packageSource key="feed">\n'
    for prefix in "${ALLOWED_PREFIXES[@]}"; do
      printf '      <package pattern="%s*" />\n' "$prefix"
    done
    printf '    </packageSource>\n    <packageSource key="nuget.org">\n      <package pattern="*" />\n    </packageSource>\n  </packageSourceMapping>\n</configuration>\n'
  } >"${work}/nuget.config"
  cat >"${work}/Consumer.csproj" <<XML
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>${RESTORE_CHECK_TFM:-net10.0}</TargetFramework>
  </PropertyGroup>
  <ItemGroup>
    <PackageReference Include="${id}" Version="[${version}]" />
  </ItemGroup>
</Project>
XML

  set +e
  output=$(env -u AWS_ACCESS_KEY_ID -u AWS_SECRET_ACCESS_KEY -u AWS_SESSION_TOKEN \
    NUGET_PACKAGES="${work}/packages" NUGET_HTTP_CACHE_PATH="${work}/http-cache" \
    dotnet restore "${work}/Consumer.csproj" --configfile "${work}/nuget.config" --force --no-cache 2>&1)
  status=$?
  set -e
  rm -rf -- "$work"

  if [ "$expect" = present ]; then
    if [ "$status" -ne 0 ]; then
      printf '%s\n' "$output" >&2
      die "${id} ${version} を匿名で restore できませんでした。"
    fi
    log "確認: ${id} ${version} を匿名で restore できました。"
    return 0
  fi

  if [ "$status" -eq 0 ]; then
    die "削除したはずの ${id} ${version} を restore できてしまいました。"
  fi
  verify_missing_errors "$id" "$version" "$output"
  log "確認: ${id} ${version} は削除後に取得できません（NU1101 か NU1102）。"
}

verify_missing_errors() {
  local id="$1" version="$2" output="$3" errors line expecting_detail=0
  errors=$(grep -E '(^|[[:space:]])error([[:space:]]+NU[0-9]{4})?:' <<<"$output" || true)
  if [ -z "$errors" ]; then
    printf '%s\n' "$output" >&2
    die "restore は失敗しましたが、パッケージが見つからないというエラーではありません。"
  fi
  while IFS= read -r line; do
    if [ "$expecting_detail" -eq 1 ]; then
      if [[ "$line" =~ error[[:space:]]+NU1102:[[:space:]]+-[[:space:]]+Found[[:space:]]+[0-9]+[[:space:]]+version ]]; then
        expecting_detail=0
        continue
      fi
      printf '%s\n' "$output" >&2
      die "restore が想定外の理由で失敗しました。"
    fi
    case "$line" in
      *"error NU1101: Unable to find package ${id}."*) ;;
      *"error NU1102: Unable to find package ${id} with version (= ${version})"* | \
        *"error NU1102: Unable to find package ${id} with version (>= ${version})"*)
        expecting_detail=1
        ;;
      *)
        printf '%s\n' "$output" >&2
        die "restore が想定外のパッケージかエラーで失敗しました。"
        ;;
    esac
  done <<<"$errors"
}

# 依存なしの試験用パッケージを作る。
make_smoke_package() {
  local outdir="$1" id="$2" version="$3" work
  work=$(mktemp -d)
  cat >"${work}/Smoke.csproj" <<XML
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>netstandard2.0</TargetFramework>
    <PackageId>${id}</PackageId>
    <Version>${version}</Version>
    <Authors>Ateliers</Authors>
    <Description>R2 + Sleet フィードの動作確認用パッケージ。確認のあと削除されます。</Description>
    <IsPackable>true</IsPackable>
    <NoWarn>\$(NoWarn);NU5104;NU5128</NoWarn>
  </PropertyGroup>
</Project>
XML
  printf 'namespace FeedSmoke { public static class Marker { public const string Value = "%s"; } }\n' "$version" >"${work}/Marker.cs"
  dotnet pack "${work}/Smoke.csproj" --configuration Release --output "$outdir" --nologo --verbosity quiet >&2
  rm -rf -- "$work"
}

# R2 の S3 互換 API で aws s3 を動かす。
aws_r2() {
  require_env R2_ACCOUNT_ID AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY
  AWS_DEFAULT_REGION=auto \
    AWS_REQUEST_CHECKSUM_CALCULATION=WHEN_REQUIRED \
    AWS_RESPONSE_CHECKSUM_VALIDATION=WHEN_REQUIRED \
    aws s3 "$@" --endpoint-url "https://${R2_ACCOUNT_ID}.r2.cloudflarestorage.com" --only-show-errors
}

write_summary() {
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    printf '%s\n' "$@" >>"$GITHUB_STEP_SUMMARY"
  fi
}
