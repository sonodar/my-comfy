#!/usr/bin/env bash
# インスタンスの簡易ベンチマーク（当たり／ハズレの切り分け用）。
# 起動の最初（モデル同期の先行開始より前）に、メモリの確保と
# CPU の単純計算を短時間だけ実測してブートログへ残す。
# 記録だけが目的なので、結果による合否判定や通知はせず、
# このスクリプトの失敗でブートは止めない。
set -uo pipefail

python3 - <<'PYEOF' || true
import time


def mem_total_bytes():
    with open("/proc/meminfo") as f:
        for line in f:
            if line.startswith("MemTotal:"):
                return int(line.split()[1]) * 1024
    return 0


total = mem_total_bytes()
target = int(total * 0.85)
print(
    f"memory bench: target {target / 2**30:.1f} GiB of {total / 2**30:.1f} GiB",
    flush=True,
)
try:
    buf = bytearray(target)
    t0 = time.time()
    for i in range(0, target, 4096):
        buf[i] = 1
    elapsed = time.time() - t0
    print(
        f"memory bench: touched {target / 2**30:.1f} GiB in {elapsed:.1f} s "
        f"({target / elapsed / 2**30:.2f} GiB/s)",
        flush=True,
    )
    del buf
except MemoryError:
    print("memory bench: MemoryError (allocation failed)", flush=True)

t0 = time.time()
acc = 0
for i in range(20_000_000):
    acc += i * i
elapsed = time.time() - t0
print(f"cpu bench: 20M loop in {elapsed:.2f} s (acc={acc})", flush=True)
PYEOF

exit 0
