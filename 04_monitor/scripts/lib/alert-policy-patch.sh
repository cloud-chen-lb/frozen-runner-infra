#!/usr/bin/env bash
# 呼叫前先載入 monitoring-api.sh；只更新條件與通知時機。
monitoring_patch_alert_policy() (
  set +x +v
  local project="$1" id="$2" payload="$3"
  local mask='conditions,alertStrategy.notificationPrompts'
  [[ "$project" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ && "$id" =~ ^[A-Za-z0-9_-]+$ ]] || return 1
  jq -e '(.conditions | type == "array") and (.alertStrategy.notificationPrompts | type == "array") and (has("notificationChannels") | not) and (has("userLabels") | not)' >/dev/null <<<"$payload" || return 1
  _monitoring_api_send PATCH "https://monitoring.googleapis.com/v3/projects/${project}/alertPolicies/${id}?updateMask=${mask}" "$payload" '' private
)
