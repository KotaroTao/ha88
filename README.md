# PostgreSQL ダンプスクリプト（EX-CLOUD → GCP Cloud SQL 移行用）

EX-CLOUD上のPostgreSQLデータベースをダンプし、GCP Cloud SQLへ移行するための準備スクリプトです。

---

## 前提条件

- EX-CLOUDのサーバーにSSHアクセスできること
- サーバー上に `pg_dump` コマンドがインストールされていること
- PostgreSQLの接続情報（ホスト名、ポート、ユーザー名、パスワード、DB名）を把握していること

---

## 手順1: EX-CLOUDにSSH接続する

### Windows の場合

PowerShellまたはコマンドプロンプトを開いて、以下を実行します。

```bash
ssh ユーザー名@サーバーのIPアドレス
```

例:
```bash
ssh root@203.0.113.10
```

初回接続時は「このホストを信頼しますか？」と聞かれるので `yes` と入力してEnter。
その後パスワードを入力します（入力中は画面に表示されません）。

> **ヒント**: EX-CLOUDのコントロールパネルでサーバーのIPアドレスとSSHログイン情報を確認できます。

### Mac の場合

ターミナル.app を開いて（Spotlight で「ターミナル」と検索）、同じコマンドを実行します。

```bash
ssh ユーザー名@サーバーのIPアドレス
```

### SSH鍵認証を使う場合

パスワード認証ではなく鍵認証の場合:

```bash
ssh -i ~/.ssh/秘密鍵ファイル名 ユーザー名@サーバーのIPアドレス
```

---

## 手順2: スクリプトをサーバーに配置する

SSH接続後、以下のコマンドでスクリプトを作成します。

### 方法A: scp でローカルからアップロード（ローカルPC側で実行）

```bash
scp pg_dump_for_gcp.sh ユーザー名@サーバーのIPアドレス:~/
```

### 方法B: サーバー上で直接ダウンロード（SSH接続後にサーバー上で実行）

```bash
# このリポジトリからダウンロードする場合
curl -O https://raw.githubusercontent.com/YOUR_ORG/YOUR_REPO/main/pg_dump_for_gcp.sh
chmod +x pg_dump_for_gcp.sh
```

---

## 手順3: スクリプトの設定を変更する

スクリプトを開いて、接続情報を自分の環境に合わせて編集します。

```bash
vi pg_dump_for_gcp.sh
```

> **vi の基本操作**:
> - `i` キーで編集モードに入る
> - 編集が終わったら `Esc` キーを押して `:wq` と入力しEnterで保存

変更する箇所（スクリプト上部の「設定」セクション）:

```bash
DB_HOST="${PGHOST:-localhost}"          # ← DBサーバーのホスト名
DB_PORT="${PGPORT:-5432}"               # ← ポート番号（通常は5432のまま）
DB_USER="${PGUSER:-postgres}"           # ← DBのユーザー名
DB_NAME="${PGDATABASE:-your_database_name}"  # ← ★ここをDB名に変更★
```

あるいは、スクリプトを編集せずに環境変数で指定することもできます:

```bash
export PGDATABASE="my_production_db"
export PGUSER="db_admin"
```

---

## 手順4: パスワードの設定

pg_dump 実行時にパスワードを聞かれます。毎回入力が面倒な場合は `.pgpass` ファイルを設定します。

```bash
# .pgpass ファイルを作成
echo 'localhost:5432:データベース名:ユーザー名:パスワード' >> ~/.pgpass

# パーミッションを設定（必須。これがないと .pgpass は無視されます）
chmod 600 ~/.pgpass
```

例:
```bash
echo 'localhost:5432:my_production_db:postgres:MySecretPass123' >> ~/.pgpass
chmod 600 ~/.pgpass
```

> **セキュリティ注意**: `.pgpass` にはパスワードが平文で保存されます。作業完了後は削除することを推奨します。

---

## 手順5: スクリプトを実行する

```bash
# 実行権限を付与（初回のみ）
chmod +x pg_dump_for_gcp.sh

# 実行
./pg_dump_for_gcp.sh
```

環境変数で接続情報を渡す場合:

