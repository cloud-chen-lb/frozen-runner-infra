#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/global-env" "$tmp/04_monitor/scripts/env" "$tmp/04_monitor/scripts/lib"
cp "$root/scripts/00_env.sh" "$tmp/04_monitor/scripts/"
cp "$root/scripts/lib/monitoring-api.sh" "$root/scripts/lib/attach-alert.sh" "$tmp/04_monitor/scripts/lib/"
cat >"$tmp/global-env/env.sh" <<'ENV'
PROJECT_NAME=sample
GOOGLE_PROJECT_ID=test-project
ENV
cat >"$tmp/04_monitor/scripts/env/env.sh" <<'ENV'
MONITORING_MAIN_APP_POLICY_NAME=main-policy
ENV
cat >"$tmp/bin/gcloud" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$LOG"
case "$*" in
 'beta monitoring channels list '*) [[ "${CHANNEL_FAIL:-}" != yes ]] || exit 1; cat "$CHANNELS" ;;
 'monitoring policies list '*) [[ "${POLICY_FAIL:-}" != yes ]] || exit 1; cat "$POLICIES" ;;
 'auth print-access-token '*) printf 'dummy-token\n' ;;
 *) exit 1 ;;
esac
MOCK
cat >"$tmp/bin/curl" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
cat >/dev/null
printf '%s\n' "$*" >>"$LOG"
cat <&3 >"$PAYLOAD"
printf '{}\n200'
MOCK
chmod +x "$tmp/bin/gcloud" "$tmp/bin/curl"
export PATH="$tmp/bin:$PATH" LOG="$tmp/log" PAYLOAD="$tmp/payload" CHANNELS="$tmp/channels" POLICIES="$tmp/policies"
scripts="$tmp/04_monitor/scripts"

reject_without_cloud() {
  local entry="$1"
  shift
  : >"$LOG"
  if bash "$entry" "$@" >"$tmp/out" 2>&1; then echo "FAIL: accepted $*" >&2; exit 1; fi
  [[ ! -s "$LOG" ]] || { echo 'FAIL: invalid input called gcloud' >&2; exit 1; }
}

run_scenarios() {
  local entry="$1" target="$2"
  shift 2
  local policy=main-policy
  [[ "$target" == main-app ]] || policy="sample-${target}-cosigner-health-failure"
  local channel="projects/test-project/notificationChannels/$id"
  local other_channel="projects/test-project/notificationChannels/$other"
  local scenario
  for scenario in missing-key null-channels empty present other no-channel duplicate-channel channel-fail no-policy duplicate-policy policy-fail wrong-type wrong-display wrong-name trailing-newline numeric-project; do
    jq -n --arg display "$policy" '[{name:"projects/test-project/alertPolicies/policy-1",displayName:$display,notificationChannels:[]}]' >"$POLICIES"
    if [[ "$target" != main-app ]]; then jq '.[0].alertStrategy = {notificationChannelStrategy:[{notificationChannelNames:["other"],renotifyInterval:"900s"}]}' "$POLICIES" >"$tmp/j"; mv "$tmp/j" "$POLICIES"; fi
    jq -n --arg name "$channel" --arg display "sample-alert-channel-$kind" --arg type "$type" '[{name:$name,displayName:$display,type:$type}]' >"$CHANNELS"
    unset CHANNEL_FAIL POLICY_FAIL || :
    case "$scenario" in
      missing-key) jq 'del(.[0].notificationChannels)' "$POLICIES" >"$tmp/j"; mv "$tmp/j" "$POLICIES" ;;
      null-channels) jq '.[0].notificationChannels=null' "$POLICIES" >"$tmp/j"; mv "$tmp/j" "$POLICIES" ;;
      present) jq --arg c "$channel" '.[0].notificationChannels=[$c]' "$POLICIES" >"$tmp/j"; mv "$tmp/j" "$POLICIES" ;;
      other) jq --arg c "$other_channel" '.[0].notificationChannels=[$c]' "$POLICIES" >"$tmp/j"; mv "$tmp/j" "$POLICIES" ;;
      no-channel) echo '[]' >"$CHANNELS" ;;
      duplicate-channel) jq '. + .' "$CHANNELS" >"$tmp/j"; mv "$tmp/j" "$CHANNELS" ;;
      channel-fail) export CHANNEL_FAIL=yes ;;
      no-policy) echo '[]' >"$POLICIES" ;;
      duplicate-policy) jq '. + .' "$POLICIES" >"$tmp/j"; mv "$tmp/j" "$POLICIES" ;;
      policy-fail) export POLICY_FAIL=yes ;;
      wrong-type) jq '.[0].type="other"' "$CHANNELS" >"$tmp/j"; mv "$tmp/j" "$CHANNELS" ;;
      wrong-display) jq '.[0].displayName="other"' "$CHANNELS" >"$tmp/j"; mv "$tmp/j" "$CHANNELS" ;;
      wrong-name) jq '.[0].name="projects/other/notificationChannels/71"' "$CHANNELS" >"$tmp/j"; mv "$tmp/j" "$CHANNELS" ;;
      trailing-newline) jq '.[0].name += "\n"' "$CHANNELS" >"$tmp/j"; mv "$tmp/j" "$CHANNELS" ;;
      numeric-project) jq '.[0].name |= sub("test-project"; "12345")' "$CHANNELS" >"$tmp/j"; mv "$tmp/j" "$CHANNELS"; channel="projects/12345/notificationChannels/$id" ;;
    esac
    : >"$LOG"
    case "$scenario" in
      empty|missing-key|present|other|numeric-project)
        if ! bash "$entry" "$@" >"$tmp/out" 2>&1; then cat "$tmp/out" >&2; echo "FAIL: $kind $target $scenario" >&2; exit 1; fi
        if [[ "$target" == main-app ]]; then
          grep -Fq 'updateMask=notificationChannels,alertStrategy.notificationChannelStrategy' "$LOG"
          jq -e --arg c "$channel" '.alertStrategy.notificationChannelStrategy == [{notificationChannelNames:[$c],renotifyInterval:"1800s"}] and (.notificationChannels | index($c) != null)' "$PAYLOAD" >/dev/null
        elif [[ "$scenario" == present ]]; then ! grep -q -- '--request PATCH' "$LOG" || exit 1; else
          grep -Fq -- 'https://monitoring.googleapis.com/v3/projects/test-project/alertPolicies/policy-1?updateMask=notificationChannels' "$LOG"
          expected="$(jq -nc --arg c "$channel" --arg o "$other_channel" --arg s "$scenario" 'if $s == "other" then [$o,$c] else [$c] end')"
          jq -e --argjson expected "$expected" 'keys == ["name","notificationChannels"] and .name == "projects/test-project/alertPolicies/policy-1" and .notificationChannels == $expected' "$PAYLOAD" >/dev/null
        fi ;;
      *) if bash "$entry" "$@" >"$tmp/out" 2>&1; then echo "FAIL: accepted $kind $target $scenario" >&2; exit 1; fi
         if grep -Eq -- '--request PATCH|channels create' "$LOG"; then echo 'FAIL: unexpected mutation' >&2; exit 1; fi ;;
    esac
    case "$scenario" in
      no-channel) grep -q '找不到管道' "$tmp/out" ;;
      channel-fail) grep -q '管道查詢失敗' "$tmp/out" ;;
      no-policy) grep -q '找不到政策' "$tmp/out" ;;
      policy-fail) grep -q '政策查詢失敗' "$tmp/out" ;;
    esac
    [[ "$(grep -c '^beta monitoring channels list ' "$LOG")" == 1 ]]
    if [[ "$target" != main-app ]] && grep '^monitoring policies list ' "$LOG" | grep -q 'alertStrategy'; then echo 'FAIL: merchant policy list requested alertStrategy' >&2; exit 1; fi
    case "$scenario" in
      empty|present|other|numeric-project|missing-key|no-policy|duplicate-policy|policy-fail)
        [[ "$(grep -c '^monitoring policies list ' "$LOG")" == 1 ]] ;;
    esac
    [[ "$scenario" == numeric-project ]] && channel="projects/test-project/notificationChannels/$id"
  done
}

