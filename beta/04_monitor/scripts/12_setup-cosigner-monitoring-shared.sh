#!/usr/bin/env bash
# 建立 beta 所有 Co-Signer 商戶共用的 Service Directory namespace，不檢查通知管道。
set +x +v
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
[[ $# == 0 ]] || { printf 'Usage: %s\n' "$0" >&2; exit 1; }
source "${SCRIPT_DIR}/../../global-env/env.sh"
namespace="${PROJECT_NAME}-cosigner-monitoring"
name="projects/${GOOGLE_PROJECT_ID}/locations/${GOOGLE_PROJECT_REGION}/namespaces/${namespace}"
# 查詢 Service Directory API 是否已啟用；查詢失敗即停止，不視為未啟用。
enabled="$(gcloud services list --enabled --project="${GOOGLE_PROJECT_ID}" --filter='config.name=servicedirectory.googleapis.com' --format='value(config.name)')"
if [[ "$enabled" != servicedirectory.googleapis.com ]]; then
  # 啟用 Service Directory API。啟用可能產生費用，99 不會停用此 API。
  gcloud services enable servicedirectory.googleapis.com --project="${GOOGLE_PROJECT_ID}"
fi
# 查詢指定專案與區域的 namespace；只讀取名稱，查詢失敗即停止。
namespaces="$(gcloud service-directory namespaces list --project="${GOOGLE_PROJECT_ID}" --location="${GOOGLE_PROJECT_REGION}" --filter="name=${name}" --format='value(name)')"
if ! grep -Fxq "${name}" <<<"${namespaces}"; then
  # 建立共用 namespace，不修改其他資源。
  gcloud service-directory namespaces create "${namespace}" --project="${GOOGLE_PROJECT_ID}" --location="${GOOGLE_PROJECT_REGION}" --labels="${PROJECT_NAME}=service-directory-namespace"
else
  # 讀取既有 namespace Label，避免更新時覆蓋其他項目。
  labels="$(gcloud service-directory namespaces describe "${namespace}" --project="${GOOGLE_PROJECT_ID}" --location="${GOOGLE_PROJECT_REGION}" --format='json(labels)')"
  labels="$(jq -cer --arg key "$PROJECT_NAME" '(.labels // {}) | if type == "object" and all(.[]; type == "string") then . else error("invalid labels") end' <<<"$labels")"
  if ! jq -e --arg key "$PROJECT_NAME" '.[$key] == "service-directory-namespace"' >/dev/null <<<"$labels"; then
    merged="$(jq -r --arg key "$PROJECT_NAME" '.[$key] = "service-directory-namespace" | to_entries | map(.key + "=" + .value) | join(",")' <<<"$labels")"
    # 合併並更新 namespace Label，保留其他項目。
    gcloud service-directory namespaces update "${namespace}" --project="${GOOGLE_PROJECT_ID}" --location="${GOOGLE_PROJECT_REGION}" --labels="$merged"
  fi
fi
# 查詢專案編號以識別 Google 管理的 Monitoring 服務代理。
number="$(gcloud projects describe "${GOOGLE_PROJECT_ID}" --project="${GOOGLE_PROJECT_ID}" --format='value(projectNumber)')"
[[ "$number" =~ ^[0-9]+$ ]] || { printf 'Invalid project number\n' >&2; exit 1; }
agent="serviceAccount:service-${number}@gcp-sa-monitoring-notification.iam.gserviceaccount.com"
# 查詢本專案 IAM binding，以辨識該代理缺少的兩項權限。
policy="$(gcloud projects get-iam-policy "${GOOGLE_PROJECT_ID}" --project="${GOOGLE_PROJECT_ID}" --format=json)"
jq -e 'type == "object" and ((.bindings // []) | type == "array")' >/dev/null <<<"$policy" || { printf 'Invalid project IAM policy\n' >&2; exit 1; }
for role in roles/servicedirectory.viewer roles/servicedirectory.pscAuthorizedService; do
  if ! jq -e --arg role "$role" --arg agent "$agent" 'any(.bindings[]?; .role == $role and (.condition == null) and (.members | index($agent) != null))' >/dev/null <<<"$policy"; then
    # 只補指定 Google 服務代理所缺的角色，不授權操作人員或其他身分。
    gcloud projects add-iam-policy-binding "${GOOGLE_PROJECT_ID}" --project="${GOOGLE_PROJECT_ID}" --member="$agent" --role="$role" --condition=None --quiet >/dev/null
  fi
done
printf 'Monitoring namespace ready: %s\n' "${name}"
