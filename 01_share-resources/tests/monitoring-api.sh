#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "${dir}"' EXIT
export MOCK_DIR="${dir}"
cat >"${dir}/gcloud" <<'EOF'
#!/usr/bin/env bash
[[ "$*" == 'auth print-access-token' ]] || exit 2
if [[ "${CHECK_SSL:-0}" == 1 && "${SSLKEYLOGFILE+x}" == x ]]; then exit 3; fi
[[ "${AUTH_FAIL:-0}" == 0 ]] || exit 1
printf '%s\n' "${TOKEN:-fake-token-123}"
EOF
cat >"${dir}/curl" <<'EOF'
#!/usr/bin/env bash
if [[ "${CHECK_SSL:-0}" == 1 && "${SSLKEYLOGFILE+x}" == x ]]; then exit 3; fi
if [[ "${CHECK_TOKEN:-0}" == 1 ]]; then
  [[ "${token:-}" != 'fake-token-123' && "${_monitoring_api_access_token:-}" != 'fake-token-123' ]] || exit 4
fi
printf '%s\n' "$@" >"${MOCK_DIR}/args"
printf 'call\n' >>"${MOCK_DIR}/curl-calls"
IFS= read -r header
[[ "${header}" == "Authorization: Bearer ${TOKEN:-fake-token-123}" ]] || exit 2
[[ "${CURL_FAIL:-0}" == 0 ]] || { printf 'sensitive-error' >&2; exit 1; }
  body='{"name":"projects/example-project/notificationChannels/123","type":"slack","enabled":true}'
  if [[ "${PAGES:-0}" == 1 ]]; then
    case "$*" in
      *pageToken=second*) body='{"uptimeCheckConfigs":[{"displayName":"two"}]}' ;;
      *) body='{"uptimeCheckConfigs":[{"displayName":"fake-cloud-secret"}],"nextPageToken":"second","totalSize":2}' ;;
    esac
  fi
  if [[ "${PAGES:-0}" == badsecond || "${PAGES:-0}" == cycle ]]; then
    body='{"uptimeCheckConfigs":[{"displayName":"fake-cloud-secret"}],"nextPageToken":"second","totalSize":2}'
    if [[ "$*" == *pageToken=second* && "${PAGES}" == badsecond ]]; then body='{"error":{"message":"fake-cloud-secret"}}'; fi
  fi
  if [[ "${PAGES:-0}" == totals ]]; then
    body='{"uptimeCheckConfigs":[{}],"nextPageToken":"second","totalSize":2}'
    if [[ "$*" == *pageToken=second* ]]; then body='{"uptimeCheckConfigs":[{}],"totalSize":3}'; fi
  fi
  if [[ "${PAGES:-0}" == policy-estimate ]]; then
    body='{"alertPolicies":[{"displayName":"one"}],"nextPageToken":"second","totalSize":100}'
    if [[ "$*" == *pageToken=second* ]]; then body='{"alertPolicies":[{"displayName":"two"}],"totalSize":99}'; fi
  fi
printf '%s\n%s' "${BODY:-${body}}" "${STATUS:-200}"
EOF
chmod +x "${dir}/gcloud" "${dir}/curl"
export JQ_REAL="$(command -v jq)"
cat >"${dir}/jq" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == '-sRr @uri' ]]; then
  case "${ENCODE_FAULT:-}" in fail) exit 42 ;; empty) exit 0 ;; esac
fi
for arg in "$@"; do
  if [[ "${arg}" == *fake-cloud-secret* ]]; then printf 'FAIL: response in jq argv\n' >&2; exit 93; fi
done
exec "${JQ_REAL}" "$@"
EOF
chmod +x "${dir}/jq"
export PATH="${dir}:${PATH}"
api="${ROOT_DIR}/01_share-resources/scripts/lib/monitoring-api.sh"
if [[ ! -f "${api}" ]]; then
  printf 'FAIL: monitoring API transport is missing\n' >&2
  exit 1
fi
source "${api}"
if ! output="$(PAGES=policy-estimate monitoring_api_list example-project alertPolicies)"; then
  printf 'FAIL: estimated alert policy totals rejected\n' >&2; exit 1
fi
[[ "$(jq length <<<"${output}")" == 2 ]]
if BODY='{"error":{"status":"PERMISSION_DENIED"}}' monitoring_api_list example-project uptimeCheckConfigs >"${dir}/out" 2>/dev/null; then
  printf 'FAIL: error envelope accepted\n' >&2; exit 1
fi
if BODY='{"uptimeCheckConfigs":[],"totalSize":1}' monitoring_api_list example-project uptimeCheckConfigs >"${dir}/out" 2>/dev/null; then
  printf 'FAIL: inconsistent totalSize accepted\n' >&2; exit 1
