#!/usr/bin/env bash
# モデル同期の先行開始：インスタンスストアのマウント直後に、ワークフロー
# 構築一式（zip）を取得し、その中の prepare-models.sh をバックグラウンドで
# 起動する。以降のブート工程（ComfyUI 導入など）と並行にモデルを S3 から
# 同期して、起動時間の短縮を狙う。
#
# 同期先は ComfyUI のツリーではなく一時置き場（staging）にする。ComfyUI
# 導入は「ツリーがまだ無い」前提で動くため、先にツリーを作ると壊れる。
# ツリーへの配置は配置役（place-synced-models.sh）が、運び終えた
# ファイルから順に行う。UI はモデル同期の完了を待たずに使えるようにし、
# 揃ったタブから順に有効化される。
#
# この先行開始は最適化であり、失敗してもブートは止めない（通常工程の
# prepare-models.sh が残りを同期する）。そのため set -e は付けず、
# 失敗時は一時置き場ごと片付けてから抜ける（中途半端な状態を残すと
# install.sh が開始済みと誤認するため）。
set -uo pipefail

# shellcheck disable=SC1091
. /etc/mycomfy/env

BUCKET="${WORKFLOW_SETUP_BUCKET:-}"
KEY="${WORKFLOW_SETUP_KEY:-}"
STORE_PATH="${INSTANCE_STORE_PATH:-/mnt/instance-store}"
SYNC_DIR="$STORE_PATH/model-sync"
PKG_DIR="$SYNC_DIR/pkg"
STAGING="$SYNC_DIR/staging"
ZIP="$SYNC_DIR/mycomfy-workflow-setup.zip"
LOG="/var/log/mycomfy/model-sync.log"

export AWS_DEFAULT_REGION="${AWS_REGION:-$AWS_DEFAULT_REGION}"

skip() {
  echo "WARN: $1" >&2
  rm -rf "$SYNC_DIR"
  exit 0
}

if [ -z "$BUCKET" ] || [ -z "$KEY" ]; then
  echo "WARN: WORKFLOW_SETUP_BUCKET/KEY が無いため、モデル同期の先行開始をスキップします" >&2
  exit 0
fi

rm -rf "$SYNC_DIR"
mkdir -p "$PKG_DIR" "$STAGING" "$(dirname "$LOG")"

if [ -n "${WORKFLOW_SETUP_VERSION:-}" ]; then
  if ! aws s3api get-object --bucket "$BUCKET" --key "$KEY" \
      --version-id "$WORKFLOW_SETUP_VERSION" "$ZIP" >/dev/null; then
    skip "ワークフロー構築一式の取得に失敗しました。先行開始をスキップします"
  fi
  echo "$WORKFLOW_SETUP_VERSION" > "$SYNC_DIR/version"
else
  if ! aws s3 cp "s3://$BUCKET/$KEY" "$ZIP" >/dev/null; then
    skip "ワークフロー構築一式の取得に失敗しました。先行開始をスキップします"
  fi
  # 取得した版を記録する（通常工程が後から取得する版とのずれを後から
  # 追えるように。先行側の版で固定はしない）
  version="$(aws s3api head-object --bucket "$BUCKET" --key "$KEY" \
    --query 'VersionId' --output text 2>/dev/null || echo "")"
  if [ -n "$version" ] && [ "$version" != "None" ]; then
    echo "$version" > "$SYNC_DIR/version"
  fi
fi

if ! unzip -o "$ZIP" -d "$PKG_DIR" >/dev/null; then
  skip "ワークフロー構築一式の展開に失敗しました。先行開始をスキップします"
fi

if [ ! -f "$PKG_DIR/prepare-models.sh" ] || [ ! -f "$PKG_DIR/models.tsv" ]; then
  skip "一式に prepare-models.sh / models.tsv がありません。先行開始をスキップします"
fi

# 配置先の切り替え（MODELS_DIR）に対応していない旧版の一式は、ツリーへ
# 直接同期して ComfyUI 導入そのものを壊すため、先行開始しない
if ! grep -q 'MODELS_DIR:-' "$PKG_DIR/prepare-models.sh"; then
  skip "一式の prepare-models.sh が配置先の切り替え（MODELS_DIR）に対応していません。先行開始をスキップします"
fi

# ダウンロードは install.sh の子プロセスではなく systemd の一時ユニットで
# 実行する。install.sh が終わっても同期を続け、UI を先に使えるようにする
# ため。失敗時は OnFailure で通知する（配置役と共通の通知先）。
echo "model sync (early) started: staging=$STAGING log=$LOG version=$(cat "$SYNC_DIR/version" 2>/dev/null || echo unknown)"
if ! systemd-run --unit=mycomfy-model-download --collect \
    -p OnFailure=mycomfy-model-sync-failure.service \
    /opt/mycomfy/boot/scripts/run-model-download.sh >/dev/null; then
  skip "ダウンロード用ユニットの起動に失敗しました。先行開始をスキップします"
fi
# install.sh が「先行同期が動いている」と判定するためのマーカー。
# これが無い場合は通常工程（モデル準備を含む）へ倒す。
touch "$SYNC_DIR/download-started"
exit 0
