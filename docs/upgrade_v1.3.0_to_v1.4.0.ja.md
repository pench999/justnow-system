# v1.3.0 から v1.4.0 へのアップグレード

対象は `pench999/justnow-system` の v1.3.0 を Docker Compose / MySQL 8.4
で運用している環境です。別サーバーのDB・認証設定・暗号鍵を流用せず、
更新対象サーバー自身のデータを引き継ぎます。
以下は Bash で同じシェルから順番に実行してください。作業中は停止時間があります。

この手順の `docker compose` は Compose V2 の表記です。Compose V1 の環境では
`docker-compose` に置き換えます。v1.4.0タグに含まれる更新スクリプトはV2専用のため、
V1環境ではタグを切り替えた後に、以下で修正版だけを別名で取得してください。

```bash
git fetch origin main
git show origin/main:scripts/upgrade_v1_4_0.sh > scripts/upgrade_v1_4_0_compat.sh
```

以降の `sh scripts/upgrade_v1_4_0.sh` を
`sh scripts/upgrade_v1_4_0_compat.sh` に置き換えます。
アプリ本体とSQLはv1.4.0のままです。修正版はV1/V2を自動判定し、
V1で利用できない `ps --status` は使いません。

独自修正、外部DB、Composeのプロジェクト名・ファイル指定、コンテナ実行UID、
独自ラックプラグインがある場合は、その構成に合わせて事前検証してください。
`-p` や `-f` を普段指定している場合は、`COMPOSE_PROJECT_NAME` と `COMPOSE_FILE` を
同じ値でexportしてから実行してください。更新スクリプト内のComposeにも適用されます。
追加のComposeファイルや永続ボリューム名が変わっていないことを確認してください。

## 1. 現状と更新対象の確認

```bash
cd ~/justnow-system
set -euo pipefail
umask 077
git status -sb
git describe --tags --always
docker compose ps
git fetch origin --tags
git rev-parse 'v1.4.0^{commit}'
git diff --exit-code
git diff --cached --exit-code
```

追跡ファイルに変更がある場合は、差分の保存・統合方針を決めてから進めます。
未追跡の設定ファイルも確認し、更新で上書きしないようにしてください。
`backups/` のような既存データを削除する必要はありません。
v1.4.0 タグを指定して更新します。開発ブランチや `main` の先端を追いません。

## 2. 停止とバックアップ

バックアップ先はソースディレクトリの外に作成します。
以下の `BACKUP_DIR` は復旧時にも使うため控えてください。

```bash
BACKUP_DIR="$HOME/justnow-backups/v1.3.0-$(date +%Y%m%d-%H%M%S)"
mkdir -p -m 700 "$BACKUP_DIR"
git rev-parse HEAD > "$BACKUP_DIR/commit-before.txt"
cp -p .env compose.yaml "$BACKUP_DIR/"
if [ -f compose.override.yaml ]; then cp -p compose.override.yaml "$BACKUP_DIR/"; fi
tar -czf "$BACKUP_DIR/nginx-config.tar.gz" docker/nginx
if [ -d data/host_images ]; then
  tar -czf "$BACKUP_DIR/host-images.tar.gz" data/host_images
fi
docker compose stop web app
docker compose exec -T db sh -c '
  export MYSQL_PWD="$MYSQL_ROOT_PASSWORD"
  exec mysqldump -uroot --single-transaction --routines --events --triggers --hex-blob --no-tablespaces "$MYSQL_DATABASE"
' > "$BACKUP_DIR/database.sql"
test -s "$BACKUP_DIR/database.sql"
sha256sum "$BACKUP_DIR/database.sql" > "$BACKUP_DIR/database.sql.sha256"
```

外部からDBへ書き込むジョブも停止してください。
DB以外の独自設定・プラグインや追加のComposeファイルがある場合も別途保存します。
`test -s` とハッシュだけでは復旧可能性を保証しません。事前に別環境でリストアを確認します。
バックアップには機密情報が含まれるため、閲覧者を制限し、保護した別保管先にも保存してください。
暗号鍵がすでに存在する環境では、作業前にその控えをDBバックアップとは別の
保護された保管先へ保存してください。このバックアップディレクトリには鍵を同梱しません。

## 3. v1.4.0 の取得とビルド

```bash
git switch --detach v1.4.0
test "$(cat VERSION)" = '1.4.0'
docker compose build app
```

ビルドだけでは新アプリは起動しません。
DBサービスのバージョン・既存ボリューム・`.env` のパスワードは変更しません。
`docker compose down -v` は実行しないでください。DBボリュームが削除されます。

## 4. DB更新

```bash
sh scripts/upgrade_v1_4_0.sh --apply
sh scripts/upgrade_v1_4_0.sh --check
```

スクリプトは app/web の停止を確認してから、以下を順に適用します。

1. `add_host_location_column.sql`
2. `create_rack_group_labels_table.sql`
3. `add_ip_scope_columns.sql`
4. `create_host_images_table.sql`
5. `create_host_credentials_tables.sql`

既存IPは `default` scope になります。既存メモやパスワードは自動変換しません。
各SQLは追加済みの列・テーブル・インデックスを判定するため、途中失敗を修正した後に再実行できます。
`--check` は必要な列・テーブル・インデックスの存在確認です。全データの整合性検査ではありません。
MySQLのDDLは一括ロールバックできません。失敗時はapp/webを停止したまま原因を解消するか、後述の復旧を行います。
**`scripts/db_schema.rb` はDBを削除・初期化するため、既存環境の更新には絶対に使用しません。**

