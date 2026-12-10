#!/usr/bin/env bash
# モデル配置役：systemd の一時ユニット（mycomfy-model-place）から呼ばれ、
# 先行ダウンロードが一時置き場（staging）へ運び終えたファイルから順に、
# ComfyUI の models/ ツリーへ移動する。ComfyUI は起動後に置かれた
# モデルファイルを再起動なしで認識できるため、揃ったタブから使える。
#
# 配置してよいファイルの判定は、ダウンロード役が1件ごとに追記する
# 完了リストと、models.tsv のサイズ照合の両方で行う（書き込み途中の
# ファイルを拾わないため）。
# ダウンロードが終わったら最終確認を行い、全ファイルがツリーに揃えば
# 一時置き場を片付けて正常終了する。揃わなければ異常終了し、ユニットの
# OnFailure で通知する（出来た分は配置済みのまま残す）。
set -uo pipefail

# shellcheck disable=SC1091
. /etc/mycomfy/env

STORE_PATH="${INSTANCE_STORE_PATH:-/mnt/instance-store}"
SYNC_DIR="$STORE_PATH/model-sync"
STAGING="$SYNC_DIR/staging"
MODELS_TREE="$STORE_PATH/ComfyUI/models"
TSV="$SYNC_DIR/pkg/models.tsv"
LOG="/var/log/mycomfy/model-sync.log"
# 配置の上限（秒）。ダウンロードが固まったまま居座らないため。
WAIT_LIMIT="${MODEL_SYNC_WAIT_LIMIT_SEC:-3600}"

mkdir -p "$(dirname "$LOG")"
exec >> "$LOG" 2>&1

if [ ! -f "$TSV" ]; then
  echo "model place: models.tsv がありません（$TSV）"
  exit 1
fi

# models.tsv を読み込む（file → dest と size）
declare -A DEST_OF=() SIZE_OF=()
FILES=()
while IFS=$'\t' read -r file dest _source_url _sha256 size _group; do
  case "$file" in
    ''|'#'*) continue ;;
  esac
  DEST_OF["$file"]="$dest"
  SIZE_OF["$file"]="$size"
  FILES+=("$file")
done < "$TSV"

declare -A PLACED=()
place_completed() {
  [ -f "$SYNC_DIR/completed" ] || return 0
  local file staged
  while read -r file; do
    [ -n "$file" ] || continue
    [ -z "${PLACED[$file]:-}" ] || continue
    [ -n "${DEST_OF[$file]:-}" ] || continue
    staged="$STAGING/${DEST_OF[$file]}$file"
    if [ -f "$staged" ] \
      && [ "$(stat -c %s "$staged" 2>/dev/null || echo -1)" = "${SIZE_OF[$file]}" ]; then
      if mkdir -p "$MODELS_TREE/${DEST_OF[$file]}" \
        && mv "$staged" "$MODELS_TREE/${DEST_OF[$file]}$file"; then
        PLACED["$file"]=1
        echo "model place: $file"
      else
        echo "WARN: 配置に失敗しました: $file"
      fi
    elif [ -f "$MODELS_TREE/${DEST_OF[$file]}$file" ] \
      && [ "$(stat -c %s "$MODELS_TREE/${DEST_OF[$file]}$file" 2>/dev/null || echo -1)" = "${SIZE_OF[$file]}" ]; then
      # 既にツリーにある（再実行時など）
      PLACED["$file"]=1
    fi
  done < "$SYNC_DIR/completed"
}

echo "model place started: $(date -Is) (${#FILES[@]} files)"
elapsed=0
while [ ! -f "$SYNC_DIR/status" ]; do
  place_completed
  if [ "$elapsed" -ge "$WAIT_LIMIT" ]; then
    echo "model place: ダウンロードが ${WAIT_LIMIT} 秒を超えたため終了します"
    exit 1
  fi
  sleep 5
  elapsed=$((elapsed + 5))
done

# ダウンロード終了後の最終配置と確認
place_completed
status="$(cat "$SYNC_DIR/status" 2>/dev/null || echo unknown)"
missing=()
for file in "${FILES[@]}"; do
  target="$MODELS_TREE/${DEST_OF[$file]}$file"
  if [ ! -f "$target" ] \
    || [ "$(stat -c %s "$target" 2>/dev/null || echo -1)" != "${SIZE_OF[$file]}" ]; then
    missing+=("$file")
  fi
done

if [ "${#missing[@]}" -eq 0 ]; then
  echo "model place done: all ${#FILES[@]} files placed (download status=$status)"
  rm -rf "$SYNC_DIR"
  exit 0
fi

echo "model place: 未配置のモデルがあります（download status=$status）: ${missing[*]}"
exit 1
