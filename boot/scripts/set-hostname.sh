#!/usr/bin/env bash
# OS のホスト名を mycomfy に固定する。既定の EC2 名（ip-172-…）は
# 起動のたびに変わって意味を持たず、プロンプトや通知でも邪魔なため。
# Tailscale のノード名は join-tailscale.sh が --hostname で別に指定する。
set -euo pipefail

HOSTNAME="mycomfy"

hostnamectl set-hostname "$HOSTNAME"
if grep -qE '^127\.0\.1\.1[[:space:]]' /etc/hosts; then
  sed -i -E "s/^127\.0\.1\.1[[:space:]].*/127.0.1.1 $HOSTNAME/" /etc/hosts
else
  printf '127.0.1.1 %s\n' "$HOSTNAME" >> /etc/hosts
fi
echo "ホスト名を $HOSTNAME に設定しました"
