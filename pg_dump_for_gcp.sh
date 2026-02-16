#!/bin/bash
#
# pg_dump_for_gcp.sh
#
# EX-CLOUD上のPostgreSQLデータベースをダンプし、
# GCP Cloud SQL移行用の圧縮ファイルを生成するスクリプト
#
# 使い方:
#   chmod +x pg_dump_for_gcp.sh
#   ./pg_dump_for_gcp.sh
#
# 環境変数で接続情報を上書きすることもできます:
#   PGHOST=localhost PGPORT=5432 PGUSER=myuser PGDATABASE=mydb ./pg_dump_for_gcp.sh
#

set -euo pipefail

# ============================================================
# 設定（環境に合わせて変更してください）
# ============================================================

# PostgreSQL接続情報
DB_HOST="${PGHOST:-localhost}"
DB_PORT="${PGPORT:-5432}"
DB_USER="${PGUSER:-postgres}"
DB_NAME="${PGDATABASE:-your_database_name}"

# ダンプファイルの保存先ディレクトリ
DUMP_DIR="${DUMP_DIR:-$HOME/pg_dumps}"

# 保持する世代数（古いダンプを自動削除）
KEEP_GENERATIONS="${KEEP_GENERATIONS:-5}"

# ============================================================
# 内部変数（変更不要）
# ============================================================

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
DUMP_FILENAME="${DB_NAME}_${TIMESTAMP}.dump.gz"
DUMP_FILEPATH="${DUMP_DIR}/${DUMP_FILENAME}"
LOG_FILE="${DUMP_DIR}/pg_dump_${TIMESTAMP}.log"

# ============================================================
# 関数定義
# ============================================================

log() {
    local message="[$(date '+%Y-%m-%d %H:%M:%S')] $1"
    echo "$message"
    echo "$message" >> "$LOG_FILE"
}

error_exit() {
    log "ERROR: $1"
    exit 1
}

check_prerequisites() {
    # pg_dump が存在するか確認
    if ! command -v pg_dump &> /dev/null; then
        error_exit "pg_dump コマンドが見つかりません。postgresql-client をインストールしてください。"
    fi

    # gzip が存在するか確認
    if ! command -v gzip &> /dev/null; then
        error_exit "gzip コマンドが見つかりません。"
    fi

    log "pg_dump version: $(pg_dump --version)"
}

create_dump_dir() {
    if [ ! -d "$DUMP_DIR" ]; then
        mkdir -p "$DUMP_DIR"
        log "ダンプ保存ディレクトリを作成しました: $DUMP_DIR"
    fi
}

test_connection() {
    log "PostgreSQLへの接続を確認中..."
    if ! pg_isready -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME" &> /dev/null; then
        # pg_isready が無い場合もあるので、psql で直接確認
        if command -v pg_isready &> /dev/null; then
            error_exit "PostgreSQLに接続できません。接続情報を確認してください。 (host=$DB_HOST, port=$DB_PORT, user=$DB_USER, db=$DB_NAME)"
        else
            log "pg_isready が見つからないため、接続確認をスキップします。ダンプ時にエラーが出た場合は接続情報を確認してください。"
        fi
    else
        log "PostgreSQL接続OK"
    fi
}

perform_dump() {
    log "========================================="
    log "ダンプ開始"
    log "  ホスト:       $DB_HOST"
    log "  ポート:       $DB_PORT"
    log "  ユーザー:     $DB_USER"
    log "  データベース: $DB_NAME"
    log "  出力先:       $DUMP_FILEPATH"
    log "========================================="

    # pg_dump を実行し、パイプで gzip 圧縮
    #
    # オプション説明:
    #   --format=plain  : SQL文のプレーンテキスト形式（Cloud SQLへのインポート互換性が高い）
    #   --no-owner      : オブジェクトの所有者情報を除外（Cloud SQLでは別ユーザーになるため）
    #   --no-privileges : 権限(GRANT/REVOKE)を除外（Cloud SQLで再設定するため）
    #   --no-tablespaces: テーブルスペース指定を除外（Cloud SQLでは不要）
    #   --verbose       : 詳細ログを出力
    #
    pg_dump \
        --host="$DB_HOST" \
        --port="$DB_PORT" \
        --username="$DB_USER" \
        --dbname="$DB_NAME" \
        --format=plain \
        --no-owner \
        --no-privileges \
        --no-tablespaces \
        --verbose \
        2>> "$LOG_FILE" \
        | gzip -9 > "$DUMP_FILEPATH"

    # パイプの最初のコマンド（pg_dump）の終了コードを確認
    local pg_dump_status=${PIPESTATUS[0]}
    if [ "$pg_dump_status" -ne 0 ]; then
        # 失敗した場合、不完全なファイルを削除
        rm -f "$DUMP_FILEPATH"
        error_exit "pg_dump がエラーコード $pg_dump_status で失敗しました。ログを確認してください: $LOG_FILE"
    fi

    # ダンプファイルのサイズを確認
    local filesize
    filesize=$(du -h "$DUMP_FILEPATH" | cut -f1)
    log "ダンプ完了: $DUMP_FILEPATH ($filesize)"
}

