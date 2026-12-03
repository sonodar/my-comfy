#!/usr/bin/env bash
# Muse の VM の SSH 公開鍵をログインユーザー (ubuntu) の authorized_keys
# へ置く。Muse が tailnet 経由で SSH 接続し、起動失敗時の調査や、
# 起動中インスタンスへのファイル反映（scp）を行うため。
# 公開鍵は秘密情報ではないので、そのままこのスクリプトに持つ。
# Tailscale 参加の直後に呼ぶ前提（後の工程が失敗しても入れるように）。
set -euo pipefail

SSH_USER="ubuntu"
PUBLIC_KEY="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHw8Lc49jLzkh/jzMIQ8+bKEiqHw6Qyf2dwReNEmGx8/ hatch"

# DLAMI (Ubuntu) のログインユーザーのホームは /home/ubuntu で固定。
SSH_DIR="/home/$SSH_USER/.ssh"
AUTHORIZED_KEYS="$SSH_DIR/authorized_keys"

install -d -m 700 -o "$SSH_USER" -g "$SSH_USER" "$SSH_DIR"
touch "$AUTHORIZED_KEYS"
if grep -qxF "$PUBLIC_KEY" "$AUTHORIZED_KEYS"; then
  echo "SSH 公開鍵は配置済みです: $AUTHORIZED_KEYS"
else
  printf '%s\n' "$PUBLIC_KEY" >> "$AUTHORIZED_KEYS"
  echo "SSH 公開鍵を追加しました: $AUTHORIZED_KEYS"
fi
chmod 600 "$AUTHORIZED_KEYS"
chown "$SSH_USER:$SSH_USER" "$AUTHORIZED_KEYS"
