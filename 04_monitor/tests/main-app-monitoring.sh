#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/global-env" "$tmp/04_monitor/scripts/env" "$tmp/04_monitor/scripts/lib"
mkdir -p "$tmp/cloud-run-functions/telegram-notifier"
cp "$root/scripts/lib/alert-summary.sh" "$tmp/04_monitor/scripts/lib/"
cp "$root/../cloud-run-functions/telegram-notifier/notifier.js" "$tmp/cloud-run-functions/telegram-notifier/"
cp "$root/scripts/lib/monitoring-api.sh" "$tmp/04_monitor/scripts/lib/"
[[ ! -f "$root/scripts/lib/alert-policy-patch.sh" ]] || cp "$root/scripts/lib/alert-policy-patch.sh" "$tmp/04_monitor/scripts/lib/"
cp "$root/scripts/00_env.sh" "$root/scripts/09_setup-main-app-monitoring.sh" "$tmp/04_monitor/scripts/"
cat >"$tmp/global-env/env.sh" <<'ENV'
PROJECT_NAME=sample
GOOGLE_PROJECT_ID=test-project
ENV
cat >"$tmp/04_monitor/scripts/env/env.sh" <<'ENV'
MAIN_APP_MONITORING_URL=https://app.example.com
MONITORING_MAIN_APP_POLICY_NAME="Health, Beta"
ENV
cat >"$tmp/bin/gcloud" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$LOG"
if [[ "$*" == *"${FAIL_ON:-NEVER_MATCH}"* ]]; then echo 'PERMISSION_DENIED' >&2; exit 1; fi
case "$*" in
 'auth print-access-token '*) echo dummy-token ;;
 'beta monitoring channels list '*)
   case "${CHANNEL_FAILURE:-}" in
     denied) exit 1 ;;
     missing) echo '[]' ;;
     duplicate) echo '[{"name":"projects/test-project/notificationChannels/71","displayName":"sample-alert-channel-slack","type":"slack"},{"name":"projects/test-project/notificationChannels/73","displayName":"sample-alert-channel-slack","type":"slack"}]' ;;
     *) echo '[{"name":"projects/test-project/notificationChannels/71","displayName":"sample-alert-channel-slack","type":"slack"},{"name":"projects/test-project/notificationChannels/72","displayName":"sample-alert-channel-telegram","type":"pubsub"}]' ;;
   esac ;;
 'monitoring uptime list-configs '*)
   if [[ "$EXISTS" == no ]]; then echo '[]'; else
     printf '%s\n' '[{"name":"projects/test-project/uptimeCheckConfigs/check-1","displayName":"sample-main-app-health"},{"name":"projects/test-project/uptimeCheckConfigs/other","displayName":"sample-main-app-health-other"}]' | jq --arg d "${DUPLICATE:-}" 'if $d == "uptime" then . + [.[0] | .name += "-duplicate"] else . end'
   fi ;;
 'monitoring policies list '*)
   if [[ "$EXISTS" == no ]]; then echo '[]'; else
     printf '%s\n' '[{"name":"projects/test-project/alertPolicies/policy-1","displayName":"Health, Beta","userLabels":{"owner":"retained"},"conditions":[{"name":"projects/test-project/alertPolicies/policy-1/conditions/condition-1","displayName":"Health, Beta"},{"name":"projects/test-project/alertPolicies/policy-1/conditions/other","displayName":"other-condition"}]},{"name":"projects/test-project/alertPolicies/other","displayName":"Health, Beta-other"}]' | jq --arg d "${DUPLICATE:-}" --arg scenario "${SCENARIO:-}" '
       if $d == "policy" then . + [.[0] | .name += "-duplicate"] else . end |
       if $scenario != "" then .[0].conditions[0].displayName = "renamed" | .[0].conditions[0].conditionThreshold = {duration:"60s",filter:"metric.type = \"monitoring.googleapis.com/uptime_check/check_passed\" AND metric.label.check_id = \"check-1\""} else . end |
       if $scenario == "compound" then .[0].conditions[0].conditionThreshold.filter += " OR metric.label.check_id = \"check-2\"" else . end |
       if $scenario == "lookalike" then .[0].conditions[0].conditionThreshold.filter |= sub("check-1";"check-10") else . end |
       if $scenario == "ambiguous" then .[0].conditions += [.[0].conditions[0] | .name += "-duplicate"] else . end'
   fi ;;
 'monitoring uptime create '*) [[ " $* " == *" --resource-labels=host=app.example.com,project_id=test-project "* ]] || { echo 'incorrect uptime host' >&2; exit 1; }; echo projects/test-project/uptimeCheckConfigs/check-1 ;;
 'monitoring uptime update '*) ;;
 'monitoring policies create '*) for arg in "$@"; do case "$arg" in --policy-from-file=*) cp "${arg#*=}" "$PAYLOAD";; esac; done ;;
 *) echo "unexpected gcloud: $*" >&2; exit 1 ;;
