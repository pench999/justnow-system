# JustNow System 管理者向け運用ドキュメント

このドキュメントは、Docker Compose で運用している JustNow System の管理者向け手順です。

対象環境:

- Debian 12 などの Linux VM
- Docker / Docker Compose
- `web` コンテナ: nginx Basic 認証とリバースプロキシ
- `app` コンテナ: JustNow System 本体
- `db` コンテナ: MySQL 8.4

## 基本方針

本番環境では、アプリ本体の `app` サービスを直接外部公開せず、必ず `web` サービス経由でアクセスさせます。

`web` サービスは nginx Basic 認証を行い、認証済みユーザー名を `X-Remote-User` として `app` へ渡します。`app` は trusted proxy header 認証を前提に動作します。

通常の公開ポートは `.env` の `JUSTNOW_HTTP_PORT` で決まります。未指定の場合はホスト側 `9292` 番ポートで公開されます。

## 日常確認

コンテナ状態を確認します。

```bash
cd ~/justnow-system
docker compose ps
```

アプリの応答を確認します。

```bash
curl -I http://127.0.0.1:9292/ybz
```

`HTTP/1.1 200 OK` が返れば、nginx 経由でアプリが応答しています。

ログを確認します。

```bash
docker compose logs --tail=100 web
docker compose logs --tail=100 app
docker compose logs --tail=100 db
```

リアルタイムに確認する場合:

```bash
docker compose logs -f app
```

## デプロイ手順

本番環境は検証済みのリリースタグに固定して運用します。
v1.3.0 から v1.4.0 への更新にはDB変更と鍵・画像領域の準備が必要です。
以下の一般的な再ビルド手順だけでは完了しません。
[v1.3.0 → v1.4.0 アップグレード手順](upgrade_v1.3.0_to_v1.4.0.ja.md) に従ってください。

```bash
cd ~/justnow-system
git status -sb
git fetch origin --tags
git switch --detach v1.4.0
docker compose build app
docker compose up -d app web
docker compose ps
curl -I http://127.0.0.1:9292/ybz
```

注意:

- この構成ではソースコードを Docker image に `COPY` しているため、ソース変更後は `docker compose build app` が必要です。
- `.env`、DB dump、ログ、秘密鍵、認証情報は Git に commit しないでください。
- タグ切替が失敗した場合は、VM 上のローカル変更を確認し、上書きせずに対応してください。

## 再起動

アプリだけ再起動します。

```bash
docker compose restart app
```

nginx も含めて再起動します。

```bash
docker compose restart app web
```

DB を含めて全体を再作成します。

```bash
docker compose up -d
```

通常運用では、DB コンテナの削除や volume 削除は行わないでください。

## DB の保存場所

MySQL のデータは Docker の名前付き volume `mysql-data` に保存されます。

volume 名は Compose project 名が付くため、通常は以下のような名前になります。

```bash
docker volume ls | grep mysql-data
```

実体パスを確認する場合:

```bash
docker volume inspect justnow-system_mysql-data
```

`Mountpoint` に表示されるディレクトリがホスト上の実体です。ただし、通常はこのディレクトリを直接編集しません。DB 操作は `mysql`、`mysqldump`、または `docker compose exec db` 経由で行います。

## DB へ直接 SQL を実行する

`.env` を読み込んで root ユーザーで MySQL に接続します。

```bash
cd ~/justnow-system
set -a
. ./.env
set +a
docker compose exec db mysql -uroot -p"$MYSQL_ROOT_PASSWORD" "$YABITZ_DB_NAME"
```

1 SQL だけ実行する例:

```bash
docker compose exec db mysql -uroot -p"$MYSQL_ROOT_PASSWORD" "$YABITZ_DB_NAME" \
  -e "SELECT COUNT(*) FROM auth_info;"
```

## システム全体のバックアップ

`scripts/backup_system.sh` はDB・ホスト画像・アプリ設定を同じスナップショットに保存し、
暗号鍵だけを別ディレクトリへ保存します。Compose V1/V2に対応しています。
従来のDB専用cronジョブを使っている場合は、このジョブへ置き換えてください。

### 取得と初回実行

root、またはDockerと暗号鍵ファイルの読み取り権限を持つユーザーで実行します。
v1.4.0のアプリ本体を変更せず、必要な2スクリプトだけ取得できます。

```bash
cd /実際の配置先/justnow-system
set -e
git fetch origin main
git show origin/main:scripts/backup_database.sh > scripts/backup_database.sh
git show origin/main:scripts/backup_system.sh > scripts/backup_system.sh

bash scripts/backup_system.sh \
  --backup-dir /var/backups/justnow-system \
  --key-backup-dir /var/backups/justnow-system-keys \
  --keep-days 30 \
  --stop-app
```

