#!/usr/bin/env bash
# 建置、部署 正式環境 Telegram 通知服務並接線；不讀取 Secret 值。
set +x +v
set -euo pipefail
[[ $# -eq 0 ]] || { printf 'Usage: 06_deploy-telegram-notifier.sh\n' >&2; exit 2; }
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/00_env.sh"
project="$GOOGLE_PROJECT_ID" region="$GOOGLE_PROJECT_REGION"
topic="$MONITORING_TELEGRAM_TOPIC" secret="${PROJECT_NAME}-telegram-bot-token"
chat="$TELEGRAM_CHAT_ID"
source "${SCRIPT_DIR}/lib/telegram-push-deploy.sh"
telegram_push_deploy