fi
for mode in badsecond cycle totals; do
  if PAGES="${mode}" monitoring_api_list example-project uptimeCheckConfigs >"${dir}/out" 2>"${dir}/err"; then printf 'FAIL: %s accepted\n' "${mode}" >&2; exit 1; fi
  if [[ -s "${dir}/out" ]]; then printf 'FAIL: partial collection output\n' >&2; exit 1; fi
done
PAGES=badsecond bash -x -c 'source "$1"; monitoring_api_list example-project uptimeCheckConfigs' _ "${api}" >"${dir}/out" 2>"${dir}/trace" || :
if grep -Fq 'fake-cloud-secret' "${dir}/trace"; then printf 'FAIL: response leaked to trace\n' >&2; exit 1; fi
if ! output="$(PAGES=1 monitoring_api_list example-project uptimeCheckConfigs)"; then
  printf 'FAIL: paginated collection listing failed\n' >&2; exit 1
fi
[[ "$(jq 'length' <<<"${output}")" == 2 ]]
for fault in fail empty; do
  : >"${dir}/curl-calls"
  if ENCODE_FAULT="${fault}" PAGES=1 monitoring_api_list example-project uptimeCheckConfigs >"${dir}/out" 2>"${dir}/err"; then printf 'FAIL: token encoding %s accepted\n' "${fault}" >&2; exit 1; fi
  if [[ "$(wc -l <"${dir}/curl-calls" | tr -d ' ')" != 1 ]]; then printf 'FAIL: request after token encoding %s\n' "${fault}" >&2; exit 1; fi
  if [[ -s "${dir}/out" ]]; then printf 'FAIL: partial output on token encoding %s\n' "${fault}" >&2; exit 1; fi
done
if BODY='{"uptimeCheckConfigs":{}}' monitoring_api_list example-project uptimeCheckConfigs >/dev/null 2>&1; then
  printf 'FAIL: invalid collection accepted\n' >&2; exit 1
fi
if BODY='{"uptimeCheckConfigs":null}' monitoring_api_list example-project uptimeCheckConfigs >/dev/null 2>&1; then
  printf 'FAIL: null collection accepted\n' >&2; exit 1
fi
output="$(monitoring_api_notification_channel example-project 123)"
[[ "${output}" == *'"enabled":true'* ]]
TOKEN='fake+token/123=' monitoring_api_notification_channel example-project 123 >/dev/null
grep -Fxq 'https://monitoring.googleapis.com/v3/projects/example-project/notificationChannels/123?fields=name,type,enabled' "${dir}/args"
[[ "$(head -n 1 "${dir}/args")" == '-q' ]]
! grep -Eq 'fake-token-123|--location|-L' "${dir}/args"
rm -f "${dir}/args"
if AUTH_FAIL=1 monitoring_api_notification_channel example-project 123 >/dev/null 2>&1; then exit 1; fi
[[ ! -e "${dir}/args" ]]
if TOKEN='bad token' monitoring_api_notification_channel example-project 123 >/dev/null 2>&1; then exit 1; fi
[[ ! -e "${dir}/args" ]]
if monitoring_api_notification_channel example-project '123/../../evil' >/dev/null 2>&1; then exit 1; fi
[[ ! -e "${dir}/args" ]]
if STATUS=403 BODY='sensitive-error' monitoring_api_notification_channel example-project 123 >"${dir}/out" 2>&1; then exit 1; fi
! grep -Fq 'sensitive-error' "${dir}/out"
private='{"checkerType":"VPC_CHECKERS","monitoredResource":{"type":"servicedirectory_service"}}'
if STATUS=403 BODY='{"error":{"status":"PERMISSION_DENIED","message":"Caller check failed; roles/servicedirectory.viewer was already granted to service-123456@gcp-sa-monitoring-notification.iam.gserviceaccount.com"}}' monitoring_api_create_private_uptime example-project 123456 "${private}" >"${dir}/out" 2>&1; then exit 1; fi
if grep -Fq 'roles/servicedirectory' "${dir}/out"; then printf 'FAIL: caller denial misclassified as grant failure\n' >&2; exit 1; fi
if STATUS=403 BODY='{"error":{"status":"PERMISSION_DENIED","message":"Failed to grant servicedirectory role to service-123456@gcp-sa-monitoring-notification.iam.gserviceaccount.com"}}' monitoring_api_create_private_uptime example-project 123456 "${private}" >"${dir}/out" 2>&1; then exit 1; fi
grep -Fq 'roles/servicedirectory.pscAuthorizedService' "${dir}/out"
if STATUS=403 BODY='{"error":{"status":"PERMISSION_DENIED","message":"Failed to grant servicedirectory role to service-999@gcp-sa-monitoring-notification.iam.gserviceaccount.com"}}' monitoring_api_create_private_uptime example-project 123456 "${private}" >"${dir}/out" 2>&1; then exit 1; fi
if grep -Fq 'roles/servicedirectory' "${dir}/out"; then printf 'FAIL: wrong agent guidance\n' >&2; exit 1; fi
for msg in 'servicedirectory permission denied for service-123456@gcp-sa-monitoring-notification.iam.gserviceaccount.com' 'Failed to grant role to service-123456@gcp-sa-monitoring-notification.iam.gserviceaccount.com'; do
  error="$(printf '%s' "${msg}" | jq -Rs '{error:{status:"PERMISSION_DENIED",message:.}}')"
  if STATUS=403 BODY="${error}" monitoring_api_create_private_uptime example-project 123456 "${private}" >"${dir}/out" 2>&1; then exit 1; fi
  if grep -Fq 'roles/servicedirectory' "${dir}/out"; then printf 'FAIL: unconfirmed role grant guidance\n' >&2; exit 1; fi
