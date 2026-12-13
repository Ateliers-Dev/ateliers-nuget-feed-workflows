#!/usr/bin/env bash
# 試験用パッケージで「公開 → 匿名 restore → 上書きの拒否 → 削除 → 取得できないこと」を確かめる。
# 使い方: smoke.sh <version>
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

version="${1:?バージョンを指定してください}"
load_config
configure_sleet
check_sleet_version

work=$(mktemp -d)
pushed=0
deleted=0
cleanup() {
  local status=$?
  if [ "$status" -ne 0 ] && [ "$pushed" -eq 1 ] && [ "$deleted" -eq 0 ]; then
    log "途中で失敗したので、試験用パッケージを消しておきます。"
    sleet_run delete --id "$SMOKE_PACKAGE_ID" --version "$version" || log "後片付けの削除にも失敗しました。"
  fi
  rm -rf -- "$work"
  exit "$status"
}
trap cleanup EXIT

make_smoke_package "$work" "$SMOKE_PACKAGE_ID" "$version"
nupkg=$(find "$work" -maxdepth 1 -name '*.nupkg' -print -quit)
check_package "$nupkg" >/dev/null

push_packages "$nupkg"
pushed=1
restore_check "$SMOKE_PACKAGE_ID" "$version" present

if sleet_run push "$nupkg" >/dev/null 2>&1; then
  die "同じバージョンの再公開が通ってしまいました。上書きを拒否できていません。"
fi
log "確認: 同じバージョンの再公開は拒否されました。"

delete_package "$SMOKE_PACKAGE_ID" "$version"
deleted=1
restore_check "$SMOKE_PACKAGE_ID" "$version" absent

write_summary "### 試験用パッケージの確認" "" \
  "- ${SMOKE_PACKAGE_ID} ${version}: 公開、匿名 restore、再公開の拒否、削除、削除後に取得できないこと、すべて合格"
