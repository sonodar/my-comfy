#!/usr/bin/env bash
# ComfyUI の導入。バンドル（ComfyUI 本体＋venv を固めた tar）が S3
# にあればダウンロードして展開し、なければ版を固定して clone＋venv 構築から行う。
# どちらの場合も最後に requirements への pip install を必ず実行し、差分だけを
# 補完する（満たされているものは pip が飛ばす）。
# 1から構築した場合は印を残し、install.sh がこの直後（ワークフロー構築の
# 前）にバンドルとして S3 へ保存する。カスタムノードはバンドルに
# 含めず、起動のたびに S3 側のスクリプトが入れる。
#
# 置き場はインスタンスストア（ルート EBS には置かない。CUDA 版 PyTorch
# 一式でルートが溢れるため）。参照する側もすべてインスタンスストア上の
# パスを直接使う（リンクは挟まない）。
set -euo pipefail

COMFYUI_VERSION="$1"

# shellcheck disable=SC1091
. /etc/mycomfy/env

BASE_PY="/opt/pytorch/bin/python"
STORE_PATH="${INSTANCE_STORE_PATH:-/mnt/instance-store}"
COMFYUI_DIR="$STORE_PATH/ComfyUI"
VENV_PY="$COMFYUI_DIR/venv/bin/python"
WORK_TMP="$STORE_PATH/tmp"
# pip の一時ファイルもインスタンスストアへ（ルートを圧迫しない）
export TMPDIR="$WORK_TMP"

if [ ! -x "$BASE_PY" ]; then
  echo "FATAL: $BASE_PY not found (DLAMI の PyTorch 環境が無い)" >&2
  exit 1
fi
mkdir -p "$WORK_TMP"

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

BUNDLE_FILE="$STORE_PATH/$(basename "$COMFYUI_BUNDLE_KEY")"
if [ ! -d "$COMFYUI_DIR" ]; then
  if aws s3api head-object --bucket "$BUCKET_NAME" --key "$COMFYUI_BUNDLE_KEY" >/dev/null 2>&1; then
    echo "ComfyUI bundle: s3://$BUCKET_NAME/$COMFYUI_BUNDLE_KEY をダウンロードして展開する"
    aws s3 cp "s3://$BUCKET_NAME/$COMFYUI_BUNDLE_KEY" "$BUNDLE_FILE"
    tar --no-same-owner -xzf "$BUNDLE_FILE" -C "$STORE_PATH"
    rm -f "$BUNDLE_FILE"
  else
    echo "ComfyUI bundle が無いため1から構築する (version: $COMFYUI_VERSION)"
    git clone --depth 1 --branch "$COMFYUI_VERSION" \
      https://github.com/comfyanonymous/ComfyUI.git "$COMFYUI_DIR"
    "$BASE_PY" -m venv "$COMFYUI_DIR/venv"
    touch /run/mycomfy-bundle-from-scratch
  fi
fi
echo "ComfyUI commit: $(git -C "$COMFYUI_DIR" rev-parse HEAD)"

# 差分の補完（毎起動ごとに必ず実行する）
"$VENV_PY" -m pip install -r "$COMFYUI_DIR/requirements.txt"
