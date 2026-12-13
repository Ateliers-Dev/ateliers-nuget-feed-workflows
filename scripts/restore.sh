#!/usr/bin/env bash
# バックアップ用バケットからフィードのフォルダへ戻し、フィードを検証する。
# 使い方: restore.sh <確認文字列 = restore フォルダ名>
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

confirm="${1:-}"
load_config
configure_sleet
check_sleet_version
[ "$FEED_MODE" = r2 ] || die "復元は FEED_MODE=r2 でだけ動きます。"
[ "$confirm" = "restore ${FEED_FOLDER}" ] || die "確認欄には restore ${FEED_FOLDER} と入れてください。"

# sync は更新日時を比べて新しい側を残すため、戻すときは cp で全部上書きする。
aws_r2 cp --recursive "s3://${FEED_BACKUP_BUCKET}/${FEED_FOLDER}/" "s3://${FEED_BUCKET}/${FEED_FOLDER}/" --only-show-errors
validate_feed
write_summary "### 復元" "" "- ${FEED_BACKUP_BUCKET}/${FEED_FOLDER}/ → ${FEED_BUCKET}/${FEED_FOLDER}/、検証に合格"
