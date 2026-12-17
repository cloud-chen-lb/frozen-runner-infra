#!/usr/bin/env bash
set -euo pipefail
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
payload="$root/scripts/lib/monitoring-payloads.sh"
project=example-beta
service=example-alpha-cosigner
check="$(bash "$payload" uptime "$project" asia-east1 example-monitor "$service")"
jq -e '.checkerType == "VPC_CHECKERS" and .period == "300s" and .timeout == "10s" and .httpCheck.path == "/check" and .httpCheck.acceptedResponseStatusCodes == [{"statusValue":200}] and .contentMatchers[0].jsonPathMatcher.jsonPath == "$.status"' >/dev/null <<<"$check"

# 隔離測試入口，所有雲端呼叫由假的 gcloud 與 Monitoring API 處理。
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
base="$tmp"
mkdir -p "$tmp/bin" "$tmp/state" "$base/global-env" "$base/03_co-signer/scripts/env" "$base/04_monitor/scripts/env" "$base/04_monitor/scripts/lib"
mkdir -p "$tmp/cloud-run-functions/telegram-notifier"
cp "$root/scripts/lib/alert-summary.sh" "$base/04_monitor/scripts/lib/"
cp "$root/../cloud-run-functions/telegram-notifier/notifier.js" "$tmp/cloud-run-functions/telegram-notifier/"
cp "$root/../03_co-signer/scripts/00_env.sh" "$base/03_co-signer/scripts/"
cp "$root/scripts/00_env.sh" "$root/scripts/12_setup-cosigner-monitoring-shared.sh" "$root/scripts/13_setup-merchant-monitoring.sh" "$base/04_monitor/scripts/"
cp "$payload" "$root/scripts/lib/alert-policy-patch.sh" "$base/04_monitor/scripts/lib/"
cat >"$base/global-env/env.sh" <<'ENV'
PROJECT_NAME=sample
GOOGLE_PROJECT_ID=test-project
GOOGLE_PROJECT_REGION=asia-east1
EXEC_IAM_ACCOUNT=test@example.invalid
ENV
cat >"$base/03_co-signer/scripts/env/env.sh" <<'ENV'
ROLE_ID=test
ROLE_TITLE=test
ROLE_DESCRIPTION=test
KMS_KEYRING=test
COSIGNER_DB_MODE=local
NETWORK_NAME=default
ENV
cat >"$base/04_monitor/scripts/env/env.sh" <<'ENV'
ENV
printf '%s\n' 'VM_ZONE=asia-east1-a' 'VM_NAME_OVERRIDE=custom-alpha' >"$base/03_co-signer/scripts/env/env-merchant-alpha.sh"
printf '%s\n' 'VM_ZONE=asia-east1-b' 'VM_NAME_OVERRIDE=custom-alpha' >"$base/03_co-signer/scripts/env/env-merchant-bravo.sh"
cat >"$tmp/bin/gcloud" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$LOG"
[[ "$*" != *"${FAIL_ON:-NEVER_MATCH}"* ]] || { echo 'mock permission denied' >&2; exit 1; }
case "$*" in
  'beta monitoring channels list '*)
    case "${CHANNEL_FAILURE:-}" in
      denied) exit 1 ;;
      missing) echo '[]' ;;
      duplicate) echo '[{"name":"projects/test-project/notificationChannels/71","displayName":"sample-alert-channel-slack","type":"slack"},{"name":"projects/test-project/notificationChannels/73","displayName":"sample-alert-channel-slack","type":"slack"}]' ;;
      *) echo '[{"name":"projects/test-project/notificationChannels/71","displayName":"sample-alert-channel-slack","type":"slack"},{"name":"projects/test-project/notificationChannels/72","displayName":"sample-alert-channel-telegram","type":"pubsub"}]' ;;
    esac ;;
  'projects describe '*) echo 123456 ;;
  'projects get-iam-policy '*) [[ ! -f "$STATE/iam.json" ]] && echo '{"bindings":[]}' || cat "$STATE/iam.json" ;;
  'projects add-iam-policy-binding '*)
    [[ " $* " == *' --condition=None '* ]] || { echo 'conditional IAM policy requires explicit --condition=None' >&2; exit 1; }
    for a in "$@"; do [[ "$a" != --role=* ]] || role="${a#*=}"; done; jq --arg role "$role" '.bindings += [{role:$role,members:["serviceAccount:service-123456@gcp-sa-monitoring-notification.iam.gserviceaccount.com"]}]' "${STATE}/iam.json" >"${STATE}/next"; mv "$STATE/next" "$STATE/iam.json" ;;
  'compute instances describe '*) echo 10.0.0.5 ;;
  'services list '*) [[ ! -f "$STATE/sd-enabled" ]] || echo servicedirectory.googleapis.com ;;
  'services enable '*) touch "$STATE/sd-enabled" ;;
  'service-directory namespaces list '*) [[ ! -f "$STATE/namespace" ]] || cat "$STATE/namespace" ;;
  'service-directory namespaces create '*) [[ "$*" == *'--labels=sample=service-directory-namespace'* ]] || exit 1; echo 'projects/test-project/locations/asia-east1/namespaces/sample-cosigner-monitoring' >"$STATE/namespace"; echo '{"sample":"service-directory-namespace"}' >"$STATE/namespace-labels" ;;
  'service-directory namespaces describe '*) jq '{labels:.}' "$STATE/namespace-labels" ;;
  'service-directory namespaces update '*) for a in "$@"; do [[ "$a" != --labels=* ]] || labels="${a#*=}"; done; jq -n --arg labels "$labels" '$labels | split(",") | map(split("=")) | map({(.[0]):.[1]}) | add' >"$STATE/namespace-labels" ;;
  'service-directory services list '*) [[ ! -f "$STATE/services" ]] || cat "$STATE/services" ;;
  'service-directory services create '*) echo "projects/test-project/locations/asia-east1/namespaces/sample-cosigner-monitoring/services/$4" >>"$STATE/services" ;;
  'service-directory endpoints list '*) [[ ! -f "$STATE/endpoints" ]] || cat "$STATE/endpoints" ;;
  'service-directory endpoints create '*) for a in "$@"; do [[ "$a" != --service=* ]] || service="${a#*=}"; done; echo "projects/test-project/locations/asia-east1/namespaces/sample-cosigner-monitoring/services/$service/endpoints/vm" >>"$STATE/endpoints" ;;
  'service-directory endpoints update '*) ;;
  'compute firewall-rules list '*) [[ ! -f "$STATE/firewalls" ]] || cat "$STATE/firewalls" ;;
  'compute firewall-rules create '*) echo "$4" >>"$STATE/firewalls" ;;
  'compute firewall-rules update '*) ;;
  *) echo "unexpected gcloud $*" >&2; exit 1 ;;
