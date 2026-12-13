# エージェント向けの取り決め

- 作成日: 2026-12-13 20:00 (JST)
- 更新日: 2026-12-13 21:05 (JST)
- 作成者: リブラ（Claude Duet）

このリポジトリは、R2＋Sleet NuGet フィードの共通処理（reusable workflow `sleet-feed.yml` と `scripts/`）です。呼び出し側は Ateliers-Dev/ateliers-nuget-feed と Yuu503/atelier-yuu-nuget-feed で、どちらも `@v1` で参照しています。正となる仕様はこのリポジトリのソースコードで、旧正式設計（legacy-template-nuget-feed など）は証跡として残しているだけです。

## 書くもの

- 文書、コミットメッセージ、PR は日本語で書く。README などの冒頭には作成日・更新日（JST）・作成者を書く。
- 変更は作業ブランチと PR で行う。main へ直接 push しない。
- 外部の action は full commit SHA で固定し、横にバージョンをコメントで書く。
- shell は shellcheck、workflow は actionlint が通る形にする。挙動を変えたら `tests/e2e-local.sh` に確認を足す。

## マージしてよい条件

- ユウさんから作業を任されていて、CI（lint と e2e-local）がすべて通っていれば、エージェントは自分の PR をマージしてよい。
- 呼び出し側の入力、Secret の名前、`feed.config.json` の形を変える PR は、呼び出し側の対応と合わせてユウさんに確認してからマージする。

## タグとリリース

- 固定タグ（`v1.0.0` など）は動かさない、作り直さない。
- `v1` の付け直しと Release の作成はユウさんが行う。手順は [docs/release.md](docs/release.md)。
- エージェントはタグの push を試さない。必要なときは、どの固定タグをどのコミットに付けるかを書いてユウさんに頼む。

## 秘密値

- R2 の資格情報と公開 URL（r2.dev の URL）は、呼び出し側の Environment `r2-production` の Secret にだけ置く。値をソース、設定、ログ、PR、Issue、報告に書かない。値をユウさんに尋ねない。
- バケット名（`ateliers-nuget-feed`、`ateliers-nuget-feed-backup`）は秘密ではない。
- ログに URL が出る処理を足すときは、Secret 由来の値として GitHub のマスクが効く形にする。

## 本番に触る操作

- 試験用 ID（`Ateliers.Feed.Smoke`、`AtelierYuu.Feed.Smoke`）の公開と削除は、Smoke test と復元の訓練で自由に行ってよい。
- 実パッケージの削除、フィードの復元（operation `restore`）、バックアップ側の削除は、ユウさんに確かめてから行う。
- 手元の PC から `sleet push` や `sleet delete` で書き込まない。直列化は Actions の concurrency と Sleet のロックで保っている。手元から削除するときは [ateliers-sleet-gui](https://github.com/Ateliers-Dev/ateliers-sleet-gui) を使う。GUI は SleetLib で同じ設定（`scripts/lib.sh` の S3 設定）を組み立て、Sleet のロックを取ってから書き込む。設定の形を変えるときは GUI 側も合わせる。
