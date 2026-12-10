#!/usr/bin/env bash
# モデル先行同期（ダウンロード役・配置役）の失敗を1回だけ通知する。
# 両ユニットの OnFailure から呼ばれるため、通知済みマーカーで重複を防ぐ。
set -uo pipefail

# shellcheck disable=SC1091
. /etc/mycomfy/env

MARKER="/run/mycomfy-model-sync-failure-notified"
if [ -e "$MARKER" ]; then
  exit 0
fi
touch "$MARKER"

MESSAGE="mycomfy のモデル同期に失敗しました。揃っていないタブは使えません。
ホスト: $(hostname)
次にすること: ログ /var/log/mycomfy/model-sync.log を確認してください。復旧は sudo resetup でモデル準備を再実行できます。"

if [ -n "${NOTIFY_TOPIC_ARN:-}" ]; then
  NOTIFY_TOPIC_ARN="$NOTIFY_TOPIC_ARN" AWS_DEFAULT_REGION="${AWS_REGION:-}" \
    /usr/local/bin/notify.sh "$MESSAGE" error || true
fi