done
for msg in 'Failed to grant servicedirectory role to service-123456@gcp-sa-monitoring-notification.iam.gserviceaccount.com was not the error' 'Not: Failed to grant servicedirectory role to service-123456@gcp-sa-monitoring-notification.iam.gserviceaccount.com'; do
  error="$(printf '%s' "${msg}" | jq -Rs '{error:{status:"PERMISSION_DENIED",message:.}}')"
  if STATUS=403 BODY="${error}" monitoring_api_create_private_uptime example-project 123456 "${private}" >"${dir}/out" 2>&1; then exit 1; fi
  if grep -Fq 'roles/servicedirectory' "${dir}/out"; then printf 'FAIL: non-anchored grant failure guidance\n' >&2; exit 1; fi
done
if STATUS=403 BODY='{"error":{"status":"PERMISSION_DENIED","message":"Caller lacks monitoring permission"}}' monitoring_api_request POST example-project uptimeCheckConfigs '{}' >"${dir}/out" 2>&1; then exit 1; fi
if grep -Fq 'roles/servicedirectory' "${dir}/out"; then printf 'FAIL: misleading IAM guidance\n' >&2; exit 1; fi
if STATUS=302 monitoring_api_notification_channel example-project 123 >/dev/null 2>&1; then exit 1; fi
if BODY='not-json' monitoring_api_notification_channel example-project 123 >/dev/null 2>&1; then exit 1; fi
if BODY='{} {}' monitoring_api_notification_channel example-project 123 >/dev/null 2>&1; then printf 'FAIL: multiple JSON documents accepted\n' >&2; exit 1; fi
if CURL_FAIL=1 monitoring_api_notification_channel example-project 123 >"${dir}/out" 2>&1; then exit 1; fi
! grep -Fq 'sensitive-error' "${dir}/out"
if monitoring_api_request GET example-project invalid >/dev/null 2>&1; then exit 1; fi
if monitoring_api_request POST example-project uptimeCheckConfigs 'not-json' >/dev/null 2>&1; then exit 1; fi
monitoring_api_request GET example-project uptimeCheckConfigs >/dev/null
grep -Fxq 'https://monitoring.googleapis.com/v3/projects/example-project/uptimeCheckConfigs' "${dir}/args"
monitoring_api_request POST example-project alertPolicies '{"displayName":"example"}' >/dev/null
grep -Fxq 'https://monitoring.googleapis.com/v3/projects/example-project/alertPolicies' "${dir}/args"
grep -Fxq '{"displayName":"example"}' "${dir}/args"
! grep -Fq 'fake-token-123' "${dir}/args"
bash -x -c 'source "$1"; monitoring_api_notification_channel example-project 123 >/dev/null' _ "${api}" 2>"${dir}/trace"
! grep -Fq 'fake-token-123' "${dir}/trace"
if [[ "${REGRESSION:-all}" != ssl ]]; then
  if ! (set -a; export token=placeholder _monitoring_api_access_token=placeholder CHECK_TOKEN=1; monitoring_api_notification_channel example-project 123 >/dev/null); then
    printf 'FAIL: token exported to curl\n' >&2; exit 1
  fi
  if ! (set +a; export _monitoring_api_access_token=placeholder CHECK_TOKEN=1; monitoring_api_notification_channel example-project 123 >/dev/null); then
    printf 'FAIL: inherited export attribute reached curl\n' >&2; exit 1
  fi
fi
if [[ "${REGRESSION:-all}" != token ]]; then
  if ! (export SSLKEYLOGFILE="${dir}/tls-key-log" CHECK_SSL=1; monitoring_api_notification_channel example-project 123 >/dev/null); then
    printf 'FAIL: SSLKEYLOGFILE inherited by external command\n' >&2; exit 1
  fi
fi
