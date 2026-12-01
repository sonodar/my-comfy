#!/bin/bash
# mycomfy user-data（初回起動時のみ実行される）。
# 実処理は S3 に置いた boot/ バンドル内の install.sh が担う。ここは小さく保つ。
# Terraform の templatefile で値を埋め込むため、このファイル内のドル波括弧は
# すべて Terraform 変数として扱われる。シェル側ではドル波括弧構文を使わないこと。
set -euo pipefail

exec > >(tee -a /var/log/mycomfy-user-data.log) 2>&1

BOOT_BUCKET="${boot_bucket}"
BOOT_KEY="${boot_key}"
AWS_REGION="${aws_region}"

mkdir -p /var/log/mycomfy /opt/mycomfy/boot/scripts /etc/mycomfy /usr/local/bin

# ログの時刻を JST にそろえる（インスタンスの既定は UTC）。システムの
# タイムゾーンを変えるので、この後の全スクリプトの date 出力と
# journal の表示が対象になる。失敗しても起動は止めない。
timedatectl set-timezone Asia/Tokyo 2>/dev/null \
  || ln -sf /usr/share/zoneinfo/Asia/Tokyo /etc/localtime \
  || true

# 個人値を env ファイルに落とす（install.sh と各スクリプトが読む）
cat > /etc/mycomfy/env <<'ENVEOF'
NOTIFY_TOPIC_ARN="${notify_topic_arn}"
S3_FILES_ID="${s3_files_id}"
AWS_REGION="${aws_region}"
COMFYUI_VERSION="${comfyui_version}"
BUCKET_NAME="${bucket_name}"
TAILSCALE_AUTH_KEY_PARAMETER="${tailscale_auth_key_parameter}"
WORKFLOW_SETUP_BUCKET="${workflow_setup_bucket}"
WORKFLOW_SETUP_KEY="${workflow_setup_key}"
WORKFLOW_SETUP_VERSION="${workflow_setup_version}"
COMFYUI_BUNDLE_KEY="${comfyui_bundle_key}"
INSTANCE_STORE_PATH="/mnt/instance-store"
S3FILES_MOUNT="/mnt/s3files"
ENVEOF
chmod 600 /etc/mycomfy/env

export AWS_DEFAULT_REGION="$AWS_REGION"
USER_DATA_STAGE=""

cat > /usr/local/bin/notify.sh <<'NOTIFY_COMMON_SCRIPT'
${notify_script}
NOTIFY_COMMON_SCRIPT
chmod 755 /usr/local/bin/notify.sh
notify_user_data_failure() {
  local exit_status="$1" line="$2"
  if grep -qx 'failure-notified' /run/mycomfy-boot-status 2>/dev/null; then
    return
  fi
  local detail="user-data の $line 行目で失敗しました。終了コード $exit_status"
  if [ -n "$USER_DATA_STAGE" ]; then
    printf -v detail '失敗した工程: %s。ログ: /var/log/mycomfy-user-data.log。%s' "$USER_DATA_STAGE" "$detail"
  fi
  if [ -s /var/log/mycomfy/install-failure ]; then
    detail="失敗した工程: $(cat /var/log/mycomfy/install-failure)。ログ: /var/log/mycomfy/install.log。終了コード $exit_status"
  fi
  if [ -s /var/log/mycomfy/install-failure-hint ]; then
    detail="$detail
対処: $(cat /var/log/mycomfy/install-failure-hint)"
  fi
  local elapsed_line=""
  if [ -r /run/mycomfy-boot-started-at ]; then
    local started_at
    started_at="$(cat /run/mycomfy-boot-started-at 2>/dev/null || true)"
    case "$started_at" in
      ''|*[!0-9]*) ;;
      *) elapsed_line="
経過: 約$(( ( $(date +%s) - started_at + 30 ) / 60 ))分" ;;
    esac
  fi
  NOTIFY_TOPIC_ARN="${notify_topic_arn}" /usr/local/bin/notify.sh "mycomfy の起動処理に失敗しました。
対象: 初回セットアップ
ホスト: $(hostname)$elapsed_line
$detail" || true
}
rm -f /run/mycomfy-boot-status
# 起動通知で所要時間（分）を出すための開始時刻。self-check.sh と
# notify-failure.sh、後段の install.sh が読む（install.sh は記録が
# 無い場合だけ自分で書く）。/run は起動ごとに新しいので前回の値は残らない。
date +%s > /run/mycomfy-boot-started-at
trap 'notify_user_data_failure "$?" "$LINENO"' ERR
rm -f /var/log/mycomfy/install-failure /var/log/mycomfy/install-failure-hint

USER_DATA_STAGE="起動に必要なパッケージの準備"
bash -s <<'PREPARE_BOOT_DEPENDENCIES'
${prepare_boot_dependencies_script}
PREPARE_BOOT_DEPENDENCIES

USER_DATA_STAGE="不要サービスの停止"
bash -s <<'STOP_UNUSED_SERVICES'
${stop_unused_services_script}
STOP_UNUSED_SERVICES

USER_DATA_STAGE="CloudWatch Agent の設定と起動"
bash -s -- "${cloudwatch_agent_parameter}" <<'START_CLOUDWATCH_AGENT'
${start_cloudwatch_agent_script}
START_CLOUDWATCH_AGENT
USER_DATA_STAGE="起動用 ZIP の取得"
aws s3 cp "s3://$BOOT_BUCKET/$BOOT_KEY" /tmp/mycomfy-boot.zip
USER_DATA_STAGE="起動用 ZIP の展開"
unzip -o /tmp/mycomfy-boot.zip -d /opt/mycomfy/boot
chmod +x /opt/mycomfy/boot/install.sh

USER_DATA_STAGE="初回セットアップ"
bash /opt/mycomfy/boot/install.sh
