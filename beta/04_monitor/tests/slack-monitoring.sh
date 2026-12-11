#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/beta/global-env" "$tmp/beta/04_monitor/scripts/env" "$tmp/beta/04_monitor/scripts/lib"
scripts="$tmp/beta/04_monitor/scripts"
cp "$root/scripts/07_setup-slack-monitoring.sh" "$root/scripts/08_test-slack-monitoring.sh" "$scripts/"
cp "$root/scripts/00_env.sh" "$scripts/"
printf 'monitoring_api_slack_metric_preflight() { return 0; }\n' >"$scripts/lib/monitoring-api.sh"
cat >"$tmp/beta/global-env/env.sh" <<'ENV'
GOOGLE_PROJECT_ID=test-project
PROJECT_NAME=sample
EXEC_IAM_ACCOUNT=approved@example.com
ENV
printf 'MONITORING_SLACK_CHANNEL_NAME=alerts\n' >"$scripts/env/env.sh"
cat >"$tmp/bin/gcloud" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$LOG"
case "$*" in
  'auth list '*) [[ "${AUTH_FAIL:-no}" == no ]] || exit 1; printf '%s\n' "${ACCOUNT:-approved@example.com}" ;;
  'auth print-access-token'*) echo fake-access ;;
  'projects describe '*) echo 123456 ;;
  'beta monitoring channels list '*) printf '%s\n' '[{"name":"projects/test-project/notificationChannels/71","displayName":"sample-alert-channel-slack","enabled":true,"labels":{"channel_name":"alerts"}},{"name":"projects/test-project/notificationChannels/72","displayName":"custom-slack","enabled":true,"labels":{"channel_name":"alerts"}}]' ;;
  'monitoring policies create '*) echo projects/test-project/alertPolicies/123 ;;
esac
MOCK
cat >"$tmp/bin/curl" <<'MOCK'
#!/usr/bin/env bash
if [[ "$*" == *'--request POST'* ]]; then
  jq -c '{displayName,type,channel:.labels.channel_name}' >"$POST"
  printf '{"name":"projects/test-project/notificationChannels/71"}\n201\n'
elif [[ "$*" == *'/71?'* ]]; then
  printf '{"name":"projects/test-project/notificationChannels/71","type":"slack","enabled":true,"displayName":"%s","labels":{"channel_name":"alerts"}}\n200\n' "${MONITORING_SLACK_CHANNEL_DISPLAY_NAME:-sample-alert-channel-slack}"
elif [[ "${CURL_FAIL:-no}" == yes ]]; then
  exit 1
elif [[ "${EXISTING:-no}" == yes ]]; then
  if [[ -n "${CHANNEL_PAGE:-}" ]]; then printf '%s\n200\n' "$CHANNEL_PAGE"; else
    printf '{"notificationChannels":[{"name":"projects/test-project/notificationChannels/71","type":"slack","enabled":true,"displayName":"sample-alert-channel-slack","labels":{"channel_name":"alerts"}}]}\n200\n'
  fi
else
  printf '{"notificationChannels":[]}\n200\n'
fi
MOCK
chmod +x "$tmp/bin/gcloud" "$tmp/bin/curl"
export PATH="$tmp/bin:$PATH" LOG="$tmp/log" POST="$tmp/post" SCRIPTS="$scripts"
python3 - <<'PY'
import os, pty, select, sys, time

def run(script, extra=None, answers=()):
    env = os.environ.copy(); env.update(extra or {})
    pid, fd = pty.fork()
    if pid == 0:
        os.execvpe('bash', ['bash', os.path.join(env['SCRIPTS'], script)], env)
    output = b''; deadline = time.monotonic() + 15; sent = 0
    while time.monotonic() < deadline:
        ready, _, _ = select.select([fd], [], [], .1)
        if ready:
            try: data = os.read(fd, 65536)
            except OSError: break
            if not data: break
            output += data
            prompts = [b'[y/N]', b'Slack Bot User OAuth Token:' if script.startswith('07') else b'[received/N]']
            while sent < len(answers) and prompts[sent] in output:
                os.write(fd, (answers[sent] + '\n').encode()); sent += 1
    if time.monotonic() >= deadline:
        import signal
        os.kill(pid, signal.SIGKILL)
    _, status = os.waitpid(pid, 0)
    return os.waitstatus_to_exitcode(status), output.decode(errors='replace')

for display in ('sample-alert-channel-slack', 'custom-slack'):
    extra = {} if display.startswith('sample') else {'MONITORING_SLACK_CHANNEL_DISPLAY_NAME': display}
    code, out = run('07_setup-slack-monitoring.sh', extra, ('y', 'xoxb-fake-token'))
    assert code == 0, out
    import json
    assert json.load(open(os.environ['POST']))['displayName'] == display
    code, out = run('08_test-slack-monitoring.sh', extra, ('y', 'received'))
    assert code == 0, out
    assert '/notificationChannels/' + ('71' if display.startswith('sample') else '72') in out, out
    assert 'monitoring policies delete projects/test-project/alertPolicies/123' in open(os.environ['LOG']).read()
os.unlink(os.environ['POST'])
code, out = run('07_setup-slack-monitoring.sh', {'EXISTING':'yes'})
assert code == 0 and '/notificationChannels/71' in out and 'OAuth Token' not in out, out
unnamed = {'name':'projects/test-project/notificationChannels/99', 'type':'email', 'enabled':True}
intended = {'name':'projects/test-project/notificationChannels/71', 'type':'slack', 'enabled':True, 'displayName':'sample-alert-channel-slack', 'labels':{'channel_name':'alerts'}}
def run_page(record):
    return run('07_setup-slack-monitoring.sh', {'EXISTING':'yes', 'CHANNEL_PAGE':json.dumps({'notificationChannels':[record, intended]})})
code, out = run_page(unnamed)
assert code == 0 and '/notificationChannels/71' in out and 'OAuth Token' not in out, out
for invalid in (None, 42):
    code, out = run_page(dict(unnamed, displayName=invalid))
    assert code != 0 and not os.path.exists(os.environ['POST']), out
code, out = run('07_setup-slack-monitoring.sh', {'CURL_FAIL':'yes'})
assert code != 0 and not os.path.exists(os.environ['POST']), out
for extra in ({'ACCOUNT':'wrong@example.com'}, {'AUTH_FAIL':'yes'}, {'ACCOUNT':' '}):
    code, out = run('07_setup-slack-monitoring.sh', extra)
    assert code != 0 and not os.path.exists(os.environ['POST']), out
print('slack monitoring mock tests passed')
PY
