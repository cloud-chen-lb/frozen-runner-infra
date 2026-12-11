#!/usr/bin/env bash
# 只把 Slack 管道附加到 Main App 告警。不接受商戶代號。
set -euo pipefail
[[ $# == 0 ]] || { printf 'Usage: %s\n' "$0" >&2; exit 1; }
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$script_dir/00_env.sh"
source "$script_dir/lib/monitoring-api.sh"
source "$script_dir/lib/attach-alert.sh"
attach_alert_channel main-app slack "$MONITORING_SLACK_CHANNEL_DISPLAY_NAME"
