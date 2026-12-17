#!/usr/bin/env bash
# 僅設定指定商戶的私人健康檢查與告警。
set +x +v
set -euo pipefail
MONITOR_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${MONITOR_DIR}/../../03_co-signer/scripts/00_env.sh"
if [[ $# != 1 ]]; then
  printf 'Usage: %s <merchant>\n本腳本不更新通知管道。\n' "$0" >&2
  exit 1
fi
merchant="$1"
[[ "$merchant" =~ ^[a-z][a-z0-9-]{0,30}$ ]] || { printf 'Invalid merchant slug\n' >&2; exit 1; }
merchant_env="${MERCHANT_ENV_FILE:-${SCRIPT_DIR}/env/env-merchant-${merchant}.sh}"
[[ -f "$merchant_env" ]] || { printf 'Merchant environment file not found: %s\n' "$merchant_env" >&2; exit 1; }
source "$merchant_env"
: "${VM_ZONE:?VM_ZONE is not configured}"
source "${MONITOR_DIR}/00_env.sh" --project-loaded
source "${MONITOR_DIR}/lib/monitoring-api.sh"
source "${MONITOR_DIR}/lib/alert-policy-patch.sh"
source "${MONITOR_DIR}/lib/alert-summary.sh"
project="$GOOGLE_PROJECT_ID"
region="$GOOGLE_PROJECT_REGION"
vm="${VM_NAME_OVERRIDE:-${PROJECT_NAME}-${merchant}-cosigner}"
account="${merchant}-cosigner-sa@${project}.iam.gserviceaccount.com"
namespace="${PROJECT_NAME}-cosigner-monitoring"
service="${PROJECT_NAME}-${merchant}-cosigner"
service_name="projects/${project}/locations/${region}/namespaces/${namespace}/services/${service}"
endpoint_name="${service_name}/endpoints/vm"
firewall="${service}-health"
check_display="${service}-cosigner-health"
policy_display="${PROJECT_NAME}-${merchant}-cosigner-health-failure"
# 查詢指定 VM 的內部 IP；不讀取 VM 內容。
ip="$(gcloud compute instances describe "$vm" --project="$project" --zone="$VM_ZONE" --format='value(networkInterfaces[0].networkIP)')"
[[ -n "$ip" ]] || { printf 'VM private IP is missing\n' >&2; exit 1; }
# 查詢專案編號，供 Service Directory 私有網路參照使用。
number="$(gcloud projects describe "$project" --project="$project" --format='value(projectNumber)')"
[[ "$number" =~ ^[0-9]+$ ]] || { printf 'Invalid project number\n' >&2; exit 1; }
network="projects/${number}/locations/global/networks/${NETWORK_NAME}"
# 查詢 namespace 內服務清單，以辨識指定商戶的服務。
services="$(gcloud service-directory services list --project="$project" --location="$region" --namespace="$namespace" --filter="name=${service_name}" --format='value(name)')"
service_exists=false; endpoint_exists=false
if grep -Fxq "$service_name" <<<"$services"; then
  service_exists=true
  # 查詢指定服務的 endpoints，不讀取其他商戶。
  endpoints="$(gcloud service-directory endpoints list --project="$project" --location="$region" --namespace="$namespace" --service="$service" --filter="name=${endpoint_name}" --format='value(name)')"
  if grep -Fxq "$endpoint_name" <<<"$endpoints"; then endpoint_exists=true; fi
fi
# 查詢專案防火牆名稱，辨識指定商戶規則。
firewalls="$(gcloud compute firewall-rules list --project="$project" --filter="name=${firewall}" --format='value(name)')"
checks="$(monitoring_api_list "$project" uptimeCheckConfigs "$check_display")"
policies="$(monitoring_api_list "$project" alertPolicies "$policy_display")"
checks="$(jq -ce --arg name "$check_display" '[.[] | select(.displayName == $name)] | if length <= 1 then . else error("duplicate uptime check") end' <<<"$checks")"
policies="$(jq -ce --arg name "$policy_display" '[.[] | select(.displayName == $name)] | if length <= 1 then . else error("duplicate alert policy") end' <<<"$policies")"
if [[ "$(jq length <<<"$policies")" == 0 ]]; then
  summary="$(alert_summary co-signer "$merchant")"
fi
uptime_payload="$(bash "${MONITOR_DIR}/lib/monitoring-payloads.sh" uptime "$project" "$region" "$namespace" "$service")"
if grep -Fxq "$firewall" <<<"$firewalls"; then
  # 更新既有防火牆必要欄位；不刪除規則或修改其他規則。
  gcloud compute firewall-rules update "$firewall" --project="$project" --source-ranges=35.199.192.0/19 --allow=tcp:9999 --target-service-accounts="$account"
else
  # 限定服務帳戶開放私人檢查來源到 TCP 9999。
  gcloud compute firewall-rules create "$firewall" --project="$project" --network="$NETWORK_NAME" --direction=INGRESS --priority=1000 --source-ranges=35.199.192.0/19 --allow=tcp:9999 --target-service-accounts="$account"
fi
if [[ "$service_exists" == false ]]; then
  # 建立指定商戶的 Service Directory service。
  gcloud service-directory services create "$service" --project="$project" --location="$region" --namespace="$namespace"
fi
if [[ "$endpoint_exists" == false ]]; then
  # 綁定商戶 VM 的私有 IP、port 與指定 VPC 網路。
  gcloud service-directory endpoints create vm --project="$project" --location="$region" --namespace="$namespace" --service="$service" --address="$ip" --port=9999 --network="$network"
else
  # 更新 IP 與 port；gcloud 不支援更新 network，不刪除重建。
  gcloud service-directory endpoints update vm --project="$project" --location="$region" --namespace="$namespace" --service="$service" --address="$ip" --port=9999
  printf '既有 endpoint 的 network 無法更新，保留原綁定。\n' >&2
fi
if [[ "$(jq length <<<"$checks")" == 0 ]]; then
  # 建立私人 uptime check；Google 管理的 Monitoring agent 可能需要 Service Directory 權限。
  check="$(monitoring_api_create_private_uptime "$project" "$number" "$uptime_payload")"
else
  check="$(jq -c '.[0]' <<<"$checks")"
  check_name="$(jq -er '.name' <<<"$check")"
  check_id="${check_name##*/}"
  [[ "$check_id" =~ ^[A-Za-z0-9_-]+$ ]] || { printf 'Invalid uptime check ID\n' >&2; exit 1; }
  patch="$(jq -c '{httpCheck,contentMatchers,period,timeout} | .httpCheck += {body:"",contentType:"TYPE_UNSPECIFIED",customContentType:""}' <<<"$uptime_payload")"
  # 更新檢查條件並清除不適用 GET 的 POST 內容，保留目標、headers 和 port。
  _monitoring_api_send PATCH "https://monitoring.googleapis.com/v3/projects/${project}/uptimeCheckConfigs/${check_id}?updateMask=httpCheck.path,httpCheck.requestMethod,httpCheck.acceptedResponseStatusCodes,httpCheck.body,httpCheck.contentType,httpCheck.customContentType,contentMatchers,period,timeout" "$patch" '' private >/dev/null
  printf '既有 uptime check 的目標不變，請確認指向 %s。\n' "$service_name" >&2
fi
check_name="$(jq -er '.name' <<<"$check")"
check_id="${check_name##*/}"
[[ "$check_id" =~ ^[A-Za-z0-9_-]+$ ]] || { printf 'Invalid uptime check ID\n' >&2; exit 1; }
policy_payload="$(bash "${MONITOR_DIR}/lib/monitoring-payloads.sh" alert "$project" "${PROJECT_NAME}-${merchant}" "$check_id" "$region" "$namespace" "$service")"
if [[ "$(jq length <<<"$policies")" == 0 ]]; then
  policy_payload="$(jq -c --arg summary "$summary" '.documentation = {content:$summary,mimeType:"text/markdown"}' <<<"$policy_payload")"
  # 建立商戶專屬健康檢查告警條件。
  monitoring_api_request POST "$project" alertPolicies "$policy_payload" >/dev/null
else
  policy="$(jq -c '.[0]' <<<"$policies")"
  policy_id="$(jq -er '.name | split("/") | last' <<<"$policy")"
  # 只替換同名受管理條件，保留其 ID、其他條件和政策 userLabels。
  policy_payload="$(jq -c --argjson old "$policy" --arg name "$policy_display" '
    [.conditions[0]] as $new |
    [($old.conditions // []) | to_entries[] | select(.value.displayName == $name) | .key] as $indices |
    if ($indices | length) > 1 then error("duplicate managed condition") else . end |
    .name = $old.name |
    .conditions = (($old.conditions // []) | if ($indices | length) == 1 then .[$indices[0]] = ($new[0] + (if .[$indices[0]].name then {name: .[$indices[0]].name} else {} end)) else . + $new end)
  ' <<<"$policy_payload")"
  monitoring_patch_alert_policy "$project" "$policy_id" "$policy_payload" >/dev/null
fi
printf 'Merchant monitoring configured: %s\n' "$merchant"
