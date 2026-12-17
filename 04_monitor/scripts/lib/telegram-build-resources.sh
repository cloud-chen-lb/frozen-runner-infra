#!/usr/bin/env bash
# 從既有設定推導 正式環境 共用 Telegram 建置資源名稱。
telegram_build_resource_names() {
  build_bucket="${project}-${PROJECT_NAME}-telegram-mon-source"
  build_repo="${PROJECT_NAME}-container-repository"
  build_image="${region}-docker.pkg.dev/${project}/${build_repo}/${PROJECT_NAME}-telegram-notifier"
}

# 將 PROJECT_NAME 轉成大寫駝峰，供自訂角色 ID 使用；frozen-runner 成為 FrozenRunner。
project_role_prefix() {
  local part prefix=""
  IFS='-_' read -r -a parts <<< "${PROJECT_NAME}"
  for part in "${parts[@]}"; do
    [[ -n "$part" ]] || continue
    prefix+="$(printf '%s' "${part:0:1}" | tr '[:lower:]' '[:upper:]')${part:1}"
  done
  printf '%s' "$prefix"
}

telegram_deployment_resource_role() {
  telegram_build_resource_names
  resource_role_id="$(project_role_prefix)TelegramDeploymentResourceOperator"
  resource_role="projects/${project}/roles/${resource_role_id}"
  resource_condition_title="TelegramSourceBucketIam"
  resource_condition_expression="resource.type == 'storage.googleapis.com/Bucket' && resource.name == 'projects/_/buckets/${build_bucket}'"
  resource_condition="title=${resource_condition_title},expression=${resource_condition_expression}"
}
