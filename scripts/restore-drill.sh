#!/usr/bin/env bash
# 復元の訓練。試験用パッケージだけを使う。
# 公開 → バックアップ → 削除 → 復元 → 取得できる → 削除 → 取得できない
# 使い方: restore-drill.sh <version>
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

version="${1:?バージョンを指定してください}"
here="$(dirname "${BASH_SOURCE[0]}")"
load_config
configure_sleet
check_sleet_version
[ "$FEED_MODE" = r2 ] || die "復元の訓練は FEED_MODE=r2 でだけ動きます。"

work=$(mktemp -d)
cleanup() {
  local status=$?
  if [ "$status" -ne 0 ] && feed_versions "$FEED_URI" "$SMOKE_PACKAGE_ID" | grep -Fxq "$(lower "$version")"; then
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
restore_check "$SMOKE_PACKAGE_ID" "$version" present

bash "${here}/backup.sh"
delete_package "$SMOKE_PACKAGE_ID" "$version"
restore_check "$SMOKE_PACKAGE_ID" "$version" absent

bash "${here}/restore.sh" "restore ${FEED_FOLDER}"
restore_check "$SMOKE_PACKAGE_ID" "$version" present
log "確認: バックアップから戻した試験用パッケージを取得できました。"

delete_package "$SMOKE_PACKAGE_ID" "$version"
restore_check "$SMOKE_PACKAGE_ID" "$version" absent
bash "${here}/backup.sh"
write_summary "### 復元の訓練" "" "- ${SMOKE_PACKAGE_ID} ${version}: バックアップから戻して取得でき、最後に削除済み"