この例はDB・画像・設定を30日保持し、鍵は削除しません。
`--stop-app` は起動していたweb/appだけを停止し、取得後または失敗時に元の状態へ戻します。
停止中だったサービスを勝手に起動することはありません。DBは停止しません。
停止時間はDBと画像の容量に依存します。強制終了（SIGKILL）やホスト停止では自動復帰できないため、
異常終了時はサービス状態も確認してください。並行する設定変更・鍵交換・外部DB書き込みジョブは避けます。

停止を許容できない場合は `--stop-app` を省略できますが、DBと画像の取得時点がずれる可能性があります。
整合性が必要な定期バックアップでは停止ありを推奨します。

### 保存対象と構造

```text
/var/backups/justnow-system/justnow-system-日時-識別子/
  database/           圧縮SQLとチェックサム
  settings.tar.gz     設定
  images.tar.gz       ホスト画像
  metadata.txt        スナップショットID、UTC時刻、版、Gitコミット等
  SHA256SUMS          ファイル検証用

/var/backups/justnow-system-keys/同じスナップショットID/
  credential_keys.json
  SHA256SUMS
```

日時はUTCです。設定には `.env`、存在する標準Compose/overrideファイル、`docker/nginx`
（Basic認証ファイルを含む）、`lib/yabitz/plugin/*_plugins`、`VERSION` が含まれます。
画像は `data/host_images` の中身です。画像ディレクトリが未作成なら空の画像アーカイブを作ります。
独自のプロジェクト内設定は `--extra-config config/custom.conf` のように追加できます（複数指定可）。
プロジェクト外のTLS証明書・リバースプロキシ設定等は、この標準対象には含まれないため別途保管します。
コード全体は保存しないので、復旧にはmetadataに対応するコードも必要です。

鍵は既存の `/etc/justnow-system/secrets/credential_keys.json` を取得します。
異なる配置なら `--key-file /実際の鍵ファイル` を指定します。
鍵がない場合は失敗し、バックアップ処理中に鍵を生成・再生成しません。
鍵が設定の保存対象へ混入するパス指定は拒否します。独自設定ファイルへ鍵を直接埋め込まないでください。

保存先はプロジェクトの外に置き、両方とも他ユーザーがアクセスできない権限700にします。
同じディレクトリ・入れ子・同じ場所を指すシンボリックリンクは拒否します。
取得完了とチェックサム検証後にだけ正式なスナップショット名で公開します。
2つの保存先への公開は一括トランザクションではないため、強制終了時に鍵側だけが残る場合があります。
復旧時には同じIDの両方が揃っていることと、双方のチェックサムを確認してください。

### 鍵を別ストレージへ保存

上の例は別ディレクトリに分けるだけで、同じディスクの故障には対応できません。
鍵の保存先をアクセス制限された別ストレージにする場合は、先にマウントを設定し、
マウント未接続時のローカル保存を防ぐ `--key-mount` も指定します。

```bash
bash scripts/backup_system.sh \
  --backup-dir /var/backups/justnow-system \
  --key-backup-dir /mnt/secure-key-backup/justnow-system \
  --key-mount /mnt/secure-key-backup \
  --keep-days 30 \
  --stop-app
```

`/mnt/secure-key-backup` は実際にマウント済みである必要があります。単にmkdirしただけでは失敗します。
鍵のコピーは平文の鍵ファイルなので、保管先の権限・暗号化・管理者を適切に設定してください。
DB・設定側にもDBパスワード等が含まれるため、こちらも機密情報として扱います。

### 保持期間と定期実行

- `--keep-days 30`: 通常のスナップショットを30日保持。0なら自動削除しません。
- `--key-keep-days 0`: 鍵は削除しない（初期値）。設定する場合も通常バックアップより短い期間は拒否します。
- VM外へ長期保管したDBの復旧にも古い鍵が必要です。ローカルのDB保持期間だけを基準に鍵を削除しないでください。
- 新しい取得が成功した後にだけ、識別マーカーのある古いスナップショットを削除します。
- 従来のDB専用スクリプトで作った単体dumpは削除対象外です。移行後、必要性を確認して別途整理してください。
- 1つの保存先は1環境専用にします。複数の環境を同じ保存先に混在させないでください。

以下はrootのcrontabへ登録する例です。既存のDB専用バックアップ行を置き換え、
実際の絶対パスを指定します。毎日午前3時（ホストのローカル時刻）に短時間停止して取得します。

