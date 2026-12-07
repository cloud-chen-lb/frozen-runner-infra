#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "${dir}"' EXIT
mkdir -p "${dir}/03_co-signer/scripts/env" "${dir}/03_co-signer/scripts/lib" "${dir}/01_share-resources/scripts/lib"
cp "${ROOT_DIR}/03_co-signer/scripts/12_setup-merchant-monitoring.sh" "${ROOT_DIR}/03_co-signer/scripts/00_env.sh" "${dir}/03_co-signer/scripts/"
cp "${ROOT_DIR}/03_co-signer/scripts/lib/monitoring-payloads.sh" "${dir}/03_co-signer/scripts/lib/"
cp "${ROOT_DIR}"/01_share-resources/scripts/lib/{monitoring-api.sh,monitoring-prerequisites.sh} "${dir}/01_share-resources/scripts/lib/"
printf 'NETWORK_NAME=frozen-runner-vpc\nMONITORING_SLACK_CHANNEL=projects/example-project/notificationChannels/123\n' >"${dir}/module.sh"
printf 'source "$GLOBAL_ENV_FILE"\nsource "$MODULE_ENV_FILE"\n' >"${dir}/03_co-signer/scripts/00_env.sh"
cat >"${dir}/global.sh" <<'EOF'
PROJECT_NAME=frozen-runner
GOOGLE_PROJECT_ID=example-project
GOOGLE_PROJECT_REGION=asia-northeast1
EXEC_IAM_ACCOUNT=operator@example.invalid
EOF
printf '\nMONITORING_SLACK_CHANNEL="projects/example-project/notificationChannels/123"\n' >>"${dir}/module.sh"
printf 'MONITORING_TELEGRAM_CHANNEL=projects/example-project/notificationChannels/456\nMONITORING_TELEGRAM_TOPIC=projects/example-project/topics/telegram\n' >>"${dir}/module.sh"
printf 'VM_ZONE=asia-northeast1-a\n' >"${dir}/03_co-signer/scripts/env/env-merchant-test.sh"
cat >"${dir}/gcloud" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_LOG}"
case "$1 $2 $3" in
  'auth print-access-token ') [[ "${AUTH_FAIL:-0}" == 0 ]] || exit 1; printf 'fake-token-123\n' ;;
  'compute instances describe')
    case "$*" in
      *networkIP*) printf '10.40.0.2\n' ;;
      *serviceAccounts*) printf 'test-cosigner-sa@example-project.iam.gserviceaccount.com\n' ;;
      *) printf 'https://www.googleapis.com/compute/v1/projects/example-project/global/networks/frozen-runner-vpc\n' ;;
    esac ;;
  'projects describe example-project') printf '123456\n' ;;
  'service-directory services list') : ;;
  'service-directory services create'|'service-directory endpoints create') : ;;
  'compute firewall-rules list')
    [[ "${MODE}" != failure ]] || exit 1
    [[ "${MODE}" == absent ]] || printf 'frozen-runner-test-cosigner-health\n' ;;
  'compute firewall-rules describe') [[ "${MODE}" != describe_failure ]] || exit 1; printf '%s\n' "${FIREWALL_JSON}" ;;
  'compute firewall-rules create') : ;;
  *) printf 'unexpected command: %s\n' "$*" >&2; exit 1 ;;
