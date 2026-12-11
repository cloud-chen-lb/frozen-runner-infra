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
# 取得目前執行身分的短期存取權杖，不變更資源或輸出權杖。
access_token="$(CLOUDSDK_CORE_DISABLE_FILE_LOGGING=true CLOUDSDK_CORE_LOG_HTTP=false gcloud auth print-access-token 2>/dev/null)" || { printf '驗證失敗。\n' >&2; exit 1; }
[[ "$access_token" =~ ^[A-Za-z0-9._~+/-]+=*$ ]] || { unset access_token; printf '驗證失敗。\n' >&2; exit 1; }
base="https://monitoring.googleapis.com/v3/projects/${project}/notificationChannels"
# 標頭透過獨立管線，請求內容透過 stdin；不輸出伺服器錯誤內容。
request() {
  local method="$1" url="$2" response status
  response="$(curl -q --silent --globoff --proto '=https' --max-redirs 0 --request "$method" --header @/dev/fd/3 --header 'Content-Type: application/json' --write-out $'\n%{http_code}' "$url" 3< <(printf 'Authorization: Bearer %s\n' "$access_token") 2>/dev/null)" || return 1
  status="${response##*$'\n'}"
  [[ "$status" == 200 || ( "$method" == POST && "$status" == 201 ) ]] || return 1
  printf '%s\n' "${response%$'\n'*}"
}
# 僅以限定欄位讀回單一管道，核對名稱、專案、類型、啟用狀態及目的地。
verify_channel() {
  local name="$1" id fields
  [[ "$name" =~ ^projects/([^/]+)/notificationChannels/([0-9]+)$ ]] || return 1
  [[ "${BASH_REMATCH[1]}" == "$project" || "${BASH_REMATCH[1]}" == "$project_number" ]] || return 1
  id="${BASH_REMATCH[2]}"
  fields="$(request GET "${base}/${id}?fields=name%2Ctype%2Cenabled%2CdisplayName%2Clabels%2Fchannel_name")" || return 1
  jq -e --arg name "$name" --arg display "$display" --arg channel "${channel#\#}" '.name == $name and .type == "slack" and .enabled == true and .displayName == $display and (.labels.channel_name | type == "string" and ltrimstr("#") == $channel)' >/dev/null 2>&1 <<<"$fields"
}
# 對所有類型分頁唯讀查詢限定欄位，避免其他類型同名與 Slack 同頻道漂移。
token='' seen='[]' count=0 matches='[]'
while :; do
  count=$((count + 1)); (( count <= 1000 )) || { printf '查詢分頁過多，停止。\n' >&2; exit 1; }
  url="${base}?pageSize=100&fields=nextPageToken%2CnotificationChannels%28name%2Ctype%2Cenabled%2CdisplayName%2Clabels%2Fchannel_name%29"
  if [[ -n "$token" ]]; then encoded="$(printf '%s' "$token" | jq -sRr @uri)" || exit 1; url+="&pageToken=${encoded}"; fi
  page="$(request GET "$url")" || { printf '查詢失敗，未建立管道。\n' >&2; exit 1; }
  jq -e 'type == "object" and ((has("nextPageToken") | not) or (.nextPageToken | type == "string")) and ((has("notificationChannels") | not) or (.notificationChannels | type == "array" and all(.[]; type == "object" and (.name | type == "string") and (.type | type == "string") and ((has("displayName") | not) or (.displayName | type == "string")) and (.enabled | type == "boolean") and (if .type == "slack" then (.labels.channel_name | type == "string") else true end))))' >/dev/null 2>&1 <<<"$page" || { printf '查詢結果無效，未建立管道。\n' >&2; exit 1; }
  matches="$(printf '%s\n%s\n' "$matches" "$page" | jq -sc --arg display "$display" --arg channel "${channel#\#}" '.[0] + [.[1].notificationChannels[]? | select(.displayName == $display or (.type == "slack" and (.labels.channel_name | ltrimstr("#")) == $channel)) | .name]')" || exit 1
  next="$(jq -r '.nextPageToken // ""' <<<"$page")" || exit 1
  [[ -n "$next" ]] || break
  jq -e --arg token "$next" 'index($token) == null' >/dev/null 2>&1 <<<"$seen" || { printf '分頁重複，停止。\n' >&2; exit 1; }
  seen="$(jq -c --arg token "$next" '. + [$token]' <<<"$seen")" || exit 1
  token="$next"
done
if [[ "$(jq length <<<"$matches")" != 0 ]]; then
  if [[ "$(jq length <<<"$matches")" == 1 ]]; then
    existing="$(jq -r '.[0]' <<<"$matches")"
    verify_channel "$existing" || { printf '既有管道不符或無法讀回，請人工核對。\n' >&2; exit 1; }
    unset access_token
    printf '既有管道：%s\n' "$existing"
    exit 0
  fi
  printf '已有同名或同頻道管道，請人工核對，未建立。\n' >&2; exit 1
fi
printf '將於專案 %s 建立 %s，頻道 %s。繼續？ [y/N] ' "$project" "$display" "$channel" >&2
IFS= read -r answer </dev/tty || { printf '無法讀取確認。\n' >&2; exit 1; }
[[ "$answer" == y || "$answer" == Y ]] || { printf '已取消。\n' >&2; exit 1; }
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
