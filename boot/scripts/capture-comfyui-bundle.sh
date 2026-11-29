#!/usr/bin/env bash
# 1から構築した ComfyUI（本体＋venv）を tar に固めて S3 へ出す。
# 次回起動からはこのバンドルが使われる。
# ComfyUI 導入の直後、カスタムノード導入の前に呼ぶこと。中身は本体と
# venv のみで、カスタムノードやモデルは含めない（どちらも S3 側の担当で、
# 起動のたびにツリーへ入れられる）。
# tar はインスタンスストア側で完成させてから aws s3 cp で直接上げる。
# S3 Files の export を経由しないので、届かなければその場でエラーになる。
set -euo pipefail

# shellcheck disable=SC1091
. /etc/mycomfy/env

STORE_PATH="${INSTANCE_STORE_PATH:-/mnt/instance-store}"
WORK="$STORE_PATH/$(basename "$COMFYUI_BUNDLE_KEY")"

# 転送設定はモデル同期と同値（同時リクエスト32・分割64MB）。このスクリプトの
# 実行中だけ効く設定ファイルを作って AWS_CONFIG_FILE で渡す（恒常的な
# 設定は変更しない）。
AWS_CONFIG_DIR="$(mktemp -d)"
trap 'rm -rf "$AWS_CONFIG_DIR"' EXIT
cat > "$AWS_CONFIG_DIR/config" <<'EOF'
[default]
s3 =
    max_concurrent_requests = 32
    multipart_chunksize = 64MB
EOF
export AWS_CONFIG_FILE="$AWS_CONFIG_DIR/config"

# tar も cp も実行中無言なので、アーカイブとアップロードのそれぞれで開始と
# 完了をログに残す（開始だけあって完了が無ければ、その工程で止まっていると
# 分かるようにする）。
echo "ComfyUI bundle archive start: $WORK ($(date -Is))"
tar -czf "$WORK" -C "$STORE_PATH" \
  --exclude="ComfyUI/output" \
  --exclude="ComfyUI/temp" \
  --exclude="*/__pycache__" \
  ComfyUI
echo "ComfyUI bundle archived: $WORK ($(du -h "$WORK" | cut -f1), $(date -Is))"
aws s3 cp "$WORK" "s3://$BUCKET_NAME/$COMFYUI_BUNDLE_KEY"
echo "ComfyUI bundle uploaded: s3://$BUCKET_NAME/$COMFYUI_BUNDLE_KEY ($(date -Is))"
rm -f "$WORK"
