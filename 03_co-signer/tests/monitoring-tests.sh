#!/usr/bin/env bash
set -euo pipefail

SOURCE_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
ROOT_DIR="$(mktemp -d)"
trap 'rm -rf "${ROOT_DIR}"' EXIT
mkdir -p "${ROOT_DIR}/03_co-signer/scripts/env" "${ROOT_DIR}/03_co-signer/scripts/lib" "${ROOT_DIR}/01_share-resources/scripts/lib" "${ROOT_DIR}/bin"
cp "${SOURCE_ROOT}"/03_co-signer/scripts/{11_setup-monitoring-shared.sh,12_setup-merchant-monitoring.sh} "${ROOT_DIR}/03_co-signer/scripts/"
cp "${SOURCE_ROOT}"/03_co-signer/scripts/lib/monitoring-payloads.sh "${ROOT_DIR}/03_co-signer/scripts/lib/"
cp "${SOURCE_ROOT}"/01_share-resources/scripts/lib/{monitoring-api.sh,monitoring-prerequisites.sh} "${ROOT_DIR}/01_share-resources/scripts/lib/"
cat >"${ROOT_DIR}/03_co-signer/scripts/00_env.sh" <<'EOF'
source "${GLOBAL_ENV_FILE}"
source "${MODULE_ENV_FILE:-${SCRIPT_DIR}/env/env.sh}"
export SHARED_MONITORING_ENV_FILE="${MODULE_ENV_FILE:-${SCRIPT_DIR}/env/env.sh}"
EOF
cat >"${ROOT_DIR}/03_co-signer/scripts/env/env.sh" <<'EOF'
NETWORK_NAME=frozen-runner-vpc
MONITORING_SLACK_CHANNEL=""
MONITORING_TELEGRAM_CHANNEL="projects/example-project/notificationChannels/456"
MONITORING_TELEGRAM_TOPIC="projects/example-project/topics/telegram"
EOF
printf 'VM_ZONE=asia-northeast1-a\n' >"${ROOT_DIR}/03_co-signer/scripts/env/env-merchant-x.sh"
printf '#!/usr/bin/env bash\nprintf "unexpected cloud command\\n" >&2\nexit 99\n' >"${ROOT_DIR}/bin/gcloud"
cp "${ROOT_DIR}/bin/gcloud" "${ROOT_DIR}/bin/curl"
chmod +x "${ROOT_DIR}/bin/gcloud" "${ROOT_DIR}/bin/curl"
export PATH="${ROOT_DIR}/bin:${PATH}"
no_matches() {
  local rc
  [[ -f "$2" && -r "$2" ]] || return 1
  if grep -Eq "$1" "$2"; then return 1; else rc=$?; [[ "$rc" == 1 ]]; fi
}

test_shared_api_and_prerequisites() (
  local dir output scenario channel
  dir="$(mktemp -d)"
  trap 'rm -rf "${dir}"' EXIT
  cat >"${dir}/global.sh" <<'EOF'
PROJECT_NAME=frozen-runner
GOOGLE_PROJECT_ID=example-project
GOOGLE_PROJECT_REGION=asia-east1
EXEC_IAM_ACCOUNT=operator@example.invalid
EOF
  cp "${ROOT_DIR}/03_co-signer/scripts/env/env.sh" "${dir}/module.sh"
  cat >"${dir}/gcloud" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_DIR}/calls"
case "$*" in
  'auth print-access-token') printf 'fake-token-123\n' ;;
  'projects describe example-project --format=value(projectNumber)') printf '123456\n' ;;
  'services list --enabled --project=example-project'*)
    [[ "${SCENARIO:-}" != deny ]] || exit 1
    printf '%s\n' compute.googleapis.com monitoring.googleapis.com servicenetworking.googleapis.com
    [[ "${SCENARIO:-}" == missing-api ]] || printf '%s\n' servicedirectory.googleapis.com ;;
  'service-directory namespaces list'*) : ;;
  'service-directory namespaces create'*) : ;;
  *) exit 1 ;;
esac
EOF
  cat >"${dir}/curl" <<'EOF'
#!/usr/bin/env bash
printf 'curl %s\n' "$*" >>"${MOCK_DIR}/calls"
IFS= read -r header
[[ "${header}" == 'Authorization: Bearer fake-token-123' ]] || exit 1
if [[ "${!#}" == https://pubsub.googleapis.com/v1/projects/example-project/topics/telegram ]]; then
  if [[ "${SCENARIO:-}" == topic-missing ]]; then printf '{"error":{"code":404,"status":"NOT_FOUND"}}\n404'; else printf '{"name":"projects/example-project/topics/telegram"}\n200'; fi
  exit 0
fi
if [[ "${SCENARIO:-}" == channel-denied ]]; then printf '{"error":{"code":403,"status":"PERMISSION_DENIED"}}\n403'; exit 0; fi
if [[ "$*" == *notificationChannels/456* ]]; then
  case "${SCENARIO:-}" in
    telegram-type) printf '{"name":"projects/example-project/notificationChannels/456","type":"slack","enabled":true}\n200' ;;
    telegram-owner) printf '{"name":"projects/999999/notificationChannels/456","type":"pubsub","enabled":true}\n200' ;;
    telegram-topic) printf '{"name":"projects/example-project/notificationChannels/456","type":"pubsub","enabled":true,"labels":{"topic":"projects/example-project/topics/wrong"}}\n200' ;;
    *) printf '{"name":"projects/example-project/notificationChannels/456","type":"pubsub","enabled":true,"labels":{"topic":"projects/example-project/topics/telegram"}}\n200' ;;
  esac
  exit 0
