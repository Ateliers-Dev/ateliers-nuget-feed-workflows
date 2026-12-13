#!/usr/bin/env bash
# 取り出したソースからパッケージを作り、フィードに公開して匿名 restore を確かめる。
# 使い方: publish.sh <ソースのディレクトリ> <プロジェクトのパス> <バージョン（空なら自動）> <自動のときの番号>
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

source_dir="${1:?ソースのディレクトリを指定してください}"
project="${2:?プロジェクトのパスを指定してください}"
version="${3:-}"
build_number="${4:-}"

load_config
configure_sleet
check_sleet_version

project_path="${source_dir%/}/${project}"
[ -f "$project_path" ] || die "プロジェクト ${project} が見つかりません。"
case "$(realpath "$project_path")" in
  "$(realpath "$source_dir")"/*) ;;
  *) die "プロジェクトはソースのディレクトリの中を指定してください。" ;;
esac

if [ -z "$version" ]; then
  [ -n "$build_number" ] || die "自動で版を決めるには番号が必要です。"
  base=$(dotnet msbuild "$project_path" -getProperty:Version -nologo | tail -n 1 | tr -d '[:space:]')
  base=${base%%-*}
  base=${base%%+*}
  [[ "$base" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "csproj の Version から版を決められません。version を指定してください。"
  version="${base}-preview.${build_number}"
fi
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] || die "バージョン ${version} の形式が正しくありません。"
log "公開するバージョン: ${version}"

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
# GeneratePackageOnBuild を使うプロジェクトでは pack だけだと dll が見つからない（NU5026）ため、
# producer 側の CI と同じく build してから --no-build で pack する。
dotnet build "$project_path" --configuration Release \
  -p:Version="$version" -p:PackageVersion="$version" --nologo
dotnet pack "$project_path" --configuration Release --no-build --output "${work}/out" \
  -p:Version="$version" -p:PackageVersion="$version" --nologo

mkdir -p "${work}/push"
find "${work}/out" -maxdepth 1 -name '*.nupkg' ! -name '*.symbols.nupkg' -exec cp {} "${work}/push/" \;
mapfile -t packages < <(find "${work}/push" -maxdepth 1 -name '*.nupkg' | sort)
[ "${#packages[@]}" -gt 0 ] || die "パッケージが作られませんでした。"

identities=()
for file in "${packages[@]}"; do
  identity=$(check_package "$file")
  [ "${identity#*$'\t'}" = "$version" ] || die "$(basename "$file") の版が ${version} になっていません。"
  identities+=("$identity")
done

push_packages "${packages[@]}"

write_summary "### 公開したパッケージ" ""
for identity in "${identities[@]}"; do
  restore_check "${identity%%$'\t'*}" "${identity#*$'\t'}" present
  write_summary "- ${identity%%$'\t'*} ${identity#*$'\t'}"
done
