#!/usr/bin/env bash
# 輸出透過 Cloud SQL Auth Proxy Unix socket 連線的範本，不讀取密碼。
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/../../global-env/env.sh"
: "${PROJECT_NAME:?尚未設定 PROJECT_NAME}"
: "${GOOGLE_PROJECT_ID:?尚未設定 GOOGLE_PROJECT_ID}" "${GOOGLE_PROJECT_REGION:?尚未設定 GOOGLE_PROJECT_REGION}"
source "${SCRIPT_DIR}/env/env.sh"
: "${POSTGRES_INSTANCE_NAME:?尚未設定 POSTGRES_INSTANCE_NAME}"
socket="/cloudsql/${GOOGLE_PROJECT_ID}:${GOOGLE_PROJECT_REGION}:${POSTGRES_INSTANCE_NAME}"
printf 'APP_DATABASE_URL=postgresql://%s:<PASSWORD>@localhost/%s?host=%s\n' \
  "${POSTGRES_APP_USER}" "${POSTGRES_DATABASE_NAME}" "$socket"
printf 'MIGRATION_DATABASE_URL=postgresql://%s:<PASSWORD>@localhost/%s?host=%s\n' \
  "${POSTGRES_MIGRATION_USER}" "${POSTGRES_DATABASE_NAME}" "$socket"