verify_dump() {
    log "ダンプファイルの検証中..."

    # ファイルが存在し、サイズが0でないことを確認
    if [ ! -s "$DUMP_FILEPATH" ]; then
        error_exit "ダンプファイルが空です。処理に失敗した可能性があります。"
    fi

    # gzip ファイルの整合性チェック
    if ! gzip -t "$DUMP_FILEPATH" 2>/dev/null; then
        error_exit "ダンプファイルの gzip 整合性チェックに失敗しました。"
    fi

    log "検証OK: ファイルは正常です。"

    # チェックサムを生成（転送時の整合性確認用）
    local checksum_file="${DUMP_FILEPATH}.sha256"
    sha256sum "$DUMP_FILEPATH" > "$checksum_file"
    log "SHA256チェックサム: $checksum_file"
}

cleanup_old_dumps() {
    log "古いダンプファイルのクリーンアップ（${KEEP_GENERATIONS}世代保持）..."

    # .dump.gz ファイルを古い順に削除
    local count
    count=$(find "$DUMP_DIR" -name "${DB_NAME}_*.dump.gz" -type f | wc -l)

    if [ "$count" -gt "$KEEP_GENERATIONS" ]; then
        local to_delete=$((count - KEEP_GENERATIONS))
        find "$DUMP_DIR" -name "${DB_NAME}_*.dump.gz" -type f -printf '%T@ %p\n' \
            | sort -n \
            | head -n "$to_delete" \
            | cut -d' ' -f2- \
            | while read -r file; do
                log "  削除: $file"
                rm -f "$file"
                rm -f "${file}.sha256"
            done
        log "$to_delete 個の古いダンプを削除しました。"
    else
        log "クリーンアップ不要（現在 $count 世代）"
    fi
}

show_summary() {
    echo ""
    echo "============================================="
    echo "  ダンプ完了サマリー"
    echo "============================================="
    echo "  ファイル:     $DUMP_FILEPATH"
    echo "  サイズ:       $(du -h "$DUMP_FILEPATH" | cut -f1)"
    echo "  チェックサム: ${DUMP_FILEPATH}.sha256"
    echo "  ログ:         $LOG_FILE"
    echo ""
    echo "  次のステップ:"
    echo "    1. ダンプファイルをローカルPCにダウンロード:"
    echo "       scp user@your-excloud-server:$DUMP_FILEPATH ./"
    echo ""
    echo "    2. GCS（Google Cloud Storage）にアップロード:"
    echo "       gsutil cp $DUMP_FILENAME gs://your-bucket-name/"
    echo ""
    echo "    3. Cloud SQLにインポート:"
    echo "       gcloud sql import sql INSTANCE_NAME gs://your-bucket-name/$DUMP_FILENAME \\"
    echo "         --database=DATABASE_NAME"
    echo "============================================="
}

# ============================================================
# メイン処理
# ============================================================

main() {
    create_dump_dir

    log "========================================="
    log "PostgreSQL ダンプスクリプト開始"
    log "========================================="

    check_prerequisites
    test_connection
    perform_dump
    verify_dump
    cleanup_old_dumps
    show_summary

    log "全ての処理が正常に完了しました。"
}

# パスワード入力を求められる場合の対処法をヘルプとして表示
if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    echo "使い方: $0"
    echo ""
    echo "PostgreSQLデータベースをダンプし、gzip圧縮して保存します。"
    echo ""
    echo "設定方法:"
    echo "  スクリプト内の「設定」セクションを編集するか、"
    echo "  環境変数で上書きしてください。"
    echo ""
    echo "環境変数:"
    echo "  PGHOST       - ホスト名 (デフォルト: localhost)"
    echo "  PGPORT       - ポート番号 (デフォルト: 5432)"
    echo "  PGUSER       - ユーザー名 (デフォルト: postgres)"
    echo "  PGDATABASE   - データベース名 (デフォルト: your_database_name)"
    echo "  PGPASSWORD   - パスワード (または ~/.pgpass を使用)"
    echo "  DUMP_DIR     - 保存先ディレクトリ (デフォルト: ~/pg_dumps)"
    echo "  KEEP_GENERATIONS - 保持世代数 (デフォルト: 5)"
    echo ""
    echo "パスワードの設定方法:"
    echo "  方法1: 環境変数 (非推奨・一時的な用途のみ)"
    echo "    export PGPASSWORD='your_password'"
    echo ""
    echo "  方法2: .pgpass ファイル (推奨)"
    echo "    echo 'localhost:5432:your_db:your_user:your_password' >> ~/.pgpass"
    echo "    chmod 600 ~/.pgpass"
    exit 0
fi

main
