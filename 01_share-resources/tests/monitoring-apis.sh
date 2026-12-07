#!/usr/bin/env bash
# 以隔離的 mock 驗證監控 API 啟用與重跑行為，不連線 GCP。
set -euo pipefail
ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
temp_dir="$(mktemp -d)"
trap 'rm -rf "${temp_dir}"' EXIT
cat >"${temp_dir}/global.sh" <<'EOF'
PROJECT_NAME=frozen-runner
GOOGLE_PROJECT_ID=test-project
GOOGLE_PROJECT_REGION=asia-east1
EXEC_IAM_ACCOUNT=operator@example.invalid
EOF
cat >"${temp_dir}/module.sh" <<'EOF'
MAIN_APP_SUBNET_CIDR=10.20.0.0/24
COSIGNER_SUBNET_CIDR=10.40.0.0/24
PRIVATE_SERVICES_RANGE_CIDR=10.30.0.0/16
EOF
cat >"${temp_dir}/gcloud" <<'EOF'
#!/usr/bin/env bash
if [[ "$1 $2" == 'services list' ]]; then
  printf '%s\n' "${MOCK_ENABLED:-}"
elif [[ "$1 $2" == 'services enable' ]]; then
  printf '%s\n' "$3" >>"${MOCK_LOG}"
else
  exit 1
fi
EOF
chmod +x "${temp_dir}/gcloud"
export PATH="${temp_dir}:${PATH}" GLOBAL_ENV_FILE="${temp_dir}/global.sh" MODULE_ENV_FILE="${temp_dir}/module.sh" MOCK_LOG="${temp_dir}/calls"
bash "${ROOT_DIR}/01_share-resources/scripts/02_enable-apis.sh"
grep -Fxq monitoring.googleapis.com "${MOCK_LOG}"
grep -Fxq servicedirectory.googleapis.com "${MOCK_LOG}"
grep -Fxq servicenetworking.googleapis.com "${MOCK_LOG}"
grep -Fxq compute.googleapis.com "${MOCK_LOG}"
grep -Fxq pubsub.googleapis.com "${MOCK_LOG}"
grep -Fxq eventarc.googleapis.com "${MOCK_LOG}"
grep -Fxq eventarcpublishing.googleapis.com "${MOCK_LOG}"
MOCK_ENABLED="$(cat "${MOCK_LOG}")"; export MOCK_ENABLED
: >"${MOCK_LOG}"
bash "${ROOT_DIR}/01_share-resources/scripts/02_enable-apis.sh"
[[ ! -s "${MOCK_LOG}" ]]