```bash
PGHOST=localhost PGPORT=5432 PGUSER=postgres PGDATABASE=my_production_db ./pg_dump_for_gcp.sh
```

### 正常に完了した場合の出力例

```
[2026-02-16 12:00:00] =========================================
[2026-02-16 12:00:00] PostgreSQL ダンプスクリプト開始
[2026-02-16 12:00:00] =========================================
[2026-02-16 12:00:00] pg_dump version: pg_dump (PostgreSQL) 14.x
[2026-02-16 12:00:00] PostgreSQL接続OK
[2026-02-16 12:00:01] ダンプ開始
...
[2026-02-16 12:05:30] ダンプ完了: /root/pg_dumps/my_production_db_20260216_120000.dump.gz (245M)
[2026-02-16 12:05:31] 検証OK: ファイルは正常です。

=============================================
  ダンプ完了サマリー
=============================================
  ファイル:     /root/pg_dumps/my_production_db_20260216_120000.dump.gz
  サイズ:       245M
  ...
```

ダンプファイルは `~/pg_dumps/` ディレクトリに保存されます。

---

## 手順6: ダンプファイルをローカルPCにダウンロードする

**ローカルPC側**で以下を実行します（SSH接続とは別のターミナルで）:

```bash
scp ユーザー名@サーバーのIPアドレス:~/pg_dumps/データベース名_*.dump.gz ./
```

例:
```bash
scp root@203.0.113.10:~/pg_dumps/my_production_db_20260216_120000.dump.gz ./
```

---

## 手順7: GCP Cloud SQL にインポートする

### 7-1. GCS（Google Cloud Storage）にアップロード

```bash
# GCSバケットを作成（初回のみ）
gsutil mb gs://my-migration-bucket

# ダンプファイルをアップロード
# まず解凍が必要（Cloud SQL import は gzip を直接読めないため）
gunzip my_production_db_20260216_120000.dump.gz
gsutil cp my_production_db_20260216_120000.dump gs://my-migration-bucket/
```

### 7-2. Cloud SQL にインポート

```bash
gcloud sql import sql インスタンス名 gs://my-migration-bucket/my_production_db_20260216_120000.dump \
  --database=データベース名
```

> **注意**: Cloud SQL のインスタンスには、GCSバケットへの読み取り権限が必要です。
> Cloud SQL インスタンスのサービスアカウントに `roles/storage.objectViewer` を付与してください。

---

## トラブルシューティング

### pg_dump: command not found

PostgreSQLクライアントがインストールされていません:

```bash
# CentOS / RHEL系
sudo yum install postgresql

# Ubuntu / Debian系
sudo apt-get install postgresql-client
```

### connection refused / could not connect

- `DB_HOST` が正しいか確認してください
- PostgreSQLが起動しているか確認: `systemctl status postgresql`
- ファイアウォールでポートがブロックされていないか確認

### permission denied

- PostgreSQLユーザーに対象データベースの読み取り権限があるか確認
- `.pgpass` のパーミッションが `600` になっているか確認: `ls -la ~/.pgpass`

### ダンプファイルが非常に大きい

スクリプトは `gzip -9`（最大圧縮）を使用しています。それでも大きい場合:

- 不要なテーブル（ログテーブルなど）を除外する場合、`pg_dump` に `--exclude-table=テーブル名` を追加してください
- スクリプト内の `pg_dump` コマンド行に追記する例:
  ```
  --exclude-table=access_logs \
  --exclude-table=tmp_* \
  ```

---

## スクリプトの仕様

| 項目 | 内容 |
|------|------|
| ダンプ形式 | プレーンテキスト SQL（Cloud SQL互換） |
| 圧縮 | gzip -9（最大圧縮） |
| 所有者情報 | 除外（`--no-owner`） |
| 権限情報 | 除外（`--no-privileges`） |
| テーブルスペース | 除外（`--no-tablespaces`） |
| 世代管理 | デフォルト5世代保持 |
| 整合性検証 | gzip整合性チェック + SHA256チェックサム |
| ログ | `~/pg_dumps/` にタイムスタンプ付きで保存 |