fi
case "${SCENARIO:-}" in
  disabled) body='{"name":"projects/example-project/notificationChannels/123","type":"slack","enabled":false}' ;;
  missing-enabled) body='{"name":"projects/example-project/notificationChannels/123","type":"slack"}' ;;
  numeric-name) body='{"name":"projects/123456/notificationChannels/123","type":"slack","enabled":true}' ;;
  foreign-name) body='{"name":"projects/999999/notificationChannels/123","type":"slack","enabled":true}' ;;
  *) body='{"name":"projects/example-project/notificationChannels/123","type":"slack","enabled":true}' ;;
esac
printf '%s\n200' "${body}"
EOF
  chmod +x "${dir}/gcloud" "${dir}/curl"
  export MOCK_DIR="${dir}" PATH="${dir}:${PATH}" GLOBAL_ENV_FILE="${dir}/global.sh" MODULE_ENV_FILE="${dir}/module.sh"
  printf '\nMONITORING_SLACK_CHANNEL="projects/example-project/notificationChannels/123"\n' >>"${dir}/module.sh"
  output="$(bash "${ROOT_DIR}/03_co-signer/scripts/11_setup-monitoring-shared.sh" 2>&1)" || { printf 'FAIL: valid shared setup: %s\n' "${output}" >&2; return 1; }
  grep -Fq 'notificationChannels/123?fields=name,type,enabled' "${dir}/calls"
  for scenario in disabled missing-enabled foreign-name deny missing-api telegram-type telegram-owner telegram-topic channel-denied topic-missing; do
    : >"${dir}/calls"
    if SCENARIO="${scenario}" bash "${ROOT_DIR}/03_co-signer/scripts/11_setup-monitoring-shared.sh" >"${dir}/output" 2>&1; then return 1; fi
    no_matches 'namespaces create|iam-policy|service-identity' "${dir}/calls" || return 1
    if [[ "${scenario}" == channel-denied ]]; then grep -q '無權查詢' "${dir}/output" && ! grep -q '尚未執行' "${dir}/output" || return 1; fi
  done
  SCENARIO=numeric-name bash "${ROOT_DIR}/03_co-signer/scripts/11_setup-monitoring-shared.sh" >/dev/null 2>&1 || return 1
  printf '\nMONITORING_TELEGRAM_CHANNEL=""\n' >>"${dir}/module.sh"
  : >"${dir}/calls"
  if bash "${ROOT_DIR}/03_co-signer/scripts/11_setup-monitoring-shared.sh" >"${dir}/output" 2>&1; then return 1; fi
  no_matches 'namespaces create|--request POST|--request PATCH' "${dir}/calls" || return 1
  printf '\nMONITORING_TELEGRAM_CHANNEL="projects/example-project/notificationChannels/456"\n' >>"${dir}/module.sh"
  printf '\nMONITORING_SLACK_CHANNEL="projects/123456/notificationChannels/123"\n' >>"${dir}/module.sh"
  bash "${ROOT_DIR}/03_co-signer/scripts/11_setup-monitoring-shared.sh" >/dev/null 2>&1 || return 1
  printf '\nMONITORING_SLACK_CHANNEL="projects/999999/notificationChannels/123"\n' >>"${dir}/module.sh"
  : >"${dir}/calls"
  if bash "${ROOT_DIR}/03_co-signer/scripts/11_setup-monitoring-shared.sh" >"${dir}/output" 2>&1; then return 1; fi
  no_matches 'namespaces create' "${dir}/calls" || return 1
  for channel in '' 'projects/other-project/notificationChannels/123' 'projects/example-project/notificationChannels/bad'; do
    cp "${ROOT_DIR}/03_co-signer/scripts/env/env.sh" "${dir}/module.sh"
    printf '\nMONITORING_SLACK_CHANNEL="%s"\n' "${channel}" >>"${dir}/module.sh"
    : >"${dir}/calls"
    if bash "${ROOT_DIR}/03_co-signer/scripts/11_setup-monitoring-shared.sh" >"${dir}/output" 2>&1; then return 1; fi
    [[ ! -s "${dir}/calls" ]] || return 1
  done
)

test_monitoring_settings_are_optional_by_default() {
  (
    PROJECT_NAME=frozen-runner
    source "${ROOT_DIR}/03_co-signer/scripts/env/env.sh"
    [[ "${MONITORING_SLACK_CHANNEL+x}" == x ]]
    [[ -z "${MONITORING_SLACK_CHANNEL}" ]]
  )
}

setup_shared_transport_mocks() {
  mv "${dir}/gcloud" "${dir}/gcloud-original"
  cat >"${dir}/gcloud" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == 'auth print-access-token' ]]; then printf 'fake-token-123\n'; exit 0; fi
