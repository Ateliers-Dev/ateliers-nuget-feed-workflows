#!/usr/bin/env bash
# フィードのフォルダを、バックアップ用バケットの同じフォルダ名の下へコピーする。
# 消えたファイルはバックアップ側に残す（--delete は使わない）。
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

load_config
[ "$FEED_MODE" = r2 ] || die "バックアップは FEED_MODE=r2 でだけ動きます。"

aws_r2 sync "s3://${FEED_BUCKET}/${FEED_FOLDER}/" "s3://${FEED_BACKUP_BUCKET}/${FEED_FOLDER}/" --only-show-errors
count=$(aws_r2 ls "s3://${FEED_BACKUP_BUCKET}/${FEED_FOLDER}/" --recursive | wc -l)
log "バックアップ済み: ${FEED_BACKUP_BUCKET}/${FEED_FOLDER}/ に ${count} 件"
write_summary "### バックアップ" "" "- ${FEED_BUCKET}/${FEED_FOLDER}/ → ${FEED_BACKUP_BUCKET}/${FEED_FOLDER}/（${count} 件）"
