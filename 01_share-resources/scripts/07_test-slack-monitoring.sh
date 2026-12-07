#!/usr/bin/env bash
# 互動式測試 Cloud Monitoring 至 Slack；不修改既有管道或正式政策。
set +x +v +a
trap - DEBUG
set -euo pipefail
[[ $# -eq 0 ]] || { printf '此腳本不接受參數。\n' >&2; exit 2; }
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
[[ "${MONITORING_PROFILE:-production}" != beta ]] || { printf 'Beta 通知流程尚未完成安全驗證，禁止寫入。\n' >&2; exit 1; }
source "${SCRIPT_DIR}/00_env.sh" >/dev/null 2>&1 || { printf '無法載入設定。\n' >&2; exit 1; }
if [[ -f "${SCRIPT_DIR}/../../beta/global-env/env.sh" ]]; then
  beta_project="$(source "${SCRIPT_DIR}/../../beta/global-env/env.sh"; printf '%s' "$GOOGLE_PROJECT_ID")"
  [[ "$GOOGLE_PROJECT_ID" != "$beta_project" ]] || { printf 'Beta 通知流程尚未完成安全驗證，禁止寫入。\n' >&2; exit 1; }
fi
set +x +v +a
trap - DEBUG
project="$GOOGLE_PROJECT_ID" display="${PROJECT_NAME}-slack" channel="${MONITORING_SLACK_CHANNEL_NAME:-}"
[[ "$project" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ && "$PROJECT_NAME" =~ ^[a-z0-9-]+$ && "$channel" =~ ^#?[a-z0-9_-]+$ ]] || { printf '專案或頻道設定無效。\n' >&2; exit 1; }
[[ -t 0 && -t 2 ]] || { printf '需要互動式終端。\n' >&2; exit 1; }
for dep in gcloud jq curl od tr date; do command -v "$dep" >/dev/null 2>&1 || { printf '缺少必要工具：%s\n' "$dep" >&2; exit 1; }; done
source "${SCRIPT_DIR}/lib/monitoring-api.sh"
export CLOUDSDK_CORE_DISABLE_FILE_LOGGING=true CLOUDSDK_CORE_LOG_HTTP=false
if ! number="$(gcloud projects describe "$project" --project="$project" --billing-project="$project" --format='value(projectNumber)')" || [[ ! "$number" =~ ^[0-9]+$ ]]; then
  printf '無法核對專案編號。\n' >&2; exit 1
fi
if ! channels="$(gcloud beta monitoring channels list --project="$project" --billing-project="$project" --type=slack --format='json(name,displayName,enabled,labels.channel_name)')"; then
  printf '無法查詢 Slack 管道。\n' >&2; exit 1
fi
if ! selected="$(jq -er --arg display "$display" --arg channel "${channel#\#}" '[.[] | select(.displayName == $display and .enabled == true and ((.labels.channel_name // "") | ltrimstr("#")) == $channel) | .name] | if length == 1 and (.[0] | type == "string") then .[0] else error("missing or ambiguous") end' <<<"$channels" 2>/dev/null)"; then
  printf '找不到唯一已啟用的 Slack 管道，或查詢結果無效。\n' >&2; exit 1
fi
[[ "$selected" =~ ^projects/([a-z0-9-]+)/notificationChannels/[0-9]+$ ]] || { printf '管道名稱無效。\n' >&2; exit 1; }
owner="${BASH_REMATCH[1]}"
[[ "$owner" == "$project" || "$owner" == "$number" ]] || { printf '管道不屬於目標專案。\n' >&2; exit 1; }
if [[ -n "${MONITORING_SLACK_CHANNEL:-}" ]]; then
  configured="${MONITORING_SLACK_CHANNEL}"
  [[ "$configured" =~ ^projects/([a-z0-9-]+)/notificationChannels/([0-9]+)$ ]] || { printf '已填管道名稱無效。\n' >&2; exit 1; }
  config_owner="${BASH_REMATCH[1]}" config_id="${BASH_REMATCH[2]}"
  [[ ( "$config_owner" == "$project" || "$config_owner" == "$number" ) && "$config_id" == "${selected##*/}" ]] || { printf '已填管道與查詢結果不一致。\n' >&2; exit 1; }
fi
if monitoring_api_slack_metric_preflight "$project"; then
  printf '最近 20 分鐘指標有正值。\n' >&2
else
  rc=$?
  case "$rc" in
    45) printf '最近 20 分鐘沒有正值，不建立政策。\n' >&2 ;;
    43) printf '無權查詢時間序列，不建立政策。\n' >&2 ;;
    *) printf '指標查詢失敗，不建立政策。\n' >&2 ;;
  esac
  exit 1
fi
id="$(od -An -v -N 16 -tx1 /dev/urandom | tr -d ' \n')" || exit 1
[[ "$id" =~ ^[a-f0-9]{32}$ ]] || exit 1
name="slack-smoke-test-${id}"
policy_file="$(mktemp "${TMPDIR:-/tmp}/slack-smoke.XXXXXXXX")" || exit 1
policy_id='' creation_started=0
cleanup() {
  rc=$?
  trap - EXIT
  interrupted=0
  trap 'interrupted=1' INT TERM HUP
  if [[ -n "$policy_id" ]]; then
    if ! gcloud monitoring policies delete "$policy_id" --project="$project" --billing-project="$project" --quiet >/dev/null; then
      printf '清理失敗或結果未確認；請唯讀查核政策 %s（%s），勿直接重跑。\n' "$name" "$policy_id" >&2
      rc=1
    fi
  elif [[ "$creation_started" == 1 ]]; then
    printf '建立結果不明，未猜測刪除；請唯讀查核政策 %s，勿直接重跑。\n' "$name" >&2
    rc=1
  fi
  rm -f -- "$policy_file" || { printf '無法移除本機暫存檔：%s\n' "$policy_file" >&2; rc=1; }
  if [[ "$interrupted" == 1 ]]; then
    printf '清理期間收到中斷，請核查臨時政策 %s。\n' "$name" >&2
    rc=1
  fi
  if [[ "$rc" == 0 ]]; then printf '驗證通過，已清理臨時政策。管道：%s\n' "$selected"; fi
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
filter="metric.type=\"logging.googleapis.com/log_entry_count\" AND resource.type=\"cloudsql_database\" AND resource.label.project_id=\"${project}\""
jq -n --arg name "$name" --arg channel "$selected" --arg filter "$filter" '{displayName:$name,documentation:{content:"Slack 收件測試，不代表服務故障。",mimeType:"text/markdown"},enabled:true,combiner:"OR",conditions:[{displayName:$name,conditionThreshold:{filter:$filter,aggregations:[{alignmentPeriod:"300s",perSeriesAligner:"ALIGN_SUM"}],comparison:"COMPARISON_GT",thresholdValue:0,duration:"60s",evaluationMissingData:"EVALUATION_MISSING_DATA_NO_OP",trigger:{count:1}}}],notificationChannels:[$channel],alertStrategy:{notificationPrompts:["OPENED"],autoClose:"1800s"}}' >"$policy_file"
printf '專案 %s、管道 %s；將建立臨時政策 %s，繼續？ [y/N] ' "$project" "$selected" "$name" >&2
IFS= read -r answer </dev/tty || exit 1
[[ "$answer" == y || "$answer" == Y ]] || { printf '已取消。\n' >&2; exit 1; }
creation_started=1
if ! result="$(gcloud monitoring policies create --project="$project" --billing-project="$project" --policy-from-file="$policy_file" --format='value(name)' --quiet)"; then
  printf '政策建立失敗或結果不明。\n' >&2; exit 1
fi
if [[ "$result" =~ ^projects/([a-z0-9-]+)/alertPolicies/[0-9]+$ ]]; then
  owner="${BASH_REMATCH[1]}"
  if [[ "$owner" == "$project" || "$owner" == "$number" ]]; then policy_id="$result"; fi
fi
[[ -n "$policy_id" ]] || { printf '政策識別碼無效或不屬於目標專案。\n' >&2; exit 1; }
printf '已建立臨時政策 %s（%s）。指標評估與通知可能延遲；請等待 Slack 收到本次測試，或用政策識別碼唯讀查核。收到後輸入 received；按 Enter 結束並清理： [received/N] ' "$name" "$policy_id" >&2
IFS= read -r answer </dev/tty || exit 1
[[ "$answer" == received ]] || { printf '未確認收件。\n' >&2; exit 1; }
