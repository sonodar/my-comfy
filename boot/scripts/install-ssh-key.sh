#!/usr/bin/env bash
# SSH 公開鍵をログインユーザー (ubuntu) の authorized_keys へ置く。
# Muse が tailnet 経由で SSH 接続し、起動失敗時の調査や、
# 起動中インスタンスへのファイル反映（scp）を行うため。
# 公開鍵は秘密情報ではないので、そのままこのスクリプトに持つ。
# 鍵を増やすときは PUBLIC_KEYS に1行足す（ユーザーの鍵もここへ）。
# Tailscale 参加の直後に呼ぶ前提（後の工程が失敗しても入れるように）。
set -euo pipefail

SSH_USER="ubuntu"

# 置く公開鍵（1要素が1つの鍵）。
PUBLIC_KEYS=(
  "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHw8Lc49jLzkh/jzMIQ8+bKEiqHw6Qyf2dwReNEmGx8/ hatch"
  "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBG96wxKPIpV4V1jYWfHwnrLy5IzcXog/X2/DFeCWF1HF8PkOUFPegb3ZfSNmCJsvSFwIGadSTXXsSASDmAJBhh4= #SSH ID - @sonodar"
)

# DLAMI (Ubuntu) のログインユーザーのホームは /home/ubuntu で固定。
SSH_DIR="/home/$SSH_USER/.ssh"
AUTHORIZED_KEYS="$SSH_DIR/authorized_keys"

install -d -m 700 -o "$SSH_USER" -g "$SSH_USER" "$SSH_DIR"
touch "$AUTHORIZED_KEYS"
for key in "${PUBLIC_KEYS[@]}"; do
  if grep -qxF "$key" "$AUTHORIZED_KEYS"; then
    echo "SSH 公開鍵は配置済みです: $key"
  else
    printf '%s\n' "$key" >> "$AUTHORIZED_KEYS"
    echo "SSH 公開鍵を追加しました: $key"
  fi
done
chmod 600 "$AUTHORIZED_KEYS"
chown "$SSH_USER:$SSH_USER" "$AUTHORIZED_KEYS"
