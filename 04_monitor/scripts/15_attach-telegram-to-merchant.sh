#!/usr/bin/env bash
# 只把 Telegram 管道附加到指定商戶告警。不接受 main-app。
set -euo pipefail
[[ $# == 1 && "$1" =~ ^[a-z][a-z0-9-]{0,30}$ && "$1" != main-app ]] || { printf '商戶代號無效\n' >&2; exit 1; }
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$script_dir/00_env.sh"
source "$script_dir/lib/monitoring-api.sh"
source "$script_dir/lib/attach-alert.sh"
attach_alert_channel "$1" pubsub "$MONITORING_TELEGRAM_CHANNEL_DISPLAY_NAME"