esac
MOCK
cat >"$base/04_monitor/scripts/lib/monitoring-api.sh" <<'MOCK'
monitoring_api_list() {
  printf 'API list %s %s\n' "$2" "${3:-}" >>"$LOG"
  [[ "${FAIL_API:-}" != "$2" ]] || { echo 'mock API error' >&2; return 1; }
  [[ -f "$STATE/$2.json" ]] && cat "$STATE/$2.json" || echo '[]'
}
monitoring_api_create_private_uptime() {
  printf 'API create uptime\n' >>"$LOG"
  local id="check-$(jq length "$STATE/uptimeCheckConfigs.json" 2>/dev/null || echo 0)" item
  item="$(jq -c --arg id "$id" '. + {name:("projects/test-project/uptimeCheckConfigs/"+$id)}' <<<"$3")"
  jq --argjson item "$item" '. + [$item]' "$STATE/uptimeCheckConfigs.json" >"$STATE/next"; mv "$STATE/next" "$STATE/uptimeCheckConfigs.json"
  echo "$item"
}
monitoring_api_request() {
  [[ "$1" == POST && "$3" == alertPolicies ]] || return 1
  printf 'API create policy\n' >>"$LOG"
  jq -e '(has("notificationChannels") | not) and (has("userLabels") | not)' >/dev/null <<<"$4" || { echo 'create payload includes channels or labels' >&2; return 1; }
  local id="policy-$(jq length "$STATE/alertPolicies.json")" item
  item="$(jq -c --arg id "$id" '. + {name:("projects/test-project/alertPolicies/"+$id),userLabels:{owner:"kept"}} | .conditions[0].name = ("projects/test-project/alertPolicies/"+$id+"/conditions/condition-1")' <<<"$4")"
  jq --argjson item "$item" '. + [$item]' "$STATE/alertPolicies.json" >"$STATE/next"; mv "$STATE/next" "$STATE/alertPolicies.json"
  echo "$item"
}
_monitoring_api_send() {
  printf 'API patch %s\n' "$2" >>"$LOG"
  [[ "${FAIL_PATCH:-}" != yes ]] || { echo 'mock patch error' >&2; return 1; }
  local id="${2%%\?*}"; id="${id##*/}"
  if [[ "$2" == *alertPolicies* ]]; then jq -e '(has("documentation") | not) and (has("notificationChannels") | not) and (has("userLabels") | not)' >/dev/null <<<"$3" || return 1; fi
  case "$2" in
    *uptimeCheckConfigs*)
      local mask="${2#*updateMask=}"
      jq --arg id "$id" --arg mask "$mask" --argjson p "$3" '
        map(if (.name|endswith("/"+$id)) then
          reduce ($mask | split(",")[]) as $field (. ; ($field | split(".")) as $path | setpath($path; $p | getpath($path)))
        else . end)' "$STATE/uptimeCheckConfigs.json" >"$STATE/next"
      jq -e 'all(.[]; .httpCheck.requestMethod != "GET" or ((.httpCheck.body // "") == "" and ((.httpCheck.contentType // "TYPE_UNSPECIFIED") == "TYPE_UNSPECIFIED") and ((.httpCheck.customContentType // "") == "")))' "$STATE/next" >/dev/null || { echo 'GET rejected: POST body or content type remains' >&2; return 1; }
      mv "$STATE/next" "$STATE/uptimeCheckConfigs.json" ;;
    *alertPolicies*) jq --arg id "$id" --argjson p "$3" 'map(if (.name|endswith("/"+$id)) then .conditions = $p.conditions | .alertStrategy.notificationPrompts = $p.alertStrategy.notificationPrompts else . end)' "$STATE/alertPolicies.json" >"$STATE/next"; mv "$STATE/next" "$STATE/alertPolicies.json" ;;
    *) return 1 ;;
  esac
  echo '{}'
}
MOCK
chmod +x "$tmp/bin/gcloud"
export PATH="$tmp/bin:$PATH" LOG="$tmp/log" STATE="$tmp/state" SLACK='' TELEGRAM=''
# 直接測試正式 API helper 的 URL 與分頁，避免入口替身掩蓋篩選參數錯誤。
(
  source "$root/scripts/lib/monitoring-api.sh"
  _monitoring_api_send() {
    printf '%s\n' "$2" >>"$STATE/api-urls"
    if [[ "$2" == *pageToken=* ]]; then
      printf '%s\n' '{"uptimeCheckConfigs":[{"displayName":"sample-alpha-cosigner-cosigner-health"}],"totalSize":99}'
    else
      printf '%s\n' '{"uptimeCheckConfigs":[{"displayName":"sample-alpha-cosigner-cosigner-health"}],"nextPageToken":"next token","totalSize":99}'
    fi
  }
  result="$(monitoring_api_list test-project uptimeCheckConfigs sample-alpha-cosigner-cosigner-health)"
  jq -e 'length == 2' >/dev/null <<<"$result"
  grep -q 'filter=display_name%3D%22sample-alpha-cosigner-cosigner-health%22' "$STATE/api-urls"
  grep -q '&pageToken=next%20token' "$STATE/api-urls"
)
echo '[]' >"$STATE/uptimeCheckConfigs.json"
echo '[]' >"$STATE/alertPolicies.json"
echo '{"bindings":[{"role":"roles/servicedirectory.viewer","members":["serviceAccount:service-123456@gcp-sa-monitoring-notification.iam.gserviceaccount.com"],"condition":{"title":"limited","expression":"request.time < timestamp(\"2030-01-01T00:00:00Z\")"}}]}' >"$STATE/iam.json"
shared="$base/04_monitor/scripts/12_setup-cosigner-monitoring-shared.sh"
entry="$base/04_monitor/scripts/13_setup-merchant-monitoring.sh"
bash "$shared" >/dev/null
grep -q 'services enable servicedirectory.googleapis.com --project=test-project' "$LOG" || { echo '未啟用 Service Directory API' >&2; exit 1; }
echo '{"owner":"kept"}' >"$STATE/namespace-labels"
bash "$shared" >/dev/null
jq -e '.owner == "kept" and .sample == "service-directory-namespace"' "$STATE/namespace-labels" >/dev/null
before_updates="$(grep -c 'service-directory namespaces update ' "$LOG")"
bash "$shared" >/dev/null
[[ "$(grep -c 'service-directory namespaces update ' "$LOG")" == "$before_updates" ]] || { echo 'unnecessary namespace update' >&2; exit 1; }
if FAIL_ON='service-directory namespaces describe' bash "$shared" >/dev/null 2>&1; then echo 'namespace query failure ignored' >&2; exit 1; fi
if FAIL_ON='service-directory namespaces list' bash "$shared" >/dev/null 2>&1; then echo 'namespace list failure ignored' >&2; exit 1; fi
echo '{"owner":"kept"}' >"$STATE/namespace-labels"
if FAIL_ON='service-directory namespaces update' bash "$shared" >/dev/null 2>&1; then echo 'namespace update failure ignored' >&2; exit 1; fi
bash "$shared" >/dev/null
grep -q 'projects add-iam-policy-binding test-project .*--member=serviceAccount:service-123456@gcp-sa-monitoring-notification.iam.gserviceaccount.com .*--role=roles/servicedirectory.viewer' "$LOG" || { echo 'monitoring agent viewer grant missing' >&2; exit 1; }
grep -q 'projects add-iam-policy-binding test-project .*--member=serviceAccount:service-123456@gcp-sa-monitoring-notification.iam.gserviceaccount.com .*--role=roles/servicedirectory.pscAuthorizedService' "$LOG" || { echo 'monitoring agent private network grant missing' >&2; exit 1; }
before="$(grep -c 'projects add-iam-policy-binding ' "$LOG")"
bash "$shared" >/dev/null
[[ "$(grep -c 'projects add-iam-policy-binding ' "$LOG")" == "$before" ]] || { echo 'existing agent roles unnecessarily rewritten' >&2; exit 1; }
if FAIL_ON='projects get-iam-policy' bash "$shared" >/dev/null 2>&1; then echo 'IAM query failure ignored' >&2; exit 1; fi
bash "$entry" alpha >/dev/null
jq -e '.[0].documentation == {content:"⚠️ 商戶 alpha｜Co-Signer 無法正常存取（health check 失敗）",mimeType:"text/markdown"}' "$STATE/alertPolicies.json" >/dev/null || { echo 'merchant create documentation missing or incorrect' >&2; exit 1; }
grep -q 'API list uptimeCheckConfigs sample-alpha-cosigner-cosigner-health' "$LOG" || { echo 'uptime list missing server filter' >&2; exit 1; }
grep -q 'API list alertPolicies sample-alpha-cosigner-health-failure' "$LOG" || { echo 'policy list missing server filter' >&2; exit 1; }
grep -q 'services list .*--filter=name=projects/test-project/locations/asia-east1/namespaces/sample-cosigner-monitoring/services/sample-alpha-cosigner' "$LOG" || { echo 'service list missing name filter' >&2; exit 1; }
jq -e 'length == 1 and .[0].monitoredResource.labels.service_name == "sample-alpha-cosigner" and .[0].httpCheck.path == "/check"' "$STATE/uptimeCheckConfigs.json" >/dev/null || { echo 'merchant alpha service must not derive from VM override' >&2; exit 1; }
grep -q 'endpoints create vm .*--service=sample-alpha-cosigner .*--address=10.0.0.5 --port=9999 --network=projects/123456/locations/global/networks/default' "$LOG"
grep -q 'firewall-rules create sample-alpha-cosigner-health .*--source-ranges=35.199.192.0/19 --allow=tcp:9999 --target-service-accounts=alpha-cosigner-sa@test-project.iam.gserviceaccount.com' "$LOG"
jq -e 'length == 1 and (.[0] | has("notificationChannels") | not)' "$STATE/alertPolicies.json" >/dev/null
SLACK=true bash "$entry" bravo >/dev/null
jq -e '.[1].documentation == {content:"⚠️ 商戶 bravo｜Co-Signer 無法正常存取（health check 失敗）",mimeType:"text/markdown"}' "$STATE/alertPolicies.json" >/dev/null || { echo 'merchant bravo documentation missing or incorrect' >&2; exit 1; }
jq -e 'length == 2 and .[1].monitoredResource.labels.service_name == "sample-bravo-cosigner"' "$STATE/uptimeCheckConfigs.json" >/dev/null
grep -q 'instances describe custom-alpha .*--zone=asia-east1-a' "$LOG"
grep -q 'instances describe custom-alpha .*--zone=asia-east1-b' "$LOG"
grep -q 'firewall-rules create sample-bravo-cosigner-health ' "$LOG"
jq -e 'length == 2 and (.[1] | has("notificationChannels") | not)' "$STATE/alertPolicies.json" >/dev/null
jq '.[0].conditions += [{name:"projects/test-project/alertPolicies/policy-0/conditions/other",displayName:"other"}]' "$STATE/alertPolicies.json" >"$STATE/next"
mv "$STATE/next" "$STATE/alertPolicies.json"
jq '.[0].httpCheck.headers = {"X-Test":"preserve"} | .[0].httpCheck.port = 9999 | .[0].httpCheck.requestMethod = "POST" | .[0].httpCheck.body = "YWJj" | .[0].httpCheck.contentType = "USER_PROVIDED" | .[0].httpCheck.customContentType = "application/json"' "$STATE/uptimeCheckConfigs.json" >"$STATE/next"
mv "$STATE/next" "$STATE/uptimeCheckConfigs.json"
SLACK=true TELEGRAM=true bash "$entry" alpha >/dev/null
grep -q 'updateMask=httpCheck.path,httpCheck.requestMethod,httpCheck.acceptedResponseStatusCodes,httpCheck.body,httpCheck.contentType,httpCheck.customContentType,contentMatchers,period,timeout' "$LOG" || { echo 'uptime update mask incorrect' >&2; exit 1; }
jq -e '.[0].httpCheck | .headers == {"X-Test":"preserve"} and .port == 9999 and .requestMethod == "GET" and .body == "" and .contentType == "TYPE_UNSPECIFIED" and .customContentType == ""' "$STATE/uptimeCheckConfigs.json" >/dev/null || { echo 'GET update lost unrelated settings or retained POST fields' >&2; exit 1; }
jq -e 'length == 2 and (.[0] | has("notificationChannels") | not) and .[0].userLabels.owner == "kept" and .[0].conditions[1].displayName == "other" and .[0].conditions[0].name == "projects/test-project/alertPolicies/policy-0/conditions/condition-1"' "$STATE/alertPolicies.json" >/dev/null
jq '.[1].alertStrategy.notificationChannelStrategy = [{notificationChannelNames:["projects/test-project/notificationChannels/71","projects/test-project/notificationChannels/72"],renotifyInterval:"3600s"}]' "$STATE/alertPolicies.json" >"$STATE/next"
mv "$STATE/next" "$STATE/alertPolicies.json"
jq '.[1].httpCheck += {requestMethod:"POST",body:"eD0x",contentType:"URL_ENCODED",headers:{"X-Other":"keep"},port:8080}' "$STATE/uptimeCheckConfigs.json" >"$STATE/next"
mv "$STATE/next" "$STATE/uptimeCheckConfigs.json"
TELEGRAM=true bash "$entry" bravo >/dev/null
jq -e '.[1].httpCheck | .requestMethod == "GET" and .body == "" and .contentType == "TYPE_UNSPECIFIED" and .customContentType == "" and .headers == {"X-Other":"keep"} and .port == 8080' "$STATE/uptimeCheckConfigs.json" >/dev/null || { echo 'URL encoded POST conversion failed' >&2; exit 1; }
jq -e '.[1].alertStrategy.notificationChannelStrategy == [{notificationChannelNames:["projects/test-project/notificationChannels/71","projects/test-project/notificationChannels/72"],renotifyInterval:"3600s"}]' "$STATE/alertPolicies.json" >/dev/null || { echo 'channel strategy lost or retains removed channel' >&2; exit 1; }
grep -q 'instances describe custom-alpha ' "$LOG"
grep -Eq 'alertPolicies/policy-0\?updateMask=conditions,alertStrategy\.notificationPrompts([[:space:]]|$)' "$LOG"
if grep -q 'monitoring channels' "$LOG"; then echo 'unexpected monitoring channels call' >&2; exit 1; fi
before="$(wc -l <"$LOG")"
if bash "$entry" alpha --migrate-telegram >/dev/null 2>&1; then echo 'obsolete migration flag unexpectedly accepted' >&2; exit 1; fi
[[ "$(wc -l <"$LOG")" == "$before" ]] || { echo 'obsolete flag performed cloud calls' >&2; exit 1; }
if grep -E 'eventarc|notificationChannels/.*\?fields| delete ' "$LOG"; then echo 'unexpected channel preflight or deletion' >&2; exit 1; fi
: >"$LOG"
if FAIL_API=alertPolicies bash "$entry" alpha >/dev/null 2>&1; then echo 'API query failure was ignored' >&2; exit 1; fi
if grep -Eq 'firewall-rules (create|update)|endpoints (create|update)|API (create|patch)' "$LOG"; then echo 'write after failed API query' >&2; exit 1; fi
: >"$LOG"
if FAIL_ON='firewall-rules list' bash "$entry" alpha >/dev/null 2>&1; then echo 'gcloud query failure was ignored' >&2; exit 1; fi
if grep -Eq 'firewall-rules (create|update)|endpoints (create|update)|API (create|patch)' "$LOG"; then echo 'write after failed gcloud query' >&2; exit 1; fi
if FAIL_PATCH=yes bash "$entry" alpha >/dev/null 2>&1; then echo 'API patch failure was ignored' >&2; exit 1; fi
alert="$(bash "$payload" alert "$project" example-alpha check-1 asia-east1 example-monitor "$service")"
jq -e '(has("notificationChannels") | not) and (has("userLabels") | not) and .alertStrategy.notificationPrompts == ["OPENED"]' >/dev/null <<<"$alert" || { echo 'alert payload unexpectedly includes channels or labels' >&2; exit 1; }
printf 'merchant monitoring payload tests passed\n'

printf 'merchant monitoring entrypoint mock tests passed\n'