exec "$(dirname "$0")/gcloud-original" "$@"
EOF
  cat >"${dir}/curl" <<'EOF'
#!/usr/bin/env bash
IFS= read -r header
if [[ "${!#}" == https://pubsub.googleapis.com/v1/projects/example-project/topics/telegram ]]; then printf '{"name":"projects/example-project/topics/telegram"}\n200'; exit 0; fi
[[ "${header}" == 'Authorization: Bearer fake-token-123' ]] || exit 1
if [[ "$*" == *notificationChannels/456* ]]; then
  printf '{"name":"projects/example-project/notificationChannels/456","type":"pubsub","enabled":true,"labels":{"topic":"projects/example-project/topics/telegram"}}\n200'; exit 0
fi
fields="$("$(dirname "$0")/gcloud-original" beta monitoring channels describe projects/example-project/notificationChannels/123 --project=example-project '--format=value(name,type,enabled)')" || exit 1
IFS=$'\t' read -r name type enabled <<<"${fields}"
jq -n --arg name "${name}" --arg type "${type}" --arg enabled "${enabled}" '{name:$name,type:$type,enabled:($enabled == "True")}'
printf '\n200'
EOF
  chmod +x "${dir}/gcloud" "${dir}/curl"
}

test_shared_setup_rejects_missing_channel_before_gcloud() {
  local dir output
  dir="$(mktemp -d)"
  trap 'rm -rf "${dir}"' RETURN
  cat >"${dir}/global.sh" <<'EOF'
PROJECT_NAME=frozen-runner
GOOGLE_PROJECT_ID=example-project
GOOGLE_PROJECT_REGION=asia-east1
EXEC_IAM_ACCOUNT=operator@example.invalid
EOF
  cat >"${dir}/gcloud" <<EOF
#!/usr/bin/env bash
printf 'called\n' >>"${dir}/calls"
exit 1
EOF
  chmod +x "${dir}/gcloud"
  setup_shared_transport_mocks
  if output="$(PATH="${dir}:${PATH}" GLOBAL_ENV_FILE="${dir}/global.sh" bash "${ROOT_DIR}/03_co-signer/scripts/11_setup-monitoring-shared.sh" 2>&1)"; then
    return 1
  fi
  [[ "${output}" == *MONITORING_SLACK_CHANNEL* ]] || return 1
  [[ ! -e "${dir}/calls" ]]
}

test_shared_setup_rejects_channels_from_other_projects() {
  local dir output channel
  dir="$(mktemp -d)"
  trap 'rm -rf "${dir}"' RETURN
  cat >"${dir}/global.sh" <<'EOF'
PROJECT_NAME=frozen-runner
GOOGLE_PROJECT_ID=example-project
GOOGLE_PROJECT_REGION=asia-east1
EXEC_IAM_ACCOUNT=operator@example.invalid
EOF
  cat >"${dir}/gcloud" <<'EOF'
#!/usr/bin/env bash
printf 'unexpected gcloud call\n' >&2
exit 1
EOF
  chmod +x "${dir}/gcloud"
  setup_shared_transport_mocks
  for channel in projects/exampleXproject/notificationChannels/123 projects/other/notificationChannels/123 projects/example-project/notificationChannels/not-a-number; do
    cp "${ROOT_DIR}/03_co-signer/scripts/env/env.sh" "${dir}/module.sh"
    printf '\nMONITORING_SLACK_CHANNEL="%s"\n' "${channel}" >>"${dir}/module.sh"
    if output="$(PATH="${dir}:${PATH}" GLOBAL_ENV_FILE="${dir}/global.sh" MODULE_ENV_FILE="${dir}/module.sh" bash "${ROOT_DIR}/03_co-signer/scripts/11_setup-monitoring-shared.sh" 2>&1)"; then
      return 1
    fi
    [[ "${output}" == *'MONITORING_SLACK_CHANNEL is missing or invalid'* ]] || return 1
  done
}

test_shared_setup_rejects_non_slack_channel() {
  local dir output
  dir="$(mktemp -d)"
  trap 'rm -rf "${dir}"' RETURN
  cat >"${dir}/global.sh" <<'EOF'
PROJECT_NAME=frozen-runner
GOOGLE_PROJECT_ID=example-project
GOOGLE_PROJECT_REGION=asia-east1
EXEC_IAM_ACCOUNT=operator@example.invalid
EOF
  cp "${ROOT_DIR}/03_co-signer/scripts/env/env.sh" "${dir}/module.sh"
  printf '\nMONITORING_SLACK_CHANNEL="projects/example-project/notificationChannels/123"\n' >>"${dir}/module.sh"
  cat >"${dir}/gcloud" <<'EOF'
#!/usr/bin/env bash
if [[ "$1 $2 $3 $4" == 'beta monitoring channels describe' ]]; then
  printf 'projects/example-project/notificationChannels/123\temail\tTrue\n'
  exit 0
fi
printf 'unexpected gcloud call\n' >&2
exit 1
EOF
  chmod +x "${dir}/gcloud"
  setup_shared_transport_mocks
  if output="$(PATH="${dir}:${PATH}" GLOBAL_ENV_FILE="${dir}/global.sh" MODULE_ENV_FILE="${dir}/module.sh" bash "${ROOT_DIR}/03_co-signer/scripts/11_setup-monitoring-shared.sh" 2>&1)"; then
    return 1
  fi
  [[ "${output}" == *'notification channel must be enabled and of type slack'* ]]
}

test_shared_setup_stops_when_required_api_is_missing() {
  local dir output
  dir="$(mktemp -d)"
  trap 'rm -rf "${dir}"' RETURN
  cat >"${dir}/global.sh" <<'EOF'
PROJECT_NAME=frozen-runner
GOOGLE_PROJECT_ID=example-project
GOOGLE_PROJECT_REGION=asia-east1
EXEC_IAM_ACCOUNT=operator@example.invalid
EOF
  cp "${ROOT_DIR}/03_co-signer/scripts/env/env.sh" "${dir}/module.sh"
  printf '\nMONITORING_SLACK_CHANNEL="projects/example-project/notificationChannels/123"\n' >>"${dir}/module.sh"
  cat >"${dir}/gcloud" <<'EOF'
#!/usr/bin/env bash
case "$1 $2 $3 $4" in
  'beta monitoring channels describe') printf 'projects/example-project/notificationChannels/123\tslack\tTrue\n' ;;
  'services list --enabled --project=example-project') printf 'compute.googleapis.com\nmonitoring.googleapis.com\nservicenetworking.googleapis.com\n' ;;
  *) printf 'unexpected gcloud call\n' >&2; exit 1 ;;
