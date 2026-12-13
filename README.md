# ateliers-nuget-feed-workflows

- 作成日: 2026-12-13 14:23 (JST)
- 更新日: 2026-12-13 20:00 (JST)
- 作成者: リブラ（Claude Duet）

Cloudflare R2 に [Sleet](https://github.com/emgarten/Sleet) で NuGet フィードを置き、GitHub Actions から公開・削除・バックアップするための共通部品です。
フィードは匿名で読めますが、書き込めるのは各フィード用リポジトリの workflow だけです。

## 使っているリポジトリ

| リポジトリ | フィードのフォルダ | 載せる ID |
| --- | --- | --- |
| [Ateliers-Dev/ateliers-nuget-feed](https://github.com/Ateliers-Dev/ateliers-nuget-feed) | `ateliers/` | `Ateliers.` で始まる ID |
| [Yuu503/atelier-yuu-nuget-feed](https://github.com/Yuu503/atelier-yuu-nuget-feed) | `atelier-yuu/` | `AtelierYuu.` か `Ateliers.` で始まる ID |

2つのフィードは同じバケットの別フォルダにあり、同じ ID を両方に載せることはできません。

## しくみ

- `.github/workflows/sleet-feed.yml` が reusable workflow です。フィード用リポジトリの workflow から呼びます。
- 中身の処理は `scripts/` の bash です。reusable workflow は自分と同じコミットの `scripts/` を取り出して使います。
- 書き込みの資格情報は呼び出し元リポジトリの Environment `r2-production` にだけ置きます。main ブランチ以外からは使えません。
- Sleet 8.0.0 を使います。S3 のロック（`.feedlock`）はバケット直下に1つで、同じバケットのフィードが共有します。8.0.0 は条件付き書き込みでロックを取るので、2つのフィードが同時に動いても壊れません。

## 操作

| operation | すること |
| --- | --- |
| `smoke` | 試験用パッケージを公開し、匿名 restore、同じ版の再公開が拒否されること、削除、削除後に取得できないことを確かめる |
| `publish` | 指定リポジトリのブランチかタグを取り出して pack し、公開して匿名 restore を確かめる |
| `delete` | 1つの ID とバージョンを削除し、取得できなくなったことを確かめる。確認欄に `ID@バージョン` が必要 |
| `backup` | フィードのフォルダをバックアップ用バケットの同じフォルダ名の下へコピーする |
| `restore` | バックアップからフィードのフォルダへ戻して検証する。確認欄に `restore フォルダ名` が必要 |
| `restore-drill` | 試験用パッケージだけで、バックアップから戻せることを一通り確かめる |

公開で守ること:

- ID は `feed.config.json` の `allowedPrefixes` のどれかで始まること。
- ほかのフィード（`otherFeedFolders`）に同じ ID がないこと。
- 同じ ID とバージョンは上書きしない（`--skip-existing` も `--force` も使わない）。直したいときは新しいバージョンで出す。
- `.snupkg` は送らない。
- `version` を空にすると、csproj の `Version` のプレリリース部分を外し、`-preview.<実行番号>` を付けた版で出す（例: `0.3.0-alpha.1` → `0.3.0-preview.5`）。

## 呼び出し元に必要なもの

1. Environment `r2-production`（Deployment branches は main だけ）と、その Secret 4つ
   - `R2_ACCOUNT_ID`: Cloudflare のアカウント ID
   - `R2_ACCESS_KEY_ID` / `R2_SECRET_ACCESS_KEY`: フィード用とバックアップ用のバケットだけに Object Read & Write できる R2 API トークン
   - `R2_PUBLIC_BASE_URI`: バケットの公開 URL。末尾に `/` を付け、フォルダ名は付けない
2. リポジトリ直下の `feed.config.json`（秘密ではない設定だけを書く）

```json
{
  "bucket": "ateliers-nuget-feed",
  "backupBucket": "ateliers-nuget-feed-backup",
  "folder": "ateliers",
  "allowedPrefixes": ["Ateliers."],
  "otherFeedFolders": ["atelier-yuu"],
  "smokePackageId": "Ateliers.Feed.Smoke"
}
```

3. 呼び出し用の workflow。同じリポジトリの操作が重ならないように、すべての workflow で同じ concurrency グループを使います。

```yaml
concurrency:
  group: nuget-feed-${{ github.repository }}
  cancel-in-progress: false

jobs:
  smoke:
    uses: Ateliers-Dev/ateliers-nuget-feed-workflows/.github/workflows/sleet-feed.yml@v1
    with:
      operation: smoke
    secrets:
      R2_ACCOUNT_ID: ${{ secrets.R2_ACCOUNT_ID }}
      R2_ACCESS_KEY_ID: ${{ secrets.R2_ACCESS_KEY_ID }}
      R2_SECRET_ACCESS_KEY: ${{ secrets.R2_SECRET_ACCESS_KEY }}
      R2_PUBLIC_BASE_URI: ${{ secrets.R2_PUBLIC_BASE_URI }}
```

Secret は Environment にしかありませんが、GitHub の仕様で名前を渡せば reusable workflow 側の Environment の値が使われます。別 owner からも呼べるように、`secrets: inherit` ではなく名前で渡します。

## 試験

`tests/e2e-local.sh` は Sleet のローカルフィードを HTTP で配り、R2 を使わずに公開・取得・削除と拒否の動きを確かめます。CI では shellcheck と actionlint もかけます。

```bash
dotnet tool install --global sleet --version 8.0.0
bash tests/e2e-local.sh
```

## 版

呼び出し元は `@v1` タグを参照します。main への修正は、固定タグ（`v1.0.1` など）と Release を作り、`v1` をそのコミットへ付け直したときに呼び出し元へ届きます。手順は [docs/release.md](docs/release.md)、エージェント向けの取り決めは [AGENTS.md](AGENTS.md) にあります。
