#!/usr/bin/env bash
# 用途：驗證監控共用設定並確認 Service Directory namespace。
set +x +v
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/00_env.sh"
source "${SCRIPT_DIR}/../../01_share-resources/scripts/lib/monitoring-prerequisites.sh"
monitoring_load_shared_settings "${SCRIPT_DIR}/../../01_share-resources/scripts/env/env.sh"
for dependency in gcloud curl jq; do
  command -v "${dependency}" >/dev/null 2>&1 || { printf 'Missing dependency: %s\n' "${dependency}" >&2; exit 1; }
done
monitoring_require_shared "${GOOGLE_PROJECT_ID}" || exit 1
enabled_services="$(gcloud services list --enabled --project="${GOOGLE_PROJECT_ID}" --format='value(config.name)')" || {
  printf 'Cannot list enabled APIs\n' >&2
  exit 1
}
for service in compute.googleapis.com monitoring.googleapis.com servicedirectory.googleapis.com servicenetworking.googleapis.com; do
  if ! grep -Fxq "${service}" <<<"${enabled_services}"; then
    printf 'Required API is not enabled: %s; use 01_share-resources/scripts/02_enable-apis.sh\n' "${service}" >&2
    exit 1
  fi
done
namespace="${PROJECT_NAME}-cosigner-monitoring"
namespace_name="projects/${GOOGLE_PROJECT_ID}/locations/${GOOGLE_PROJECT_REGION}/namespaces/${namespace}"
namespaces="$(gcloud service-directory namespaces list --project="${GOOGLE_PROJECT_ID}" \
  --location="${GOOGLE_PROJECT_REGION}" --format='value(name)')" || {
  printf 'Cannot list Service Directory namespaces\n' >&2
  exit 1
}
if ! grep -Fxq "${namespace_name}" <<<"${namespaces}"; then
  gcloud service-directory namespaces create "${namespace}" --project="${GOOGLE_PROJECT_ID}" \
    --location="${GOOGLE_PROJECT_REGION}"
fi
printf 'Monitoring namespace is ready: %s\n' "${namespace_name}"
