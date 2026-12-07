#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/00_env.sh"

if (($# != 1)); then printf 'Usage: %s <merchant>\n' "$0" >&2; exit 1; fi
MERCHANT_SLUG="$1"
[[ "${MERCHANT_SLUG}" =~ ^[a-z][a-z0-9-]{0,30}$ ]] || { printf 'A valid merchant slug is required\n' >&2; exit 1; }
MERCHANT_ENV_FILE="${SCRIPT_DIR}/env/env-merchant-${MERCHANT_SLUG}.sh"
[[ -f "${MERCHANT_ENV_FILE}" ]] || { printf 'Merchant environment file not found: %s\n' "${MERCHANT_ENV_FILE}" >&2; exit 1; }
source "${MERCHANT_ENV_FILE}"

printf 'PAIRING_TOKEN="{PAIRING-TOKEN}"\nCONFIG_MODE="LOCAL_FILE"\nMYSQL_URL=\nMYSQL_USER=\nMYSQL_PASSWORD=\nKMS_TYPE="GCPKMS"\nGOOGLE_PROJECT="%s"\nGOOGLE_REGION="%s"\nGOOGLE_KEYRING="%s"\nGOOGLE_CRYPTO_KEY="%s-%s-cosigner-kms-key"\nCALLBACK_VERSION="v3"\n' \
  "${GOOGLE_PROJECT_ID}" \
  "${GOOGLE_PROJECT_REGION}" "${KMS_KEYRING}" "${PROJECT_NAME}" "${MERCHANT_SLUG}"
