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
     printf '%s\n' '[{"name":"projects/test-project/uptimeCheckConfigs/check-1","displayName":"sample-main-app-health","httpCheck":{"path":"/old","headers":{"X-UPTIME-TOKEN":"******"},"maskHeaders":true}},{"name":"projects/test-project/uptimeCheckConfigs/other","displayName":"sample-main-app-health-other"}]' | jq --arg d "${DUPLICATE:-}" --arg invalid "${INVALID_ID:-}" 'if $d == "uptime" then . + [.[0] | .name += "-duplicate"] else . end | if $invalid == "yes" then .[0].name += "?bad" elif $invalid == "missing" then del(.[0].name) elif $invalid == "null" then .[0].name = null elif $invalid == "newline" then .[0].name += "\n" else . end'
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
 'monitoring uptime create '*) echo projects/test-project/uptimeCheckConfigs/check-1 ;;
 'monitoring uptime update '*) ;;
 'monitoring policies create '*) for arg in "$@"; do case "$arg" in --policy-from-file=*) cp "${arg#*=}" "$PAYLOAD";; esac; done ;;
 *) echo "unexpected gcloud: $*" >&2; exit 1 ;;
esac
MOCK
cat >"$tmp/bin/curl" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$LOG"
case "$*" in
 *uptimeCheckConfigs*updateMask=*)
   cat <&3 >"$UPTIME_PAYLOAD"
   if [[ "${PATCH_FAILURE:-}" == yes ]]; then printf '{"error":"failure"}\n403'; exit; fi
   printf '{"name":"projects/test-project/uptimeCheckConfigs/check-1"}\n200'
   exit ;;
 *uptimeCheckConfigs*)
   if env | grep -Fq 'fixture-uptime-value'; then exit 1; fi
   jq -e '.monitoredResource.type == "uptime_url" and .monitoredResource.labels.host == "app.example.com" and .period == "300s" and .timeout == "10s" and .httpCheck.path == "/api/health" and .httpCheck.useSsl and .httpCheck.validateSsl and .httpCheck.maskHeaders and .httpCheck.headers["X-UPTIME-TOKEN"] == "fixture-uptime-value"' >/dev/null
   if [[ "${API_FAILURE:-}" == yes ]]; then printf '{"error":"fixture-uptime-value"}\n403'; exit; fi
   printf '{"name":"projects/test-project/uptimeCheckConfigs/check-1"}\n201'
   exit ;;
 *alertPolicies*) cat >/dev/null; cat <&3 >"$PAYLOAD" ;;
 *) exit 1 ;;
esac
printf '{}\n200'
MOCK
chmod +x "$tmp/bin/gcloud" "$tmp/bin/curl"
export PATH="$tmp/bin:$PATH" LOG="$tmp/log" PAYLOAD="$tmp/payload" UPTIME_PAYLOAD="$tmp/uptime-payload" EXISTS=no SLACK='' TELEGRAM=''
entry="$tmp/04_monitor/scripts/09_setup-main-app-monitoring.sh"
run() { : >"$LOG"; bash "$entry" >/dev/null; }
cat >"$tmp/terminal_driver.py" <<'PY'
import os, pty, select, sys, time
pid, fd = pty.fork()
if pid == 0:
    os.execvp('bash', ['bash', os.environ['ENTRY']])
output = b''
sent = False
result = 0
deadline = time.monotonic() + 15
while time.monotonic() < deadline:
    ready, _, _ = select.select([fd], [], [], 0.2)
    if ready:
        try: data = os.read(fd, 4096)
        except OSError: break
        if not data: break
        output += data
        if not sent and '請輸入 X-UPTIME-TOKEN：'.encode() in output:
            os.write(fd, {'valid': b'fixture-uptime-value\n', 'blank': b'   \n', 'cancel': b'\x03'}[sys.argv[1]])
            sent = True
    result, status = os.waitpid(pid, os.WNOHANG)
    if result: break
else:
    os.kill(pid, 9)
    os.waitpid(pid, 0)
    print('prompt timeout', file=sys.stderr)
    sys.exit(2)
if not sent:
    print('missing secure token prompt', file=sys.stderr)
    sys.exit(2)
if b'fixture-uptime-value' in output:
    print('token leaked to terminal', file=sys.stderr)
    sys.exit(2)
sys.exit(os.waitstatus_to_exitcode(status) if result else os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))
PY
export ENTRY="$entry"
: >"$LOG"
python3 "$tmp/terminal_driver.py" valid
if grep -F 'fixture-uptime-value' "$LOG"; then echo 'token leaked to log' >&2; exit 1; fi
jq -e '.documentation == {content:"⚠️ Frozen Runner｜主應用程式無法正常存取（health check 失敗）",mimeType:"text/markdown"}' "$PAYLOAD" >/dev/null || { echo 'create documentation missing or incorrect' >&2; exit 1; }
grep -q 'uptimeCheckConfigs' "$LOG"
jq -e '.displayName == "Health, Beta" and (has("notificationChannels") | not) and (has("userLabels") | not) and .alertStrategy.notificationPrompts == ["OPENED","CLOSED"] and .conditions[0].conditionThreshold.duration == "300s" and (.conditions[0].conditionThreshold.filter | contains("check-1"))' "$PAYLOAD" >/dev/null || { echo 'create payload unexpectedly includes channels or labels or prompts' >&2; exit 1; }
: >"$LOG"
if API_FAILURE=yes python3 "$tmp/terminal_driver.py" valid; then
  echo 'expected API failure' >&2; exit 1
