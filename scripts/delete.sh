#!/usr/bin/env bash
# 1つの ID とバージョンをフィードから削除し、取得できなくなったことを確かめる。
# 使い方: delete.sh <ID> <バージョン> <確認文字列 = ID@バージョン>
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

id="${1:?ID を指定してください}"
version="${2:?バージョンを指定してください}"
confirm="${3:-}"

[ "$confirm" = "${id}@${version}" ] || die "確認欄には ${id}@${version} と入れてください。"

load_config
configure_sleet
check_sleet_version

id_allowed "$id" || die "${id} はこのフィードの ID ではありません。"
feed_versions "$FEED_URI" "$id" | grep -Fxq "$(lower "$version")" || die "${id} ${version} はこのフィードにありません。"

delete_package "$id" "$version"
restore_check "$id" "$version" absent
write_summary "### 削除したパッケージ" "" "- ${id} ${version}（削除後に取得できないことを確認）"
