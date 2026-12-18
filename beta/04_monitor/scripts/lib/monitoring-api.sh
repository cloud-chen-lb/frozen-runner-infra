#!/usr/bin/env bash
# 僅允許固定 Monitoring API 路徑，憑證只經由標頭管線傳遞。

_monitoring_api_send() (
  set +x +v
  set +a
  set -o pipefail
  unset _monitoring_api_access_token SSLKEYLOGFILE sslkeylogfile || return 1
  local method="$1" url="$2" payload="${3:-}" agent_number="${4:-}" consumer_project="${6:-}" _monitoring_api_access_token response status body message
  # 取得目前身分的存取權杖供 Monitoring API 驗證；不修改雲端資源，權杖不得輸出。
  _monitoring_api_access_token="$(gcloud auth print-access-token --project="${consumer_project:-${GOOGLE_PROJECT_ID:-}}" 2>/dev/null)" || { printf 'Monitoring authentication failed\n' >&2; return 1; }
  [[ "${_monitoring_api_access_token}" =~ ^[A-Za-z0-9._~+/-]+=*$ ]] || { printf 'Monitoring authentication failed\n' >&2; return 1; }
  local -a args=(-q --silent --show-error --request "${method}" --header @- --header 'Content-Type: application/json' --write-out $'\n%{http_code}')
  if [[ -n "${consumer_project}" ]]; then
    [[ "${consumer_project}" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] || return 1
    args+=(--header "x-goog-user-project: ${consumer_project}")
  fi
  if [[ "${method}" == PATCH && "${5:-}" == private ]]; then args+=(--data-binary @/dev/fd/3)
  elif [[ "${method}" == PATCH || "${method}" == POST ]]; then args+=(--data-binary "${payload}"); fi
  response="$(printf 'Authorization: Bearer %s\n' "${_monitoring_api_access_token}" | curl "${args[@]}" "${url}" 3<<<"${payload}" 2>/dev/null)" || {
    printf 'Monitoring API request failed\n' >&2; return 1;
  }
  status="${response##*$'\n'}"
  body="${response%$'\n'*}"
  if [[ "${method}" == GET && "${status}" != 200 ]] || [[ "${method}" == PATCH && "${status}" != 200 ]] || [[ "${method}" == POST && "${status}" != 200 && "${status}" != 201 ]]; then
    printf 'Monitoring API request failed\n' >&2
    message="$(jq -r 'select(.error.status == "PERMISSION_DENIED") | .error.message // "" | select(type == "string") | ascii_downcase' 2>/dev/null <<<"${body}")" || message=''
    if [[ "${method}" == POST && "${status}" == 403 && "${agent_number}" =~ ^[0-9]+$ && "${message}" == "failed to grant servicedirectory role to service-${agent_number}@gcp-sa-monitoring-notification.iam.gserviceaccount.com" ]]; then
      printf 'Ask an administrator to grant the Monitoring service agent roles/servicedirectory.viewer and roles/servicedirectory.pscAuthorizedService, then retry.\n' >&2
    fi
    if [[ "${method}" == GET && "${status}" == 404 ]] && jq -se 'length == 1 and .[0].error.code == 404 and .[0].error.status == "NOT_FOUND"' >/dev/null 2>&1 <<<"${body}"; then return 44; fi
    if [[ "${status}" == 403 ]]; then return 43; fi
    return 1
  fi
  jq -se 'length == 1 and (.[0] | type == "object")' >/dev/null 2>&1 <<<"${body}" || { printf 'Monitoring API returned invalid JSON\n' >&2; return 1; }
  printf '%s\n' "${body}"
)

# 僅查詢指定專案的 Cloud SQL 日誌計數，不輸出時間序列。
monitoring_api_slack_metric_preflight() (
  set +x +v
  local project="${1:-}" filter epoch start_epoch start end date_version query token='' page next seen='[]' positive=0 count=0 rc
  [[ $# == 1 && "${project}" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] || return 1
  epoch="$(date -u +%s)" || return 1
  [[ "${epoch}" =~ ^[0-9]+$ ]] || return 1
  start_epoch=$((epoch - 1200))
  date_version="$(date --version 2>/dev/null)" || date_version=''
  if [[ "${date_version}" == *'GNU coreutils'* ]]; then
    end="$(date -u -d "@${epoch}" '+%Y-%m-%dT%H:%M:%SZ')" || return 1
    start="$(date -u -d "@${start_epoch}" '+%Y-%m-%dT%H:%M:%SZ')" || return 1
  else
    end="$(date -u -r "${epoch}" '+%Y-%m-%dT%H:%M:%SZ')" || return 1
    start="$(date -u -r "${start_epoch}" '+%Y-%m-%dT%H:%M:%SZ')" || return 1
  fi
  filter="project=\"${project}\" AND metric.type=\"logging.googleapis.com/log_entry_count\" AND resource.type=\"cloudsql_database\""
  query="$(jq -nr --arg filter "${filter}" --arg start "${start}" --arg end "${end}" '"filter=" + ($filter|@uri) + "&interval.startTime=" + ($start|@uri) + "&interval.endTime=" + ($end|@uri) + "&view=FULL"')" || return 1
  while :; do
    count=$((count + 1))
    (( count <= 1000 )) || { printf 'Monitoring page limit exceeded\n' >&2; return 1; }
    local url="https://monitoring.googleapis.com/v3/projects/${project}/timeSeries?${query}"
    if [[ -n "${token}" ]]; then url+="&pageToken=$(printf '%s' "${token}" | jq -sRr @uri)"; fi
    if page="$(_monitoring_api_send GET "${url}" '' '' '' "${project}")"; then :; else rc=$?; return "${rc}"; fi
    jq -e --arg project "${project}" '((has("nextPageToken") | not) or (.nextPageToken | type == "string" and (explode | all(.[]; . >= 32 and . != 127)))) and ((has("timeSeries") | not) or (.timeSeries | type == "array" and all(.[]; type == "object" and .metric.type == "logging.googleapis.com/log_entry_count" and .resource.type == "cloudsql_database" and .resource.labels.project_id == $project and (.points | type == "array" and all(.[]; type == "object" and (.value | type == "object" and (.int64Value | type == "string" and test("^-?[0-9]+$"))))))))' >/dev/null 2>&1 <<<"${page}" || { printf 'Invalid Monitoring time series page\n' >&2; return 1; }
    if jq -e 'any(.timeSeries[]?.points[]; .value.int64Value | test("^[0-9]*[1-9][0-9]*$"))' >/dev/null <<<"${page}"; then positive=1; fi
    next="$(jq -r '.nextPageToken // ""' <<<"${page}")" || return 1
    [[ -n "${next}" ]] || break
    if ! jq -e --arg token "${next}" 'index($token) == null' >/dev/null <<<"${seen}"; then printf 'Repeated Monitoring page token\n' >&2; return 1; fi
    seen="$(jq -c --arg token "${next}" '. + [$token]' <<<"${seen}")" || return 1
    token="${next}"
  done
  [[ "${positive}" == 1 ]] || return 45
)

monitoring_api_policy() (
  set +x +v
  local method="$1" project="$2" id="$3" payload="${4:-}"
  [[ "${project}" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ && "${id}" =~ ^[a-zA-Z0-9_-]+$ ]] || return 1
  case "${method}" in
    GET) [[ $# == 3 ]] || return 1 ;;
    PATCH) [[ $# == 4 ]] || return 1
      jq -se --arg project "${project}" --arg id "${id}" 'length == 1 and (.[0] | (keys == ["name","notificationChannels"]) and (.name == ("projects/" + $project + "/alertPolicies/" + $id)) and (.notificationChannels | type == "array" and length == 2 and all(.[]; type == "string")))' >/dev/null 2>&1 <<<"${payload}" || return 1 ;;
    *) return 1 ;;
  esac
  local url="https://monitoring.googleapis.com/v3/projects/${project}/alertPolicies/${id}"
  [[ "${method}" != PATCH ]] || url+='?updateMask=notificationChannels'
  _monitoring_api_send "${method}" "${url}" "${payload}"
)

# 僅供 Main App 已確認的既有資源，固定遮罩，不接受任意網址。
monitoring_api_main_app_resource() (
  set +x +v
  local method="${1:-}" project="${2:-}" collection="${3:-}" id="${4:-}" payload="${5:-}" mask owner number name
  [[ "${project}" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ && "${id}" =~ ^[A-Za-z0-9_-]+$ ]] || return 1
  case "${collection}" in
    uptimeCheckConfigs) mask='httpCheck,period,timeout' ;;
    alertPolicies) mask='conditions,notificationChannels,alertStrategy.notificationPrompts' ;;
    *) return 1 ;;
  esac
  case "${method}" in
    GET) [[ $# == 4 ]] || return 1 ;;
    PATCH) [[ $# == 5 ]] || return 1
      name="$(jq -ser 'if length == 1 and (.[0].name | type == "string") then .[0].name else error("invalid name") end' 2>/dev/null <<<"${payload}")" || return 1
      owner="${name#projects/}"; owner="${owner%%/*}"
      [[ "${name}" == "projects/${owner}/${collection}/${id}" ]] || return 1
      if [[ "${owner}" != "${project}" ]]; then
        [[ "${owner}" =~ ^[0-9]+$ ]] || return 1
        # 唯讀查詢目標專案資訊與編號以核對資源歸屬；不修改專案。
        number="$(gcloud projects describe "${project}" --project="${project}" --format='value(projectNumber)' 2>/dev/null)" || return 1
        [[ "${number}" =~ ^[0-9]+$ && "${owner}" == "${number}" ]] || return 1
      fi
      if [[ "${collection}" == uptimeCheckConfigs ]]; then
        jq -se --arg name "${name}" 'length == 1 and (.[0] | .name == $name and (keys == ["httpCheck","name","period","timeout"]) and (.httpCheck | type == "object"))' >/dev/null 2>&1 <<<"${payload}" || return 1
      else
        jq -se --arg name "${name}" 'length == 1 and (.[0] | .name == $name and (keys == ["alertStrategy","conditions","name","notificationChannels"]) and (.conditions | type == "array") and (.notificationChannels | type == "array" and length == 2) and (.alertStrategy | keys == ["notificationPrompts"]))' >/dev/null 2>&1 <<<"${payload}" || return 1
      fi
      ;;
    *) return 1 ;;
  esac
  local url="https://monitoring.googleapis.com/v3/projects/${project}/${collection}/${id}"
  [[ "${method}" != PATCH ]] || url+="?updateMask=${mask}"
  _monitoring_api_send "${method}" "${url}" "${payload}" '' private
)

monitoring_api_request() (
  set +x +v
  local method="${1:-}" project="${2:-}" collection="${3:-}" input="${4:-}" filter="${5:-}" url encoded_token separator='?'
  [[ $# -ge 3 && $# -le 5 && "${project}" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] || return 1
  [[ "${collection}" == uptimeCheckConfigs || "${collection}" == alertPolicies ]] || return 1
  url="https://monitoring.googleapis.com/v3/projects/${project}/${collection}"
  case "${method}" in
    GET) if [[ -n "${filter}" ]]; then
      [[ "${filter}" =~ ^[a-zA-Z0-9_-]+$ ]] || return 1
      url+="?filter=$(jq -nr --arg name "${filter}" '"display_name=\"" + $name + "\"" | @uri')"
      separator='&'
    fi
    if [[ -n "${input}" ]]; then
      encoded_token="$(printf '%s' "${input}" | jq -sRr @uri)" || { printf 'Cannot encode Monitoring page token\n' >&2; return 1; }
      [[ -n "${encoded_token}" ]] || { printf 'Cannot encode Monitoring page token\n' >&2; return 1; }
      url+="${separator}pageToken=${encoded_token}"
    fi ;;
    POST) [[ $# -le 4 ]] || return 1; jq -se 'length == 1 and (.[0] | type == "object")' >/dev/null 2>&1 <<<"${input}" || return 1 ;;
    *) return 1 ;;
  esac
  _monitoring_api_send "${method}" "${url}" "${input}"
)

# 私密建立內容由標準輸入傳送，不寫入參數或檔案。
monitoring_post_uptime_check_private() (
  set +x +v
  set +a
  set -o pipefail
  unset _monitoring_api_access_token SSLKEYLOGFILE sslkeylogfile
  local project="${1:-}" _monitoring_api_access_token response status body name
  [[ $# == 1 && "$project" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] || return 1
  # 取得目前身分的存取權杖供 Monitoring API 驗證；不修改雲端資源，權杖不得輸出。
  _monitoring_api_access_token="$(gcloud auth print-access-token --project="$project" </dev/null 2>/dev/null)" || { printf 'Monitoring authentication failed\n' >&2; return 1; }
  [[ "$_monitoring_api_access_token" =~ ^[A-Za-z0-9._~+/-]+=*$ ]] || return 1
  response="$(curl -q --silent --show-error --request POST --header @/dev/fd/3 --header 'Content-Type: application/json' --data-binary @- --write-out $'\n%{http_code}' "https://monitoring.googleapis.com/v3/projects/${project}/uptimeCheckConfigs" 3< <(printf 'Authorization: Bearer %s\n' "$_monitoring_api_access_token") 2>/dev/null)" || { printf 'Monitoring API request failed\n' >&2; return 1; }
  status="${response##*$'\n'}"
  body="${response%$'\n'*}"
  [[ "$status" == 200 || "$status" == 201 ]] || { printf 'Monitoring API request failed\n' >&2; return 1; }
  name="$(jq -ser 'if length == 1 and (.[0].name | type == "string") then .[0].name else error("invalid name") end' 2>/dev/null <<<"$body")" || { printf 'Monitoring API returned invalid response\n' >&2; return 1; }
  printf '%s\n' "$name"
)

monitoring_api_create_private_uptime() (
  set +x +v
  [[ $# == 3 && "$1" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ && "$2" =~ ^[0-9]+$ ]] || return 1
  jq -se 'length == 1 and (.[0] | type == "object" and .checkerType == "VPC_CHECKERS" and .monitoredResource.type == "servicedirectory_service")' >/dev/null 2>&1 <<<"$3" || return 1
  _monitoring_api_send POST "https://monitoring.googleapis.com/v3/projects/$1/uptimeCheckConfigs" "$3" "$2"
)

# 回傳完整集合的 JSON 陣列；不完整或循環分頁一律失敗。
monitoring_api_list() (
  set +x +v
  local project="${1:-}" collection="${2:-}" filter="${3:-}" token='' page next result='[]' key total='' page_total
  local seen='[]'
  [[ $# -ge 2 && $# -le 3 ]] || return 1
  case "${collection}" in uptimeCheckConfigs|alertPolicies) key="${collection}" ;; *) return 1 ;; esac
  while :; do
    page="$(monitoring_api_request GET "${project}" "${collection}" "${token}" "${filter}")" || return 1
    jq -e --arg key "${key}" 'all(keys[]; . == $key or . == "nextPageToken" or . == "totalSize") and ((has($key) | not) or (.[$key] | type == "array" and all(.[]; type == "object"))) and ((has("nextPageToken") | not) or (.nextPageToken | type == "string")) and ((has("totalSize") | not) or (.totalSize | type == "number" and . >= 0 and floor == .))' >/dev/null <<<"${page}" || { printf 'Invalid Monitoring collection page\n' >&2; return 1; }
    page_total="$(jq -r 'if has("totalSize") then .totalSize else "" end' <<<"${page}")"
    if [[ -n "${page_total}" && "${collection}" != alertPolicies && -z "${filter}" ]]; then
      [[ -z "${total}" || "${total}" == "${page_total}" ]] || { printf 'Inconsistent Monitoring totalSize\n' >&2; return 1; }
      total="${page_total}"
    fi
    result="$(printf '%s\n%s\n' "${result}" "${page}" | jq -sc --arg key "${key}" '.[0] + (.[1][$key] // [])')" || return 1
    next="$(jq -r '.nextPageToken // ""' <<<"${page}")" || return 1
    [[ -n "${next}" ]] || break
    local encoded
    encoded="$(printf '%s' "${next}" | jq -Rs .)"
    printf '%s\n%s\n' "${seen}" "${encoded}" | jq -es '.[1] as $token | .[0] | index($token) == null' >/dev/null || { printf 'Repeated Monitoring page token\n' >&2; return 1; }
    seen="$(printf '%s\n%s\n' "${seen}" "${encoded}" | jq -sc '.[0] + [.[1]]')"
    token="${next}"
  done
  [[ -z "${total}" || "$(jq length <<<"${result}")" == "${total}" ]] || { printf 'Incomplete Monitoring collection\n' >&2; return 1; }
  printf '%s\n' "${result}"
)
