#!/usr/bin/env bash
set +x +v
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/00_env.sh"
source "$SCRIPT_DIR/lib/monitoring-api.sh"

usage() { printf '用法：%s [政策 ID] main-app | [政策 ID] co-signer <商戶代號>\n' "$0" >&2; exit 2; }
id=''
if [[ "${1:-}" =~ ^[0-9]+$ ]]; then
  id="$1"
  shift
fi
case "${1:-}" in
  main-app) [[ $# == 1 ]] || usage ;;
  co-signer) [[ $# == 2 && "$2" =~ ^[a-z][a-z0-9-]*$ ]] || usage ;;
  *) usage ;;
esac
target="$1" merchant="${2:-}" project="$GOOGLE_PROJECT_ID"
if [[ -z "$id" ]]; then
  id="$(bash "$SCRIPT_DIR/16_get-alert-policy-id.sh" "$@")" || exit 1
fi
if policy="$(monitoring_api_policy GET "$project" "$id")"; then :; else
  case "$?" in
    44) printf '找不到指定的 Beta 政策：%s\n' "$id" >&2 ;;
    43) printf '缺少讀取 Beta 政策的權限：%s\n' "$id" >&2 ;;
    *) printf '無法讀取 Beta 政策：%s\n' "$id" >&2 ;;
  esac
  exit 1
fi
summary="$(node -e '
  const { formatAlertSummary } = require(process.argv[1]);
  console.log(formatAlertSummary({isMainApp: process.argv[2] === "main-app", merchant: process.argv[3]}).replace("\n", "\n\n"));
' "$SCRIPT_DIR/../../../cloud-run-functions/telegram-notifier/notifier.js" "$target" "$merchant")"
name="projects/${project}/alertPolicies/${id}"
change="$(jq -ce --arg name "$name" --arg summary "$summary" '
  (.documentation.content // "") as $old
  | if $old | startswith($summary) then {}
    else {
      mask: (if .documentation == null then "documentation.content,documentation.mime_type" else "documentation.content" end),
      body: {name: $name, documentation:
        ({content: ($summary + (if $old == "" then "" else "\n\n" + $old end))}
        + (if .documentation == null then {mimeType: "text/markdown"} else {} end))}
    } end
' <<<"$policy")"
if [[ "$change" == '{}' ]]; then
  printf '政策 %s 已有相同摘要，未更新。\n' "$id"
  exit 0
fi
mask="$(jq -r '.mask' <<<"$change")"
payload="$(jq -c '.body' <<<"$change")"
if _monitoring_api_send PATCH "https://monitoring.googleapis.com/v3/${name}?updateMask=${mask}" "$payload" '' private >/dev/null; then
  printf '已更新 Beta 政策 %s 的告警說明。\n' "$id"
else
  case "$?" in
    43) printf '缺少更新 Beta 政策的權限：%s\n' "$id" >&2 ;;
    *) printf '未能確認政策 %s 的更新結果；先查政策說明，不要直接重跑。\n' "$id" >&2 ;;
  esac
  exit 1
fi
