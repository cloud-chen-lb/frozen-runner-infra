#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
GLOBAL_ENV_FILE="${GLOBAL_ENV_FILE:-${SCRIPT_DIR}/../../global-env/env.sh}"
MODULE_ENV_FILE="${MODULE_ENV_FILE:-${SCRIPT_DIR}/env/env.sh}"

for env_file in "$GLOBAL_ENV_FILE" "$MODULE_ENV_FILE"; do
  [[ -f "$env_file" ]] || { printf 'Environment file not found: %s\n' "$env_file" >&2; exit 1; }
done
source "$GLOBAL_ENV_FILE"
source "$MODULE_ENV_FILE"

# Beta Co-Signer 使用既有 default VPC 與 subnet。
NETWORK_NAME="default"
VM_VPC_NETWORK="default"

# Beta 入口與共用設定必須指向相同固定目標，避免預檢與寫入跨專案。
if [[ "${COSIGNER_BETA_TARGET:-}" == 1 ]]; then
  [[ "${PROJECT_NAME:-}" == frozen-runner-beta && "${GOOGLE_PROJECT_ID:-}" == echox-beta &&
    "${GOOGLE_PROJECT_REGION:-}" == asia-east1 ]] || { printf 'Invalid Beta target configuration\n' >&2; exit 1; }
fi

COSIGNER_DB_MODE="${COSIGNER_DB_MODE:-local}"
case "$COSIGNER_DB_MODE" in local|external) ;; *) printf 'Invalid COSIGNER_DB_MODE\n' >&2; exit 1 ;; esac
required_variables=(PROJECT_NAME GOOGLE_PROJECT_ID GOOGLE_PROJECT_REGION EXEC_IAM_ACCOUNT
  ROLE_ID ROLE_TITLE ROLE_DESCRIPTION KMS_KEYRING)
if [[ "$COSIGNER_DB_MODE" == external ]]; then
  required_variables+=(MYSQL_VERSION MYSQL_EDITION MYSQL_CPU MYSQL_MEMORY_MB MYSQL_STORAGE_GB
    MYSQL_NETWORK_NAME MYSQL_INSTANCE_NAME NETWORK_NAME COSIGNER_SUBNET_NAME COSIGNER_SUBNET_CIDR)
fi
for variable in "${required_variables[@]}"; do
  [[ -n "${!variable:-}" ]] || { printf '%s is not configured\n' "$variable" >&2; exit 1; }
done

export COSIGNER_DB_MODE PROJECT_NAME GOOGLE_PROJECT_ID GOOGLE_PROJECT_REGION EXEC_IAM_ACCOUNT
export ROLE_ID ROLE_TITLE ROLE_DESCRIPTION KMS_KEYRING MYSQL_VERSION MYSQL_EDITION
export MYSQL_CPU MYSQL_MEMORY_MB MYSQL_STORAGE_GB MYSQL_NETWORK_NAME MYSQL_INSTANCE_NAME
export NETWORK_NAME COSIGNER_SUBNET_NAME COSIGNER_SUBNET_CIDR
