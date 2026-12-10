#!/usr/bin/env bash
# mycomfy 初回セットアップ（user-data から呼ばれる）。
# やること：パッケージ導入 → Tailscale 参加（終了時ログアウトの登録を含む）→
# マウント（直後からモデル同期を並行で先行開始）→ ComfyUI 導入 →
# モデル配置役の開始 → resetup コマンド配置 →
# ワークフロー構築（S3 上のスクリプト一式。モデル準備は先行同期が担う）→
# systemd ユニット配置 → 起動 → UI 応答確認と起動完了通知 →
# 自己チェックは裏で実行（失敗時のみ通知）。
# 起動完了は「UI が使えるようになった時点」で、モデル同期の完了は待たない。
set -euo pipefail

BOOT_DIR="/opt/mycomfy/boot"
LOG="/var/log/mycomfy/install.log"
INSTALL_STAGE="初期設定"
finish_install() {
  if [ "$1" -ne 0 ] && [ ! -s /var/log/mycomfy/install-failure ]; then
    printf '%s\n' "$INSTALL_STAGE" > /var/log/mycomfy/install-failure
  fi
}
trap 'finish_install "$?"' EXIT
mkdir -p /var/log/mycomfy /etc/mycomfy
exec >> "$LOG" 2>&1
rm -f /var/log/mycomfy/install-failure /var/log/mycomfy/install-failure-hint /run/mycomfy-boot-status

echo "=== mycomfy install start: $(date -Is) ==="

# 起動通知の所要時間（分）の起点。通常は user-data が先に記録している
# ので、記録が無い場合（install.sh を手動で流した場合など）だけ書く。
if [ ! -s /run/mycomfy-boot-started-at ]; then
  date +%s > /run/mycomfy-boot-started-at
fi

# shellcheck disable=SC1091
. /etc/mycomfy/env

# --- ホスト名（既定の EC2 名は起動ごとに変わるので、最初に固定する。
# 以降のログ・通知・プロンプトはこの名前でそろう） ---
INSTALL_STAGE="ホスト名の設定"
bash "$BOOT_DIR/scripts/set-hostname.sh"

# --- インスタンス情報の記録（当たり／ハズレの切り分け用に、個体を識別する
# 値をブートログへ残す。モデル同期の先行開始より前に置き、ハズレの個体でも
# 記録が残るようにする。記録だけなので、失敗してもブートは止めない） ---
INSTALL_STAGE="インスタンス情報の記録"
bash "$BOOT_DIR/scripts/record-instance-info.sh" || true

# --- インスタンスの簡易ベンチマーク（同上。メモリ確保と CPU の実測値を
# ブートログへ残す。合否判定や通知はせず、失敗してもブートは止めない） ---
INSTALL_STAGE="インスタンスの簡易ベンチマーク"
bash "$BOOT_DIR/scripts/benchmark-instance.sh" || true

# --- パッケージ ---
INSTALL_STAGE="Ubuntu パッケージの導入"
export DEBIAN_FRONTEND=noninteractive
apt-get update --error-on=any
# ffmpeg は動画の結合（フレーム画像を動画ファイルへ束ねる処理）に使う
apt-get install -y git curl unzip nfs-common jq ffmpeg

# --- Tailscale（アクセス経路。後の工程が失敗しても SSH で入れるよう、早い段階で参加させる） ---
INSTALL_STAGE="Tailscale の導入"
bash "$BOOT_DIR/scripts/join-tailscale.sh" "$AWS_REGION" "$TAILSCALE_AUTH_KEY_PARAMETER"

# --- Tailscale 終了時ログアウト（参加と対のライフサイクルなので boot の担当。
# 後の工程が失敗してもノードを残さないよう、参加の直後に登録する） ---
INSTALL_STAGE="Tailscale 終了時ログアウトの登録"
bash "$BOOT_DIR/scripts/install-tailscale-logout.sh"

# --- SSH 公開鍵（Muse が tailnet 経由で SSH 接続するための鍵。
# アクセス経路の一部なので、Tailscale まわりの直後に置く） ---
INSTALL_STAGE="SSH 公開鍵の配置"
bash "$BOOT_DIR/scripts/install-ssh-key.sh"

INSTALL_STAGE="S3 Files クライアントの導入"
bash "$BOOT_DIR/scripts/install-s3files-client.sh"

# --- マウント ---
INSTALL_STAGE="インスタンスストアのマウント"
bash "$BOOT_DIR/scripts/mount-instance-store.sh"

# --- モデル同期の先行開始（マウント直後から、以降の工程と並行に流す。
# 同期先は一時置き場で、ツリーへの配置は配置役が運び終えた順に行う。
# 失敗通知の受け口を先に登録してから開始する。失敗してもブートは止めない） ---
INSTALL_STAGE="モデル同期の先行開始"
cp "$BOOT_DIR/systemd/mycomfy-model-sync-failure.service" /etc/systemd/system/
systemctl daemon-reload
bash "$BOOT_DIR/scripts/start-model-sync.sh"

INSTALL_STAGE="S3 Files のマウント"
bash "$BOOT_DIR/scripts/mount-s3files.sh"

# --- ComfyUI（版固定。DLAMI の PyTorch 環境を使う） ---
INSTALL_STAGE="ComfyUI の導入"
bash "$BOOT_DIR/scripts/install-comfyui.sh" "$COMFYUI_VERSION"