esac
EOF
  chmod +x "${dir}/gcloud"
  setup_shared_transport_mocks
  if output="$(PATH="${dir}:${PATH}" GLOBAL_ENV_FILE="${dir}/global.sh" MODULE_ENV_FILE="${dir}/module.sh" bash "${ROOT_DIR}/03_co-signer/scripts/11_setup-monitoring-shared.sh" 2>&1)"; then
    return 1
  fi
  [[ "${output}" == *'servicedirectory.googleapis.com'* ]]
}

test_shared_setup_stops_when_channel_lookup_fails() {
  local dir output
  dir="$(mktemp -d)"
  trap 'rm -rf "${dir}"' RETURN
  cat >"${dir}/global.sh" <<'EOF'
PROJECT_NAME=frozen-runner
GOOGLE_PROJECT_ID=example-project
GOOGLE_PROJECT_REGION=asia-east1
EXEC_IAM_ACCOUNT=operator@example.invalid
EOF
  cp "${ROOT_DIR}/03_co-signer/scripts/env/env.sh" "${dir}/module.sh"
  printf '\nMONITORING_SLACK_CHANNEL="projects/example-project/notificationChannels/123"\n' >>"${dir}/module.sh"
  cat >"${dir}/gcloud" <<'EOF'
#!/usr/bin/env bash
if [[ "$1 $2 $3 $4" == 'beta monitoring channels describe' ]]; then
  printf 'permission denied\n' >&2
  exit 1
fi
printf 'unexpected gcloud call\n' >&2
exit 2
EOF
  chmod +x "${dir}/gcloud"
  setup_shared_transport_mocks
  if output="$(PATH="${dir}:${PATH}" GLOBAL_ENV_FILE="${dir}/global.sh" MODULE_ENV_FILE="${dir}/module.sh" bash "${ROOT_DIR}/03_co-signer/scripts/11_setup-monitoring-shared.sh" 2>&1)"; then
    return 1
  fi
  [[ "${output}" == *'查詢 MONITORING_SLACK_CHANNEL 失敗'* && "${output}" != *'unexpected gcloud call'* ]]
}

test_namespace_creation_and_rerun() {
  local dir log
  dir="$(mktemp -d)"
  log="${dir}/calls"
  trap 'rm -rf "${dir}"' RETURN
  cat >"${dir}/global.sh" <<'EOF'
PROJECT_NAME=frozen-runner
GOOGLE_PROJECT_ID=example-project
GOOGLE_PROJECT_REGION=asia-east1
EXEC_IAM_ACCOUNT=operator@example.invalid
EOF
  cp "${ROOT_DIR}/03_co-signer/scripts/env/env.sh" "${dir}/module.sh"
  printf '\nMONITORING_SLACK_CHANNEL="projects/example-project/notificationChannels/123"\n' >>"${dir}/module.sh"
  cat >"${dir}/gcloud" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_LOG}"
case "$1 $2 $3 $4" in
  'beta monitoring channels describe') printf 'projects/example-project/notificationChannels/123\tslack\tTrue\n' ;;
  'services list --enabled --project=example-project') printf '%s\n' compute.googleapis.com monitoring.googleapis.com servicedirectory.googleapis.com servicenetworking.googleapis.com ;;
  'service-directory namespaces list --project=example-project') if [[ -n "${MOCK_LIST_FAIL:-}" ]]; then exit 1; fi; [[ -z "${MOCK_EXISTS:-}" ]] || printf '%s\n' projects/example-project/locations/asia-east1/namespaces/frozen-runner-cosigner-monitoring ;;
  'service-directory namespaces create frozen-runner-cosigner-monitoring') exit 0 ;;
  *) printf 'unexpected gcloud call\n' >&2; exit 1 ;;
