#!/bin/bash
#
# pg_dump.sh - EX-CLOUD PostgreSQL データベースダンプスクリプト
#
# 用途: EX-CLOUD上のPostgreSQLデータを圧縮してバックアップする
# 対象: GCP Cloud SQL への移行準備
#
# 使い方:
#   chmod +x pg_dump.sh
#   ./pg_dump.sh
#

set -euo pipefail

# ============================================================
# 設定 (ご自身の環境に合わせて書き換えてください)
# ============================================================

# PostgreSQL 接続情報
DB_HOST="localhost"           # DBサーバのホスト (同じサーバなら localhost)
DB_PORT="5432"                # PostgreSQL のポート番号 (通常 5432)
DB_NAME="your_database_name"  # ダンプ対象のデータベース名
DB_USER="your_db_user"        # PostgreSQL のユーザ名

# バックアップ保存先
BACKUP_DIR="$HOME/backups"

# 保持する世代数 (古いバックアップの自動削除)
KEEP_GENERATIONS=5

# ============================================================
# 以下は変更不要
# ============================================================

TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
BACKUP_FILE="${BACKUP_DIR}/${DB_NAME}_${TIMESTAMP}.dump.gz"
LOG_FILE="${BACKUP_DIR}/${DB_NAME}_${TIMESTAMP}.log"

# --- 色付き出力 ---
info()  { echo -e "\033[1;34m[INFO]\033[0m  $*"; }
warn()  { echo -e "\033[1;33m[WARN]\033[0m  $*"; }
error() { echo -e "\033[1;31m[ERROR]\033[0m $*"; }
ok()    { echo -e "\033[1;32m[OK]\033[0m    $*"; }

# --- バックアップディレクトリの準備 ---
setup_backup_dir() {
    if [ ! -d "$BACKUP_DIR" ]; then
        info "バックアップディレクトリを作成します: $BACKUP_DIR"
        mkdir -p "$BACKUP_DIR"
    fi
}

# --- pg_dump の存在確認 ---
check_pg_dump() {
    if ! command -v pg_dump &>/dev/null; then
        error "pg_dump コマンドが見つかりません。"
        error "PostgreSQL クライアントがインストールされているか確認してください。"
        exit 1
    fi
    info "pg_dump バージョン: $(pg_dump --version)"
}

# --- 接続テスト ---
test_connection() {
    info "データベースへの接続をテストしています..."
    if ! pg_isready -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME" &>/dev/null; then
        error "データベースに接続できません。接続情報を確認してください。"
        error "  ホスト: $DB_HOST"
        error "  ポート: $DB_PORT"
        error "  ユーザ: $DB_USER"
        error "  DB名:   $DB_NAME"
        exit 1
    fi
    ok "データベース接続: 正常"
}

# --- ダンプ実行 ---
run_dump() {
    info "ダンプを開始します..."
    info "  データベース: $DB_NAME"
    info "  出力先: $BACKUP_FILE"
    echo ""

    # pg_dump でカスタム形式 (Fc) で出力し、gzip で圧縮
    # -Fc : カスタム形式 (pg_restore で柔軟にリストア可能)
    # --verbose : 進捗を表示
    # --no-owner : オーナー情報を除外 (Cloud SQL ではユーザが異なるため)
    # --no-privileges : 権限情報を除外 (Cloud SQL で再設定するため)
    pg_dump \
        -h "$DB_HOST" \
        -p "$DB_PORT" \
        -U "$DB_USER" \
        -d "$DB_NAME" \
        -Fc \
        --verbose \
        --no-owner \
        --no-privileges \
        2>"$LOG_FILE" \
        | gzip > "$BACKUP_FILE"

    local exit_code=${PIPESTATUS[0]}

    if [ "$exit_code" -ne 0 ]; then
        error "pg_dump が失敗しました (終了コード: $exit_code)"
        error "詳細ログ: $LOG_FILE"
        exit 1
    fi

    ok "ダンプ完了"
}

# --- ダンプファイルの検証 ---
verify_dump() {
    info "ダンプファイルを検証しています..."

    if [ ! -f "$BACKUP_FILE" ]; then
        error "ダンプファイルが見つかりません: $BACKUP_FILE"
        exit 1
    fi

    local file_size
    file_size=$(stat -c%s "$BACKUP_FILE" 2>/dev/null || stat -f%z "$BACKUP_FILE" 2>/dev/null)

    if [ "$file_size" -eq 0 ]; then
        error "ダンプファイルが空です。エラーログを確認してください: $LOG_FILE"
        exit 1
    fi

    # gzip の整合性チェック
    if ! gzip -t "$BACKUP_FILE" 2>/dev/null; then
        error "ダンプファイルの圧縮データが破損しています。"
        exit 1
    fi

    local human_size
    human_size=$(du -h "$BACKUP_FILE" | cut -f1)
    ok "ファイルサイズ: $human_size"
    ok "圧縮データの整合性: 正常"
}

# --- 古いバックアップの削除 ---
cleanup_old_backups() {
    local count
    count=$(ls -1 "${BACKUP_DIR}/${DB_NAME}_"*.dump.gz 2>/dev/null | wc -l)

    if [ "$count" -gt "$KEEP_GENERATIONS" ]; then
        local delete_count=$((count - KEEP_GENERATIONS))
        info "古いバックアップを ${delete_count} 件削除します (${KEEP_GENERATIONS} 世代保持)..."
        ls -1t "${BACKUP_DIR}/${DB_NAME}_"*.dump.gz | tail -n "$delete_count" | xargs rm -f
        ok "古いバックアップを削除しました"
    fi
}

# --- サマリー表示 ---
show_summary() {
    echo ""
    echo "============================================================"
    echo "  ダンプ完了サマリー"
    echo "============================================================"
    echo "  データベース : $DB_NAME"
    echo "  ダンプファイル: $BACKUP_FILE"
    echo "  ログファイル  : $LOG_FILE"
    echo "  ファイルサイズ: $(du -h "$BACKUP_FILE" | cut -f1)"
    echo "  実行日時      : $(date '+%Y-%m-%d %H:%M:%S')"
    echo "============================================================"
    echo ""
    info "次のステップ:"
    echo "  1. ダンプファイルをローカルPCにダウンロード:"
    echo "     scp ユーザ名@EX-CLOUDのIP:$BACKUP_FILE ./"
    echo ""
    echo "  2. GCS (Google Cloud Storage) にアップロード:"
    echo "     gsutil cp $(basename "$BACKUP_FILE") gs://your-bucket-name/"
    echo ""
    echo "  3. Cloud SQL にリストア:"
    echo "     gunzip -c $BACKUP_FILE | pg_restore \\"
    echo "       --host=CLOUD_SQL_IP --port=5432 \\"
    echo "       --username=CLOUD_SQL_USER --dbname=TARGET_DB \\"
    echo "       --no-owner --no-privileges"
    echo ""
}

# ============================================================
# メイン処理
# ============================================================

main() {
    echo ""
    info "=== PostgreSQL ダンプスクリプト ==="
    echo ""

    setup_backup_dir
    check_pg_dump
    test_connection
    run_dump
    verify_dump
    cleanup_old_backups
    show_summary

    ok "すべて正常に完了しました"
}

main "$@"