esac
MOCK
cat >"$tmp/bin/curl" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
cat >/dev/null
printf '%s\n' "$*" >>"$LOG"
case "$*" in
 *uptimeCheckConfigs*) cat <&3 >"$UPTIME_PAYLOAD" ;;
 *alertPolicies*) cat <&3 >"$PAYLOAD" ;;
 *) exit 1 ;;
esac
printf '{}\n200'
MOCK
chmod +x "$tmp/bin/gcloud" "$tmp/bin/curl"
export PATH="$tmp/bin:$PATH" LOG="$tmp/log" PAYLOAD="$tmp/payload" UPTIME_PAYLOAD="$tmp/uptime-payload" EXISTS=no SLACK='' TELEGRAM=''
entry="$tmp/04_monitor/scripts/09_setup-main-app-monitoring.sh"
run() { : >"$LOG"; bash "$entry" >/dev/null; }
run
jq -e '.documentation == {content:"⚠️ Frozen Runner｜主應用程式無法正常存取（health check 失敗）",mimeType:"text/markdown"}' "$PAYLOAD" >/dev/null || { echo 'create documentation missing or incorrect' >&2; exit 1; }
grep -q 'uptime create .*--resource-type=uptime-url.*--protocol=https.*--path=/api/health.*--request-method=get.*--status-codes=200.*--period=5.*--timeout=10' "$LOG"
jq -e '.displayName == "Health, Beta" and (has("notificationChannels") | not) and (has("userLabels") | not) and .alertStrategy.notificationPrompts == ["OPENED"] and .conditions[0].conditionThreshold.duration == "300s" and (.conditions[0].conditionThreshold.filter | contains("check-1"))' "$PAYLOAD" >/dev/null || { echo 'create payload unexpectedly includes channels or labels' >&2; exit 1; }
export EXISTS=yes
run
grep -Eq 'alertPolicies/policy-1\?updateMask=conditions,alertStrategy\.notificationPrompts([[:space:]]|$)' "$LOG"
jq -e '(has("documentation") | not) and (has("notificationChannels") | not) and (has("userLabels") | not) and .conditions[0].name == "projects/test-project/alertPolicies/policy-1/conditions/condition-1" and .conditions[1].name == "projects/test-project/alertPolicies/policy-1/conditions/other"' "$PAYLOAD" >/dev/null
grep -q 'uptime update .*--set-status-codes=200' "$LOG"
if grep -q 'monitoring channels' "$LOG"; then echo 'unexpected monitoring channels call' >&2; exit 1; fi
SCENARIO=renamed run
jq -e '(.conditions | length == 2) and .conditions[0].name == "projects/test-project/alertPolicies/policy-1/conditions/condition-1" and .conditions[0].conditionThreshold.duration == "300s" and .conditions[1].name == "projects/test-project/alertPolicies/policy-1/conditions/other"' "$PAYLOAD" >/dev/null || { echo 'renamed condition was not updated in place' >&2; exit 1; }
SCENARIO=lookalike run
jq -e '(.conditions | length == 3) and .conditions[0].conditionThreshold.duration == "60s" and .conditions[2].displayName == "Health, Beta"' "$PAYLOAD" >/dev/null || { echo 'similar check ID incorrectly matched' >&2; exit 1; }
: >"$LOG"
if SCENARIO=compound bash "$entry" >/dev/null 2>&1; then echo 'expected compound filter failure' >&2; exit 1; fi
if grep -Eq 'uptime (create|update)|policies create|--request PATCH' "$LOG"; then echo 'mutation after compound filter' >&2; exit 1; fi
: >"$LOG"
if SCENARIO=ambiguous bash "$entry" >/dev/null 2>&1; then echo 'expected ambiguous condition failure' >&2; exit 1; fi
if grep -Eq 'uptime (create|update)|policies create|--request PATCH' "$LOG"; then echo 'mutation after ambiguous condition' >&2; exit 1; fi
for failure in 'uptime list-configs' 'policies list'; do
  : >"$LOG"
  if FAIL_ON="$failure" bash "$entry" >/dev/null 2>&1; then echo "expected failure: $failure" >&2; exit 1; fi
  if grep -Eq 'uptime (create|update)|policies create|--request PATCH' "$LOG"; then echo 'mutation after query failure' >&2; exit 1; fi
done
for duplicate in uptime policy; do
  : >"$LOG"
  if DUPLICATE="$duplicate" bash "$entry" >/dev/null 2>&1; then echo "expected ambiguity failure: $duplicate" >&2; exit 1; fi
  if grep -Eq 'uptime (create|update)|policies create|--request PATCH' "$LOG"; then echo 'mutation after ambiguous query' >&2; exit 1; fi
done
printf 'main app monitoring tests passed\n'
