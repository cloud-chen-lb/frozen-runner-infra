#!/usr/bin/env bash
# 僅首次建立 Slack 通知管道；失敗後先人工確認現況。
set +x +v +a
trap - DEBUG
set -euo pipefail
unset slack_token SSLKEYLOGFILE
[[ $# -eq 0 ]] || { printf '此腳本不接受參數。\n' >&2; exit 2; }
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
[[ "${MONITORING_PROFILE:-production}" != beta ]] || { printf 'Beta 通知流程尚未完成安全驗證，禁止寫入。\n' >&2; exit 1; }
if ! source "${SCRIPT_DIR}/00_env.sh" >/dev/null 2>&1; then
  printf '無法載入共用設定。\n' >&2; exit 1
fi
if [[ -f "${SCRIPT_DIR}/../../beta/global-env/env.sh" ]]; then
  beta_project="$(source "${SCRIPT_DIR}/../../beta/global-env/env.sh"; printf '%s' "$GOOGLE_PROJECT_ID")"
  [[ "$GOOGLE_PROJECT_ID" != "$beta_project" ]] || { printf 'Beta 通知流程尚未完成安全驗證，禁止寫入。\n' >&2; exit 1; }
fi
set +x +v +a
trap - DEBUG
unset slack_token SSLKEYLOGFILE
project="$GOOGLE_PROJECT_ID" channel="${MONITORING_SLACK_CHANNEL_NAME:-}" display="${PROJECT_NAME}-slack"
[[ "$project" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ && "$PROJECT_NAME" =~ ^[a-z0-9-]+$ && "$channel" =~ ^#?[a-z0-9_-]+$ ]] || { printf '專案或 Slack 頻道設定無效。\n' >&2; exit 1; }
[[ -z "${MONITORING_SLACK_CHANNEL:-}" ]] || { printf '已有 Slack 管道設定，停止建立。\n' >&2; exit 1; }
[[ -t 0 && -t 2 ]] || { printf '需要互動式終端。\n' >&2; exit 1; }
for dep in gcloud jq; do command -v "$dep" >/dev/null 2>&1 || { printf '缺少必要工具。\n' >&2; exit 1; }; done
if ! existing="$(CLOUDSDK_CORE_DISABLE_FILE_LOGGING=true CLOUDSDK_CORE_LOG_HTTP=false gcloud beta monitoring channels list --project="$project" --type=slack --format='json(displayName,labels.channel_name)' 2>/dev/null)"; then
  printf '查詢失敗，未建立管道。\n' >&2; exit 1
fi
if ! jq -e 'type == "array" and all(.[]; type == "object" and (.displayName | type == "string") and (.labels | type == "object") and (.labels.channel_name | type == "string"))' >/dev/null 2>&1 <<<"$existing"; then
  printf '查詢結果無效，未建立管道。\n' >&2; exit 1
fi
if ! jq -e --arg display "$display" --arg channel "${channel#\#}" 'all(.[]; .displayName != $display and (.labels.channel_name | ltrimstr("#")) != $channel)' >/dev/null 2>&1 <<<"$existing"; then
  printf '已有同名或同頻道管道，請人工核對。\n' >&2; exit 1
fi
if ! project_number="$(CLOUDSDK_CORE_DISABLE_FILE_LOGGING=true CLOUDSDK_CORE_LOG_HTTP=false gcloud projects describe "$project" --format='value(projectNumber)' 2>/dev/null)" ||
  [[ ! "$project_number" =~ ^[0-9]+$ ]]; then
  printf '無法確認目標專案，未建立管道。\n' >&2; exit 1
fi
printf '將於專案 %s 建立 %s，頻道 %s。繼續？ [y/N] ' "$project" "$display" "$channel" >&2
IFS= read -r answer </dev/tty || { printf '無法讀取確認。\n' >&2; exit 1; }
[[ "$answer" == y || "$answer" == Y ]] || { printf '已取消。\n' >&2; exit 1; }
printf 'Slack Bot User OAuth Token: ' >&2
IFS= read -r -s slack_token </dev/tty || { printf '\n無法讀取 Token。\n' >&2; exit 1; }
printf '\n' >&2
[[ "$slack_token" =~ ^xoxb-[[:alnum:]-]+$ ]] || { unset slack_token; printf 'Token 格式無效。\n' >&2; exit 1; }
if ! result="$(printf '%s' "$slack_token" | jq -Rs --arg channel "$channel" --arg display "$display" '{displayName:$display,type:"slack",enabled:true,labels:{auth_token:.,channel_name:$channel}}' 2>/dev/null | CLOUDSDK_CORE_DISABLE_FILE_LOGGING=true CLOUDSDK_CORE_LOG_HTTP=false gcloud beta monitoring channels create --project="$project" --channel-content-from-file=- --format='value(name)' --quiet 2>/dev/null)"; then
  unset slack_token; printf '建立結果未確認；請先唯讀查詢，勿直接重跑。\n' >&2; exit 1
fi
unset slack_token
if [[ "$result" =~ ^projects/([0-9]+)/notificationChannels/[0-9]+$ ]]; then
  owner="${BASH_REMATCH[1]}"
  if [[ "$owner" != "$project_number" ]]; then
    printf '無法確認管道所屬專案；請先唯讀查詢，勿直接重跑。\n' >&2; exit 1
  fi
elif [[ ! "$result" =~ ^projects/${project}/notificationChannels/[0-9]+$ ]]; then
  printf '建立結果無效；請先唯讀查詢，勿直接重跑。\n' >&2; exit 1
fi
printf '已建立：%s\n請完成收件測試後再手動回填設定。\n' "$result"