# --- ComfyUI バンドルの保存（1から構築した場合のみ。次回起動から使う。
# 中身は ComfyUI 本体＋venv のみ。カスタムノードは S3 側の担当で、
# リポジトリ側の仕組みは関知しない） ---
if [ -f /run/mycomfy-bundle-from-scratch ]; then
  INSTALL_STAGE="ComfyUI バンドルの保存"
  bash "$BOOT_DIR/scripts/capture-comfyui-bundle.sh"
fi

# --- モデル配置役の開始（ComfyUI ツリーが出来たので、一時置き場へ
# 運び終えたファイルから順にツリーへ配置する一時ユニットを起動する。
# モデル同期の完了は待たない） ---
STORE_PATH="${INSTANCE_STORE_PATH:-/mnt/instance-store}"
SYNC_DIR="$STORE_PATH/model-sync"
if [ -f "$SYNC_DIR/download-started" ]; then
  INSTALL_STAGE="モデル配置役の開始"
  systemd-run --unit=mycomfy-model-place --collect \
    -p OnFailure=mycomfy-model-sync-failure.service \
    "$BOOT_DIR/scripts/place-synced-models.sh" >/dev/null \
    || echo "WARN: モデル配置役の起動に失敗しました" >&2
fi

# --- ワークフロー構築（カスタムノード導入・モデル準備・ワークフロー配置は
# S3 上のスクリプト一式が担う。リポジトリ側は受け口だけを持つ） ---
# --- 手動更新用の短いコマンド ---
# 実体は update-workflow-setup.sh（最新の zip を取得・展開して setup.sh を
# 実行する。初回セットアップで使ったものと同じ）。起動済みのインスタンスへ
# セッションマネージャから入って更新を反映するとき、長いパスを打たずに
# 済むよう、PATH の通った場所へ短い名前のシンボリックリンクを置く。
# 使い方は `sudo resetup`。ワークフロー構築が失敗したときの復旧にも
# 使うため、構築より前に置く。
chmod +x "$BOOT_DIR/scripts/update-workflow-setup.sh"
ln -sf "$BOOT_DIR/scripts/update-workflow-setup.sh" /usr/local/bin/resetup

# 先行同期が取得・展開した一式を再利用し、起動途中で一式の版が
# ずれないようにする。モデル準備は先行ダウンロード＋配置役が担うため
# 飛ばし、UI を先に使えるようにする。先行開始できていない場合は
# 従来どおり取得し直して全工程（モデル準備を含む）を実行する。
INSTALL_STAGE="ワークフロー構築"
if [ -f "$SYNC_DIR/download-started" ] && [ -f "$SYNC_DIR/pkg/setup.sh" ]; then
  SKIP_MODEL_PREP=1 bash "$SYNC_DIR/pkg/setup.sh"
else
  bash "$BOOT_DIR/scripts/update-workflow-setup.sh"
fi

# --- systemd ユニット配置 ---
INSTALL_STAGE="systemd サービスの登録"
cp "$BOOT_DIR/systemd/comfyui.service" /etc/systemd/system/
systemctl daemon-reload

# --- 起動 ---
INSTALL_STAGE="ComfyUI の起動"
systemctl start comfyui.service

# --- UI の応答確認と起動完了通知 ---
# 起動完了は「UI が使えるようになった時点」とし、モデル同期の完了は
# 待たない（揃ったタブから順に有効化される）。
INSTALL_STAGE="UI の応答確認"
UI_OK=0
for i in $(seq 1 24); do
  if curl -fsS -o /dev/null "http://127.0.0.1:80/"; then
    UI_OK=1
    break
  fi
  sleep 5
done
if [ "$UI_OK" != "1" ]; then
  echo "FAIL: 簡易 UI から応答がありません" >&2
  exit 1
fi
printf '%s\n' ready > /run/mycomfy-boot-status

if [ -n "${NOTIFY_TOPIC_ARN:-}" ]; then
  MESSAGE="mycomfy の起動が完了しました。UI が使えます。"
  if [ -f "$SYNC_DIR/download-started" ] && [ ! -f "$SYNC_DIR/status" ]; then
    MESSAGE="$MESSAGE
モデル同期は継続中です。揃ったタブから順に使えるようになります。"
  fi
  MESSAGE="$MESSAGE
ホスト: $(hostname)"
  if [ -r /run/mycomfy-boot-started-at ]; then
    STARTED_AT="$(cat /run/mycomfy-boot-started-at 2>/dev/null || true)"
    case "$STARTED_AT" in
      ''|*[!0-9]*) ;;
      *) MESSAGE="$MESSAGE
所要時間: 約$(( ( $(date +%s) - STARTED_AT + 30 ) / 60 ))分" ;;
    esac
  fi
  NOTIFY_TOPIC_ARN="$NOTIFY_TOPIC_ARN" AWS_DEFAULT_REGION="$AWS_REGION" \
    /usr/local/bin/notify.sh "$MESSAGE" info \
    || echo "WARN: 起動完了通知の送信に失敗しました" >&2
fi

# --- 起動時の自己チェック（裏で実行し、失敗時のみ通知する。
# S3 への反映確認など数分かかる確認で起動完了を遅らせないため） ---
INSTALL_STAGE="起動時の自己チェックの開始"
systemd-run --unit=mycomfy-self-check --collect \
  "$BOOT_DIR/scripts/self-check.sh" >/dev/null \
  || echo "WARN: 自己チェックの開始に失敗しました" >&2

echo "=== mycomfy install done: $(date -Is) ==="