```bash
touch /var/log/justnow-backup.log
chmod 600 /var/log/justnow-backup.log
crontab -e
```

```cron
0 3 * * * PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin /bin/bash /実際の配置先/justnow-system/scripts/backup_system.sh --backup-dir /var/backups/justnow-system --key-backup-dir /var/backups/justnow-system-keys --keep-days 30 --stop-app >> /var/log/justnow-backup.log 2>&1
```

別ストレージを使う場合は、上記も対応する `--key-backup-dir` と `--key-mount` に変更します。
独自Compose構成ではcronにも `COMPOSE_FILE` と `COMPOSE_PROJECT_NAME` を指定してください。
二重実行は終了コード75で拒否し、その他の失敗も非0を返します。
cronの失敗通知は自動設定しないため、ログ・最終成功時刻を監視し、ログはlogrotate等で管理します。

### 復旧の確認

同じIDの通常スナップショットと鍵スナップショットを用意し、両方で以下を実行します。

```bash
cd /実際のスナップショットディレクトリ
sha256sum -c SHA256SUMS
```

定期的に隔離環境でコード・DB・設定・画像・鍵を揃えて復旧を確認してください。
チェックサム検証だけでは完全な復旧可能性を保証しません。既存環境へ戻す場合は更新後データが失われるため、
まず現状を保全し、外部の書き込みジョブも停止してから実施します。

1. metadataに対応するコードを取得。app/webを停止した状態で、`settings.tar.gz` をプロジェクト直下へ展開します。
2. 新しい画像保存領域を用意し、`images.tar.gz` をその `data/host_images` へ展開します。
3. 同じIDの鍵側の `credential_keys.json` を `/etc/justnow-system/secrets/credential_keys.json` へ権限600で復元します。
4. 設定からDBサービスを起動し、対応する `database/*.sql.gz` をリストアします（下のDB復旧例を参照）。
5. 画像・鍵の所有者/権限とComposeマウントを確認し、app/webを起動。画像表示とテスト用認証情報の復号を確認します。

アーカイブには別サーバーのComposeプロジェクト名・ボリュームの実体やOS全体は含まれません。
設定中のパスやDB接続先を復旧先に合わせ、誤って元環境へ接続しないよう確認してください。

## バックアップ

`scripts/backup_database.sh` で、アプリを停止せずにDBの圧縮バックアップを取得できます。
Docker Compose V2 (`docker compose`) / V1 (`docker-compose`) を自動判定します。
LinuxのBash、gzip、sha256sum、flock、find、statが必要です。

```bash
cd /実際の配置先/justnow-system
bash scripts/backup_database.sh --backup-dir /var/backups/justnow-system --keep-days 30
```

v1.4.0タグにはこのスクリプトは含まれません。v1.4.0稼働中の環境では、アプリ本体を
切り替えず、同じディレクトリでスクリプトだけを取得できます。

```bash
git fetch origin main
git show origin/main:scripts/backup_database.sh > scripts/backup_database.sh
bash scripts/backup_database.sh --backup-dir /var/backups/justnow-system --keep-days 30
```

保存先は初期値 `/var/backups/justnow-system`、保持期間は初期値30日です。
`--keep-days 0` では古いファイルを削除しません。
保存先を作成できるユーザーで実行し、既存ディレクトリを使う場合も権限を700にしてください。
Dockerへアクセスできる必要があります。以下のcron例はroot実行を想定しています。

- ファイル名: `justnow-db-YYYYMMDDTHHMMSSZ-XXXXXX.sql.gz`（UTC時刻と重複回避用文字列）。
- SQLをgzip圧縮し、展開検証・空でないことの確認後に保存。対応する `.sha256` も作成します。
- `--single-transaction` でInnoDBの一貫したスナップショットを取得し、routines/events/triggersも含めます。
- 取得中のスキーマ変更は避けてください。MyISAM等の非トランザクションテーブルの整合性は保証できません。
- パスワードはDBコンテナ内の環境変数から取得します。ホストで `.env` をsourceする必要はありません。
- 二重実行はロックで拒否（終了コード75）。その他の失敗も0以外を返します。
- 新しいバックアップの取得成功後のみ、保持日数を超えた同じ命名規則のバックアップとチェックサムを削除します。
- 同じ保存先は1つのDB専用にしてください。複数環境を同じ場所へ保存すると、互いの保存世代を削除する可能性があります。

### cronで毎日実行

