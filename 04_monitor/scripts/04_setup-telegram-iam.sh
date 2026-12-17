#!/usr/bin/env bash
# 設定 正式環境 共用監控部署所需 IAM；不建立資源或讀取秘密。
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/00_env.sh"
project="$GOOGLE_PROJECT_ID"
region="$GOOGLE_PROJECT_REGION"
source "${SCRIPT_DIR}/lib/telegram-build-resources.sh"
telegram_deployment_resource_role
sa="${PROJECT_NAME}-monitor@${project}.iam.gserviceaccount.com"
# 查詢目標服務帳戶是否存在；查詢失敗即停止。
found="$(gcloud iam service-accounts list --project="$project" --filter="email=$sa" --format='value(email)')"
[[ "$found" == "$sa" ]] || { echo '監控服務帳戶不存在，請先執行 03_setup-telegram-service-accounts.sh。' >&2; exit 1; }
# 查詢專案編號，供 Pub/Sub 服務代理使用。
number="$(gcloud projects describe "$project" --project="$project" --format='value(projectNumber)')"
# 查詢共用儲存庫的類型及範圍，不修改其設定。
repo_json="$(gcloud artifacts repositories describe "$build_repo" --project="$project" --location="$region" --format=json)"
jq -e --arg name "projects/$project/locations/$region/repositories/$build_repo" '.name == $name and .format == "DOCKER" and ((.mode // "STANDARD_REPOSITORY") == "STANDARD_REPOSITORY")' <<<"$repo_json" >/dev/null || { echo '共用儲存庫不是指定專案及區域的標準 Docker 儲存庫。' >&2; exit 1; }
# 確認全域 bucket 名稱確實屬於目標專案，再進行授權。
bucket_number="$(gcloud storage buckets describe "gs://$build_bucket" --project="$project" --raw --format='value(projectNumber)')"
[[ "$number" =~ ^[0-9]+$ && "$bucket_number" == "$number" ]] || { echo '無法確認來源 bucket 屬於目標專案。' >&2; exit 1; }
# 授權 Pub/Sub 代理為此監控帳戶產生推播身分權杖。
gcloud iam service-accounts add-iam-policy-binding "$sa" --project="$project" --member="serviceAccount:service-${number}@gcp-sa-pubsub.iam.gserviceaccount.com" --role=roles/iam.serviceAccountTokenCreator --condition=None --quiet >/dev/null
# 授權指定執行者使用此監控帳戶，不擴及其他帳戶。
gcloud iam service-accounts add-iam-policy-binding "$sa" --project="$project" --member="user:${EXEC_IAM_ACCOUNT}" --role=roles/iam.serviceAccountUser --condition=None --quiet >/dev/null
# 只授權共用監控身分讀取指定來源 bucket 的物件。
gcloud storage buckets add-iam-policy-binding "gs://$build_bucket" --project="$project" --member="serviceAccount:$sa" --role=roles/storage.objectViewer --condition=None --quiet >/dev/null
# 只授權共用監控身分寫入指定映像儲存庫。
gcloud artifacts repositories add-iam-policy-binding "$build_repo" --project="$project" --location="$region" --member="serviceAccount:$sa" --role=roles/artifactregistry.writer --condition=None --quiet >/dev/null
# 僅在此儲存庫授權部署者下載映像，不修改其他儲存庫。
gcloud artifacts repositories add-iam-policy-binding "$build_repo" --project="$project" --location="$region" --member="user:${EXEC_IAM_ACCOUNT}" --role="$resource_role" --condition=None --quiet >/dev/null
# 建置日誌寫入使用專案層級角色，不授予日誌讀取權限。
gcloud projects add-iam-policy-binding "$project" --project="$project" --member="serviceAccount:$sa" --role=roles/logging.logWriter --condition=None --quiet >/dev/null
