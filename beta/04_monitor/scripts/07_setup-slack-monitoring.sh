#!/usr/bin/env bash
# 僅首次建立 Beta 原生 Slack 通知管道；不明結果須先人工查核。
set +x +v +a
trap - DEBUG
set -euo pipefail
unset slack_token access_token SSLKEYLOGFILE sslkeylogfile
[[ $# -eq 0 ]] || { printf '此腳本不接受參數。\n' >&2; exit 2; }
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
if ! source "${SCRIPT_DIR}/00_env.sh" >/dev/null 2>&1; then
  printf '無法載入共用設定。\n' >&2; exit 1
fi
set +x +v +a
trap - DEBUG
unset slack_token access_token SSLKEYLOGFILE sslkeylogfile
project="$GOOGLE_PROJECT_ID" channel="${MONITORING_SLACK_CHANNEL_NAME:-}" display="$MONITORING_SLACK_CHANNEL_DISPLAY_NAME"
[[ "$project" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ && "$PROJECT_NAME" =~ ^[a-z0-9-]+$ && "$channel" =~ ^#?[a-z0-9_-]+$ ]] || { printf '專案或 Slack 頻道設定無效。\n' >&2; exit 1; }
[[ -t 0 && -t 2 ]] || { printf '需要互動式終端。\n' >&2; exit 1; }
for dep in gcloud jq curl; do command -v "$dep" >/dev/null 2>&1 || { printf '缺少必要工具。\n' >&2; exit 1; }; done
# 查詢目前啟用的 gcloud 帳戶；不修改認證或資源。
active_account="$(gcloud auth list --filter=status:ACTIVE --format='value(account)')" || { printf '執行身分查詢失敗。\n' >&2; exit 1; }
[[ -n "$active_account" && "$active_account" == "${EXEC_IAM_ACCOUNT:-}" ]] || { printf '執行身分未核准，未建立管道。\n' >&2; exit 1; }
# 唯讀查詢目標專案編號，供管道歸屬核對，不修改專案。
if ! project_number="$(CLOUDSDK_CORE_DISABLE_FILE_LOGGING=true CLOUDSDK_CORE_LOG_HTTP=false gcloud projects describe "$project" --project="$project" --format='value(projectNumber)' 2>/dev/null)" || [[ ! "$project_number" =~ ^[0-9]+$ ]]; then
  printf '無法確認目標專案，未建立管道。\n' >&2; exit 1
fi
base="https://monitoring.googleapis.com/v3/projects/${project}/notificationChannels"
export CLOUDSDK_CORE_DISABLE_FILE_LOGGING=true CLOUDSDK_CORE_LOG_HTTP=false
channel_format='json(name,displayName,type,enabled,labels.channel_name)'
# 僅以限定欄位讀回單一管道，核對名稱、專案、類型、啟用狀態及目的地。
verify_channel() {
  local name="$1" fields
  [[ "$name" =~ ^projects/([^/]+)/notificationChannels/([0-9]+)$ ]] || return 1
  [[ "${BASH_REMATCH[1]}" == "$project" || "${BASH_REMATCH[1]}" == "$project_number" ]] || return 1
  # 唯讀核對指定管道，只輸出比對用欄位，不輸出憑證。
  fields="$(gcloud beta monitoring channels describe "$name" --project="$project" --format="$channel_format")" || return 1
  jq -e --arg name "$name" --arg display "$display" --arg channel "${channel#\#}" '.name == $name and .type == "slack" and .enabled == true and .displayName == $display and (.labels.channel_name | type == "string" and ltrimstr("#") == $channel)' >/dev/null 2>&1 <<<"$fields"
}
# 唯讀列出所有類型的管道，由 gcloud 處理分頁；只輸出比對用欄位，不輸出憑證。
channels="$(gcloud beta monitoring channels list --project="$project" --format="$channel_format")" || { printf '查詢失敗，未建立管道。\n' >&2; exit 1; }
jq -e 'type == "array" and all(.[]; type == "object" and (.name | type == "string") and (.type | type == "string") and ((has("displayName") | not) or (.displayName | type == "string")) and (.enabled | type == "boolean") and (if .type == "slack" then (.labels.channel_name | type == "string") else true end))' >/dev/null 2>&1 <<<"$channels" || { printf '查詢結果無效，未建立管道。\n' >&2; exit 1; }
matches="$(jq -c --arg display "$display" --arg channel "${channel#\#}" '[.[] | select(.displayName == $display or (.type == "slack" and (.labels.channel_name | ltrimstr("#")) == $channel)) | .name]' <<<"$channels")" || exit 1
if [[ "$(jq length <<<"$matches")" != 0 ]]; then
  if [[ "$(jq length <<<"$matches")" == 1 ]]; then
    existing="$(jq -r '.[0]' <<<"$matches")"
    verify_channel "$existing" || { printf '既有管道不符或無法讀回，請人工核對。\n' >&2; exit 1; }
    printf '既有管道：%s\n' "$existing"
    exit 0
  fi
  printf '已有同名或同頻道管道，請人工核對，未建立。\n' >&2; exit 1
fi
printf '將於專案 %s 建立 %s，頻道 %s。繼續？ [y/N] ' "$project" "$display" "$channel" >&2
IFS= read -r answer </dev/tty || { printf '無法讀取確認。\n' >&2; exit 1; }
[[ "$answer" == y || "$answer" == Y ]] || { printf '已取消。\n' >&2; exit 1; }
# 取得建立管道所需的短期存取權杖，不變更資源或輸出權杖。
access_token="$(gcloud auth print-access-token 2>/dev/null)" || { printf '驗證失敗。\n' >&2; exit 1; }
[[ "$access_token" =~ ^[A-Za-z0-9._~+/-]+=*$ ]] || { unset access_token; printf '驗證失敗。\n' >&2; exit 1; }
printf 'Slack Bot User OAuth Token: ' >&2
IFS= read -r -s slack_token </dev/tty || { printf '\n無法讀取 Token。\n' >&2; exit 1; }
printf '\n' >&2
[[ "$slack_token" =~ ^xoxb-[[:alnum:]-]+$ ]] || { unset slack_token; printf 'Token 格式無效。\n' >&2; exit 1; }
# 僅建立指定專案的原生 Slack 管道；通知傳送可能產生費用。
if ! result="$(printf '%s' "$slack_token" | jq -Rs --arg channel "$channel" --arg display "$display" '{displayName:$display,type:"slack",enabled:true,labels:{auth_token:.,channel_name:$channel}}' 2>/dev/null | curl -q --silent --globoff --proto '=https' --max-redirs 0 --request POST --header @/dev/fd/3 --header 'Content-Type: application/json' --data-binary @- --write-out $'\n%{http_code}' "${base}?fields=name" 3< <(printf 'Authorization: Bearer %s\n' "$access_token") 2>/dev/null)"; then
  unset slack_token access_token; printf '建立結果未確認；請先唯讀查詢，勿直接重跑。\n' >&2; exit 1
fi
unset slack_token
status="${result##*$'\n'}"; result="${result%$'\n'*}"
if [[ "$status" != 200 && "$status" != 201 ]] || ! name="$(jq -er '.name | select(type == "string")' 2>/dev/null <<<"$result")" || ! verify_channel "$name"; then
  unset access_token; printf '建立或讀回結果未確認；請先唯讀查詢，勿直接重跑。\n' >&2; exit 1
fi
unset access_token
printf '已建立並讀回：%s\n收件驗收仍須另行完成，勿直接重跑。\n' "$name"
