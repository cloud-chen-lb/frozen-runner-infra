#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/03_co-signer/scripts/env" "$dir/03_co-signer/scripts/lib" "$dir/01_share-resources/scripts/lib"
cp "$root"/03_co-signer/scripts/{12_setup-merchant-monitoring.sh,00_env.sh} "$dir/03_co-signer/scripts/"
cp "$root"/03_co-signer/scripts/lib/monitoring-payloads.sh "$dir/03_co-signer/scripts/lib/"
cp "$root"/01_share-resources/scripts/lib/{monitoring-api.sh,monitoring-prerequisites.sh} "$dir/01_share-resources/scripts/lib/"
printf 'NETWORK_NAME=frozen-runner-vpc\nMONITORING_SLACK_CHANNEL=projects/example-project/notificationChannels/123\n' > "$dir/module.sh"
printf 'source "$GLOBAL_ENV_FILE"\nsource "$MODULE_ENV_FILE"\n' > "$dir/03_co-signer/scripts/00_env.sh"
printf 'PROJECT_NAME=frozen-runner\nGOOGLE_PROJECT_ID=example-project\nGOOGLE_PROJECT_REGION=asia-northeast1\nEXEC_IAM_ACCOUNT=operator@example.invalid\n' > "$dir/global.sh"
printf 'VM_ZONE=asia-northeast1-a\n' > "$dir/03_co-signer/scripts/env/env-merchant-test.sh"
printf 'VM_ZONE=asia-northeast1-a\n' > "$dir/03_co-signer/scripts/env/env-merchant-other.sh"
cat > "$dir/gcloud" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "${*//$'\n'/}" >> "$LOG"
case "$1 $2 $3" in
 'auth print-access-token ') printf 'fake-token\n';;
 'compute instances describe') case "$*" in *networkIP*) echo 10.40.0.2;; *serviceAccounts*) case "$4" in frozen-runner-test-cosigner) echo test-cosigner-sa@example-project.iam.gserviceaccount.com;; frozen-runner-other-cosigner) echo other-cosigner-sa@example-project.iam.gserviceaccount.com;; *) exit 1;; esac;; *'networkInterfaces[0].network'*) echo https://www.googleapis.com/compute/v1/projects/example-project/global/networks/frozen-runner-vpc;; *) exit 1;; esac;;
 'projects describe example-project') echo 123456;;
 'service-directory services list'|'compute firewall-rules list') :;;
 'service-directory services create'|'service-directory endpoints create'|'compute firewall-rules create') :;;
 *) exit 1;;
esac
MOCK
cat > "$dir/curl" <<'MOCK'
#!/usr/bin/env bash
IFS= read -r header
[[ "$header" == 'Authorization: Bearer fake-token' ]] || exit 1
if [[ "${!#}" == https://pubsub.googleapis.com/v1/projects/example-project/topics/telegram ]]; then
  if [[ "${TOPIC_FAILURE:-0}" == 1 ]]; then printf '{"error":{"code":404,"status":"NOT_FOUND"}}\n404'; else printf '{"name":"projects/example-project/topics/telegram"}\n200'; fi
  exit 0
fi
printf '%s\n' "${*//$'\n'/}" >> "$LOG"
 case "$*" in
 *'--request GET'*notificationChannels/456*) printf '%s\n200' "${TELEGRAM_RESPONSE:-{\"name\":\"projects/123456/notificationChannels/456\",\"type\":\"pubsub\",\"enabled\":true,\"labels\":{\"topic\":\"projects/example-project/topics/telegram\"}}}";;
 *'--request GET'*notificationChannels*) printf '%s\n200' "${CHANNEL_RESPONSE:-{\"name\":\"projects/123456/notificationChannels/123\",\"type\":\"slack\",\"enabled\":true}}";;
 *'--request GET'*uptimeCheckConfigs*) body="${CHECKS:-}"; [[ -n "$body" ]] || body='{}'; printf '%s\n200' "$body";;
 *'--request GET'*alertPolicies/456*) [[ "${READBACK_FAIL:-}" != 1 ]] || exit 1; cat "$LOG.policy-result"; printf '\n200';;
 *'--request PATCH'*alertPolicies/456*)
   [[ "$*" == *'?updateMask=notificationChannels'* ]] || exit 1
   prev=''; data=''; for arg in "$@"; do if [[ "$prev" == --data-binary ]]; then data="$arg"; break; fi; prev="$arg"; done
   printf '%s\n' "$data" > "$LOG.policy-patch"
   jq -e 'keys == ["name","notificationChannels"] and (.notificationChannels | length == 2)' <<<"$data" >/dev/null || exit 1
   jq -cn --argjson p "$(jq -c '.alertPolicies[0]' <<<"$POLICIES")" --argjson c "$(jq -c '.notificationChannels' <<<"$data")" '$p | .notificationChannels=$c' > "$LOG.policy-result"
   cat "$LOG.policy-result"; printf '200';;
 *'--request GET'*alertPolicies*)
   body="${POLICIES:-}"; [[ -n "$body" ]] || body='{}'
   if [[ "${PAGED:-}" == 1 ]]; then
     if [[ "$*" == *pageToken=second* ]]; then body="${PAGE_TWO}"; else body="${PAGE_ONE}"; fi
   fi
   printf '%s\n200' "$body";;
 *'--request POST'*uptimeCheckConfigs*)
   prev=''; data=''; for arg in "$@"; do if [[ "$prev" == --data-binary ]]; then data="$arg"; break; fi; prev="$arg"; done
   jq -c --arg name "projects/123456/uptimeCheckConfigs/${CHECK_NAME:-check-123}" '. + {name:$name} | '"${UPTIME_CHANGE:-.}" <<< "$data"; printf '200';;
 *'--request POST'*alertPolicies*)
   prev=''; data=''
   for arg in "$@"; do if [[ "$prev" == --data-binary ]]; then data="$arg"; break; fi; prev="$arg"; done
   [[ -n "$data" ]] || exit 1
   printf '%s\n' "$data" > "$LOG.policy-post"
   jq -c --argjson disabled "${DISABLED_RESPONSE:-false}" '. + {name:"projects/123456/alertPolicies/456"} | .conditions[0].name="projects/123456/alertPolicies/456/conditions/789" | if $disabled then .enabled=false else . end | '"${RESPONSE_CHANGE:-.}" <<< "$data"
   printf '200';;
 *) exit 1;;
