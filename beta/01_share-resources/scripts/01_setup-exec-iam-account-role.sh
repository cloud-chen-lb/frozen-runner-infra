#!/usr/bin/env bash
# 建立或更新 Beta 共用通知的暫時執行角色，並授予執行帳戶。
# 執行這支腳本的帳戶必須已能建立自訂角色並修改專案 IAM；角色本身不包含這兩項開機權限。
set -euo pipefail
[[ $# == 0 ]] || { printf '此入口不接受參數\n' >&2; exit 2; }
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/00_env.sh"
source "${SCRIPT_DIR}/../../global-env/exec-role.sh"
beta_exec_identity share_builder
beta_verify_exec_account
permissions='resourcemanager.projects.get,serviceusage.services.use'
permissions+=',secretmanager.secrets.get,secretmanager.secrets.update,secretmanager.secrets.getIamPolicy,secretmanager.secrets.setIamPolicy,secretmanager.versions.get'
permissions+=',pubsub.topics.list,pubsub.topics.get,pubsub.topics.create,pubsub.topics.update,pubsub.topics.getIamPolicy,pubsub.topics.setIamPolicy,pubsub.subscriptions.get,pubsub.subscriptions.update'
permissions+=',monitoring.notificationChannels.create,monitoring.notificationChannels.get,monitoring.notificationChannels.list,monitoring.alertPolicies.create,monitoring.alertPolicies.delete,monitoring.alertPolicies.get,monitoring.alertPolicies.list'
permissions+=',iam.serviceAccounts.create,iam.serviceAccounts.get,iam.serviceAccounts.list,iam.serviceAccounts.actAs'
permissions+=',run.services.create,run.services.get,run.services.list,run.services.update,run.services.getIamPolicy,run.services.setIamPolicy,run.revisions.get,run.operations.get'
permissions+=',eventarc.triggers.create,eventarc.triggers.get,eventarc.triggers.list,eventarc.triggers.update,eventarc.operations.get'
permissions+=',artifactregistry.repositories.create,artifactregistry.repositories.get,artifactregistry.repositories.list,artifactregistry.repositories.update,artifactregistry.repositories.uploadArtifacts'
permissions+=',cloudbuild.builds.create,cloudbuild.builds.get,storage.buckets.create,storage.buckets.get,storage.buckets.list,storage.objects.create,storage.objects.get,storage.objects.list'
beta_grant_exec_role "$permissions" "${PROJECT_NAME} share builder" "${PROJECT_NAME} Beta 共用通知佈建用途"
