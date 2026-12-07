#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/00_env.sh"
if (($# != 1)); then printf 'Usage: %s <merchant>\n' "$0" >&2; exit 1; fi
MERCHANT_SLUG="$1"
[[ "${MERCHANT_SLUG}" =~ ^[a-z][a-z0-9-]{0,30}$ ]] || { printf 'A valid merchant slug is required\n' >&2; exit 1; }
MERCHANT_ENV_FILE="${MERCHANT_ENV_FILE:-${SCRIPT_DIR}/env/env-merchant-${MERCHANT_SLUG}.sh}"
[[ -f "${MERCHANT_ENV_FILE}" ]] || { printf 'Merchant environment file not found: %s\n' "${MERCHANT_ENV_FILE}" >&2; exit 1; }
source "${MERCHANT_ENV_FILE}"

VM_NAME="${VM_NAME_OVERRIDE:-${PROJECT_NAME}-${MERCHANT_SLUG}-cosigner}"
VM_STATIC_IP_NAME="${VM_NAME}-ip"
VM_SERVICE_ACCOUNT_EMAIL="${MERCHANT_SLUG}-cosigner-sa@${GOOGLE_PROJECT_ID}.iam.gserviceaccount.com"
if [[ "$COSIGNER_DB_MODE" == local ]]; then
  # 唯讀查詢 Beta 區域固定 IP；查詢失敗時不建立資源。
  reserved_ip="$(gcloud compute addresses list --project="${GOOGLE_PROJECT_ID}" \
    --regions="${GOOGLE_PROJECT_REGION}" --filter="name=${VM_STATIC_IP_NAME}" --format='value(name)')"
  if [[ -n "$reserved_ip" ]]; then create_ip=false; else create_ip=true; fi
elif gcloud compute addresses describe "${VM_STATIC_IP_NAME}" --project="${GOOGLE_PROJECT_ID}" \
  --region="${GOOGLE_PROJECT_REGION}" >/dev/null 2>&1; then
  create_ip=false
else
  create_ip=true
fi
if [[ "$create_ip" == true ]]; then
  gcloud compute addresses create "${VM_STATIC_IP_NAME}" --project="${GOOGLE_PROJECT_ID}" \
    --region="${GOOGLE_PROJECT_REGION}" --network-tier=PREMIUM
fi
# 為 Beta 固定 IP 設定 Label，保留其他 Label；不變更 IP 本身。
gcloud compute addresses update "${VM_STATIC_IP_NAME}" --project="${GOOGLE_PROJECT_ID}" \
  --region="${GOOGLE_PROJECT_REGION}" --update-labels="${PROJECT_NAME}=ip"
# 建立 Beta Co-Signer VM 與開機磁碟，執行期間可能產生費用。
gcloud compute instances create "${VM_NAME}" --project="${GOOGLE_PROJECT_ID}" --zone="${VM_ZONE}" \
  --machine-type="${VM_MACHINE_TYPE}" --service-account="${VM_SERVICE_ACCOUNT_EMAIL}" \
  --scopes="https://www.googleapis.com/auth/cloud-platform" --image-family="ubuntu-2404-lts-amd64" \
  --image-project="ubuntu-os-cloud" --labels="${PROJECT_NAME}=vm" \
  --network-interface="address=${VM_STATIC_IP_NAME},network-tier=PREMIUM,stack-type=IPV4_ONLY,subnet=${VM_VPC_NETWORK}" \
  --boot-disk-size=100G
# 唯讀查詢新 VM 的開機磁碟名稱，不讀取磁碟內容。
boot_disk="$(gcloud compute instances describe "${VM_NAME}" --project="${GOOGLE_PROJECT_ID}" \
  --zone="${VM_ZONE}" --format='value(disks[0].source)')"
# 為 Beta 開機磁碟設定 Label，保留其他 Label，不修改磁碟內容。
gcloud compute disks add-labels "${boot_disk##*/}" --project="${GOOGLE_PROJECT_ID}" \
  --zone="${VM_ZONE}" --labels="${PROJECT_NAME}=storage"
