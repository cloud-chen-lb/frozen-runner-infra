#!/usr/bin/env bash
# 建立 正式環境 Main App 健康檢查與告警。
set +x +v
set -euo pipefail
[[ $# -eq 0 ]] || { printf 'Usage: %s\n' "$0" >&2; exit 2; }
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/00_env.sh"
source "${SCRIPT_DIR}/lib/monitoring-api.sh"
source "${SCRIPT_DIR}/lib/alert-policy-patch.sh"
source "${SCRIPT_DIR}/lib/alert-summary.sh"
project="$GOOGLE_PROJECT_ID"
host="${MAIN_APP_MONITORING_URL#https://}"
host="${host%%/*}"
check_name="${PROJECT_NAME}-main-app-health"
policy_name="$MONITORING_MAIN_APP_POLICY_NAME"

# 查詢此專案中同名健康檢查；只讀取設定，不修改資源。
checks="$(gcloud monitoring uptime list-configs --project="$project" --format=json)"
# 查詢此專案中同名告警政策；只讀取設定，不修改資源。
policies="$(gcloud monitoring policies list --project="$project" --format=json)"
checks="$(jq -ce --arg name "$check_name" '[.[] | select(.displayName == $name)] | if length <= 1 then . else error("ambiguous uptime check") end' <<<"$checks")"
policies="$(jq -ce --arg name "$policy_name" '[.[] | select(.displayName == $name)] | if length <= 1 then . else error("ambiguous alert policy") end' <<<"$policies")"
policy="$(jq -c '.[0] // {}' <<<"$policies")"
# 在任何變更前，以顯示名稱或精確 uptime check ID 辨識唯一條件。
existing_check="$(jq -r '.[0].name // "" | split("/") | last' <<<"$checks")"
condition_index="$(jq -er --arg name "$policy_name" --arg check "$existing_check" --arg project "$project" '
  def values_for($key): [scan("(?:^|[[:space:]\\(])" + $key + "[[:space:]]*=[[:space:]]*\"([^\"]+)\"") | .[0]];
  def known_filter:
    (gsub("[[:space:]]*=[[:space:]]*"; "=") | gsub("[[:space:]]+"; " ") | sub("^ "; "") | sub(" $"; "") | split(" AND ") | sort) as $parts |
    (["metric.type=\"monitoring.googleapis.com/uptime_check/check_passed\"", "metric.label.check_id=\"" + $check + "\""] | sort) as $basic |
    $parts == $basic or $parts == ($basic + ["resource.type=\"uptime_url\"", "resource.label.project_id=\"" + $project + "\""] | sort);
  [(.conditions // []) | to_entries[] | . as $entry |
    (.value.conditionThreshold.filter // "") as $filter |
    ($check != "" and (($filter | values_for("metric\\.type") | index("monitoring.googleapis.com/uptime_check/check_passed")) != null) and (($filter | values_for("metric\\.label\\.check_id") | index($check)) != null)) as $candidate |
    if $candidate and ($filter | known_filter | not) then error("ambiguous managed condition filter") else $entry end | select(
    .value.displayName == $name or
    $candidate
  ) | .key] | if length > 1 then error("ambiguous managed condition") else .[0] // -1 end' <<<"$policy")"
if [[ "$(jq 'length' <<<"$policies")" == 0 ]]; then
  summary="$(alert_summary main-app)"
fi
if [[ "$(jq 'length' <<<"$checks")" == 0 ]]; then
  # 建立公開 HTTPS 健康檢查，會產生週期性請求及可能的監控費用。
  if check="$(
    set +x +v
    set +a
    unset uptime_token
    if ! IFS= read -r -s -p '請輸入 X-UPTIME-TOKEN：' uptime_token </dev/tty; then
      printf '\n未取得 Uptime Token，未建立檢查。\n' >&2
      exit 1
    fi
    printf '\n' >&2
    [[ "$uptime_token" == *[![:space:]]* ]] || { printf 'Uptime Token 不可空白。\n' >&2; exit 1; }
    printf '%s' "$uptime_token" |
      jq -Rs --arg name "$check_name" --arg host "$host" --arg project "$project" '
        {displayName:$name, monitoredResource:{type:"uptime_url",labels:{host:$host, project_id:$project}},
         period:"300s", timeout:"10s", httpCheck:{path:"/api/health", requestMethod:"GET", useSsl:true,
         validateSsl:true, maskHeaders:true, headers:{"X-UPTIME-TOKEN":.}, acceptedResponseStatusCodes:[{statusValue:200}]}}' |
      monitoring_post_uptime_check_private "$project"
  )"; then :; else exit 1; fi
else
  check="$(jq -er '.[0].name | if type == "string" then . else error("invalid uptime check name") end | if (split("/") | last | test("^[A-Za-z0-9_-]+\\z")) then . else error("invalid uptime check ID") end' <<<"$checks")"
  printf '既有檢查的主機與協定無法更新，請確認為 https://%s。\n' "$host" >&2
  check_id="${check##*/}"
  patch='{"httpCheck":{"path":"/api/health","requestMethod":"GET","acceptedResponseStatusCodes":[{"statusValue":200}]},"period":"300s","timeout":"10s"}'
  # 只更新路徑、方法、狀態碼、週期與逾時；遮罩不含標頭，避免把查詢回傳的遮蔽值寫回。
  _monitoring_api_send PATCH "https://monitoring.googleapis.com/v3/projects/${project}/uptimeCheckConfigs/${check_id}?updateMask=httpCheck.path,httpCheck.requestMethod,httpCheck.acceptedResponseStatusCodes,period,timeout" "$patch" '' private >/dev/null
fi
check_id="${check##*/}"
payload="$(mktemp)"
trap 'rm -f "$payload"' EXIT
jq -n --arg name "$policy_name" --arg project "$project" --arg check "$check_id" '
  {displayName:$name,enabled:true,combiner:"OR",alertStrategy:{notificationPrompts:["OPENED","CLOSED"]},conditions:[{displayName:$name,conditionThreshold:{filter:("resource.type=\"uptime_url\" AND resource.label.project_id=\""+$project+"\" AND metric.type=\"monitoring.googleapis.com/uptime_check/check_passed\" AND metric.label.check_id=\""+$check+"\""),aggregations:[{alignmentPeriod:"300s",perSeriesAligner:"ALIGN_NEXT_OLDER",crossSeriesReducer:"REDUCE_COUNT_FALSE",groupByFields:["resource.label.project_id","resource.label.host"]}],comparison:"COMPARISON_GT",thresholdValue:1,duration:"300s",evaluationMissingData:"EVALUATION_MISSING_DATA_NO_OP",trigger:{count:1}}}]}' >"$payload"
if [[ "$(jq 'length' <<<"$policies")" == 0 ]]; then
  jq --arg summary "$summary" '.documentation = {content:$summary,mimeType:"text/markdown"}' "$payload" >"${payload}.new"
  mv "${payload}.new" "$payload"
  # 建立此專案的告警政策；異常時可能傳送通知。
  gcloud monitoring policies create --project="$project" --policy-from-file="$payload" >/dev/null
else
  policy_id="$(jq -r '.name | split("/") | last' <<<"$policy")"
  # 保留受管理條件識別碼及其他條件；遮罩不含 userLabels。
  jq --argjson old "$policy" --argjson idx "$condition_index" '.conditions[0] as $new | .name=$old.name | .conditions = (($old.conditions // []) | if $idx >= 0 then .[$idx] = ($new + {name:.[$idx].name}) else . + [$new] end)' "$payload" >"${payload}.new"
  mv "${payload}.new" "$payload"
  monitoring_patch_alert_policy "$project" "$policy_id" "$(cat "$payload")" >/dev/null
fi