esac
EOF
  chmod +x "${dir}/gcloud"
  setup_shared_transport_mocks
  export MOCK_LOG="${log}"
  PATH="${dir}:${PATH}" GLOBAL_ENV_FILE="${dir}/global.sh" MODULE_ENV_FILE="${dir}/module.sh" bash "${ROOT_DIR}/03_co-signer/scripts/11_setup-monitoring-shared.sh" >/dev/null 2>&1 || return 1
  grep -Fq 'service-directory namespaces create frozen-runner-cosigner-monitoring' "${log}" || return 1
  no_matches 'iam-policy|service-identity' "${log}" || return 1
  : >"${log}"
  MOCK_EXISTS=1 PATH="${dir}:${PATH}" GLOBAL_ENV_FILE="${dir}/global.sh" MODULE_ENV_FILE="${dir}/module.sh" bash "${ROOT_DIR}/03_co-signer/scripts/11_setup-monitoring-shared.sh" >/dev/null 2>&1 || return 1
  no_matches 'service-directory namespaces create|iam-policy|service-identity' "${log}" || return 1
  : >"${log}"
  if MOCK_LIST_FAIL=1 PATH="${dir}:${PATH}" GLOBAL_ENV_FILE="${dir}/global.sh" MODULE_ENV_FILE="${dir}/module.sh" bash "${ROOT_DIR}/03_co-signer/scripts/11_setup-monitoring-shared.sh" >/dev/null 2>&1; then return 1; fi
  no_matches 'service-directory namespaces create|iam-policy|service-identity' "${log}"
}

test_merchant_setup_rejects_invalid_input_before_gcloud() {
  local dir output arg
  dir="$(mktemp -d)"
  trap 'rm -rf "${dir}"' RETURN
  cat >"${dir}/global.sh" <<'EOF'
PROJECT_NAME=frozen-runner
GOOGLE_PROJECT_ID=example-project
GOOGLE_PROJECT_REGION=asia-east1
EXEC_IAM_ACCOUNT=operator@example.invalid
EOF
  cat >"${dir}/gcloud" <<EOF
#!/usr/bin/env bash
printf 'called\n' >>"${dir}/calls"
exit 1
EOF
  chmod +x "${dir}/gcloud"
  for arg in Bad '../foo' 'abc-INVALID'; do
    if output="$(PATH="${dir}:${PATH}" GLOBAL_ENV_FILE="${dir}/global.sh" bash "${ROOT_DIR}/03_co-signer/scripts/12_setup-merchant-monitoring.sh" "${arg}" 2>&1)"; then return 1; fi
    [[ "${output}" == *'valid merchant slug'* ]] || return 1
    [[ ! -e "${dir}/calls" ]] || return 1
  done
  if output="$(PATH="${dir}:${PATH}" GLOBAL_ENV_FILE="${dir}/global.sh" bash "${ROOT_DIR}/03_co-signer/scripts/12_setup-merchant-monitoring.sh" 2>&1)"; then return 1; fi
  [[ "${output}" == *Usage:* ]] || return 1
  if output="$(PATH="${dir}:${PATH}" GLOBAL_ENV_FILE="${dir}/global.sh" bash "${ROOT_DIR}/03_co-signer/scripts/12_setup-merchant-monitoring.sh" merchantdoesnotexist 2>&1)"; then return 1; fi
  [[ "${output}" == *'Merchant environment file not found'* ]] || return 1
  [[ ! -e "${dir}/calls" ]]
}

test_merchant_setup_rejects_vm_without_private_ip() {
  local dir output
  dir="$(mktemp -d)"
  trap 'rm -rf "${dir}"' RETURN
  cat >"${dir}/global.sh" <<'EOF'
PROJECT_NAME=frozen-runner
GOOGLE_PROJECT_ID=example-project
GOOGLE_PROJECT_REGION=asia-northeast1
EXEC_IAM_ACCOUNT=operator@example.invalid
EOF
  cat >"${dir}/gcloud" <<'EOF'
#!/usr/bin/env bash
if [[ "$1 $2 $3" == 'compute instances describe' ]]; then exit 0; fi
printf 'unexpected gcloud call\n' >&2
exit 1
EOF
  chmod +x "${dir}/gcloud"
  if output="$(PATH="${dir}:${PATH}" GLOBAL_ENV_FILE="${dir}/global.sh" bash "${ROOT_DIR}/03_co-signer/scripts/12_setup-merchant-monitoring.sh" x 2>&1)"; then return 1; fi
  [[ "${output}" == *'VM private IP is missing'* && "${output}" != *'unexpected gcloud call'* ]]
}