esac
MOCK
chmod +x "$dir/gcloud" "$dir/curl"
export LOG="$dir/log" PATH="$dir:$PATH" GLOBAL_ENV_FILE="$dir/global.sh" MODULE_ENV_FILE="$dir/module.sh" SHARED_MONITORING_ENV_FILE="$dir/module.sh"
run() { bash "$dir/03_co-signer/scripts/12_setup-merchant-monitoring.sh" "${MERCHANT:-test}" "$@" >"$dir/out" 2>&1; }
no_writes() { local rc; [[ -r "$LOG" ]] || return 1; if grep -Eq ' create |--request (POST|PATCH)' "$LOG"; then return 1; else rc=$?; [[ "$rc" == 1 ]]; fi; }
no_post() { local rc; [[ -r "$LOG" ]] || return 1; if grep -q -- '--request POST' "$LOG"; then return 1; else rc=$?; [[ "$rc" == 1 ]]; fi; }
: > "$LOG"
if run; then echo 'FAIL: missing Telegram channel accepted' >&2; exit 1; fi
no_writes || { echo 'FAIL: wrote without Telegram channel' >&2; exit 1; }
printf 'MONITORING_TELEGRAM_CHANNEL=projects/example-project/notificationChannels/456\nMONITORING_TELEGRAM_TOPIC=projects/example-project/topics/telegram\n' >> "$dir/module.sh"
: > "$LOG"
if TOPIC_FAILURE=1 run; then echo 'FAIL: missing topic accepted' >&2; exit 1; fi
no_writes || { echo 'FAIL: wrote before topic validation' >&2; exit 1; }
for response in '{"name":"projects/123456/notificationChannels/456","type":"slack","enabled":true}' '{"name":"projects/999999/notificationChannels/456","type":"pubsub","enabled":true}' '{"name":"projects/123456/notificationChannels/456","type":"pubsub","enabled":true,"labels":{"topic":"projects/example-project/topics/wrong"}}'; do
 : > "$LOG"
 if TELEGRAM_RESPONSE="$response" run; then echo 'FAIL: invalid Telegram channel accepted' >&2; exit 1; fi
 no_writes || { echo 'FAIL: wrote before Telegram validation' >&2; exit 1; }
 if [[ "$response" == *'"slack"'* || "$response" == *'999999'* ]]; then
   if grep -q 'notificationChannels/456?fields=name,type,enabled,labels' "$LOG"; then echo 'FAIL: fetched labels before validation' >&2; exit 1; fi
 fi
