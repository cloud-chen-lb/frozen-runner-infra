#!/usr/bin/env bash
# 用途：移除 Main App 部署操作員角色對執行帳號的授權。
# 流程：載入 Cloud SQL 環境後移除單一專案 IAM binding；不刪除資料庫、使用者或 role。
# 重要變數：GOOGLE_PROJECT_ID、EXEC_IAM_ACCOUNT、ROLE_ID；移除後 provisioning 腳本將無法操作 Cloud SQL。
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/00_env.sh"
role_prefix=""
IFS='-_' read -r -a role_parts <<< "${PROJECT_NAME}"
for role_part in "${role_parts[@]}"; do
  [[ -n "$role_part" ]] || continue
  role_prefix+="$(printf '%s' "${role_part:0:1}" | tr '[:lower:]' '[:upper:]')${role_part:1}"
done
ROLE_ID="${role_prefix}MainAppProvisioningOperator"
# 從 ${GOOGLE_PROJECT_ID} 移除執行帳號的 Cloud SQL role binding，修改專案 IAM policy。
binding_role="$(gcloud projects get-iam-policy "${GOOGLE_PROJECT_ID}" \
  --flatten="bindings[].members" \
  --filter="bindings.members=user:${EXEC_IAM_ACCOUNT} AND bindings.role=projects/${GOOGLE_PROJECT_ID}/roles/${ROLE_ID}" \
  --format='value(bindings.role)')"
if [[ -n "${binding_role}" ]]; then
  gcloud projects remove-iam-policy-binding "${GOOGLE_PROJECT_ID}" --member="user:${EXEC_IAM_ACCOUNT}" --role="projects/${GOOGLE_PROJECT_ID}/roles/${ROLE_ID}"
fi