test_merchant_setup_rejects_invalid_vm_ip() {
  local dir output ip
  dir="$(mktemp -d)"
  trap 'rm -rf "${dir}"' RETURN
  cat >"${dir}/global.sh" <<'EOF'
PROJECT_NAME=frozen-runner
GOOGLE_PROJECT_ID=example-project
GOOGLE_PROJECT_REGION=asia-northeast1
EXEC_IAM_ACCOUNT=operator@example.invalid
EOF
  cat >"${dir}/gcloud" <<'EOF'
#!/usr/bin/env bash
if [[ "$1 $2 $3" == 'compute instances describe' && "$*" == *networkIP* ]]; then
  printf '%s\n' "${MOCK_IP}"
  exit 0
fi
printf 'unexpected gcloud call\n' >&2
exit 1
EOF
  chmod +x "${dir}/gcloud"
  for ip in 999.1.1.1 10.1.1 '10.0.0.1/24' 10.1.1.256; do
    if output="$(MOCK_IP="${ip}" PATH="${dir}:${PATH}" GLOBAL_ENV_FILE="${dir}/global.sh" bash "${ROOT_DIR}/03_co-signer/scripts/12_setup-merchant-monitoring.sh" x 2>&1)"; then return 1; fi
    [[ "${output}" == *'VM private IP is invalid'* && "${output}" != *'unexpected gcloud call'* ]] || return 1
  done
}

test_merchant_setup_rejects_unexpected_vm_service_account() {
  local dir output
  dir="$(mktemp -d)"
  trap 'rm -rf "${dir}"' RETURN
  cat >"${dir}/global.sh" <<'EOF'
PROJECT_NAME=frozen-runner
GOOGLE_PROJECT_ID=example-project
GOOGLE_PROJECT_REGION=asia-northeast1
EXEC_IAM_ACCOUNT=operator@example.invalid
EOF
  cat >"${dir}/gcloud" <<'EOF'
#!/usr/bin/env bash
if [[ "$1 $2 $3" == 'compute instances describe' ]]; then
  case "$*" in
    *networkIP*) printf '10.40.0.2\n' ;;
    *serviceAccounts*) printf 'wrong@example-project.iam.gserviceaccount.com\n' ;;
    *) exit 1 ;;
  esac
  exit 0
fi
printf 'unexpected gcloud call\n' >&2
exit 1
EOF
  chmod +x "${dir}/gcloud"
  if output="$(PATH="${dir}:${PATH}" GLOBAL_ENV_FILE="${dir}/global.sh" bash "${ROOT_DIR}/03_co-signer/scripts/12_setup-merchant-monitoring.sh" x 2>&1)"; then return 1; fi
  [[ "${output}" == *'VM service account does not match'* && "${output}" != *'unexpected gcloud call'* ]]
}

test_merchant_setup_rejects_unexpected_vm_network() {
  local dir output
  dir="$(mktemp -d)"
  trap 'rm -rf "${dir}"' RETURN
  cat >"${dir}/global.sh" <<'EOF'
PROJECT_NAME=frozen-runner
GOOGLE_PROJECT_ID=example-project
GOOGLE_PROJECT_REGION=asia-northeast1
EXEC_IAM_ACCOUNT=operator@example.invalid
EOF
  cat >"${dir}/gcloud" <<'EOF'
#!/usr/bin/env bash
if [[ "$1 $2 $3" == 'compute instances describe' ]]; then
  case "$*" in
    *networkIP*) printf '10.40.0.2\n' ;;
    *serviceAccounts*) printf 'x-cosigner-sa@example-project.iam.gserviceaccount.com\n' ;;
    *'networkInterfaces[0].network'*) printf 'https://www.googleapis.com/compute/v1/projects/example-project/global/networks/wrong-network\n' ;;
    *) exit 1 ;;
  esac
  exit 0
fi
printf 'unexpected gcloud call\n' >&2
exit 1
EOF
  chmod +x "${dir}/gcloud"
  if output="$(PATH="${dir}:${PATH}" GLOBAL_ENV_FILE="${dir}/global.sh" bash "${ROOT_DIR}/03_co-signer/scripts/12_setup-merchant-monitoring.sh" x 2>&1)"; then return 1; fi
  [[ "${output}" == *'VM network does not match'* && "${output}" != *'unexpected gcloud call'* ]]
}

test_merchant_setup_rejects_missing_slack_channel() {
  local dir output
  dir="$(mktemp -d)"
  trap 'rm -rf "${dir}"' RETURN
  cat >"${dir}/global.sh" <<'EOF'
PROJECT_NAME=frozen-runner
GOOGLE_PROJECT_ID=example-project
GOOGLE_PROJECT_REGION=asia-northeast1
EXEC_IAM_ACCOUNT=operator@example.invalid
EOF
  cat >"${dir}/gcloud" <<'EOF'
#!/usr/bin/env bash
if [[ "$1 $2 $3" == 'compute instances describe' ]]; then
  case "$*" in
    *networkIP*) printf '10.40.0.2\n' ;;
    *serviceAccounts*) printf 'x-cosigner-sa@example-project.iam.gserviceaccount.com\n' ;;
    *'networkInterfaces[0].network'*) printf 'https://www.googleapis.com/compute/v1/projects/example-project/global/networks/frozen-runner-vpc\n' ;;
    *) exit 1 ;;
  esac
  exit 0
fi
printf 'unexpected gcloud call\n' >&2
exit 1
EOF
  chmod +x "${dir}/gcloud"
  if output="$(PATH="${dir}:${PATH}" GLOBAL_ENV_FILE="${dir}/global.sh" bash "${ROOT_DIR}/03_co-signer/scripts/12_setup-merchant-monitoring.sh" x 2>&1)"; then return 1; fi
  [[ "${output}" == *MONITORING_SLACK_CHANNEL* && "${output}" != *'unexpected gcloud call'* ]]
}