以下は毎日午前3時、30日保持の例です。時刻はcronホストのローカルタイムゾーンに従います。
JSTで実行したい場合は `timedatectl` などでホストが `Asia/Tokyo` であることを確認します。
既存のComposeプロジェクト名・追加ファイルの指定がある環境では、`COMPOSE_PROJECT_NAME` /
`COMPOSE_FILE` もcrontabへ設定します。パスは絶対パスで指定してください。

```bash
touch /var/log/justnow-db-backup.log
chmod 600 /var/log/justnow-db-backup.log
crontab -e
```

既存のジョブを残し、次を追記します。`/実際の配置先/justnow-system` は実際の絶対パスへ置き換えます。

```cron
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
0 3 * * * /bin/bash /実際の配置先/justnow-system/scripts/backup_database.sh --backup-dir /var/backups/justnow-system --keep-days 30 >> /var/log/justnow-db-backup.log 2>&1
```

cronの環境変数設定は他のジョブにも影響するので、既存設定がある場合は統合してください。
ユーザー領域へComposeプラグインをインストールしている場合は、そのユーザーで実行するか、
rootからComposeを利用できるようにしてください。ログはlogrotate等で別途ローテーションします。

```bash
crontab -l
tail -n 30 /var/log/justnow-db-backup.log
ls -lh /var/backups/justnow-system/
```

cronの登録だけでは失敗通知は設定されません。ログへの出力に加え、バックアップの最終更新時刻や
ジョブの失敗を監視してください。この例では出力をログへ送るため、cronメールには届きません。

### バックアップの確認と復旧

```bash
cd /var/backups/justnow-system
# 以下は実際のファイル名に置き換えます。
sha256sum -c justnow-db-YYYYMMDDTHHMMSSZ-XXXXXX.sql.gz.sha256
gzip -t justnow-db-YYYYMMDDTHHMMSSZ-XXXXXX.sql.gz
```

チェックサムやgzip検証はDBとして復元できることまでは保証しません。
定期的に隔離した検証DBへリストアして確認してください。以下はリストア先のCompose構成で実行する例です。
既存テーブルは上書きされるため、復元先を確認し、書き込み元とapp/webを停止してから実行します。

```bash
set -euo pipefail
gzip -cd /var/backups/justnow-system/実際のバックアップ.sql.gz | \
  docker-compose exec -T db sh -c 'export MYSQL_PWD="$MYSQL_ROOT_PASSWORD"; exec mysql -uroot "$MYSQL_DATABASE"'
```

V2なら `docker-compose` を `docker compose` に置き換えます。
このスクリプトはDB専用です。画像の実ファイル（`data/host_images`）、`.env`、nginx/Basic認証設定、
独自プラグインは別途バックアップしてください。暗号鍵はDBとは別の保護された保管先に保存します。
DBバックアップだけでは画像や暗号化パスワードを完全復旧できません。
ホスト故障に備えて、DBの取得済みバックアップもアクセス制限・暗号化したVM外の保管先へ退避してください。

## 空IPアドレスのクリーンアップ

IPセグメント外に残った空のIPアドレスを削除する運用スクリプトがあります。

対象になるのは、以下をすべて満たす `ipaddresses` のみです。

- active な IPv4 レコード
- ホスト参照なし
- 予約フラグなし
- メモなし
- active な IPセグメントの範囲外

まず dry-run で削除候補件数を確認します。

```bash
cd ~/justnow-system
scripts/cleanup_empty_ipaddresses.sh --dry-run
```

実行する場合:

```bash
cd ~/justnow-system
scripts/cleanup_empty_ipaddresses.sh --execute
```

`--execute` では、削除前に `backups/` 配下へ `mysqldump` の gzip バックアップを自動作成します。確認プロンプトを省略する場合は `--yes` を付けます。

```bash
scripts/cleanup_empty_ipaddresses.sh --execute --yes
```

バックアップ先を変える場合:

```bash
scripts/cleanup_empty_ipaddresses.sh --execute --backup-dir /var/backups/justnow-system
```

このスクリプトは `ipsegments`、ホスト参照ありIP、予約済みIP、メモありIPは削除しません。

## リストア

原則として、本番 DB へ直接上書きリストアする前に、検証環境で確認してください。

新しい環境へ投入する例:

```bash
cd ~/justnow-system
set -a
. ./.env
set +a
docker compose exec -T db mysql -uroot -p"$MYSQL_ROOT_PASSWORD" "$YABITZ_DB_NAME" < backup.sql
```

既存データを上書きする場合は、作業前に必ず現状の dump を取得してください。

## Basic 認証ユーザー管理

Basic 認証ユーザーは、ADMIN 権限を持つユーザーでログイン後、画面右上の「管理項目」から管理できます。

