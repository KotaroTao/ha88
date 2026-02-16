# PostgreSQL ダンプスクリプト（EX-CLOUD → GCP Cloud SQL 移行用）

EX-CLOUD 上の PostgreSQL データベースを安全にダンプし、GCP Cloud SQL への移行を準備するためのスクリプトです。

## ファイル構成

```
pg_dump.sh   ... データベースダンプスクリプト（本体）
README.md    ... このファイル（手順書）
```

---

## 前提条件

- EX-CLOUD のサーバに SSH 接続できること
- サーバに PostgreSQL クライアント（`pg_dump`）がインストールされていること
- データベースの接続情報（ホスト・ポート・ユーザ名・DB名）を把握していること

---

## 手順1: EX-CLOUD にSSH接続する

### 1-1. SSH鍵の確認

まず、お手元のPC（ローカル）にSSH鍵があるか確認します。

**Mac / Linux の場合** — ターミナルを開いて以下を実行:

```bash
ls ~/.ssh/id_rsa
```

ファイルが表示されればOKです。
「No such file」と出た場合は、鍵を作成します:

```bash
ssh-keygen -t rsa -b 4096
# すべてEnterキーで進めてOKです
```

**Windows の場合** — PowerShell を開いて同様に確認できます。
または、[PuTTY](https://www.putty.org/) や [Tera Term](https://teratermproject.github.io/) を使うこともできます。

### 1-2. EX-CLOUD に SSH 接続

```bash
ssh ユーザ名@あなたのサーバIP
```

例:
```bash
ssh root@203.0.113.10
```

- **ユーザ名**: EX-CLOUD のコントロールパネルで確認できます
- **サーバIP**: EX-CLOUD のコントロールパネルの「サーバ情報」に記載されています
- 初回接続時に「Are you sure you want to continue connecting?」と聞かれたら `yes` と入力してください

接続できると、ターミナルのプロンプトがサーバ側に変わります（例: `[root@server ~]$`）。

---

## 手順2: スクリプトをサーバに配置する

### 方法A: scp でアップロード（推奨）

ローカルPCの別のターミナルから:

```bash
scp pg_dump.sh ユーザ名@あなたのサーバIP:~/
```

### 方法B: サーバ上で直接作成

SSH接続中のサーバで:

```bash
vi ~/pg_dump.sh
# pg_dump.sh の内容をペーストして保存 (:wq)
chmod +x ~/pg_dump.sh
```

---

## 手順3: スクリプトの設定を編集する

サーバ上でスクリプトの設定部分を編集します:

```bash
vi ~/pg_dump.sh
```

以下の部分をご自身の環境に合わせて書き換えてください:

```bash
DB_HOST="localhost"           # DBが同じサーバなら localhost のまま
DB_PORT="5432"                # 通常は 5432 のまま
DB_NAME="your_database_name"  # ← 実際のデータベース名に変更
DB_USER="your_db_user"        # ← 実際のDBユーザ名に変更
```

### データベース名がわからない場合

```bash
# PostgreSQL にログインしてDB一覧を確認
psql -U postgres -l
```

### DBユーザ名がわからない場合

```bash
psql -U postgres -c "\du"
```

---

## 手順4: ダンプを実行する

```bash
cd ~
./pg_dump.sh
```

パスワードを聞かれた場合は、PostgreSQL のパスワードを入力してください。

### パスワード入力を省略したい場合

`~/.pgpass` ファイルを作成すると、パスワード入力を自動化できます:

```bash
echo 'localhost:5432:your_database_name:your_db_user:あなたのパスワード' > ~/.pgpass
chmod 600 ~/.pgpass
```

---

## 手順5: ダンプファイルをダウンロードする

スクリプトが正常終了すると、`~/backups/` にダンプファイルが生成されます。

ローカルPCの別のターミナルから:

```bash
scp ユーザ名@あなたのサーバIP:~/backups/*.dump.gz ./
```

---

## 手順6: GCP Cloud SQL へ移行する（概要）

ダンプファイルをローカルに取得したら、以下の流れで Cloud SQL に移行します:

```bash
# 1. GCS にアップロード
gsutil cp your_database_name_YYYYMMDD_HHMMSS.dump.gz gs://your-bucket/

# 2. ダンプを展開してリストア
gunzip -c your_database_name_YYYYMMDD_HHMMSS.dump.gz | pg_restore \
  --host=CLOUD_SQL_IP \
  --port=5432 \
  --username=CLOUD_SQL_USER \
  --dbname=TARGET_DB \
  --no-owner \
  --no-privileges
```

---

## スクリプトの主な機能

| 機能 | 説明 |
|------|------|
| 圧縮ダンプ | `pg_dump -Fc` + `gzip` で二重圧縮し容量を削減 |
| 整合性チェック | ダンプ後に `gzip -t` でファイル破損を自動検証 |
| 接続テスト | ダンプ前に `pg_isready` で接続を確認 |
| 世代管理 | 古いバックアップを自動削除（デフォルト5世代保持） |
| Cloud SQL対応 | `--no-owner` `--no-privileges` でリストア時の権限エラーを回避 |
| ログ出力 | 詳細ログをファイルに保存（トラブル時の原因調査に使用） |

---

## トラブルシューティング

### SSH接続で「no matching host key type found」と出る

```
Unable to negotiate with XXX.XXX.XXX.XX port 22: no matching host key type found.
Their offer: ssh-rsa,ssh-dss
```

新しいバージョンのSSHクライアント (OpenSSH 8.8以降) では、セキュリティ上の理由で
古いホスト鍵アルゴリズム (`ssh-rsa`, `ssh-dss`) がデフォルトで無効になっています。
EX-CLOUD のサーバが古いアルゴリズムのみ対応している場合にこのエラーが出ます。

**対処法A: コマンドにオプションを追加**

```bash
ssh -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa ユーザ名@サーバIP
```

`scp` の場合も同様です:

```bash
scp -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa pg_dump.sh ユーザ名@サーバIP:~/
```

**対処法B: SSH設定ファイルに記述（推奨）**

毎回オプションを付けなくて済むように、設定ファイルに書いておきます。

Windows (PowerShell):
```powershell
notepad $HOME\.ssh\config
```

Mac / Linux:
```bash
vi ~/.ssh/config
```

以下を追記して保存:
```
Host EX-CLOUDのサーバIP
    HostKeyAlgorithms +ssh-rsa
    PubkeyAcceptedAlgorithms +ssh-rsa
```

これ以降は通常通り `ssh ユーザ名@サーバIP` で接続できます。

### 「pg_dump: command not found」と出る

PostgreSQL クライアントがインストールされていません:

```bash
# CentOS / RHEL
sudo yum install postgresql

# Ubuntu / Debian
sudo apt-get install postgresql-client
```

### 「connection refused」と出る

PostgreSQL が起動しているか確認:

```bash
sudo systemctl status postgresql
```

### 「authentication failed」と出る

ユーザ名・パスワードが正しいか確認してください。
`pg_hba.conf` の認証設定も確認が必要な場合があります:

```bash
sudo find / -name pg_hba.conf 2>/dev/null
```