test_merchant_endpoint_ip_drift_stops_before_writes() {
  local dir output
  dir="$(mktemp -d)"
  trap 'rm -rf "${dir}"' RETURN
  cat >"${dir}/global.sh" <<'EOF'
PROJECT_NAME=frozen-runner
GOOGLE_PROJECT_ID=example-project
GOOGLE_PROJECT_REGION=asia-northeast1
EXEC_IAM_ACCOUNT=operator@example.invalid
EOF
  cp "${ROOT_DIR}/03_co-signer/scripts/env/env.sh" "${dir}/module.sh"
  printf '\nMONITORING_SLACK_CHANNEL="projects/example-project/notificationChannels/123"\n' >>"${dir}/module.sh"
  cat >"${dir}/gcloud" <<'EOF'
#!/usr/bin/env bash
case "$1 $2 $3" in
  'compute instances describe')
    case "$*" in
      *networkIP*) printf '10.40.0.2\n' ;;
      *serviceAccounts*) printf 'x-cosigner-sa@example-project.iam.gserviceaccount.com\n' ;;
      *'networkInterfaces[0].network'*) printf 'https://www.googleapis.com/compute/v1/projects/example-project/global/networks/frozen-runner-vpc\n' ;;
      *) exit 1 ;;
    esac ;;
  'projects describe example-project') printf '123456\n' ;;
  'auth print-access-token ') printf 'fake-token-123\n' ;;
  'service-directory services list') printf 'projects/example-project/locations/asia-northeast1/namespaces/frozen-runner-cosigner-monitoring/services/frozen-runner-x-cosigner\n' ;;
  'service-directory endpoints list') printf 'projects/example-project/locations/asia-northeast1/namespaces/frozen-runner-cosigner-monitoring/services/frozen-runner-x-cosigner/endpoints/vm\n' ;;
  'service-directory endpoints describe') printf '10.40.0.3\t9999\tprojects/123456/locations/global/networks/frozen-runner-vpc\n' ;;
  *) printf 'unexpected gcloud call\n' >&2; exit 1 ;;
esac
EOF
  chmod +x "${dir}/gcloud"
  cat >"${dir}/curl" <<'EOF'
#!/usr/bin/env bash
IFS= read -r header
if [[ "${!#}" == https://pubsub.googleapis.com/v1/projects/example-project/topics/telegram ]]; then printf '{"name":"projects/example-project/topics/telegram"}\n200'; exit 0; fi
if [[ "$*" == *notificationChannels/456* ]]; then printf '{"name":"projects/example-project/notificationChannels/456","type":"pubsub","enabled":true,"labels":{"topic":"projects/example-project/topics/telegram"}}\n200'; else printf '{"name":"projects/example-project/notificationChannels/123","type":"slack","enabled":true}\n200'; fi
EOF
  chmod +x "${dir}/curl"
  if output="$(PATH="${dir}:${PATH}" GLOBAL_ENV_FILE="${dir}/global.sh" MODULE_ENV_FILE="${dir}/module.sh" bash "${ROOT_DIR}/03_co-signer/scripts/12_setup-merchant-monitoring.sh" x 2>&1)"; then return 1; fi
  [[ "${output}" == *'endpoint drift'* && "${output}" != *'unexpected gcloud call'* ]]
}

test_merchant_service_and_endpoint_are_created() {
  local dir output
  dir="$(mktemp -d)"
  trap 'rm -rf "${dir}"' RETURN
  cat >"${dir}/global.sh" <<'EOF'
PROJECT_NAME=frozen-runner
GOOGLE_PROJECT_ID=example-project
GOOGLE_PROJECT_REGION=asia-northeast1
EXEC_IAM_ACCOUNT=operator@example.invalid
EOF
  cp "${ROOT_DIR}/03_co-signer/scripts/env/env.sh" "${dir}/module.sh"
  printf '\nMONITORING_SLACK_CHANNEL="projects/example-project/notificationChannels/123"\n' >>"${dir}/module.sh"
  cat >"${dir}/gcloud" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_LOG}"
case "$1 $2 $3" in
  'compute instances describe')
    case "$*" in
      *networkIP*) printf '10.40.0.2\n' ;;
      *serviceAccounts*) printf 'x-cosigner-sa@example-project.iam.gserviceaccount.com\n' ;;
      *'networkInterfaces[0].network'*) printf 'https://www.googleapis.com/compute/v1/projects/example-project/global/networks/frozen-runner-vpc\n' ;;
      *) exit 1 ;;
    esac ;;
  'projects describe example-project') printf '123456\n' ;;
  'auth print-access-token ') printf 'fake-token-123\n' ;;
  'service-directory services list') if [[ -n "${MOCK_LIST_FAIL:-}" ]]; then exit 1; fi; if [[ -n "${MOCK_EXISTING:-}" ]]; then printf 'projects/example-project/locations/asia-northeast1/namespaces/frozen-runner-cosigner-monitoring/services/frozen-runner-x-cosigner\n'; fi ;;
  'compute firewall-rules list') : ;;
  'compute firewall-rules create') : ;;
  'service-directory endpoints list') printf 'projects/example-project/locations/asia-northeast1/namespaces/frozen-runner-cosigner-monitoring/services/frozen-runner-x-cosigner/endpoints/vm\n' ;;
  'service-directory endpoints describe') printf '10.40.0.2\t9999\tprojects/123456/locations/global/networks/frozen-runner-vpc\n' ;;
  'service-directory services create'|'service-directory endpoints create') exit 0 ;;
  *) printf 'unexpected gcloud call\n' >&2; exit 1 ;;