## 5. 暗号鍵と画像の保存領域

```bash
mkdir -p data/host_images
sudo install -d -m 700 /etc/justnow-system/secrets
if ! sudo test -f /etc/justnow-system/secrets/credential_keys.json; then
  docker compose run --rm --no-deps --entrypoint ruby \
    -v /etc/justnow-system/secrets:/setup \
    app scripts/instant/generate_credential_key.rb /setup/credential_keys.json
fi
sudo chmod 600 /etc/justnow-system/secrets/credential_keys.json
```

既存の鍵があればそのまま使用します。上書き・再生成しないでください。
生成スクリプトも既存ファイルの上書きを拒否します。
通常の Compose 設定ではこのディレクトリを `/run/secrets` へ読み取り専用でマウントします。
現在のアプリコンテナはroot実行です。独自にUIDを変更している場合は、鍵と画像領域の所有者も調整します。

新しく生成した鍵を社内のパスワード管理ツールなどの別保管先へ安全に保存し、
管理担当者と復旧手順を決めてください。鍵の値をターミナルやチャットへ貼り付ける必要はありません。
鍵の詳細と交換手順は [CREDENTIAL_KEYS.md](../scripts/instant/CREDENTIAL_KEYS.md) を参照してください。

## 6. 起動と確認

```bash
docker compose up -d app web
docker compose ps
docker compose logs --tail=80 app web
curl -I http://127.0.0.1:9292/ybz/
sh scripts/upgrade_v1_4_0.sh --check
docker compose exec -T app ruby scripts/instant/test_credential_crypto.rb
```

HTTPポートを変更している場合はURLも変更します。
HTTP 200または既存の認証構成によるログイン応答を確認し、500/502がないことを確認します。
ブラウザを再読み込みし、以下を確認してください。

- ログイン・管理者/一般ユーザーの表示、サービス・ホスト・ラック・IP一覧が従来通り参照できる。
- Default/Modern テーマの切替、ミニラック、親子機器表示、設置場所の保存。
- 既存IPのscopeが `default`。別scopeの同じIPを区別できる。
- テスト用の画像を追加し、再起動後も表示できる。
- 実情報ではないテスト用認証情報を追加・表示・コピー・変更・削除できる。操作履歴にアカウントとJST時刻が記録される。
- 一般ユーザーから認証情報が取得できない。
- 外部API/CSV連携が追加項目を受け入れる。

`test_credential_http.rb` はテストアカウント作成・ホストへの書き込みを行うため、本番の動作確認には使わず、隔離した検証環境でのみ使用します。
実パスワードの登録はHTTPS化と鍵の別保管・復旧確認の完了後に開始してください。
運用者の個別アカウントに `ADMIN` 権限を明示的に付与していることも確認します。
既存の初期設定ロジックでは、`batchmaker` 以外の管理者がまだ存在しない間は、
ログインユーザーを管理者扱いにします。この初期設定状態のまま認証情報を運用しないでください。
不明な課金単位を自動的にゼロ扱いする変更はありません。
課金画面に `parent unsetted` が出る場合は、稼働中の仮想マシンの親設定を確認します。

## 7. 失敗時の復旧

更新後の書き込みがあれば、先に更新後のDB・画像・鍵を別途保全してください。
以下は **更新前バックアップへ戻すため、更新後のDB変更を失う** 手順です。
バックアップの復旧確認と対象サーバーの確認を済ませてから実施します。

```bash
cd ~/justnow-system
# 実際のバックアップ先へ置き換えます。
BACKUP_DIR="$HOME/justnow-backups/v1.3.0-YYYYMMDD-HHMMSS"
sha256sum -c "$BACKUP_DIR/database.sql.sha256"
docker compose stop web app
git switch --detach "$(cat "$BACKUP_DIR/commit-before.txt")"
cp -p "$BACKUP_DIR/.env" .env
cp -p "$BACKUP_DIR/compose.yaml" compose.yaml
if [ -f "$BACKUP_DIR/compose.override.yaml" ]; then
  cp -p "$BACKUP_DIR/compose.override.yaml" compose.override.yaml
fi
tar -xzf "$BACKUP_DIR/nginx-config.tar.gz"
if [ -f "$BACKUP_DIR/host-images.tar.gz" ]; then
  tar -xzf "$BACKUP_DIR/host-images.tar.gz"
fi
docker compose exec -T db sh -c '
  export MYSQL_PWD="$MYSQL_ROOT_PASSWORD"
  exec mysql -uroot "$MYSQL_DATABASE"
' < "$BACKUP_DIR/database.sql"
docker compose build app
docker compose up -d app web
docker compose ps
```

dumpに含まれる既存テーブルは更新前へ戻ります。追加したv1.4.0専用テーブルは残りますが、
v1.3.0からは使用されません。完全に同一のDB構成へ戻す必要がある場合は、
隔離した新規DBへdumpをリストアし、接続先を切り替える方法を採用してください。
追加テーブルを残した状態でv1.4.0へ再更新すると、そこに残る更新後データも再表示され得ます。
その場合はDB・画像・鍵の整合を確認し、再更新方針を決めてから進めてください。
元から認証情報を持つ環境の復旧では、対応する鍵を別保管先から権限600で戻す必要があります。
鍵がサーバー上に残っている場合は上書きや再生成をせず、DBとの対応を確認します。
旧コードへの切替だけでは完全な復旧とは限りません。
