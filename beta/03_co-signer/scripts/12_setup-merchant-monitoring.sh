#!/usr/bin/env bash
set +x +v
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/00_env.sh"
if (($# < 1 || $# > 2)) || [[ $# == 2 && "$2" != --migrate-telegram ]]; then printf 'Usage: %s <merchant> [--migrate-telegram]\n' "$0" >&2; exit 1; fi
migrate=false
[[ $# != 2 ]] || migrate=true
MERCHANT_SLUG="$1"
[[ "${MERCHANT_SLUG}" =~ ^[a-z][a-z0-9-]{0,30}$ ]] || {
  printf 'A valid merchant slug is required\n' >&2
  exit 1
}
MERCHANT_ENV_FILE="${SCRIPT_DIR}/env/env-merchant-${MERCHANT_SLUG}.sh"
[[ -f "${MERCHANT_ENV_FILE}" ]] || {
  printf 'Merchant environment file not found: %s\n' "${MERCHANT_ENV_FILE}" >&2
  exit 1
}
source "${MERCHANT_ENV_FILE}"
[[ -n "${VM_ZONE:-}" ]] || { printf 'VM_ZONE is not configured\n' >&2; exit 1; }
VM_NAME="${PROJECT_NAME}-${MERCHANT_SLUG}-cosigner"
VM_PRIVATE_IP="$(gcloud compute instances describe "${VM_NAME}" --project="${GOOGLE_PROJECT_ID}" \
  --zone="${VM_ZONE}" --format='value(networkInterfaces[0].networkIP)')" || {
  printf 'Cannot read merchant VM\n' >&2
  exit 1
}
[[ -n "${VM_PRIVATE_IP}" ]] || { printf 'VM private IP is missing\n' >&2; exit 1; }
[[ "${VM_PRIVATE_IP}" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || { printf 'VM private IP is invalid\n' >&2; exit 1; }
IFS=. read -r -a ip_octets <<<"${VM_PRIVATE_IP}"
for octet in "${ip_octets[@]}"; do
  (( 10#${octet} <= 255 )) || { printf 'VM private IP is invalid\n' >&2; exit 1; }
done
VM_SERVICE_ACCOUNT="$(gcloud compute instances describe "${VM_NAME}" --project="${GOOGLE_PROJECT_ID}" \
  --zone="${VM_ZONE}" --format='value(serviceAccounts[0].email)')" || {
  printf 'Cannot read VM service account\n' >&2
  exit 1
}
[[ "${VM_SERVICE_ACCOUNT}" == "${MERCHANT_SLUG}-cosigner-sa@${GOOGLE_PROJECT_ID}.iam.gserviceaccount.com" ]] || {
  printf 'VM service account does not match\n' >&2
  exit 1
}
VM_NETWORK="$(gcloud compute instances describe "${VM_NAME}" --project="${GOOGLE_PROJECT_ID}" \
  --zone="${VM_ZONE}" --format='value(networkInterfaces[0].network)')" || {
  printf 'Cannot read VM network\n' >&2
  exit 1
}
[[ "${VM_NETWORK}" == "https://www.googleapis.com/compute/v1/projects/${GOOGLE_PROJECT_ID}/global/networks/${NETWORK_NAME}" ]] || {
  printf 'VM network does not match\n' >&2
  exit 1
}
source "${SCRIPT_DIR}/../../01_share-resources/scripts/lib/monitoring-prerequisites.sh"
monitoring_load_shared_settings "${SCRIPT_DIR}/../../01_share-resources/scripts/env/env.sh"
monitoring_require_shared "${GOOGLE_PROJECT_ID}" || exit 1
PROJECT_NUMBER="$(gcloud projects describe "${GOOGLE_PROJECT_ID}" --format='value(projectNumber)')" || {
  printf 'Cannot read project number\n' >&2; exit 1
}
[[ "${PROJECT_NUMBER}" =~ ^[0-9]+$ ]] || { printf 'Invalid project number\n' >&2; exit 1; }
NAMESPACE="${PROJECT_NAME}-cosigner-monitoring"
SERVICE="${VM_NAME}"
SERVICE_NAME="projects/${GOOGLE_PROJECT_ID}/locations/${GOOGLE_PROJECT_REGION}/namespaces/${NAMESPACE}/services/${SERVICE}"
ENDPOINT_NAME="${SERVICE_NAME}/endpoints/vm"
NETWORK_PATH="projects/${PROJECT_NUMBER}/locations/global/networks/${NETWORK_NAME}"
services="$(gcloud service-directory services list --project="${GOOGLE_PROJECT_ID}" \
  --location="${GOOGLE_PROJECT_REGION}" --namespace="${NAMESPACE}" --format='value(name)')" || {
  printf 'Cannot list Service Directory services\n' >&2; exit 1
}
service_exists=false
endpoint_exists=false
if grep -Fxq "${SERVICE_NAME}" <<<"${services}"; then
  service_exists=true
  endpoints="$(gcloud service-directory endpoints list --project="${GOOGLE_PROJECT_ID}" \
    --location="${GOOGLE_PROJECT_REGION}" --namespace="${NAMESPACE}" --service="${SERVICE}" \
    --format='value(name)')" || { printf 'Cannot list Service Directory endpoints\n' >&2; exit 1; }
  if [[ -n "${endpoints}" && "${endpoints}" != "${ENDPOINT_NAME}" ]]; then
    printf 'Service Directory endpoint drift: unexpected endpoint set\n' >&2; exit 1
  fi
  if [[ "${endpoints}" == "${ENDPOINT_NAME}" ]]; then
    endpoint_exists=true
    endpoint="$(gcloud service-directory endpoints describe vm --project="${GOOGLE_PROJECT_ID}" \
      --location="${GOOGLE_PROJECT_REGION}" --namespace="${NAMESPACE}" --service="${SERVICE}" \
      --format='value(address,port,network)')" || { printf 'Cannot read Service Directory endpoint\n' >&2; exit 1; }
    IFS=$'\t' read -r endpoint_ip endpoint_port endpoint_network <<<"${endpoint}"
    [[ "${endpoint_ip}" == "${VM_PRIVATE_IP}" && "${endpoint_port}" == 9999 && "${endpoint_network}" == "${NETWORK_PATH}" ]] || {
      printf 'Service Directory endpoint drift: IP, port or network differs\n' >&2; exit 1
    }
  fi
fi
FIREWALL_NAME="${VM_NAME}-health"
firewalls="$(gcloud compute firewall-rules list --project="${GOOGLE_PROJECT_ID}" --format='value(name)')" || {
  printf 'Cannot list firewall rules\n' >&2; exit 1
}
firewall_exists=false
if grep -Fxq "${FIREWALL_NAME}" <<<"${firewalls}"; then
  firewall_exists=true
else
  grep_status=$?
  if (( grep_status != 1 )); then
    printf 'Cannot search firewall rules\n' >&2; exit 1
  fi
fi
if [[ "${firewall_exists}" == true ]]; then
  firewall="$(gcloud compute firewall-rules describe "${FIREWALL_NAME}" --project="${GOOGLE_PROJECT_ID}" --format=json)" || {
    printf 'Cannot read firewall rule\n' >&2; exit 1
  }
  if ! jq -se --arg network "${VM_NETWORK}" --arg account "${VM_SERVICE_ACCOUNT}" '
    length == 1 and (.[0] | . as $firewall |
      type == "object" and .network == $network and .direction == "INGRESS" and
      .priority == 1000 and ((has("disabled") | not) or .disabled == false) and
      .sourceRanges == ["35.199.192.0/19"] and .targetServiceAccounts == [$account] and
      .allowed == [{"IPProtocol":"tcp", "ports":["9999"]}] and
      all(["denied", "sourceTags", "sourceServiceAccounts", "targetTags", "destinationRanges"][];
        . as $key | ($firewall | has($key) | not) or $firewall[$key] == []))
  ' >/dev/null 2>&1 <<<"${firewall}"; then
    printf 'Firewall rule drift: review manually\n' >&2; exit 1
  fi
fi
uptime_payload="$(bash "${SCRIPT_DIR}/lib/monitoring-payloads.sh" uptime "${GOOGLE_PROJECT_ID}" "${GOOGLE_PROJECT_REGION}" "${NAMESPACE}" "${SERVICE}")"
verify_uptime() {
  printf '%s\n%s\n' "${check}" "${uptime_payload}" | jq -es '
    def normalize: (if .disabled == false then del(.disabled) else . end) | (if .httpCheck.useSsl == false then del(.httpCheck.useSsl) else . end);
    (.[0] | del(.name, .creationRecord, .mutationRecord, .uptimeCheckId) | normalize) == (.[1] | normalize)
  ' >/dev/null || { printf 'Uptime check drift: review manually\n' >&2; return 1; }
}
checks="$(monitoring_api_list "${GOOGLE_PROJECT_ID}" uptimeCheckConfigs)" || { printf 'Cannot list uptime checks\n' >&2; exit 1; }
jq -e 'all(.[]; (.displayName | type == "string" and length > 0) and (.name | type == "string" and length > 0))' >/dev/null <<<"${checks}" || { printf 'Invalid uptime check list\n' >&2; exit 1; }
display_name="$(printf '%s' "${SERVICE}-cosigner-health" | jq -Rs .)"
matches="$(printf '%s\n%s\n' "${checks}" "${display_name}" | jq -sc '.[1] as $name | [.[0][] | select(.displayName == $name)]')"
count="$(jq 'length' <<<"${matches}")"
(( count <= 1 )) || { printf 'Duplicate uptime check display name\n' >&2; exit 1; }
if (( count == 1 )); then
  check="$(jq -c '.[0]' <<<"${matches}")"
  verify_uptime || exit 1
  check_name="$(jq -r '.name // ""' <<<"${check}")"
  check_prefix="projects/${GOOGLE_PROJECT_ID}/uptimeCheckConfigs/"
  [[ "${check_name}" == "${check_prefix}"* ]] || check_prefix="projects/${PROJECT_NUMBER}/uptimeCheckConfigs/"
  CHECK_ID="${check_name#"${check_prefix}"}"
  [[ "${check_name}" == "${check_prefix}"* && "${CHECK_ID}" =~ ^[a-zA-Z0-9_-]+$ ]] || { printf 'Invalid uptime check resource name\n' >&2; exit 1; }
fi
policies="$(monitoring_api_list "${GOOGLE_PROJECT_ID}" alertPolicies)" || { printf 'Cannot list alert policies\n' >&2; exit 1; }
jq -e 'all(.[]; (.displayName | type == "string" and length > 0) and (.name | type == "string" and length > 0))' >/dev/null <<<"${policies}" || { printf 'Invalid alert policy list\n' >&2; exit 1; }
policy_display="$(printf '%s' "${PROJECT_NAME}-${MERCHANT_SLUG}-cosigner-health-failure" | jq -Rs .)"
policy_matches="$(printf '%s\n%s\n' "${policies}" "${policy_display}" | jq -sc '.[1] as $name | [.[0][] | select(.displayName == $name)]')"
policy_count="$(jq length <<<"${policy_matches}")"
(( policy_count <= 1 )) || { printf 'Duplicate alert policy display name\n' >&2; exit 1; }
verify_policy() {
  policy_name="$(jq -r '.name' <<<"${policy}")"
  policy_prefix="projects/${GOOGLE_PROJECT_ID}/alertPolicies/"
  [[ "${policy_name}" == "${policy_prefix}"* ]] || policy_prefix="projects/${PROJECT_NUMBER}/alertPolicies/"
  policy_id="${policy_name#"${policy_prefix}"}"
  [[ "${policy_name}" == "${policy_prefix}"* && "${policy_id}" =~ ^[a-zA-Z0-9_-]+$ ]] || { printf 'Invalid alert policy resource name\n' >&2; exit 1; }
  printf '%s\n%s\n' "${policy}" "${policy_payload}" | jq -es --arg project "${GOOGLE_PROJECT_ID}" --arg number "${PROJECT_NUMBER}" --arg id "${policy_id}" '
    def normalize:
      if (.conditions[0].conditionThreshold | has("trigger") | not) then .conditions[0].conditionThreshold.trigger = {"count":1} else . end
      | if .severity == "SEVERITY_UNSPECIFIED" then del(.severity) else . end
      | if .userLabels == {} then del(.userLabels) else . end
      | .notificationChannels |= (map(if startswith("projects/" + $number + "/notificationChannels/") then sub("^projects/" + $number + "/notificationChannels/"; "projects/" + $project + "/notificationChannels/") else . end) | sort)
      | if .alertStrategy.autoClose == "604800s" then del(.alertStrategy.autoClose) else . end;
    .[0] as $actual |
    ($actual.conditions | type == "array" and length == 1) and
    ($actual.conditions[0].name | type == "string" and (startswith("projects/" + $project + "/alertPolicies/" + $id + "/conditions/") or startswith("projects/" + $number + "/alertPolicies/" + $id + "/conditions/")) and (split("/") | length == 6 and (.[5] | test("^[a-zA-Z0-9_-]+$")))) and
    (($actual | del(.name,.creationRecord,.mutationRecord,.conditions[0].name) | normalize) == (.[1] | normalize))
  ' >/dev/null || { printf 'Alert policy drift: review manually\n' >&2; exit 1; }
}
if (( policy_count == 1 )); then
  (( count == 1 )) || { printf 'Existing alert policy without uptime check: review manually\n' >&2; exit 1; }
  policy="$(jq -c '.[0]' <<<"${policy_matches}")"
  policy_payload="$(bash "${SCRIPT_DIR}/lib/monitoring-payloads.sh" alert "${GOOGLE_PROJECT_ID}" "${PROJECT_NAME}-${MERCHANT_SLUG}" "${CHECK_ID}" "${MONITORING_SLACK_CHANNEL}" "${GOOGLE_PROJECT_REGION}" "${NAMESPACE}" "${SERVICE}" "${MONITORING_TELEGRAM_CHANNEL}")"
  if ! (verify_policy) 2>/dev/null; then
    full_payload="${policy_payload}"
    policy_payload="$(jq -c '.notificationChannels |= .[0:1]' <<<"${full_payload}")"
    verify_policy || exit 1
    [[ "${migrate}" == true ]] || { printf 'Slack-only policy: use --migrate-telegram\n' >&2; exit 1; }
    policy_payload="${full_payload}"
    target_policy_id="${policy_id}"
    patch_payload="$(jq -cn --arg name "projects/${GOOGLE_PROJECT_ID}/alertPolicies/${target_policy_id}" --argjson channels "$(jq -c '.notificationChannels' <<<"${policy_payload}")" '{name:$name,notificationChannels:$channels}')"
    policy="$(monitoring_api_policy PATCH "${GOOGLE_PROJECT_ID}" "${target_policy_id}" "${patch_payload}")" || { printf 'Cannot update alert policy\n' >&2; exit 1; }
    verify_policy || exit 1
    [[ "${policy_id}" == "${target_policy_id}" ]] || { printf 'Unexpected updated policy name\n' >&2; exit 1; }
    policy="$(monitoring_api_policy GET "${GOOGLE_PROJECT_ID}" "${target_policy_id}")" || { printf 'Cannot read back alert policy\n' >&2; exit 1; }
    verify_policy || exit 1
    [[ "${policy_id}" == "${target_policy_id}" ]] || { printf 'Unexpected readback policy name\n' >&2; exit 1; }
  fi
fi
if [[ "${migrate}" == true ]]; then
  (( policy_count == 1 )) || { printf 'Alert policy not found; migration cannot create resources\n' >&2; exit 1; }
  printf 'Telegram migration complete\n'; exit 0
fi
if [[ "${firewall_exists}" == false ]]; then
  gcloud compute firewall-rules create "${FIREWALL_NAME}" --project="${GOOGLE_PROJECT_ID}" \
    --network="${NETWORK_NAME}" --direction=INGRESS --priority=1000 --source-ranges=35.199.192.0/19 \
    --allow=tcp:9999 --target-service-accounts="${VM_SERVICE_ACCOUNT}"
fi
if [[ "${service_exists}" == false ]]; then
  gcloud service-directory services create "${SERVICE}" --project="${GOOGLE_PROJECT_ID}" \
    --location="${GOOGLE_PROJECT_REGION}" --namespace="${NAMESPACE}"
fi
if [[ "${endpoint_exists}" == false ]]; then
  gcloud service-directory endpoints create vm --project="${GOOGLE_PROJECT_ID}" \
    --location="${GOOGLE_PROJECT_REGION}" --namespace="${NAMESPACE}" --service="${SERVICE}" \
    --address="${VM_PRIVATE_IP}" --port=9999 --network="${NETWORK_PATH}"
fi
if (( count == 0 )); then
  check="$(monitoring_api_create_private_uptime "${GOOGLE_PROJECT_ID}" "${PROJECT_NUMBER}" "${uptime_payload}")" || { printf 'Cannot create uptime check\n' >&2; exit 1; }
  verify_uptime || exit 1
fi
check_name="$(jq -r '.name // ""' <<<"${check}")"
check_prefix="projects/${GOOGLE_PROJECT_ID}/uptimeCheckConfigs/"
[[ "${check_name}" == "${check_prefix}"* ]] || check_prefix="projects/${PROJECT_NUMBER}/uptimeCheckConfigs/"
CHECK_ID="${check_name#"${check_prefix}"}"
[[ "${check_name}" == "${check_prefix}"* && "${CHECK_ID}" =~ ^[a-zA-Z0-9_-]+$ ]] || { printf 'Invalid uptime check resource name\n' >&2; exit 1; }
if (( policy_count == 0 )); then
  policy_payload="$(bash "${SCRIPT_DIR}/lib/monitoring-payloads.sh" alert "${GOOGLE_PROJECT_ID}" "${PROJECT_NAME}-${MERCHANT_SLUG}" "${CHECK_ID}" "${MONITORING_SLACK_CHANNEL}" "${GOOGLE_PROJECT_REGION}" "${NAMESPACE}" "${SERVICE}" "${MONITORING_TELEGRAM_CHANNEL}")"
  policy="$(monitoring_api_request POST "${GOOGLE_PROJECT_ID}" alertPolicies "${policy_payload}")" || { printf 'Cannot create alert policy\n' >&2; exit 1; }
  verify_policy
fi
printf 'Merchant monitoring configured\n'