esac
EOF
  chmod +x "${dir}/gcloud"
  export MOCK_LOG="${dir}/calls"
  cat >"${dir}/curl" <<'EOF'
#!/usr/bin/env bash
IFS= read -r header
if [[ "${!#}" == https://pubsub.googleapis.com/v1/projects/example-project/topics/telegram ]]; then printf '{"name":"projects/example-project/topics/telegram"}\n200'; exit 0; fi
[[ "${header}" == 'Authorization: Bearer fake-token-123' ]] || exit 1
if [[ "$*" == *'--request GET'*notificationChannels/456* ]]; then printf '{"name":"projects/example-project/notificationChannels/456","type":"pubsub","enabled":true,"labels":{"topic":"projects/example-project/topics/telegram"}}\n200'
elif [[ "$*" == *'--request GET'*notificationChannels* ]]; then printf '{"name":"projects/example-project/notificationChannels/123","type":"slack","enabled":true}\n200'
elif [[ "$*" == *'--request POST'*alertPolicies* ]]; then
  prev=''; data=''
  for arg in "$@"; do if [[ "$prev" == --data-binary ]]; then data="$arg"; break; fi; prev="$arg"; done
  [[ -n "$data" ]] || exit 1
  jq -c '. + {name:"projects/example-project/alertPolicies/123"} | .conditions[0].name="projects/example-project/alertPolicies/123/conditions/456"' <<<"$data"
  printf '200'
elif [[ "$*" == *'--request POST'* ]]; then
  prev=''; data=''; for arg in "$@"; do if [[ "$prev" == --data-binary ]]; then data="$arg"; break; fi; prev="$arg"; done
  jq -c '. + {name:"projects/example-project/uptimeCheckConfigs/check-123"}' <<<"$data"; printf '200'
else printf '{}\n200'; fi
EOF
  chmod +x "${dir}/curl"
  output="$(PATH="${dir}:${PATH}" GLOBAL_ENV_FILE="${dir}/global.sh" MODULE_ENV_FILE="${dir}/module.sh" bash "${ROOT_DIR}/03_co-signer/scripts/12_setup-merchant-monitoring.sh" x 2>&1)" || { printf '%s\n' "${output}" >&2; return 1; }
  [[ "${output}" != *'unexpected gcloud call'* ]] || return 1
  grep -Fq 'service-directory services create frozen-runner-x-cosigner' "${MOCK_LOG}" || return 1
  grep -Fq 'service-directory endpoints create vm' "${MOCK_LOG}" || return 1
  grep -Fq -- '--address=10.40.0.2 --port=9999 --network=projects/123456/locations/global/networks/frozen-runner-vpc' "${MOCK_LOG}" || return 1
  : >"${MOCK_LOG}"
  output="$(MOCK_EXISTING=1 PATH="${dir}:${PATH}" GLOBAL_ENV_FILE="${dir}/global.sh" MODULE_ENV_FILE="${dir}/module.sh" bash "${ROOT_DIR}/03_co-signer/scripts/12_setup-merchant-monitoring.sh" x 2>&1)" || { printf '%s\n' "${output}" >&2; return 1; }
  [[ "${output}" != *'unexpected gcloud call'* ]] || return 1
  no_matches 'service-directory (services|endpoints) create' "${MOCK_LOG}" || return 1
  : >"${MOCK_LOG}"
  if output="$(MOCK_LIST_FAIL=1 PATH="${dir}:${PATH}" GLOBAL_ENV_FILE="${dir}/global.sh" MODULE_ENV_FILE="${dir}/module.sh" bash "${ROOT_DIR}/03_co-signer/scripts/12_setup-merchant-monitoring.sh" x 2>&1)"; then return 1; fi
  [[ "${output}" == *'Cannot list Service Directory services'* ]] || return 1
  no_matches 'service-directory (services|endpoints) create' "${MOCK_LOG}"
}

test_shared_api_and_prerequisites
test_monitoring_settings_are_optional_by_default
test_shared_setup_rejects_missing_channel_before_gcloud
test_shared_setup_rejects_channels_from_other_projects
test_shared_setup_rejects_non_slack_channel
test_shared_setup_stops_when_required_api_is_missing
test_shared_setup_stops_when_channel_lookup_fails
test_namespace_creation_and_rerun
test_merchant_setup_rejects_invalid_input_before_gcloud
test_merchant_setup_rejects_vm_without_private_ip
test_merchant_setup_rejects_invalid_vm_ip
test_merchant_setup_rejects_unexpected_vm_service_account
test_merchant_setup_rejects_unexpected_vm_network
test_merchant_setup_rejects_missing_slack_channel
test_merchant_endpoint_ip_drift_stops_before_writes
test_merchant_service_and_endpoint_are_created