for kind in slack telegram; do
  type=slack id=71 other=72
  main_entry="$root/scripts/10_attach-slack-to-main-app.sh"
  merchant_entry="$root/scripts/14_attach-slack-to-merchant.sh"
  if [[ "$kind" == telegram ]]; then
    type=pubsub id=72 other=71
    main_entry="$root/scripts/11_attach-telegram-to-main-app.sh"
    merchant_entry="$root/scripts/15_attach-telegram-to-merchant.sh"
  fi
  [[ -f "$main_entry" && -f "$merchant_entry" ]] || { printf 'FAIL: missing entry\n' >&2; exit 1; }
  cp "$main_entry" "$scripts/main.sh"
  cp "$merchant_entry" "$scripts/merchant.sh"
  reject_without_cloud "$scripts/main.sh" main-app
  reject_without_cloud "$scripts/main.sh" alpha
  reject_without_cloud "$scripts/merchant.sh"
  reject_without_cloud "$scripts/merchant.sh" Main-App
  reject_without_cloud "$scripts/merchant.sh" main-app
  reject_without_cloud "$scripts/merchant.sh" alpha extra
  run_scenarios "$scripts/main.sh" main-app
  run_scenarios "$scripts/merchant.sh" alpha alpha
  channel="projects/test-project/notificationChannels/$id"
  other_channel="projects/test-project/notificationChannels/$other"
  jq -n --arg c "$channel" --arg o "$other_channel" '[{name:"projects/test-project/alertPolicies/policy-1",displayName:"main-policy",notificationChannels:[$c,$o],alertStrategy:{notificationChannelStrategy:[{notificationChannelNames:[$c,$o],renotifyInterval:"900s"}]}}]' >"$POLICIES"
  jq -n --arg c "$channel" --arg d "sample-alert-channel-$kind" --arg t "$type" '[{name:$c,displayName:$d,type:$t}]' >"$CHANNELS"
  : >"$LOG"
  bash "$scripts/main.sh" >"$tmp/out" 2>&1
  jq -e --arg c "$channel" --arg o "$other_channel" '.notificationChannels == [$c,$o] and .alertStrategy.notificationChannelStrategy == [{notificationChannelNames:[$o],renotifyInterval:"900s"},{notificationChannelNames:[$c],renotifyInterval:"1800s"}]' "$PAYLOAD" >/dev/null
  jq --slurpfile p "$PAYLOAD" '.[0].alertStrategy = $p[0].alertStrategy' "$POLICIES" >"$tmp/j"; mv "$tmp/j" "$POLICIES"
  : >"$LOG"
  bash "$scripts/main.sh" >"$tmp/out" 2>&1
  if grep -q -- '--request PATCH' "$LOG"; then echo 'FAIL: rerun unexpectedly patched policy' >&2; exit 1; fi
done
printf 'attach alert tests passed\n'
