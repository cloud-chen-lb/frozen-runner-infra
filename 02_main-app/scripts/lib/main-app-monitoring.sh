#!/usr/bin/env bash

main_app_monitoring() (
  set +x +v
  set -euo pipefail
  local apply="$1" checks policies check policy id pid desired_check desired_policy index result number owner check_name policy_name
  [[ "${MAIN_APP_MONITORING_HOST:-}" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ && "${MAIN_APP_MONITORING_HOST}" == *.* && "${MAIN_APP_MONITORING_HOST}" != *..* && -n "${MONITORING_MAIN_APP_POLICY_NAME:-}" ]] || { printf '無效的 Main App 監控設定\n' >&2; return 1; }
  [[ ${#MAIN_APP_MONITORING_HOST} -le 253 ]] || { printf '無效的 Main App 監控設定\n' >&2; return 1; }
  local label
  local -a labels
  IFS=. read -r -a labels <<<"$MAIN_APP_MONITORING_HOST"
  for label in "${labels[@]}"; do
    [[ ${#label} -le 63 && "$label" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?$ ]] || { printf '無效的 Main App 監控設定\n' >&2; return 1; }
  done
  monitoring_require_shared "$GOOGLE_PROJECT_ID" || return 1
  number="$(gcloud projects describe "$GOOGLE_PROJECT_ID" --format='value(projectNumber)' 2>/dev/null)" || { printf '無法查詢專案編號\n' >&2; return 1; }
  [[ "$number" =~ ^[0-9]+$ ]] || { printf '無效的專案編號\n' >&2; return 1; }
  checks="$(monitoring_api_list "$GOOGLE_PROJECT_ID" uptimeCheckConfigs)" || return 1
  policies="$(monitoring_api_list "$GOOGLE_PROJECT_ID" alertPolicies)" || return 1
  check="$(jq -ce --arg host "$MAIN_APP_MONITORING_HOST" --arg project "$GOOGLE_PROJECT_ID" --arg number "$number" '[.[] | select(.monitoredResource.type == "uptime_url" and .monitoredResource.labels.host == $host and (.monitoredResource.labels.project_id == $project or .monitoredResource.labels.project_id == $number) and .httpCheck.useSsl == true)] | if length == 1 then .[0] else error("uptime check missing or ambiguous") end' <<<"$checks")" || return 1
  id="$(jq -r '.name | split("/") | .[-1]' <<<"$check")"
  check_name="$(jq -r .name <<<"$check")"; owner="${check_name#projects/}"; owner="${owner%%/*}"
  [[ "$id" =~ ^[A-Za-z0-9_-]+$ && ( "$owner" == "$GOOGLE_PROJECT_ID" || "$owner" == "$number" ) && "$check_name" == "projects/$owner/uptimeCheckConfigs/$id" ]] || return 1
  policy="$(jq -ce --arg name "$MONITORING_MAIN_APP_POLICY_NAME" '[.[] | select(.displayName == $name)] | if length == 1 then .[0] else error("policy missing or ambiguous") end' <<<"$policies")" || return 1
  pid="$(jq -r '.name | split("/") | .[-1]' <<<"$policy")"
  policy_name="$(jq -r .name <<<"$policy")"; owner="${policy_name#projects/}"; owner="${owner%%/*}"
  [[ "$pid" =~ ^[A-Za-z0-9_-]+$ && ( "$owner" == "$GOOGLE_PROJECT_ID" || "$owner" == "$number" ) && "$policy_name" == "projects/$owner/alertPolicies/$pid" ]] || return 1
  check="$(monitoring_api_main_app_resource GET "$GOOGLE_PROJECT_ID" uptimeCheckConfigs "$id")" || return 1
  policy="$(monitoring_api_main_app_resource GET "$GOOGLE_PROJECT_ID" alertPolicies "$pid")" || return 1
  jq -e --arg name "$check_name" --arg host "$MAIN_APP_MONITORING_HOST" --arg project "$GOOGLE_PROJECT_ID" --arg number "$number" '.name == $name and .monitoredResource.type == "uptime_url" and .monitoredResource.labels.host == $host and (.monitoredResource.labels.project_id == $project or .monitoredResource.labels.project_id == $number) and .httpCheck.useSsl == true and ((.contentMatchers // []) | type == "array" and all(.[]; type == "object" and (keys - ["content", "matcher"] | length == 0) and ((has("content") | not) or .content == "") and ((has("matcher") | not) or .matcher == "CONTENT_MATCHER_OPTION_UNSPECIFIED" or .matcher == "CONTAINS_STRING"))) and ((.httpCheck.body // "") == "") and (.httpCheck.maskHeaders != true) and ((.httpCheck.headers // {}) | type == "object" and all(.[]; type == "string" and (contains("******") | not))) and ((.httpCheck.contentType // "TYPE_UNSPECIFIED") | . == "TYPE_UNSPECIFIED" or . == "") and ((.httpCheck.customContentType // "") == "")' >/dev/null <<<"$check" || { printf 'Uptime Check 設定不安全\n' >&2; return 1; }
  index="$(jq -er --arg id "$id" --arg pname "$policy_name" --arg project "$GOOGLE_PROJECT_ID" --arg number "$number" --arg pid "$pid" --arg display "$MONITORING_MAIN_APP_POLICY_NAME" --arg slack "$MONITORING_SLACK_CHANNEL" --arg telegram "$MONITORING_TELEGRAM_CHANNEL" '
    def selectors: split(" AND ") | map(if test("^\\s*[a-z_.]+\\s*=\\s*\"[A-Za-z0-9_./-]+\"\\s*$") then capture("^\\s*(?<k>[a-z_.]+)\\s*=\\s*\"(?<v>[A-Za-z0-9_./-]+)\"\\s*$") else error("unsafe selector") end) | if (map(.k)|unique|length) != length then error("duplicate selector") else map({key:.k,value:.v}) | from_entries end;
    if .name != $pname or .displayName != $display or (.conditions|type) != "array" or (.conditions|length) == 0 then error("policy") else . end |
    if ([.conditions[].name] | length != (unique | length)) then error("duplicate condition names") else . end |
    if any(.alertStrategy.notificationChannelStrategy[]?.notificationChannelNames[]?; . != $slack and . != $telegram) then error("channel strategy conflict") else . end |
    [.conditions | to_entries[] | .key as $i | .value as $c |
     if ($c.name | type) != "string" or ([$c.name | split("/")] | .[0] as $p | ($p | length) != 6 or $p[0] != "projects" or ($p[1] != $project and $p[1] != $number) or $p[2] != "alertPolicies" or $p[3] != $pid or $p[4] != "conditions" or (($p[5] | test("^[A-Za-z0-9_-]+$")) | not)) then error("condition name") else . end |
     if ($c | has("conditionThreshold")) then
       ($c.conditionThreshold.filter | selectors) as $s |
       if $s["metric.type"] == "monitoring.googleapis.com/uptime_check/check_passed" and $s["metric.label.check_id"] == $id and $s["resource.type"] == "uptime_url" then
         if ($c.conditionThreshold | has("denominatorFilter") or has("denominatorAggregations") or has("forecastOptions")) then error("unsupported threshold") else $i end
       else empty end
     else error("unsupported condition") end] |
    if length == 1 then .[0] else error("uptime condition missing or ambiguous") end' <<<"$policy")" || { printf '政策條件或策略無法安全識別\n' >&2; return 1; }
  desired_check="$(jq -c '.httpCheck.path="/api/health" | .httpCheck.requestMethod="GET" | .httpCheck.acceptedResponseStatusCodes=[{"statusValue":200}] | .period="300s" | .timeout="10s" | {name,httpCheck,period,timeout}' <<<"$check")"
  desired_policy="$(jq -c --argjson i "$index" --arg slack "$MONITORING_SLACK_CHANNEL" --arg telegram "$MONITORING_TELEGRAM_CHANNEL" '.conditions[$i].conditionThreshold.duration="300s" | .notificationChannels=[$slack,$telegram] | .alertStrategy.notificationPrompts=["OPENED"] | {name,conditions,notificationChannels,alertStrategy:{notificationPrompts:.alertStrategy.notificationPrompts}}' <<<"$policy")"
  local check_diff policy_diff
  check_diff="$(printf '%s\n%s\n' "$check" "$desired_check" | jq -s '.[1] != (.[0] | {name,httpCheck,period,timeout})')"
  policy_diff="$(printf '%s\n%s\n' "$policy" "$desired_policy" | jq -s 'def normal: .notificationChannels = ((.notificationChannels // []) | sort); (.[1] | normal) != (.[0] | {name,conditions,notificationChannels,alertStrategy:{notificationPrompts:(.alertStrategy.notificationPrompts // [])}} | normal)')"
  if [[ "$check_diff" == true ]]; then
    printf '%s\n%s\n' "$check" "$desired_check" | jq -sr '.[0] as $a | .[1] as $b | [if $a.httpCheck.path != $b.httpCheck.path then "httpCheck.path" else empty end, if $a.httpCheck.requestMethod != $b.httpCheck.requestMethod then "httpCheck.requestMethod" else empty end, if $a.httpCheck.acceptedResponseStatusCodes != $b.httpCheck.acceptedResponseStatusCodes then "httpCheck.acceptedResponseStatusCodes" else empty end, if $a.period != $b.period then "period" else empty end, if $a.timeout != $b.timeout then "timeout" else empty end] | "待變更：Uptime Check " + join("、")'
  fi
  if [[ "$policy_diff" == true ]]; then
    printf '%s\n%s\n' "$policy" "$desired_policy" | jq -sr --argjson i "$index" '.[0] as $a | .[1] as $b | [if $a.conditions[$i].conditionThreshold.duration != $b.conditions[$i].conditionThreshold.duration then "conditionThreshold.duration" else empty end, if (($a.notificationChannels // []) | sort) != ($b.notificationChannels | sort) then "notificationChannels" else empty end, if ($a.alertStrategy.notificationPrompts // []) != $b.alertStrategy.notificationPrompts then "alertStrategy.notificationPrompts" else empty end] | "待變更：告警政策 " + join("、")'
  fi
  [[ "$check_diff" == true || "$policy_diff" == true ]] || printf '無待變更欄位\n'
  [[ "$apply" == true ]] || return 0
  telegram_require_active_main_app_notifier "$GOOGLE_PROJECT_ID" "$GOOGLE_PROJECT_REGION" "$MONITORING_MAIN_APP_POLICY_NAME" || return 1
  if [[ "$check_diff" == true ]]; then
    monitoring_api_main_app_resource PATCH "$GOOGLE_PROJECT_ID" uptimeCheckConfigs "$id" "$desired_check" >/dev/null || { printf 'Uptime Check 更新結果待確認\n' >&2; return 1; }
    result="$(monitoring_api_main_app_resource GET "$GOOGLE_PROJECT_ID" uptimeCheckConfigs "$id")" || { printf 'Uptime Check 讀回失敗，結果待確認\n' >&2; return 1; }
    printf '%s\n%s\n' "$result" "$desired_check" | jq -se '(.[0] | {name,httpCheck,period,timeout}) == .[1]' >/dev/null || { printf 'Uptime Check 讀回不符，結果待確認\n' >&2; return 1; }
    printf 'Uptime Check 更新已讀回確認\n'
  fi
  if [[ "$policy_diff" == true ]]; then
    monitoring_api_main_app_resource PATCH "$GOOGLE_PROJECT_ID" alertPolicies "$pid" "$desired_policy" >/dev/null || { printf '告警政策更新結果待確認，不自動回滾\n' >&2; return 1; }
    result="$(monitoring_api_main_app_resource GET "$GOOGLE_PROJECT_ID" alertPolicies "$pid")" || { printf '告警政策讀回失敗，結果待確認\n' >&2; return 1; }
    printf '%s\n%s\n' "$result" "$desired_policy" | jq -se 'def normal: .notificationChannels |= sort; (.[0] | {name,conditions,notificationChannels,alertStrategy:{notificationPrompts:.alertStrategy.notificationPrompts}} | normal) == (.[1] | normal)' >/dev/null || { printf '告警政策讀回不符，結果待確認\n' >&2; return 1; }
    printf '告警政策更新已讀回確認\n'
  fi
)