done
: > "$LOG"
if CHANNEL_RESPONSE='{"name":"projects/123456/notificationChannels/123","type":"slack","enabled":false}' run; then echo 'FAIL: disabled merchant channel accepted' >&2; exit 1; fi
no_writes || { echo 'FAIL: wrote before channel validation' >&2; exit 1; }
for response in '{"name":"projects/999999/notificationChannels/123","type":"slack","enabled":true}' '{"name":"projects/123456/notificationChannels/123","type":"email","enabled":true}' '{"name":"projects/123456/notificationChannels/999","type":"slack","enabled":true}' '{}'; do
 : > "$LOG"
 if CHANNEL_RESPONSE="$response" run; then echo 'FAIL: invalid merchant channel accepted' >&2; exit 1; fi
 no_writes || { echo 'FAIL: wrote before channel validation' >&2; exit 1; }
done
: > "$LOG"
if UPTIME_CHANGE='.httpCheck.path="/wrong"' run; then echo 'FAIL: bad created uptime accepted' >&2; exit 1; fi
if grep -q -- '--request POST.*alertPolicies' "$LOG"; then echo 'FAIL: alert created for bad uptime' >&2; exit 1; fi
: > "$LOG"
if DISABLED_RESPONSE=true run; then echo 'FAIL: disabled created policy accepted' >&2; exit 1; fi
grep -q 'Alert policy drift' "$dir/out" || { cat "$dir/out"; echo 'FAIL: missing created-policy validation' >&2; exit 1; }
for change in '.validity={"code":3}' '.alertStrategy.notificationPrompts=["CLOSED"]' '.alertStrategy.autoClose="3600s"' '.notificationChannels=["projects/example-project/notificationChannels/999"]' '.conditions[0].conditionThreshold.thresholdValue=2' '.conditions[0].conditionThreshold.trigger=false' '.conditions[0].conditionThreshold.trigger=null'; do
 : > "$LOG"
 if RESPONSE_CHANGE="$change" run; then echo "FAIL: created policy drift accepted: $change" >&2; exit 1; fi
 grep -q 'Alert policy drift' "$dir/out" || { cat "$dir/out"; echo 'FAIL: wrong creation error' >&2; exit 1; }
 done
: > "$LOG"
run || { cat "$dir/out"; echo 'FAIL: creation' >&2; exit 1; }
[[ "$(grep -c -- '--request POST' "$LOG")" == 2 ]] || { echo 'FAIL: policy not created' >&2; exit 1; }
payload="$(cat "$LOG.policy-post")"
: > "$LOG"
MERCHANT=other CHECK_NAME=check-456 run || { cat "$dir/out"; echo 'FAIL: second merchant creation' >&2; exit 1; }
other="$(cat "$LOG.policy-post")"
printf '%s\n' "$payload" > "$dir/policy-one.json"
printf '%s\n' "$other" > "$dir/policy-two.json"
jq '.conditions[0].conditionThreshold.aggregations[0].groupByFields=["metric.label.synthetic_source"]' "$dir/policy-one.json" > "$dir/policy-malformed.json"
if jq -se -f "$root/03_co-signer/tests/monitoring-policy-series-mock.jq" "$dir/policy-malformed.json" "$dir/policy-two.json" >/dev/null 2>&1; then
  echo 'FAIL: evaluator accepted grouping by synthetic source' >&2; exit 1
fi
jq -se -f "$root/03_co-signer/tests/monitoring-policy-series-mock.jq" "$dir/policy-one.json" "$dir/policy-two.json" >/dev/null
jq 'del(.conditions[0].conditionThreshold.trigger)' "$dir/policy-one.json" > "$dir/policy-absent.json"
jq -se -f "$root/03_co-signer/tests/monitoring-policy-series-mock.jq" "$dir/policy-absent.json" "$dir/policy-two.json" >/dev/null || { echo 'FAIL: missing trigger default rejected' >&2; exit 1; }
for value in false null '{}' '{"count":2}' '"invalid"'; do
 jq --argjson value "$value" '.conditions[0].conditionThreshold.trigger=$value' "$dir/policy-one.json" > "$dir/policy-malformed.json"
 if jq -se -f "$root/03_co-signer/tests/monitoring-policy-series-mock.jq" "$dir/policy-malformed.json" "$dir/policy-two.json" >/dev/null 2>&1; then
   echo "FAIL: evaluator accepted trigger $value" >&2; exit 1
 fi
