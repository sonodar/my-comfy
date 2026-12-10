#!/usr/bin/env bash
# モデル同期の待ち合わせと配置：start-model-sync.sh が先行開始した同期の
# 完了を待ち、一時置き場（staging）のファイルを ComfyUI の models/ へ
# 移動する。
#
# 先行開始していない場合（開始に失敗した場合を含む）は何もしない。
# 先行同期が失敗していても、出来た分（models.tsv のサイズと一致する
# ファイル）だけ配置して残りは通常工程の prepare-models.sh に任せる。
# 先行同期は最適化という位置づけのため、このスクリプトの失敗でブートは
# 止めない（set -e は付けず、最後は必ず exit 0 する）。
set -uo pipefail

# shellcheck disable=SC1091
. /etc/mycomfy/env

STORE_PATH="${INSTANCE_STORE_PATH:-/mnt/instance-store}"
SYNC_DIR="$STORE_PATH/model-sync"
STAGING="$SYNC_DIR/staging"
MODELS_TREE="$STORE_PATH/ComfyUI/models"
LOG="/var/log/mycomfy/model-sync.log"
# 待ち合わせの上限（秒）。同期が固まったままブートを止め続けないため。
# 通常工程の prepare-models.sh が残りを引き受ける。
WAIT_LIMIT="${MODEL_SYNC_WAIT_LIMIT_SEC:-3600}"

if [ ! -d "$SYNC_DIR" ]; then
  echo "model sync (early): not started; nothing to finish"
  exit 0
fi

if [ ! -f "$SYNC_DIR/pid" ]; then
  echo "WARN: 先行開始の記録（pid）がありません。開始途中で失敗したとみなして片付けます" >&2
  rm -rf "$SYNC_DIR"
  exit 0
fi
pid="$(cat "$SYNC_DIR/pid")"

echo "model sync (early): 先行同期の完了を待っています（上限 ${WAIT_LIMIT} 秒）。進捗は $LOG を参照"
elapsed=0
while [ ! -f "$SYNC_DIR/status" ]; do
  if ! kill -0 "$pid" 2>/dev/null; then
    echo "WARN: 先行同期のプロセスが状態ファイル無しで終了しました" >&2
    echo "1" > "$SYNC_DIR/status"
    break
  fi
  if [ "$elapsed" -ge "$WAIT_LIMIT" ]; then
    echo "WARN: 先行同期が ${WAIT_LIMIT} 秒を超えたため中断します。残りは通常工程が同期します。ログ: $LOG" >&2
    kill -TERM "$pid" 2>/dev/null || true
    pkill -TERM -P "$pid" 2>/dev/null || true
    sleep 2
    kill -KILL "$pid" 2>/dev/null || true
    echo "timeout" > "$SYNC_DIR/status"
    break
  fi
  sleep 5
  elapsed=$((elapsed + 5))
done
status="$(cat "$SYNC_DIR/status" 2>/dev/null || echo "unknown")"
if [ "$status" != "0" ]; then
  echo "WARN: モデル同期の先行実行が完了しませんでした（status=$status）。出来た分だけ配置し、残りは通常工程が同期します。ログ: $LOG" >&2
fi

# 配置は models.tsv のサイズと一致するファイルだけにする（失敗や中断で
# 途中まで書かれたファイルをツリーへ入れないため）
moved=0
skipped=0
TSV="$SYNC_DIR/pkg/models.tsv"
if [ -f "$TSV" ]; then
  while IFS=$'\t' read -r file dest _source_url _sha256 size _group; do
    case "$file" in
      ''|\#*) continue ;;
    esac
    staged="$STAGING/$dest$file"
    if [ -f "$staged" ] && [ "$(stat -c %s "$staged" 2>/dev/null || echo -1)" = "$size" ]; then
      if mkdir -p "$MODELS_TREE/$dest" && mv "$staged" "$MODELS_TREE/$dest$file"; then
        moved=$((moved + 1))
      else
        echo "WARN: 配置に失敗しました: $dest$file" >&2
        skipped=$((skipped + 1))
      fi
    else
      skipped=$((skipped + 1))
    fi
  done < "$TSV"
else
  echo "WARN: models.tsv が無いため配置できません。通常工程が同期します" >&2
fi
echo "model sync (early): $moved files placed into $MODELS_TREE, $skipped skipped (status=$status)"

rm -rf "$SYNC_DIR" || echo "WARN: 一時置き場の掃除に失敗しました: $SYNC_DIR" >&2
echo "model sync (early) finish done"
exit 0
