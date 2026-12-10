#!/usr/bin/env bash
# インスタンス情報の記録（当たり／ハズレの切り分け用）。
# 起動の最初（モデル同期の先行開始より前）に、個体を識別する値を
# ブートログへ1ブロック残す。記録だけが目的なので、取れない値は
# unknown として残し、このスクリプトの失敗でブートは止めない。
set -uo pipefail

imds() {
  local path="$1"
  local token
  token="$(curl -sS -m 3 -X PUT -H 'X-aws-ec2-metadata-token-ttl-seconds: 60' \
    http://169.254.169.254/latest/api/token 2>/dev/null)" || { echo "unknown"; return; }
  curl -sS -m 3 -H "X-aws-ec2-metadata-token: $token" \
    "http://169.254.169.254/latest/meta-data/$path" 2>/dev/null || echo "unknown"
}

gpu_info="unknown"
if command -v nvidia-smi >/dev/null 2>&1; then
  gpu_info="$(nvidia-smi --query-gpu=name,driver_version,memory.total --format=csv,noheader 2>/dev/null | head -1 || true)"
  [ -n "$gpu_info" ] || gpu_info="unknown"
fi

mem_total_kb="$(awk '/^MemTotal:/ {print $2}' /proc/meminfo 2>/dev/null || echo unknown)"
cpu_model="$(awk -F: '/^model name/ {sub(/^[ \t]+/, "", $2); print $2; exit}' /proc/cpuinfo 2>/dev/null || true)"
[ -n "${cpu_model:-}" ] || cpu_model="unknown"

echo "--- instance info ---"
echo "instance id: $(imds instance-id)"
echo "instance type: $(imds instance-type)"
echo "ami id: $(imds ami-id)"
echo "availability zone: $(imds placement/availability-zone)"
echo "memory total: ${mem_total_kb} kB"
echo "cpu: ${cpu_model}"
echo "gpu: ${gpu_info}"
echo "kernel: $(uname -r)"
echo "comfyui bundle: ${COMFYUI_BUNDLE_KEY:-unknown}"
echo "---------------------"
exit 0