初回作成や緊急時は、VM 上で `.htpasswd` を直接作成できます。

初回作成:

```bash
cd ~/justnow-system
docker run --rm -it -v "$PWD/docker/nginx:/work" httpd:2.4-alpine \
  htpasswd -cB /work/.htpasswd USERNAME
chmod 644 docker/nginx/.htpasswd
docker compose restart web
```

ユーザー追加:

```bash
docker run --rm -it -v "$PWD/docker/nginx:/work" httpd:2.4-alpine \
  htpasswd -B /work/.htpasswd USERNAME
chmod 644 docker/nginx/.htpasswd
docker compose restart web
```

ユーザー削除:

```bash
docker run --rm -it -v "$PWD/docker/nginx:/work" httpd:2.4-alpine \
  htpasswd -D /work/.htpasswd USERNAME
docker compose restart web
```

## アプリ側ユーザーと権限

Basic 認証に成功したユーザーは、アプリ側の `auth_info` テーブルに自動登録されます。

管理者権限は、アプリ画面の「管理項目」から設定します。

注意:

- Basic 認証ユーザーとアプリ側ユーザーは別管理です。
- Basic 認証を削除しても、`auth_info` の行は自動削除されません。
- ホスト詳細メモは ADMIN 権限を持つユーザーだけが閲覧・編集できます。

`auth_info` を確認する例:

```bash
docker compose exec db mysql -uroot -p"$MYSQL_ROOT_PASSWORD" "$YABITZ_DB_NAME" \
  -e "SELECT * FROM auth_info;"
```

特定ユーザーを削除する例:

```bash
docker compose exec db mysql -uroot -p"$MYSQL_ROOT_PASSWORD" "$YABITZ_DB_NAME" \
  -e "DELETE FROM auth_info WHERE username = 'USERNAME';"
```

## API トークン

読み取り専用 API v1 でトークン認証を使う場合は、`.env` に設定します。

単一トークン:

```env
YABITZ_API_TOKEN=change-this-to-a-long-random-token
```

用途別トークン:

```env
YABITZ_API_TOKENS=sync-job:token1,monitoring:token2
```

`.env` 変更後は `app` を再作成します。

```bash
docker compose up -d app
```

API の詳細は `docs/api_v1_readonly.ja.md` を参照してください。

## 障害時の確認順

画面が表示されない場合は、以下の順で切り分けます。

1. コンテナ状態を確認

```bash
docker compose ps
```

2. nginx 経由の応答を確認

```bash
curl -I http://127.0.0.1:9292/ybz
```

3. app コンテナのログを確認

```bash
docker compose logs --tail=200 app
```

4. web コンテナのログを確認

```bash
docker compose logs --tail=200 web
```

5. DB の health 状態とログを確認

```bash
docker compose ps db
docker compose logs --tail=200 db
```

6. リバースプロキシや CDN を使っている場合は、直接 `127.0.0.1:9292` と外部 URL の差を確認

```bash
curl -I http://127.0.0.1:9292/ybz
curl -I https://example.com/ybz
```

直接アクセスで正常、外部 URL だけ異常な場合は、上位リバースプロキシ、CDN cache、TLS、header 転送設定を確認してください。

## よくある対応

### ソースを更新したのに画面が変わらない

`app` image を再 build していない可能性があります。

```bash
docker compose build app
docker compose up -d app web
```

Cloudflare などの CDN を経由している場合は、cache purge も確認してください。

### Internal Server Error が出る

まず app log を確認します。

```bash
docker compose logs --tail=200 app
```

DB データ、rack plugin、古い移行データ、権限判定、テンプレート表示のどこで落ちているかをログから確認します。

### ログアウト後にアクセスできない

nginx Basic 認証のユーザーが存在するか、`.htpasswd` が `web` コンテナから読めるかを確認します。

```bash
ls -l docker/nginx/.htpasswd
docker compose logs --tail=100 web
```

### 時刻表示がずれる

アプリ側の表示時刻は日本時間で表示する前提です。コンテナやホストの時刻差が疑わしい場合は確認します。

```bash
date
docker compose exec app date
docker compose exec db date
```

## セキュリティ注意点

- `app` を直接インターネットや社内ネットワークへ公開しないでください。
- 外部公開は `web` または別の信頼済みリバースプロキシ経由に限定してください。
- `.env`、`.htpasswd`、DB dump は Git に commit しないでください。
- 管理者権限は必要最小限のユーザーに限定してください。
- API トークンは十分長いランダム文字列にし、用途別に分けてください。
- 退職者や不要ユーザーは Basic 認証と `auth_info` の両方を確認してください。