esac
EOF
cat >"${dir}/curl" <<'EOF'
#!/usr/bin/env bash
IFS= read -r header
[[ "${header}" == 'Authorization: Bearer fake-token-123' ]] || exit 1
if [[ "${!#}" == https://pubsub.googleapis.com/v1/projects/example-project/topics/telegram ]]; then printf '{"name":"projects/example-project/topics/telegram"}\n200'; exit 0; fi
printf '%s\n' "$*" >>"${MOCK_LOG}"
if [[ "$*" == *'--request GET'*notificationChannels/456* ]]; then
  printf '{"name":"projects/example-project/notificationChannels/456","type":"pubsub","enabled":true,"labels":{"topic":"projects/example-project/topics/telegram"}}\n200'
elif [[ "$*" == *'--request GET'*notificationChannels* ]]; then
  printf '{"name":"projects/example-project/notificationChannels/123","type":"slack","enabled":true}\n200'
elif [[ "$*" == *'--request POST'*alertPolicies* ]]; then
  prev=''; data=''
  for arg in "$@"; do if [[ "$prev" == --data-binary ]]; then data="$arg"; break; fi; prev="$arg"; done
  [[ -n "$data" ]] || exit 1
  jq -c '. + {name:"projects/123456/alertPolicies/456"} | .conditions[0].name="projects/123456/alertPolicies/456/conditions/789"' <<<"$data"
  printf '200'
elif [[ "$*" == *'--request POST'* ]]; then
  prev=''; data=''; for arg in "$@"; do if [[ "$prev" == --data-binary ]]; then data="$arg"; break; fi; prev="$arg"; done
  jq -c --arg name "${POST_NAME:-projects/example-project/uptimeCheckConfigs/check-123}" '. + {name:$name}' <<<"$data"; printf '200'
elif [[ "$*" == *alertPolicies* ]]; then
  printf '{}\n200'
else
  body='{}'
  if [[ "${BAD_SECOND:-0}" == 1 ]]; then
    body='{"uptimeCheckConfigs":[],"nextPageToken":"second"}'
    if [[ "$*" == *pageToken=second* ]]; then body='{"error":{"status":"PERMISSION_DENIED"}}'; fi
  fi
  printf '%s\n200' "${CHECK_LIST:-${body}}"
fi
EOF
chmod +x "${dir}/curl"
chmod +x "${dir}/gcloud"
cat >"${dir}/grep" <<'EOF'
#!/usr/bin/env bash
if [[ "${MODE:-}" == grep_failure && "$*" == *frozen-runner-test-cosigner-health* ]]; then exit 2; fi
if [[ "${CHECK_GREP_FAILURE:-}" == 1 && "$*" == *'(firewall-rules|services|endpoints) create'* ]]; then exit 2; fi
if [[ "${CHECK_POST_GREP_FAILURE:-}" == 1 && "$*" == *'--request POST'* ]]; then exit 2; fi
exec /usr/bin/grep "$@"
EOF
chmod +x "${dir}/grep"
export JQ_REAL="$(command -v jq)"
cat >"${dir}/jq" <<'EOF'
#!/usr/bin/env bash
if [[ "${ENCODE_FAULT:-}" == 1 && "$*" == '-sRr @uri' ]]; then exit 42; fi
exec "${JQ_REAL}" "$@"
EOF
chmod +x "${dir}/jq"
printf '#!/usr/bin/env bash\nprintf "Unexpected Python invocation\n" >&2\nexit 99\n' >"${dir}/python3"
chmod +x "${dir}/python3"
export MOCK_LOG="${dir}/calls" PATH="${dir}:${PATH}" GLOBAL_ENV_FILE="${dir}/global.sh" MODULE_ENV_FILE="${dir}/module.sh" SHARED_MONITORING_ENV_FILE="${dir}/module.sh"
export FIREWALL_JSON='{"network":"https://www.googleapis.com/compute/v1/projects/example-project/global/networks/frozen-runner-vpc","direction":"INGRESS","priority":1000,"disabled":false,"sourceRanges":["35.199.192.0/19"],"targetServiceAccounts":["test-cosigner-sa@example-project.iam.gserviceaccount.com"],"allowed":[{"IPProtocol":"tcp","ports":["9999"]}]}'
run() {
  local status=0
  MODE="$1" bash "${dir}/03_co-signer/scripts/12_setup-merchant-monitoring.sh" test >"${dir}/out" 2>&1 || status=$?
  if [[ "${status}" != "${2:-1}" ]]; then
    printf 'Unexpected merchant script exit: %s (expected %s)\n' "${status}" "${2:-1}" >&2
    cat "${dir}/out" >&2
    return 1
  fi
}
no_writes() {
  local status
  if [[ ! -f "${MOCK_LOG}" || ! -r "${MOCK_LOG}" ]]; then
    printf 'Cannot read call log\n' >&2; return 1
  fi
  if grep -Eq '(firewall-rules|services|endpoints) create' "${MOCK_LOG}"; then
    printf 'Unexpected resource creation\n' >&2; return 1
  else
    status=$?
    if [[ "${status}" != 1 ]]; then
      printf 'Cannot search call log\n' >&2; return 1
    fi
  fi
}
no_post() {
  local status
  if [[ ! -f "${MOCK_LOG}" || ! -r "${MOCK_LOG}" ]]; then
    printf 'Cannot read call log\n' >&2; return 1
  fi
  if grep -Fq -- '--request POST' "${MOCK_LOG}"; then
    printf 'Unexpected POST\n' >&2; return 1
  else
    status=$?
    if [[ "${status}" != 1 ]]; then printf 'Cannot search call log for POST\n' >&2; return 1; fi
  fi
}
if (MOCK_LOG="${dir}/missing-log"; no_post) 2>/dev/null; then printf 'no_post accepted a missing log\n' >&2; exit 1; fi
: >"${MOCK_LOG}"
if (CHECK_POST_GREP_FAILURE=1; export CHECK_POST_GREP_FAILURE; no_post) 2>/dev/null; then printf 'no_post accepted a grep error\n' >&2; exit 1; fi
printf '%s\n' '--request POST' >"${MOCK_LOG}"
if (no_post) 2>/dev/null; then printf 'no_post accepted a POST\n' >&2; exit 1; fi
if (MOCK_LOG="${dir}/missing-log"; no_writes) 2>/dev/null; then
  printf 'no_writes accepted an unreadable log\n' >&2; exit 1
fi
: >"${MOCK_LOG}"
if (CHECK_GREP_FAILURE=1; export CHECK_GREP_FAILURE; no_writes) 2>/dev/null; then
  printf 'no_writes accepted a grep error\n' >&2; exit 1
fi
printf 'service-directory services create example\n' >"${MOCK_LOG}"
if (no_writes) 2>/dev/null; then
  printf 'no_writes accepted resource creation\n' >&2; exit 1
fi
cp "${dir}/03_co-signer/scripts/12_setup-merchant-monitoring.sh" "${dir}/merchant-original"
printf '#!/usr/bin/env bash\nexit 2\n' >"${dir}/03_co-signer/scripts/12_setup-merchant-monitoring.sh"
if (run absent) 2>/dev/null; then
  printf 'run accepted an unexpected failure exit\n' >&2; exit 1
fi
cp "${dir}/merchant-original" "${dir}/03_co-signer/scripts/12_setup-merchant-monitoring.sh"
: >"${MOCK_LOG}"
AUTH_FAIL=1 run absent
grep -Fq '查詢 MONITORING_SLACK_CHANNEL 失敗' "${dir}/out" || { printf 'Missing preflight auth failure\n' >&2; exit 1; }
no_writes
: >"${MOCK_LOG}"
BAD_SECOND=1 run absent
grep -Fq 'Cannot list uptime checks' "${dir}/out" || { printf 'FAIL: bad second page accepted\n' >&2; exit 1; }
no_writes
no_post
: >"${MOCK_LOG}"
BAD_SECOND=1 ENCODE_FAULT=1 run absent
grep -Fq 'Cannot list uptime checks' "${dir}/out" || { printf 'FAIL: token encoding failure ignored\n' >&2; exit 1; }
no_writes
no_post
if grep -Fq 'pageToken=' "${MOCK_LOG}"; then
  printf 'FAIL: second GET after encoding failure\n' >&2; exit 1
else
  status=$?
  [[ "${status}" == 1 ]] || { printf 'Cannot search call log for page token\n' >&2; exit 1; }
fi
: >"${MOCK_LOG}"
run absent 0
grep -Fq -- '--request POST' "${MOCK_LOG}" || { printf 'Missing uptime check creation\n' >&2; exit 1; }
grep -Fq 'Merchant monitoring configured' "${dir}/out" || { printf 'Missing completed policy\n' >&2; exit 1; }
grep -Fq 'compute firewall-rules create frozen-runner-test-cosigner-health' "${MOCK_LOG}"
grep -Fq -- '--source-ranges=35.199.192.0/19' "${MOCK_LOG}"
grep -Fq -- '--allow=tcp:9999' "${MOCK_LOG}"
grep -Fq -- '--target-service-accounts=test-cosigner-sa@example-project.iam.gserviceaccount.com' "${MOCK_LOG}"
grep -Fq -- '--priority=1000' "${MOCK_LOG}" || { printf 'Missing explicit firewall priority\n' >&2; exit 1; }
expected="$(bash "${dir}/03_co-signer/scripts/lib/monitoring-payloads.sh" uptime example-project asia-northeast1 frozen-runner-cosigner-monitoring frozen-runner-test-cosigner)"
check="$(jq -c '. + {name:"projects/example-project/uptimeCheckConfigs/check-123"}' <<<"${expected}")"
export CHECK_LIST="$(jq -cn --argjson check "${check}" '{uptimeCheckConfigs:[$check]}')"
: >"${MOCK_LOG}"
run existing 0
grep -Fq 'Merchant monitoring configured' "${dir}/out"
export CHECK_LIST="$(jq -cn --argjson check "${check}" '{uptimeCheckConfigs:[$check,$check]}')"
: >"${MOCK_LOG}"
run existing
grep -Fq 'Duplicate uptime check' "${dir}/out"
no_post
export CHECK_LIST="$(jq -cn --argjson check "${check}" '{uptimeCheckConfigs:[$check | .timeout="20s"]}')"
: >"${MOCK_LOG}"
run existing
grep -Fq 'Uptime check drift' "${dir}/out"
no_post
unset CHECK_LIST
export CHECK_LIST="$(jq -c -s '{uptimeCheckConfigs:.}' "${ROOT_DIR}/03_co-signer/tests/fixtures/uptime-check-existing.json")"
: >"${MOCK_LOG}"
run existing 0
grep -Fq 'Merchant monitoring configured' "${dir}/out" || { printf 'FAIL: numeric name/defaults rejected\n' >&2; exit 1; }
for change in '.disabled=true' '.httpCheck.useSsl=true' '.httpCheck.authInfo={"username":"bad"}' '.httpCheck.acceptedResponseStatusCodes=[{"statusClass":"STATUS_CLASS_2XX"}]'; do
  export CHECK_LIST="$(jq -c "${change} | {uptimeCheckConfigs:[.]}" "${ROOT_DIR}/03_co-signer/tests/fixtures/uptime-check-existing.json")"
  : >"${MOCK_LOG}"
  run existing
  grep -Fq 'Uptime check drift' "${dir}/out" || { printf 'FAIL: drift accepted\n' >&2; exit 1; }
  no_writes
done
unset CHECK_LIST
export POST_NAME='projects/123456/uptimeCheckConfigs/check-123'
: >"${MOCK_LOG}"
run absent 0
grep -Fq 'Merchant monitoring configured' "${dir}/out" || { printf 'FAIL: numeric created name rejected\n' >&2; exit 1; }
unset POST_NAME
export POST_NAME='projects/999999/uptimeCheckConfigs/check-123'
: >"${MOCK_LOG}"
run absent
grep -Fq 'Invalid uptime check resource name' "${dir}/out" || { printf 'FAIL: wrong project name accepted\n' >&2; exit 1; }
unset POST_NAME
export CHECK_LIST='{"uptimeCheckConfigs":[{"name":"fake-cloud-secret","displayName":"fake-cloud-secret"}]}'
bash -x "${dir}/03_co-signer/scripts/12_setup-merchant-monitoring.sh" test >"${dir}/trace" 2>&1
if grep -Fq 'fake-cloud-secret' "${dir}/trace"; then printf 'FAIL: merchant trace exposed response\n' >&2; exit 1; fi
unset CHECK_LIST
export CHECK_LIST='{"uptimeCheckConfigs":[{}]}'
: >"${MOCK_LOG}"
run existing
grep -Fq 'Invalid uptime check list' "${dir}/out"
no_post
unset CHECK_LIST
: >"${MOCK_LOG}"
run existing 0
if grep -Fq 'compute firewall-rules create' "${MOCK_LOG}"; then
  printf 'Duplicate firewall\n' >&2; exit 1
else
  status=$?
  [[ "${status}" == 1 ]] || { printf 'Cannot search call log\n' >&2; exit 1; }
fi
grep -Fq 'service-directory services create' "${MOCK_LOG}"
: >"${MOCK_LOG}"
original="${FIREWALL_JSON}"
for valid in "$(jq -c 'del(.disabled)' <<<"${original}")" \
  "$(jq -c '. + {denied:[],sourceTags:[],sourceServiceAccounts:[],targetTags:[],destinationRanges:[]}' <<<"${original}")"; do
  FIREWALL_JSON="${valid}"
  : >"${MOCK_LOG}"
  run existing 0
done
for field in network direction priority disabled sourceRanges targetServiceAccounts allowed denied sourceTags sourceServiceAccounts targetTags destinationRanges; do
  FIREWALL_JSON="$(jq -c --arg field "${field}" '
    {network:"wrong", direction:"EGRESS", priority:999, disabled:true,
     sourceRanges:["0.0.0.0/0"], targetServiceAccounts:["wrong@example.invalid"],
     allowed:[{IPProtocol:"tcp",ports:["80"]}], denied:[{IPProtocol:"tcp"}],
     sourceTags:["other"], sourceServiceAccounts:["other@example.invalid"],
     targetTags:["other"], destinationRanges:["10.0.0.0/8"]} as $changes |
    .[$field] = $changes[$field]
  ' <<<"${original}")"
  : >"${MOCK_LOG}"
  run existing
  grep -qi 'firewall.*drift' "${dir}/out" || { printf 'Drift not detected: %s\n' "${field}" >&2; exit 1; }
  no_writes
done
for bad in '' '{' "${original}"$'\n'"${original}" 'null' '[]' \
  "$(jq -c '.disabled=null' <<<"${original}")" \
  "$(jq -c '.disabled=0' <<<"${original}")" \
  "$(jq -c '.denied={}' <<<"${original}")" \
  "$(jq -c '.sourceTags=false' <<<"${original}")"; do
  FIREWALL_JSON="${bad}"
  : >"${MOCK_LOG}"
  run existing
  grep -qi 'firewall.*drift' "${dir}/out" || { printf 'Malformed firewall accepted\n' >&2; exit 1; }
  no_writes
  no_post
done
FIREWALL_JSON="${original}"
: >"${MOCK_LOG}"
run failure
grep -qi 'Cannot list.*firewall' "${dir}/out"
no_writes
: >"${MOCK_LOG}"
run describe_failure
grep -qi 'Cannot read firewall' "${dir}/out"
no_writes
: >"${MOCK_LOG}"
run grep_failure
grep -qi 'Cannot.*firewall' "${dir}/out" || { printf 'Firewall lookup error ignored\n' >&2; exit 1; }
no_writes