else
  rc=$?
  if [[ "$rc" != 1 ]]; then echo "unexpected API failure status: $rc" >&2; exit 1; fi
fi
grep -q 'uptimeCheckConfigs' "$LOG" || { echo 'missing uptime POST after API failure' >&2; exit 1; }
if grep -F 'fixture-uptime-value' "$LOG"; then echo 'token leaked to log' >&2; exit 1; fi
if grep -Eq 'policies create|--request PATCH' "$LOG"; then echo 'policy mutation after API failure' >&2; exit 1; fi
for mode in blank cancel; do
  : >"$LOG"
  if python3 "$tmp/terminal_driver.py" "$mode"; then echo "expected $mode failure" >&2; exit 1; fi
  if grep -Eq 'uptimeCheckConfigs|policies create|--request PATCH' "$LOG"; then echo "mutation after $mode" >&2; exit 1; fi
done
: >"$LOG"
python3 - "$entry" <<'PY'
import errno, os, sys

pid = os.fork()
if pid == 0:
    try:
        os.setsid()
        try:
            fd = os.open('/dev/tty', os.O_RDONLY | os.O_NONBLOCK)
        except OSError as error:
            if error.errno not in (errno.ENXIO, errno.ENODEV):
                raise
        else:
            os.close(fd)
            raise RuntimeError('subprocess still has a controlling terminal')
        null = os.open(os.devnull, os.O_RDWR)
        for fd in (0, 1, 2):
            os.dup2(null, fd)
        os.execvp('bash', ['bash', sys.argv[1]])
    except Exception as error:
        print(f'no-terminal setup failed: {error}', file=sys.stderr, flush=True)
        os._exit(125)
_, status = os.waitpid(pid, 0)
if not os.WIFEXITED(status) or os.WEXITSTATUS(status) != 1:
    sys.exit('expected no terminal failure with exit status 1')
PY
if grep -Eq 'uptimeCheckConfigs|policies create|--request PATCH' "$LOG"; then echo 'mutation without terminal' >&2; exit 1; fi
export EXISTS=yes
run
if grep -Eq 'monitoring uptime update|headers|maskHeaders|\*\*\*\*\*\*' "$LOG"; then echo 'existing check leaked or used unsafe update' >&2; exit 1; fi
grep -Fq 'https://monitoring.googleapis.com/v3/projects/test-project/uptimeCheckConfigs/check-1?updateMask=httpCheck.path,httpCheck.requestMethod,httpCheck.acceptedResponseStatusCodes,period,timeout' "$LOG" || { echo 'missing scoped uptime PATCH' >&2; exit 1; }
jq -e '. == {httpCheck:{path:"/api/health",requestMethod:"GET",acceptedResponseStatusCodes:[{statusValue:200}]},period:"300s",timeout:"10s"}' "$UPTIME_PAYLOAD" >/dev/null || { echo 'unexpected uptime PATCH payload' >&2; exit 1; }
if grep -Eq 'headers|maskHeaders|\*\*\*\*\*\*|/old' "$UPTIME_PAYLOAD"; then echo 'unsafe uptime PATCH payload' >&2; exit 1; fi
grep -Eq 'alertPolicies/policy-1\?updateMask=conditions,alertStrategy\.notificationPrompts([[:space:]]|$)' "$LOG"
jq -e '(has("documentation") | not) and (has("notificationChannels") | not) and (has("userLabels") | not) and .alertStrategy.notificationPrompts == ["OPENED","CLOSED"] and .conditions[0].name == "projects/test-project/alertPolicies/policy-1/conditions/condition-1" and .conditions[1].name == "projects/test-project/alertPolicies/policy-1/conditions/other"' "$PAYLOAD" >/dev/null
if grep -q 'monitoring channels' "$LOG"; then echo 'unexpected monitoring channels call' >&2; exit 1; fi
: >"$LOG"
if INVALID_ID=yes bash "$entry" >/dev/null 2>&1; then echo 'expected invalid check ID failure' >&2; exit 1; fi
if grep -q -- '--request PATCH' "$LOG"; then echo 'mutation after invalid check ID' >&2; exit 1; fi
for invalid in newline missing null; do
  : >"$LOG"
  if INVALID_ID="$invalid" bash "$entry" >/dev/null 2>&1; then echo "expected $invalid check name failure" >&2; exit 1; fi
  if grep -q -- '--request PATCH' "$LOG"; then echo "mutation after $invalid check name" >&2; exit 1; fi
done
: >"$LOG"
if PATCH_FAILURE=yes bash "$entry" >/dev/null 2>&1; then echo 'expected uptime PATCH failure' >&2; exit 1; fi
if grep -Eq 'alertPolicies/|uptime (create|update)' "$LOG"; then echo 'unexpected mutation after uptime PATCH failure' >&2; exit 1; fi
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
