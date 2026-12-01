#!/usr/bin/env bash
# 終了時に自分の Tailscale ノードを削除する仕組みの導入：
# systemd サービス mycomfy-tailscale-logout を登録する（冪等）。
# 起動中は待機し、インスタンスの終了処理（通常終了・スポット中断とも）で
# tailscale logout を実行し、ノードをその場で消す。
# これがないと終了したノードが残骸として残り、次に起動したノードが
# mycomfy-1 のような名前になって MagicDNS 名がずれてしまう。
set -euo pipefail

UNIT_PATH="/etc/systemd/system/mycomfy-tailscale-logout.service"

# ユニットを書けない場合も起動全体は落とさない（この仕組みが無くても
# 起動自体は続行できるため。systemctl 系と同じ扱い）。
if ! cat > "$UNIT_PATH" <<'EOF'
[Unit]
Description=Delete this instance's Tailscale node on shutdown (mycomfy)
After=tailscaled.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/true
ExecStop=/usr/bin/tailscale logout
TimeoutStopSec=30

[Install]
WantedBy=multi-user.target
EOF
then
  echo "WARN: systemd ユニットの書き込みに失敗しました（$UNIT_PATH）。終了時ログアウトは登録されません" >&2
  echo "tailscale logout hook done (unit write failed)"
  exit 0
fi
echo "systemd unit written: $UNIT_PATH"

# systemctl が使えない状態でも起動全体は落とさない（単体テスト環境など）。
if command -v systemctl >/dev/null 2>&1; then
  systemctl daemon-reload || echo "WARN: systemctl daemon-reload に失敗しました" >&2
  systemctl enable mycomfy-tailscale-logout.service || echo "WARN: mycomfy-tailscale-logout の enable に失敗しました" >&2
  systemctl start mycomfy-tailscale-logout.service || echo "WARN: mycomfy-tailscale-logout の start に失敗しました" >&2
else
  echo "WARN: systemctl が無いため、ユニットの登録のみで起動はしません" >&2
fi

echo "tailscale logout hook done"
