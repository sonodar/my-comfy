#!/usr/bin/env bash
# モデル先行ダウンロードの実行役：systemd の一時ユニット
# （mycomfy-model-download）から呼ばれ、ワークフロー構築一式の
# prepare-models.sh を一時置き場（staging）向けに実行する。
# install.sh の子プロセスにしないのは、install.sh が終わっても
# ダウンロードを続け、UI を先に使えるようにするため。
# 終了状態は status ファイルへ残し、配置役（place-synced-models.sh）が
# 完了判定に使う。失敗時はこのスクリプトも異常終了し、ユニットの
# OnFailure で通知する。
set -uo pipefail

# shellcheck disable=SC1091
. /etc/mycomfy/env

STORE_PATH="${INSTANCE_STORE_PATH:-/mnt/instance-store}"
SYNC_DIR="$STORE_PATH/model-sync"
LOG="/var/log/mycomfy/model-sync.log"

export AWS_DEFAULT_REGION="${AWS_REGION:-$AWS_DEFAULT_REGION}"
mkdir -p "$(dirname "$LOG")"

{
  echo "model download (early) started: $(date -Is)"
  MODELS_DIR="$SYNC_DIR/staging" \
  COMPLETED_LIST="$SYNC_DIR/completed" \
    bash "$SYNC_DIR/pkg/prepare-models.sh"
  rc=$?
  echo "$rc" > "$SYNC_DIR/status"
  echo "model download (early) finished: status=$rc $(date -Is)"
  exit "$rc"
} >> "$LOG" 2>&1
