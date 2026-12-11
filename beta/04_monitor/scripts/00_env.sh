#!/usr/bin/env bash
# 只讀取 Beta 全域設定及本模組非機密輸入；不操作雲端資源。
set -euo pipefail
_beta_shared_load_env() {
  local shared_dir mode settings_file status
  shared_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)" || return 1
  mode="${1:-}"
  if [[ "$mode" != --project-loaded ]]; then
    unset PROJECT_NAME
    source "${shared_dir}/../../global-env/env.sh"
    status=$?
    [[ "$status" -eq 0 ]] || return "$status"
  fi
  if [[ "$mode" == --exec-role ]]; then
    source "${shared_dir}/../../global-env/validate.sh"
    status=$?
    [[ "$status" -eq 0 ]] || return "$status"
  fi
  settings_file="${shared_dir}/env/env.sh"
  if [[ "$mode" == --project-loaded ]]; then
    settings_file="${SHARED_MONITORING_ENV_FILE:-$settings_file}"
  fi
  source "$settings_file"
  status=$?
  [[ "$status" -eq 0 ]] || return "$status"
  if [[ "$mode" == --exec-role ]]; then
    beta_validate_inputs
    status=$?
    [[ "$status" -eq 0 ]] || return "$status"
    [[ "$GOOGLE_PROJECT_ID" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] || { printf 'GOOGLE_PROJECT_ID 格式無效\n' >&2; return 1; }
  fi
  MONITORING_TELEGRAM_TOPIC="${MONITORING_TELEGRAM_TOPIC:-${PROJECT_NAME}-alert-topic-telegram}"
  MONITORING_TELEGRAM_CHANNEL_DISPLAY_NAME="${MONITORING_TELEGRAM_CHANNEL_DISPLAY_NAME:-${PROJECT_NAME}-alert-channel-telegram}"
  MONITORING_SLACK_CHANNEL_DISPLAY_NAME="${MONITORING_SLACK_CHANNEL_DISPLAY_NAME:-${PROJECT_NAME}-alert-channel-slack}"
  MONITORING_MAIN_APP_POLICY_NAME="${MONITORING_MAIN_APP_POLICY_NAME:-${PROJECT_NAME}-main-app-health-failure}"
}
_beta_shared_load_env "${1:-}"
_beta_shared_status=$?
if [[ "$_beta_shared_status" -ne 0 ]]; then
  return "$_beta_shared_status" 2>/dev/null || exit "$_beta_shared_status"
fi
unset _beta_shared_status
unset -f _beta_shared_load_env
