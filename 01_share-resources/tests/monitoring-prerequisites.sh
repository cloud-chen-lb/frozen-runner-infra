#!/usr/bin/env bash
set -euo pipefail
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
lib="${root}/01_share-resources/scripts/lib/monitoring-prerequisites.sh"
[[ -f "${lib}" ]] || { printf 'FAIL: 共用監控前置驗證尚不存在\n' >&2; exit 1; }
tmp="$(mktemp -d)"
trap 'rm -rf "${tmp}"' EXIT
mkdir "${tmp}/bin"
cat >"${tmp}/bin/gcloud" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$LOG"
case "$*" in
  'auth print-access-token') printf 'fake-token\n' ;;
  'projects describe example-project --format=value(projectNumber)') printf '123456\n' ;;
  *) exit 99 ;;
esac
MOCK
cat >"${tmp}/bin/curl" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$LOG"
IFS= read -r header
[[ "$header" == 'Authorization: Bearer fake-token' && "$*" == *'--request GET'* ]] || exit 99
url="${!#}"
if [[ "$url" == https://pubsub.googleapis.com/* ]]; then
  case "${CASE:-}" in
    topic-missing) printf '{"error":{"code":404,"status":"NOT_FOUND"}}\n404'; exit ;;
    topic-denied) printf '{"error":{"code":403,"status":"PERMISSION_DENIED"}}\n403'; exit ;;
    topic-failure) exit 7 ;;
  esac
fi
case "${CASE:-ok}:$url" in
  transport:*) exit 7 ;;
  forbidden:*) printf '{"error":{"code":403,"status":"PERMISSION_DENIED","message":"synthetic-secret"}}\n403'; exit ;;
  missing:*) printf '{"error":{"code":404,"status":"NOT_FOUND"}}\n404'; exit ;;
  malformed404:*) printf 'not-json\n404'; exit ;;
esac
case "$url" in
  *notificationChannels/123*)
    enabled=true; type=slack; owner=example-project
    [[ "${CASE:-}" != disabled ]] || enabled=false
    [[ "${CASE:-}" != type ]] || type=email
    [[ "${CASE:-}" != owner ]] || owner=other-project
    printf '{"name":"projects/%s/notificationChannels/123","type":"%s","enabled":%s}\n200' "$owner" "$type" "$enabled" ;;
  *notificationChannels/456*)
    topic=alerts
    [[ "${CASE:-}" != topic ]] || topic=wrong
    [[ "${CASE:-}" != encoded ]] || topic='alert%name'
    printf '{"name":"projects/example-project/notificationChannels/456","type":"pubsub","enabled":true,"labels":{"topic":"projects/example-project/topics/%s","secret":"synthetic-secret"}}\n200' "$topic" ;;
  https://pubsub.googleapis.com/v1/projects/example-project/topics/alerts) printf '{"name":"projects/example-project/topics/alerts"}\n200' ;;
  https://pubsub.googleapis.com/v1/projects/example-project/topics/alert%25name) printf '{"name":"projects/example-project/topics/alert%%name"}\n200' ;;
  *) exit 99 ;;
esac
MOCK
chmod +x "${tmp}/bin/gcloud" "${tmp}/bin/curl"
export PATH="${tmp}/bin:${PATH}" LOG="${tmp}/calls"
source "${lib}"
export MONITORING_SLACK_CHANNEL=projects/example-project/notificationChannels/123
export MONITORING_TELEGRAM_CHANNEL=projects/example-project/notificationChannels/456
export MONITORING_TELEGRAM_TOPIC=projects/example-project/topics/alerts
: >"$LOG"
monitoring_require_shared example-project 123456 >"${tmp}/out" 2>"${tmp}/err" || { cat "${tmp}/err" >&2; exit 1; }
MONITORING_TELEGRAM_TOPIC=projects/example-project/topics/alert%name
CASE=encoded monitoring_require_shared example-project 123456 >"${tmp}/out" 2>"${tmp}/err" || { printf 'FAIL: topic 名稱未安全編碼\n' >&2; exit 1; }
MONITORING_TELEGRAM_TOPIC=projects/example-project/topics/alerts
for scenario in missing forbidden malformed404 transport disabled type owner topic topic-missing topic-denied topic-failure; do
  : >"$LOG"
  if CASE="$scenario" monitoring_require_shared example-project 123456 >"${tmp}/out" 2>"${tmp}/err"; then printf 'FAIL: %s accepted\n' "$scenario" >&2; exit 1; fi
  grep -q 'example-project' "${tmp}/err"
  grep -Eq 'MONITORING_|notificationChannels|topics' "${tmp}/err"
  ! grep -q 'synthetic-secret' "${tmp}/err"
  ! grep -Eq -- '--request (POST|PATCH)| create | deploy ' "$LOG"
  case "$scenario" in
    missing|topic-missing) grep -q '資源不存在' "${tmp}/err" ;;
    forbidden|topic-denied) grep -q '無權查詢' "${tmp}/err"; ! grep -q '尚未執行' "${tmp}/err" ;;
    malformed404|transport|topic-failure) grep -q '查詢 .* 失敗' "${tmp}/err"; ! grep -q '尚未執行' "${tmp}/err" ;;
  esac
done
for setting in MONITORING_SLACK_CHANNEL MONITORING_TELEGRAM_CHANNEL MONITORING_TELEGRAM_TOPIC; do
  : >"$LOG"
  if (export "$setting="; monitoring_require_shared example-project 123456) >"${tmp}/out" 2>"${tmp}/err"; then printf 'FAIL: missing %s accepted\n' "$setting" >&2; exit 1; fi
  grep -q "$setting" "${tmp}/err"
  grep -q example-project "${tmp}/err"
  [[ ! -s "$LOG" ]]
done
MONITORING_SLACK_CHANNEL=projects/other-project/notificationChannels/123
: >"$LOG"
if monitoring_require_shared example-project 123456 >"${tmp}/out" 2>"${tmp}/err"; then printf 'FAIL: cross-project accepted\n' >&2; exit 1; fi
[[ ! -s "$LOG" ]]
cat >"${tmp}/shared-env" <<'SETTINGS'
NETWORK_NAME=wrong-network
COSIGNER_SUBNET_CIDR=10.1.0.0/16
MONITORING_SLACK_CHANNEL=projects/example-project/notificationChannels/123
MONITORING_TELEGRAM_CHANNEL=projects/example-project/notificationChannels/456
MONITORING_TELEGRAM_TOPIC=projects/example-project/topics/alerts
SETTINGS
NETWORK_NAME=merchant-network COSIGNER_SUBNET_CIDR=10.40.0.0/24
monitoring_load_shared_settings "${tmp}/shared-env"
[[ "$NETWORK_NAME" == merchant-network && "$COSIGNER_SUBNET_CIDR" == 10.40.0.0/24 && "$MONITORING_SLACK_CHANNEL" == projects/example-project/notificationChannels/123 ]]
printf '共用監控前置驗證測試通過\n'
