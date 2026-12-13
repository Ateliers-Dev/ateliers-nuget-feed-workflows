#!/usr/bin/env bash
# Sleet のローカルフィードを HTTP で配り、scripts/ の一連の動きを確かめる（R2 は使わない）。
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scripts="${repo_root}/scripts"
work=$(mktemp -d)
port="${E2E_PORT:-18765}"

python3 -m http.server "$port" --bind 127.0.0.1 --directory "${work}/root" >"${work}/http.log" 2>&1 &
server_pid=$!
mkdir -p "${work}/root"
cleanup() {
  kill "$server_pid" 2>/dev/null || true
  rm -rf -- "$work"
}
trap cleanup EXIT

export FEED_MODE=local
export FEED_LOCAL_ROOT="${work}/root"
export FEED_PUBLIC_BASE_URI="http://127.0.0.1:${port}/"

cat >"${work}/ateliers.json" <<JSON
{
  "bucket": "local",
  "backupBucket": "local-backup",
  "folder": "ateliers",
  "allowedPrefixes": ["Ateliers."],
  "otherFeedFolders": ["atelier-yuu"],
  "smokePackageId": "Ateliers.Feed.Smoke"
}
JSON
cat >"${work}/atelier-yuu.json" <<JSON
{
  "bucket": "local",
  "backupBucket": "local-backup",
  "folder": "atelier-yuu",
  "allowedPrefixes": ["AtelierYuu.", "Ateliers."],
  "otherFeedFolders": ["ateliers"],
  "smokePackageId": "AtelierYuu.Feed.Smoke"
}
JSON

for _ in $(seq 1 50); do
  curl --silent --output /dev/null "http://127.0.0.1:${port}/" && break
  sleep 0.2
done

passed=0
pass() {
  passed=$((passed + 1))
  printf 'ok %d - %s\n' "$passed" "$1"
}

expect_failure() {
  local name="$1" pattern="$2" output
  shift 2
  if output=$("$@" 2>&1); then
    printf '%s\n' "$output"
    printf 'not ok - %s（成功してしまった）\n' "$name"
    exit 1
  fi
  if ! grep -Fq -- "$pattern" <<<"$output"; then
    printf '%s\n' "$output"
    printf 'not ok - %s（「%s」が出ていない）\n' "$name" "$pattern"
    exit 1
  fi
  pass "$name"
}

export FEED_CONFIG="${work}/ateliers.json"
bash "${scripts}/smoke.sh" 1.0.0-smoke.1
pass "試験用パッケージの公開・取得・上書き拒否・削除・削除確認"

curl --silent --fail "http://127.0.0.1:${port}/ateliers/sleet.settings.json" | jq -e '.feedSettings[] | select(.key == "galleryenabled") | .value == "false"' >/dev/null
pass "新しいフィードはギャラリーなしで作られる"

bash "${scripts}/publish.sh" "${repo_root}/tests/fixtures" Sample/Sample.csproj "" 7
curl --silent --fail "http://127.0.0.1:${port}/ateliers/flatcontainer/ateliers.feed.sample/index.json" | jq -e '.versions == ["1.2.3-preview.7"]' >/dev/null
pass "csproj の版から 1.2.3-preview.7 を作って公開する（.snupkg は送らない）"

expect_failure "同じ版の再公開を拒否する" "すでに公開済みです" \
  bash "${scripts}/publish.sh" "${repo_root}/tests/fixtures" Sample/Sample.csproj "" 7

expect_failure "接頭辞の合わない ID を拒否する" "載せられない ID です" \
  bash "${scripts}/publish.sh" "${repo_root}/tests/fixtures" BadSample/BadSample.csproj 1.0.0 ""

expect_failure "ソースの外のプロジェクトを拒否する" "ソースのディレクトリの中" \
  bash "${scripts}/publish.sh" "${repo_root}/tests/fixtures/Sample" ../BadSample/BadSample.csproj 1.0.0 ""

expect_failure "確認欄が違う削除を拒否する" "確認欄には" \
  bash "${scripts}/delete.sh" Ateliers.Feed.Sample 1.2.3-preview.7 Ateliers.Feed.Sample

expect_failure "フィードにない版の削除を拒否する" "このフィードにありません" \
  bash "${scripts}/delete.sh" Ateliers.Feed.Sample 9.9.9 Ateliers.Feed.Sample@9.9.9

bash "${scripts}/delete.sh" Ateliers.Feed.Sample 1.2.3-preview.7 Ateliers.Feed.Sample@1.2.3-preview.7
pass "公開したパッケージを削除し、取得できないことを確かめる"

export FEED_CONFIG="${work}/atelier-yuu.json"
bash "${scripts}/smoke.sh" 1.0.0-smoke.2
pass "atelier-yuu/ フォルダでも試験用パッケージが通る"

bash "${scripts}/publish.sh" "${repo_root}/tests/fixtures" Sample/Sample.csproj 2.0.0-preview.1 ""
pass "Atelier Yuu 側は Ateliers. の ID も載せられる"

export FEED_CONFIG="${work}/ateliers.json"
expect_failure "ほかのフィードにある ID を拒否する" "ほかのフィード" \
  bash "${scripts}/publish.sh" "${repo_root}/tests/fixtures" Sample/Sample.csproj 2.0.0-preview.2 ""

for folder in ateliers atelier-yuu; do
  left=$(curl --silent --fail "http://127.0.0.1:${port}/${folder}/flatcontainer/$( [ "$folder" = ateliers ] && echo ateliers || echo atelieryuu ).feed.smoke/index.json" 2>/dev/null | jq '.versions | length' || echo 0)
  [ "${left:-0}" -eq 0 ] || { echo "not ok - ${folder}/ に試験用パッケージが残っている"; exit 1; }
done
pass "試験用パッケージは残っていない"

printf '1..%d\n' "$passed"
