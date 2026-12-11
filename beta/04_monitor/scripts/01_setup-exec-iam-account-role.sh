#!/usr/bin/env bash
# 建立或更新 Beta 監控資源部署角色，並授予 EXEC_IAM_ACCOUNT。
# 執行者須已有管理自訂角色及修改目標專案 IAM 政策的權限。
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/00_env.sh"
project="$GOOGLE_PROJECT_ID"
region="$GOOGLE_PROJECT_REGION"
source "${SCRIPT_DIR}/lib/telegram-build-resources.sh"
telegram_deployment_resource_role
ROLE_ID="$(project_role_prefix)MonitoringResourcesProvisioningOperator"
ROLE_TITLE="${PROJECT_NAME} 監控資源部署操作員"
ROLE_DESCRIPTION="部署 ${PROJECT_NAME} 監控資源所需的權限"
# 專案查詢及使用已啟用的 API：https://docs.cloud.google.com/service-usage/docs/access-control
ROLE_PERMISSIONS="resourcemanager.projects.get,serviceusage.services.get,serviceusage.services.list,serviceusage.services.use"
# 12 要啟用 Service Directory API。此權限無法限單一 API，只能授在專案；99 撤銷本角色時不會停用已啟用的 API。
ROLE_PERMISSIONS+=",serviceusage.services.enable"
# 05：Pub/Sub 資源及 Topic IAM、Secret 中繼資料及 IAM，不讀取或新增 Secret 版本。
# https://docs.cloud.google.com/pubsub/docs/access-control
# https://docs.cloud.google.com/secret-manager/docs/audit-logging
ROLE_PERMISSIONS+=",pubsub.topics.create,pubsub.topics.get,pubsub.topics.list,pubsub.topics.update,pubsub.topics.attachSubscription,pubsub.topics.getIamPolicy,pubsub.topics.setIamPolicy"
ROLE_PERMISSIONS+=",pubsub.subscriptions.create,pubsub.subscriptions.get,pubsub.subscriptions.list,pubsub.subscriptions.update"
ROLE_PERMISSIONS+=",secretmanager.secrets.create,secretmanager.secrets.get,secretmanager.secrets.list,secretmanager.secrets.update,secretmanager.secrets.getIamPolicy,secretmanager.secrets.setIamPolicy"
# 04 要修改服務帳戶 IAM。此權限無法限單一帳戶，只能授在專案；99 撤銷本角色時一併移除。
# https://docs.cloud.google.com/iam/docs/roles-permissions/iam
ROLE_PERMISSIONS+=",iam.serviceAccounts.getIamPolicy,iam.serviceAccounts.setIamPolicy"
# 04 要修改指定儲存庫 IAM。Artifact Registry 不支援 IAM 條件，無法限單一儲存庫，只能授在專案；99 撤銷本角色時一併移除。
# https://docs.cloud.google.com/iam/docs/conditions-resource-attributes
ROLE_PERMISSIONS+=",artifactregistry.repositories.getIamPolicy,artifactregistry.repositories.setIamPolicy"
# 05：提交指定 bucket 的建置來源、部署映像及管理服務 IAM。
# https://docs.cloud.google.com/run/docs/deploying
ROLE_PERMISSIONS+=",run.operations.get,run.services.create,run.services.get,run.services.update,run.services.getIamPolicy,run.services.setIamPolicy"
# 02：列出及建立來源 bucket。這兩項只能授在專案，無法用 bucket 條件限制單一名稱。
# https://docs.cloud.google.com/storage/docs/access-control/iam-gcloud
ROLE_PERMISSIONS+=",artifactregistry.repositories.get,cloudbuild.builds.create,cloudbuild.builds.get,cloudbuild.operations.get,storage.buckets.get,storage.buckets.list,storage.buckets.create,storage.objects.create"
# 05、07、08、09：通知管道、測試告警及健康檢查。https://docs.cloud.google.com/iam/docs/roles-permissions/monitoring
ROLE_PERMISSIONS+=",monitoring.notificationChannels.create,monitoring.notificationChannels.get,monitoring.notificationChannels.list,monitoring.notificationChannels.update"
ROLE_PERMISSIONS+=",monitoring.alertPolicies.create,monitoring.alertPolicies.delete,monitoring.alertPolicies.list,monitoring.alertPolicies.update,monitoring.timeSeries.list"
ROLE_PERMISSIONS+=",monitoring.uptimeCheckConfigs.create,monitoring.uptimeCheckConfigs.get,monitoring.uptimeCheckConfigs.list,monitoring.uptimeCheckConfigs.update"
# 10：列出、讀取、建立及更新共用命名空間，並讀取專案 IAM 政策。
# https://docs.cloud.google.com/service-directory/docs/audit-logging
# https://cloud.google.com/iam/docs/roles-permissions/servicedirectory
# https://docs.cloud.google.com/resource-manager/reference/rest/v3/projects/getIamPolicy
ROLE_PERMISSIONS+=",servicedirectory.namespaces.create,servicedirectory.namespaces.get,servicedirectory.namespaces.list,servicedirectory.namespaces.update,resourcemanager.projects.getIamPolicy"
# 13 要讀取指定 VM、建立或更新商戶健康檢查防火牆，並建立 Service Directory 服務與 endpoint。
# 防火牆名稱依商戶而定，授權時無法限單一規則，只能授在專案；99 撤銷本角色時一併移除。
# https://docs.cloud.google.com/compute/docs/reference/rest/v1/firewalls/insert
ROLE_PERMISSIONS+=",compute.instances.get,compute.firewalls.list,compute.firewalls.get,compute.firewalls.create,compute.firewalls.update,compute.networks.updatePolicy,compute.globalOperations.get"
ROLE_PERMISSIONS+=",servicedirectory.services.list,servicedirectory.services.create,servicedirectory.endpoints.list,servicedirectory.endpoints.create,servicedirectory.endpoints.update,servicedirectory.networks.attach"
# 在任何寫入前查詢全部自訂角色，查詢失敗不得視為角色不存在。
resource_roles="$(gcloud iam roles list --project="$project" --show-deleted --format=json)"
role_state="$(jq -r --arg role "projects/${project}/roles/${ROLE_ID}" '[.[] | select(.name == $role)] | if length == 0 then "absent" elif .[0].deleted == true then "deleted" else "active" end' <<<"$resource_roles")"
if [[ "$role_state" != absent ]]; then
  if [[ "$role_state" == deleted ]]; then
    # 恢復目標專案尚可復原的自訂角色，供下方更新。
    gcloud iam roles undelete "${ROLE_ID}" --project="${GOOGLE_PROJECT_ID}"
  fi
  # 以本腳本的設定更新自訂角色名稱、描述及權限清單。
  gcloud iam roles update "${ROLE_ID}" --project="${GOOGLE_PROJECT_ID}" --title="${ROLE_TITLE}" --description="${ROLE_DESCRIPTION}" --stage="GA" --permissions="${ROLE_PERMISSIONS}"
