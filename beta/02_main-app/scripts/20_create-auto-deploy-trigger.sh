#!/usr/bin/env bash
# Beta Main App 的 develop push trigger。推送後先建置 release 映像，再執行與正式站相同的 deploy。
# 只建立缺少的 trigger；不更新或刪除既有資源。
set -euo pipefail
[[ $# == 0 ]] || { printf '不接受參數\n' >&2; exit 2; }
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/../../global-env/env.sh"
: "${PROJECT_NAME:?尚未設定 PROJECT_NAME}" "${GOOGLE_PROJECT_ID:?尚未設定 GOOGLE_PROJECT_ID}"
: "${GOOGLE_PROJECT_REGION:?尚未設定 GOOGLE_PROJECT_REGION}" "${EXEC_IAM_ACCOUNT:?尚未設定 EXEC_IAM_ACCOUNT}"
# 唯讀查詢目前啟用的 gcloud 帳戶，確認是核准的 Beta 執行身分，不變更設定。
accounts="$(gcloud auth list --project="$GOOGLE_PROJECT_ID" --filter='status:ACTIVE' --format=json)"
jq -e --arg account "$EXEC_IAM_ACCOUNT" 'length == 1 and .[0].account == $account' <<<"$accounts" >/dev/null || {
  printf '目前啟用的 gcloud 帳戶與核准的 Beta 執行身分不符\n' >&2
  exit 1
}
name="${PROJECT_NAME}-auto-deploy"

# 唯讀盤點目標 Beta 專案與區域；只有確認沒有同名 trigger 才會寫入。
triggers="$(gcloud builds triggers list --region="$GOOGLE_PROJECT_REGION" --project="$GOOGLE_PROJECT_ID" --format=json)" || { printf 'trigger 盤點失敗\n' >&2; exit 1; }
count="$(jq -er --arg name "$name" 'if type == "array" and all(.[]; (.name | type) == "string") then [.[] | select(.name == $name)] | length else error("無法辨識 trigger 盤點") end' <<<"$triggers")"
if [[ "$count" != 0 ]]; then
  printf 'trigger 已存在，未變更：%s\n' "$name"
  exit 0
fi

source "${SCRIPT_DIR}/env/env.sh"
for variable in CLOUD_BUILD_CONNECTION_NAME CLOUD_BUILD_REPOSITORY_NAME APP_SECRET_MAPPING \
  MIGRATION_SECRET_MAPPING APP_RUNTIME_ENV_VARS APP_VPC_ARGS MIGRATION_VPC_ARGS \
  APP_SERVICE_ACCOUNT_NAME MIGRATION_SERVICE_ACCOUNT_NAME DEPLOY_SERVICE_ACCOUNT_NAME POSTGRES_INSTANCE_NAME; do
  [[ -n "${!variable:-}" ]] || { printf '%s 尚未設定\n' "$variable" >&2; exit 1; }
done
[[ ${#name} -le 64 && ${#DEPLOY_SERVICE_ACCOUNT_NAME} -le 30 ]] || { printf 'trigger 或服務帳戶名稱過長\n' >&2; exit 1; }
repository="projects/${GOOGLE_PROJECT_ID}/locations/${GOOGLE_PROJECT_REGION}/connections/${CLOUD_BUILD_CONNECTION_NAME}/repositories/${CLOUD_BUILD_REPOSITORY_NAME}"
account="projects/${GOOGLE_PROJECT_ID}/serviceAccounts/${DEPLOY_SERVICE_ACCOUNT_NAME}@${GOOGLE_PROJECT_ID}.iam.gserviceaccount.com"
substitution_args="^;^_IMAGE_TAG=;_PROJECT_NAME=${PROJECT_NAME};_REGION=${GOOGLE_PROJECT_REGION};_CLOUD_SQL_INSTANCE=${GOOGLE_PROJECT_ID}:${GOOGLE_PROJECT_REGION}:${POSTGRES_INSTANCE_NAME};_REPOSITORY=${PROJECT_NAME}-container-repository;_APP_IMAGE=${PROJECT_NAME}-app;_MIGRATION_IMAGE=${PROJECT_NAME}-migration;_APP_SERVICE=${PROJECT_NAME}-main-app;_MIGRATION_JOB=${PROJECT_NAME}-db-migration;_DEPLOYER_SERVICE_ACCOUNT=${DEPLOY_SERVICE_ACCOUNT_NAME};_APP_SERVICE_ACCOUNT=${APP_SERVICE_ACCOUNT_NAME};_MIGRATOR_SERVICE_ACCOUNT=${MIGRATION_SERVICE_ACCOUNT_NAME};_APP_VPC_ARGS=${APP_VPC_ARGS};_MIGRATION_VPC_ARGS=${MIGRATION_VPC_ARGS};_APP_SECRET_MAPPING=${APP_SECRET_MAPPING};_MIGRATION_SECRET_MAPPING=${MIGRATION_SECRET_MAPPING};_APP_RUNTIME_ENV_VARS=${APP_RUNTIME_ENV_VARS};_MIGRATION_RUNTIME_ENV_VARS=${MIGRATION_RUNTIME_ENV_VARS};_APP_MIN_INSTANCE=${APP_MIN_INSTANCE};_APP_MAX_INSTANCE=${APP_MAX_INSTANCE};_APP_CPU=${APP_CPU};_APP_MEMORY=${APP_MEMORY};_APP_TIMEOUT=${APP_TIMEOUT};_APP_CONCURRENCY=${APP_CONCURRENCY}"

# 建立 Beta develop push trigger；後續推送會建置映像並部署，可能產生費用。
gcloud builds triggers create github --name="$name" --repository="$repository" --branch-pattern='^develop$' \
  --build-config='cicd/beta/cloudbuild-auto-deploy.yaml' --region="$GOOGLE_PROJECT_REGION" --project="$GOOGLE_PROJECT_ID" \
  --service-account="$account" --description='Beta develop push：建置映像、執行 migration，再部署 Main App。' \
  --substitutions="$substitution_args" --format='value(name)'
