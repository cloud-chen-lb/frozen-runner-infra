#!/usr/bin/env bash
# 本副本的讀寫合約尚未完成，不可 source 或直接執行。
printf 'Beta 通知輔助程式尚未完成安全驗證。\n' >&2
return 1 2>/dev/null || exit 1
# 共用通知驗證只讀取必要欄位，不顯示服務回傳的錯誤本文或管道標籤。
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/monitoring-api.sh"

monitoring_load_shared_settings() {
  local MAIN_APP_SUBNET_CIDR COSIGNER_SUBNET_CIDR PRIVATE_SERVICES_RANGE_CIDR
  local NETWORK_NAME MAIN_APP_SUBNET_NAME COSIGNER_SUBNET_NAME PRIVATE_SERVICES_RANGE_NAME ROUTER_NAME EGRESS_IP_NAME NAT_NAME
  local TELEGRAM_CHAT_ID TELEGRAM_TOKEN_SECRET TELEGRAM_TOKEN_SECRET_VERSION
  local file="${SHARED_MONITORING_ENV_FILE:-${1}}"
  [[ -f "${file}" ]] || { printf '共用監控設定檔不存在：%s\n' "${file}" >&2; return 1; }
  source "${file}"
}

monitoring_require_shared() (
  set +x +v
  local project="${1:-}" number="${2:-}" var value owner id fields rc returned topic encoded_topic
  [[ $# -ge 1 && $# -le 2 && "${project}" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ && ( -z "${number}" || "${number}" =~ ^[0-9]+$ ) ]] || { printf '專案 %s：專案設定無效\n' "${project}" >&2; return 1; }
  for var in MONITORING_SLACK_CHANNEL MONITORING_TELEGRAM_CHANNEL MONITORING_TELEGRAM_TOPIC; do
    value="${!var:-}"
    [[ -n "${value}" ]] || { printf '專案 %s：缺少 %s，請依 beta/01_share-resources 設定共用通知。\n' "${project}" "${var}" >&2; return 1; }
    if [[ "${var}" == MONITORING_TELEGRAM_TOPIC ]]; then
      [[ "${value}" == "projects/${project}/topics/"* && "${value#projects/${project}/topics/}" =~ ^[A-Za-z][A-Za-z0-9._~%+-]{2,254}$ ]] || { printf '專案 %s：%s 設定無效\n' "${project}" "${var}" >&2; return 1; }
    else
      [[ "${value}" =~ ^projects/([^/]+)/notificationChannels/([0-9]+)$ ]] || { printf '專案 %s：%s is missing or invalid\n' "${project}" "${var}" >&2; return 1; }
      owner="${BASH_REMATCH[1]}"
      [[ "${owner}" == "${project}" || "${owner}" =~ ^[0-9]+$ ]] || { printf '專案 %s：%s is missing or invalid\n' "${project}" "${var}" >&2; return 1; }
      [[ -z "${number}" || "${owner}" == "${project}" || "${owner}" == "${number}" ]] || { printf '專案 %s：%s is missing or invalid\n' "${project}" "${var}" >&2; return 1; }
    fi
  done
  [[ "${MONITORING_SLACK_CHANNEL##*/}" != "${MONITORING_TELEGRAM_CHANNEL##*/}" ]] || { printf '專案 %s：通知管道必須不同\n' "${project}" >&2; return 1; }
  if [[ -z "${number}" && ( "${MONITORING_SLACK_CHANNEL#projects/}" != "${project}/"* || "${MONITORING_TELEGRAM_CHANNEL#projects/}" != "${project}/"* ) ]]; then
    # 唯讀查詢目標專案資訊與編號以核對資源歸屬；不修改專案。
    number="$(gcloud projects describe "${project}" --format='value(projectNumber)' 2>/dev/null)" || { printf '專案 %s：無法查詢專案編號\n' "${project}" >&2; return 1; }
    [[ "${number}" =~ ^[0-9]+$ ]] || { printf '專案 %s：專案編號無效\n' "${project}" >&2; return 1; }
  fi
  for var in MONITORING_SLACK_CHANNEL MONITORING_TELEGRAM_CHANNEL; do
    value="${!var}"; owner="${value#projects/}"; owner="${owner%%/*}"; id="${value##*/}"
    [[ "${owner}" == "${project}" || "${owner}" == "${number}" ]] || { printf '專案 %s：%s is missing or invalid\n' "${project}" "${var}" >&2; return 1; }
    if fields="$(monitoring_api_notification_channel "${project}" "${id}" 2>/dev/null)"; then :; else
      rc=$?; monitoring_prerequisite_error "${project}" "${var}" "${rc}"; return 1
    fi
    returned="$(jq -r '.name // ""' <<<"${fields}")"
    # 回傳的數字專案名稱需以可信的專案編號比對。
    if [[ "${returned}" != "projects/${project}/notificationChannels/${id}" && -z "${number}" ]]; then
      # 唯讀查詢目標專案資訊與編號以核對資源歸屬；不修改專案。
      number="$(gcloud projects describe "${project}" --format='value(projectNumber)' 2>/dev/null)" || { printf '專案 %s：無法查詢 %s\n' "${project}" "${var}" >&2; return 1; }
      [[ "${number}" =~ ^[0-9]+$ ]] || { printf '專案 %s：專案編號無效\n' "${project}" >&2; return 1; }
    fi
    if [[ "${var}" == MONITORING_SLACK_CHANNEL ]]; then topic=slack; else topic=pubsub; fi
    jq -e --arg project "${project}" --arg number "${number}" --arg id "${id}" --arg type "${topic}" '(.name == ("projects/"+$project+"/notificationChannels/"+$id) or ($number != "" and .name == ("projects/"+$number+"/notificationChannels/"+$id))) and .type == $type and .enabled == true' >/dev/null 2>&1 <<<"${fields}" || { printf '專案 %s：%s notification channel must be enabled and of type %s，或資源名稱不符\n' "${project}" "${var}" "${topic}" >&2; return 1; }
    if [[ "${var}" == MONITORING_TELEGRAM_CHANNEL ]]; then
      if fields="$(_monitoring_api_send GET "https://monitoring.googleapis.com/v3/projects/${project}/notificationChannels/${id}?fields=name,type,enabled,labels" 2>/dev/null)"; then :; else rc=$?; monitoring_prerequisite_error "${project}" "${var}" "${rc}"; return 1; fi
      jq -e --arg name "${returned}" --arg topic "${MONITORING_TELEGRAM_TOPIC}" '.name == $name and .type == "pubsub" and .enabled == true and .labels.topic == $topic' >/dev/null 2>&1 <<<"${fields}" || { printf '專案 %s：%s 主題或管道欄位不符\n' "${project}" "${var}" >&2; return 1; }
    fi
  done
  encoded_topic="$(jq -nr --arg topic "${MONITORING_TELEGRAM_TOPIC##*/}" '$topic | @uri')" || { printf '專案 %s：MONITORING_TELEGRAM_TOPIC 編碼失敗\n' "${project}" >&2; return 1; }
  if fields="$(_monitoring_api_send GET "https://pubsub.googleapis.com/v1/projects/${project}/topics/${encoded_topic}" 2>/dev/null)"; then :; else rc=$?; monitoring_prerequisite_error "${project}" MONITORING_TELEGRAM_TOPIC "${rc}"; return 1; fi
  jq -e --arg topic "${MONITORING_TELEGRAM_TOPIC}" '.name == $topic' >/dev/null 2>&1 <<<"${fields}" || { printf '專案 %s：MONITORING_TELEGRAM_TOPIC 資源名稱不符\n' "${project}" >&2; return 1; }
)

monitoring_prerequisite_error() {
  case "$3" in
    44) printf '專案 %s：%s 資源不存在，請依 beta/01_share-resources 查核並修復原資源。\n' "$1" "$2" >&2 ;;
    43) printf '專案 %s：無權查詢 %s，請確認權限。\n' "$1" "$2" >&2 ;;
    *) printf '專案 %s：查詢 %s 失敗，請確認連線與設定。\n' "$1" "$2" >&2 ;;
  esac
}