else
  # 在目標專案建立監控資源自訂角色。
  gcloud iam roles create "${ROLE_ID}" --project="${GOOGLE_PROJECT_ID}" --title="${ROLE_TITLE}" --description="${ROLE_DESCRIPTION}" --stage="GA" --permissions="${ROLE_PERMISSIONS}"
fi
# 修改目標專案 IAM 政策，僅為指定執行帳號新增此角色的無條件授權。
gcloud projects add-iam-policy-binding "${GOOGLE_PROJECT_ID}" --member="user:${EXEC_IAM_ACCOUNT}" --role="projects/${GOOGLE_PROJECT_ID}/roles/${ROLE_ID}" --condition=None
# 13 建立帶網路的 endpoint 時，Service Directory 在 projects/NUMBER/locations/global/networks/NETWORK 檢查 servicedirectory.networks.attach。
# 自訂角色已含此權限，但該資源不能設定 IAM，專案自訂角色不會被這項檢查採用。
# 官方要求在網路所在專案授予 roles/servicedirectory.networkAttacher。此角色無法限單一網路，會套用到專案內所有 VPC；99 撤銷。
# https://docs.cloud.google.com/service-directory/docs/configuring-private-network-access
gcloud projects add-iam-policy-binding "${GOOGLE_PROJECT_ID}" --project="${GOOGLE_PROJECT_ID}" --member="user:${EXEC_IAM_ACCOUNT}" --role="roles/servicedirectory.networkAttacher" --condition=None
resource_state="$(jq -r --arg role "$resource_role" '[.[] | select(.name == $role)] | if length == 0 then "absent" elif .[0].deleted == true then "deleted" else "active" end' <<<"$resource_roles")"
if [[ "$resource_state" == deleted ]]; then
  # 恢復指定專案的已刪除資源角色。
  gcloud iam roles undelete "$resource_role_id" --project="$project"
fi
# 02 的 buckets update，以及 04 的 buckets add-iam-policy-binding，都需要 storage.buckets.update。
# 條件已限指定 bucket。https://docs.cloud.google.com/storage/docs/access-control/iam-gcloud
resource_permissions='storage.buckets.getIamPolicy,storage.buckets.setIamPolicy,storage.buckets.update,artifactregistry.repositories.downloadArtifacts'
if [[ "$resource_state" == absent ]]; then
  # 建立僅含指定來源 bucket 中繼資料、IAM 與映像下載權限的獨立角色。
  gcloud iam roles create "$resource_role_id" --project="$project" --title="${PROJECT_NAME} Telegram 來源資源部署操作員" --description="部署 ${PROJECT_NAME} Telegram 來源 bucket 與映像讀取所需的權限" --stage=GA --permissions="$resource_permissions"
else
  # 更新指定資源角色，不修改其他角色。
  gcloud iam roles update "$resource_role_id" --project="$project" --title="${PROJECT_NAME} Telegram 來源資源部署操作員" --description="部署 ${PROJECT_NAME} Telegram 來源 bucket 與映像讀取所需的權限" --stage=GA --permissions="$resource_permissions"
fi
# 僅對指定 bucket 生效，並與無條件監控資源部署角色分離。
gcloud projects add-iam-policy-binding "$project" --project="$project" --member="user:${EXEC_IAM_ACCOUNT}" --role="$resource_role" --condition="$resource_condition"
