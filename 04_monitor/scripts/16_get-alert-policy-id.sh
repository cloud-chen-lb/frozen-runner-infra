#!/usr/bin/env bash
set +x +v
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/00_env.sh"
source "$SCRIPT_DIR/lib/monitoring-api.sh"

usage() { printf '用法：%s main-app | co-signer <商戶代號>\n' "$0" >&2; exit 2; }
case "${1:-}" in
  main-app) [[ $# == 1 ]] || usage; display="$MONITORING_MAIN_APP_POLICY_NAME" ;;
  co-signer) [[ $# == 2 && "$2" =~ ^[a-z][a-z0-9-]*$ ]] || usage; display="${PROJECT_NAME}-${2}-cosigner-health-failure" ;;
  *) usage ;;
esac
if ! policies="$(monitoring_api_list "$GOOGLE_PROJECT_ID" alertPolicies)"; then
  printf '正式環境 政策查詢失敗。\n' >&2
  exit 1
fi
matches="$(jq -c --arg display "$display" '[.[] | select(.displayName == $display)]' <<<"$policies")"
case "$(jq 'length' <<<"$matches")" in
  0) printf '找不到政策：%s\n' "$display" >&2; exit 1 ;;
  1) ;;
  *) printf '有多筆同名政策：%s\n' "$display" >&2; exit 1 ;;
esac
if ! id="$(jq -er '.[0].name | capture("\\Aprojects/(?:[a-z][a-z0-9-]{4,28}[a-z0-9]|[0-9]+)/alertPolicies/(?<id>[0-9]+)\\z").id' <<<"$matches")"; then
  printf '政策資源名稱無法解析：%s\n' "$display" >&2
  exit 1
fi
printf '%s\n' "$id"