done
[[ "$(jq -r '.conditions[0].conditionThreshold.filter' <<< "$payload")" != "$(jq -r '.conditions[0].conditionThreshold.filter' <<< "$other")" ]]
jq -e '
  . as $p | .conditions[0].conditionThreshold as $c | $c.aggregations[0] as $a |
  $p.displayName == "frozen-runner-test-cosigner-health-failure" and
  $p.enabled == true and $p.alertStrategy.notificationPrompts == ["OPENED"] and
  $p.notificationChannels == ["projects/example-project/notificationChannels/123","projects/example-project/notificationChannels/456"] and
  all(["resource.label.project_id=\"example-project\"", "resource.label.location=\"asia-northeast1\"", "resource.label.namespace_name=\"frozen-runner-cosigner-monitoring\"", "resource.label.service_name=\"frozen-runner-test-cosigner\""][]; . as $part | $c.filter | contains($part)) and
  $a.alignmentPeriod == "300s" and $a.perSeriesAligner == "ALIGN_NEXT_OLDER" and $a.crossSeriesReducer == "REDUCE_COUNT_FALSE" and
  (($a.groupByFields // []) | index("metric.label.checker_location") == null) and
  $c.comparison == "COMPARISON_GT" and $c.thresholdValue == 1 and $c.duration == "300s" and
  $c.evaluationMissingData == "EVALUATION_MISSING_DATA_NO_OP" and (if ($c | has("trigger")) then $c.trigger else {count:1} end) == {count:1} and
  all([[[true,true],false],[[true,false],false],[[false,false],true]][]; ((.[0] | map(select(. == false)) | length) > $c.thresholdValue) == .[1])
' <<< "$payload" >/dev/null
uptime="$(bash "$dir/03_co-signer/scripts/lib/monitoring-payloads.sh" uptime example-project asia-northeast1 frozen-runner-cosigner-monitoring frozen-runner-test-cosigner)"
export CHECKS="$(jq -cn --argjson x "$uptime" '{uptimeCheckConfigs:[$x+{name:"projects/123456/uptimeCheckConfigs/check-123"}]}')"
policy="$(jq -c '. + {name:"projects/123456/alertPolicies/456",creationRecord:{},mutationRecord:{}} | .conditions[0].name="projects/123456/alertPolicies/456/conditions/789"' <<< "$payload")"
export POLICIES="$(jq -cn --argjson p "$(jq '.notificationChannels |= .[0:1]' <<<"$policy")" '{alertPolicies:[$p]}')"
: > "$LOG"
if run; then echo 'FAIL: Slack-only policy accepted without migration' >&2; exit 1; fi
grep -q -- '--migrate-telegram' "$dir/out" || { cat "$dir/out"; exit 1; }
no_writes || { echo 'FAIL: normal rerun wrote Slack-only policy' >&2; exit 1; }
: > "$LOG"
run --migrate-telegram || { cat "$dir/out"; echo 'FAIL: migration' >&2; exit 1; }
[[ "$(grep -c -- '--request PATCH' "$LOG")" == 1 ]] || exit 1
grep -q -- '--request GET.*alertPolicies/456' "$LOG" || { cat "$LOG" >&2; echo 'FAIL: missing readback' >&2; exit 1; }
if grep -q 'notificationChannels/123?fields=.*labels' "$LOG" || grep -q 'fields=.*labels/topic' "$LOG"; then echo 'FAIL: unsafe label request' >&2; exit 1; fi
if grep -Eq ' create |--request POST' "$LOG"; then echo 'FAIL: migration created resources' >&2; exit 1; fi
: > "$LOG"
if READBACK_FAIL=1 run --migrate-telegram; then echo 'FAIL: readback failure accepted' >&2; exit 1; fi
export POLICIES="$(jq -cn --argjson p "$policy" '{alertPolicies:[$p]}')"
: > "$LOG"
run --migrate-telegram || { cat "$dir/out"; exit 1; }
no_writes || { echo 'FAIL: matching migration wrote' >&2; exit 1; }
for change in '.notificationChannels += ["projects/example-project/notificationChannels/789"]' '.conditions[0].conditionThreshold.thresholdValue=2'; do
 export POLICIES="$(jq -cn --argjson p "$(jq "$change" <<<"$policy")" '{alertPolicies:[$p]}')"
 : > "$LOG"
 if run --migrate-telegram; then echo 'FAIL: migration accepted policy drift' >&2; exit 1; fi
 no_writes || { echo 'FAIL: migration wrote on drift' >&2; exit 1; }
done
export POLICIES='{}'
: > "$LOG"
if run --migrate-telegram; then echo 'FAIL: migration created missing policy' >&2; exit 1; fi
no_writes || { echo 'FAIL: migration created missing resources' >&2; exit 1; }
export POLICIES="$(jq -cn --argjson p "$policy" '{alertPolicies:[$p,$p]}')"
: > "$LOG"
if run --migrate-telegram; then echo 'FAIL: migration accepted duplicate policies' >&2; exit 1; fi
no_writes || { echo 'FAIL: migration wrote on duplicates' >&2; exit 1; }
export PAGED=1 PAGE_ONE='{"alertPolicies":[],"nextPageToken":"second","totalSize":12}'
export PAGE_TWO="$(jq -cn --argjson p "$policy" '{alertPolicies:[$p],totalSize:9}')"
: > "$LOG"
run || { cat "$dir/out"; echo 'FAIL: policy on second page' >&2; exit 1; }
no_post || { echo 'FAIL: POST on matching second page' >&2; exit 1; }
export PAGE_ONE="$(jq -cn --argjson p "$policy" '{alertPolicies:[$p],nextPageToken:"second"}')"
: > "$LOG"
if run; then echo 'FAIL: duplicate across pages' >&2; exit 1; fi
no_writes || { echo 'FAIL: wrote on duplicate pages' >&2; exit 1; }
export PAGE_ONE='{"alertPolicies":[],"nextPageToken":"second"}' PAGE_TWO='{"error":{"status":"PERMISSION_DENIED"}}'
: > "$LOG"
if run; then echo 'FAIL: policy second page error ignored' >&2; exit 1; fi
no_writes || { echo 'FAIL: wrote after policy page error' >&2; exit 1; }
unset PAGED PAGE_ONE PAGE_TWO
export POLICIES="$(jq -cn --argjson p "$policy" '{alertPolicies:[$p]}')"
: > "$LOG"
run || { cat "$dir/out"; echo 'FAIL: existing policy' >&2; exit 1; }
 no_post
 printf 'NETWORK_NAME=frozen-runner-vpc\nMONITORING_SLACK_CHANNEL=projects/123456/notificationChannels/123\nMONITORING_TELEGRAM_CHANNEL=projects/example-project/notificationChannels/456\nMONITORING_TELEGRAM_TOPIC=projects/example-project/topics/telegram\n' > "$dir/module.sh"
 : > "$LOG"
 run || { cat "$dir/out"; echo 'FAIL: numeric configured channel rejected' >&2; exit 1; }
 no_post
 printf 'NETWORK_NAME=frozen-runner-vpc\nMONITORING_SLACK_CHANNEL=projects/example-project/notificationChannels/123\nMONITORING_TELEGRAM_CHANNEL=projects/example-project/notificationChannels/456\nMONITORING_TELEGRAM_TOPIC=projects/example-project/topics/telegram\n' > "$dir/module.sh"
export POLICIES="$(jq -cn --argjson p "$(jq '.notificationChannels=["projects/123456/notificationChannels/456","projects/123456/notificationChannels/123"] | .severity="SEVERITY_UNSPECIFIED" | .alertStrategy.autoClose="604800s" | del(.conditions[0].conditionThreshold.trigger)' <<< "$policy")" '{alertPolicies:[$p]}')"
: > "$LOG"
run || { cat "$dir/out"; echo 'FAIL: documented server defaults or numeric channel rejected' >&2; exit 1; }
no_post
for change in '.enabled=false' '.notificationChannels=["projects/example-project/notificationChannels/999"]' '.conditions[0].conditionThreshold.thresholdValue=2' '.conditions[0].name="projects/999999/alertPolicies/456/conditions/789"' '.validity={"code":3}' '.conditions[0].conditionThreshold.trigger=false' '.conditions[0].conditionThreshold.trigger=null'; do
 export POLICIES="$(jq -cn --argjson p "$(jq "$change" <<< "$policy")" '{alertPolicies:[$p]}')"
 : > "$LOG"
 if run; then echo "FAIL: accepted drift $change" >&2; exit 1; fi
 no_writes || { echo 'FAIL: wrote before policy validation' >&2; exit 1; }
done
export POLICIES="$(jq -cn --argjson p "$policy" '{alertPolicies:[$p,$p]}')"
: > "$LOG"
if run; then echo 'FAIL: duplicate policies accepted' >&2; exit 1; fi
no_writes || { echo 'FAIL: wrote before duplicate check' >&2; exit 1; }
export POLICIES="$(jq -cn --argjson p "$(jq '.name="projects/999999/alertPolicies/456"' <<< "$policy")" '{alertPolicies:[$p]}')"
: > "$LOG"
if run; then echo 'FAIL: foreign policy name accepted' >&2; exit 1; fi
no_writes || { echo 'FAIL: wrote before name validation' >&2; exit 1; }
unset CHECKS
export POLICIES="$(jq -cn --argjson p "$policy" '{alertPolicies:[$p]}')"
: > "$LOG"
if run; then echo 'FAIL: orphan policy accepted' >&2; exit 1; fi
no_writes || { echo 'FAIL: wrote before orphan check' >&2; exit 1; }
echo 'mock policy tests passed (not E2E)'
