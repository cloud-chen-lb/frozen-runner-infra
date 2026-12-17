#!/usr/bin/env bash
# 移除 01 對 EXEC_IAM_ACCOUNT 授予的 正式環境 監控資源部署角色。
# 不刪除自訂角色、其他授權或已部署資源。
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/00_env.sh"
project="$GOOGLE_PROJECT_ID"
region="$GOOGLE_PROJECT_REGION"
source "${SCRIPT_DIR}/lib/telegram-build-resources.sh"
telegram_deployment_resource_role
ROLE_ID="$(project_role_prefix)MonitoringResourcesProvisioningOperator"
member="user:${EXEC_IAM_ACCOUNT}"
role="projects/${GOOGLE_PROJECT_ID}/roles/${ROLE_ID}"
sa="${PROJECT_NAME}-monitor@${GOOGLE_PROJECT_ID}.iam.gserviceaccount.com"
# 讀取專案 IAM 政策；失敗時停止，不視為沒有授權。
policy="$(gcloud projects get-iam-policy "$GOOGLE_PROJECT_ID" --project="$GOOGLE_PROJECT_ID" --format=json)"
main_present="$(jq -r --arg role "$role" --arg member "$member" 'any(.bindings[]?; .role == $role and (has("condition") | not) and any(.members[]?; . == $member))' <<<"$policy")"
network_attacher_present="$(jq -r --arg member "$member" 'any(.bindings[]?; .role == "roles/servicedirectory.networkAttacher" and (has("condition") | not) and any(.members[]?; . == $member))' <<<"$policy")"
condition_present="$(jq -r --arg role "$resource_role" --arg member "$member" --arg title "$resource_condition_title" --arg expression "$resource_condition_expression" 'any(.bindings[]?; .role == $role and .condition.title == $title and .condition.expression == $expression and ((.condition.description // "") == "") and any(.members[]?; . == $member))' <<<"$policy")"
# 獨立查詢已啟用 API；即使專案綁定已移除，儲存庫綁定仍可能存在。
enabled="$(gcloud services list --enabled --project="$project" --filter='config.name=artifactregistry.googleapis.com' --format='value(config.name)')"
if [[ "$enabled" == artifactregistry.googleapis.com ]]; then
  # 列出指定區域儲存庫；只有成功讀取的清單才能判定目標不存在。
  repos="$(gcloud artifacts repositories list --project="$project" --location="$region" --format=json)"
  repo_found="$(jq -r --arg name "projects/$project/locations/$region/repositories/$build_repo" 'any(.[]; .name == $name)' <<<"$repos")"
  if [[ "$repo_found" == true ]]; then
    # 讀取指定儲存庫 IAM；查詢失敗即停止。
    repo_policy="$(gcloud artifacts repositories get-iam-policy "$build_repo" --project="$project" --location="$region" --format=json)"
    repo_present="$(jq -r --arg role "$resource_role" --arg member "$member" 'any(.bindings[]?; .role == $role and (has("condition") | not) and any(.members[]?; . == $member))' <<<"$repo_policy")"
    if [[ "$repo_present" == true ]]; then
      # 僅撤除此儲存庫中部署者的無條件自訂角色。
      gcloud artifacts repositories remove-iam-policy-binding "$build_repo" --project="$project" --location="$region" --member="$member" --role="$resource_role" --condition=None --quiet
    fi
  fi
fi
if [[ "$condition_present" == true ]]; then
  # 僅撤除本流程新增且完整條件一致的 bucket IAM 授權。
  gcloud projects remove-iam-policy-binding "$project" --project="$project" --member="$member" --role="$resource_role" --condition="$resource_condition" --quiet
fi
# 查詢監控帳戶是否存在；Slack-only 可不建立此帳戶。
found="$(gcloud iam service-accounts list --project="$GOOGLE_PROJECT_ID" --filter="email=$sa" --format='value(email)')"
if [[ -n "$found" ]]; then
  # 讀取目標帳戶 IAM 政策；失敗時停止，不視為沒有授權。
  policy="$(gcloud iam service-accounts get-iam-policy "$sa" --project="$GOOGLE_PROJECT_ID" --format=json)"
  present="$(jq -r --arg member "$member" 'any(.bindings[]?; .role == "roles/iam.serviceAccountUser" and (has("condition") | not) and any(.members[]?; . == $member))' <<<"$policy")"
  if [[ "$present" == true ]]; then
    # 僅移除指定執行者在目標帳戶的無條件 actAs 授權。
    gcloud iam service-accounts remove-iam-policy-binding "$sa" --project="$GOOGLE_PROJECT_ID" --member="$member" --role=roles/iam.serviceAccountUser --condition=None --quiet
  fi
fi
if [[ "$network_attacher_present" == true ]]; then
  # 撤銷 13 建立 endpoint 所需的網路附加角色。此角色無法限單一網路，只移除本流程授予的無條件綁定。
  gcloud projects remove-iam-policy-binding "$project" --project="$project" --member="$member" --role="roles/servicedirectory.networkAttacher" --condition=None --quiet
fi
if [[ "$main_present" == true ]]; then
  # 最後撤除監控資源部署角色，確保前面查詢失敗時仍可重試。
  gcloud projects remove-iam-policy-binding "$project" --project="$project" --member="$member" --role="$role" --condition=None --quiet
fi
