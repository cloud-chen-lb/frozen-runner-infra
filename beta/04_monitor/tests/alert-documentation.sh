#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
scripts="$tmp/beta/04_monitor/scripts"
mkdir -p "$tmp/bin" "$tmp/beta/global-env" "$scripts/env" "$scripts/lib" "$tmp/cloud-run-functions/telegram-notifier"
cp "$root/scripts/00_env.sh" "$scripts/"
cp "$root/scripts/lib/monitoring-api.sh" "$scripts/lib/"
cp "$root/../../cloud-run-functions/telegram-notifier/notifier.js" "$tmp/cloud-run-functions/telegram-notifier/"
for entry in 16_get-alert-policy-id.sh 17_update-slack-alert-documentation.sh; do
  if [[ -f "$root/scripts/$entry" ]]; then cp "$root/scripts/$entry" "$scripts/"; fi
done
cat >"$tmp/beta/global-env/env.sh" <<'ENV'
GOOGLE_PROJECT_ID=test-project
PROJECT_NAME=sample
ENV
cat >"$scripts/env/env.sh" <<'ENV'
MONITORING_MAIN_APP_POLICY_NAME=main-policy
ENV
cat >"$tmp/bin/gcloud" <<'MOCK'
#!/usr/bin/env bash
[[ "$#" == 3 && "$1" == auth && "$2" == print-access-token && "$3" == --project=test-project ]] || exit 1
printf 'dummy-token\n'
MOCK
cat >"$tmp/bin/curl" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
cat >/dev/null
method='' url=''
while [[ $# -gt 0 ]]; do
  case "$1" in
    --request) method="$2"; shift 2 ;;
    --header|--write-out|--data-binary) shift 2 ;;
    -q|--silent|--show-error) shift ;;
    https://*) url="$1"; shift ;;
    *) exit 1 ;;
  esac
done
printf '%s %s\n' "$method" "$url" >>"$LOG"
base='https://monitoring.googleapis.com/v3/projects/test-project/alertPolicies'
case "$method $url" in
  "GET $base") cat "$PAGE1"; printf '\n200' ;;
  "GET $base?pageToken=second") cat "$PAGE2"; printf '\n%s' "$PAGE2_STATUS" ;;
  "GET $base/101"|"GET $base/202") cat "$POLICY"; printf '\n%s' "$GET_STATUS" ;;
  "PATCH $base/101?updateMask=documentation.content"|"PATCH $base/202?updateMask=documentation.content,documentation.mime_type")
    cat <&3 >"$PAYLOAD"; printf '{}\n%s' "$PATCH_STATUS" ;;
  *) exit 1 ;;
esac
MOCK
chmod +x "$tmp/bin/gcloud" "$tmp/bin/curl"
export PATH="$tmp/bin:$PATH" LOG="$tmp/log" PAYLOAD="$tmp/payload" PAGE1="$tmp/page1" PAGE2="$tmp/page2" POLICY="$tmp/policy"
export PAGE2_STATUS=200 GET_STATUS=200 PATCH_STATUS=200
lookup="$scripts/16_get-alert-policy-id.sh"
update="$scripts/17_update-slack-alert-documentation.sh"
for entry in "$lookup" "$update"; do
  [[ -f "$entry" ]] || { printf 'FAIL: missing entry %s\n' "${entry##*/}" >&2; exit 1; }
done
reset_case() { : >"$LOG"; : >"$PAYLOAD"; : >"$tmp/out"; : >"$tmp/err"; }
failure() {
  if "$@" >"$tmp/out" 2>"$tmp/err"; then printf 'FAIL: unexpected success: %s\n' "$*" >&2; exit 1; fi
  [[ ! -s "$tmp/out" && -s "$tmp/err" ]]
}
no_patch() { ! grep -q '^PATCH ' "$LOG"; }
list_requests() {
  local expected='GET https://monitoring.googleapis.com/v3/projects/test-project/alertPolicies'
  if [[ "$1" == 2 ]]; then expected+=$'\nGET https://monitoring.googleapis.com/v3/projects/test-project/alertPolicies?pageToken=second'; fi
  [[ "$(cat "$LOG")" == "$expected" ]] || { printf 'FAIL: unexpected lookup request sequence\n' >&2; exit 1; }
}
cat >"$PAGE1" <<'JSON'
{"alertPolicies":[{"name":"projects/test-project/alertPolicies/999","displayName":"main-policy-copy"}],"nextPageToken":"second"}
JSON
cat >"$PAGE2" <<'JSON'
{"alertPolicies":[{"name":"projects/test-project/alertPolicies/101","displayName":"main-policy"},{"name":"projects/test-project/alertPolicies/202","displayName":"sample-echox-cosigner-health-failure"}]}
JSON
reset_case
[[ "$(bash "$lookup" main-app)" == 101 ]]
list_requests 2
reset_case
[[ "$(bash "$lookup" co-signer echox)" == 202 ]]
list_requests 2
cp "$PAGE2" "$tmp/good-page"
reset_case
printf '{"alertPolicies":[]}\n' >"$PAGE2"
failure bash "$lookup" main-app
list_requests 2
reset_case
jq '.alertPolicies += [{"name":"projects/test-project/alertPolicies/101","displayName":"main-policy"}]' "$PAGE1" >"$tmp/new"; mv "$tmp/new" "$PAGE1"
cp "$tmp/good-page" "$PAGE2"
failure bash "$lookup" main-app
list_requests 2
reset_case
export PAGE2_STATUS=403
failure bash "$lookup" main-app
list_requests 2
export PAGE2_STATUS=200
reset_case
printf '{"alertPolicies":[{"name":"bad-name","displayName":"main-policy"}]}\n' >"$PAGE1"
failure bash "$lookup" main-app
list_requests 1
malformed_failures=0
for name in $'projects/test-project/alertPolicies/101\n' 'projects/bad project/alertPolicies/101'; do
  reset_case
  jq -n --arg name "$name" '{alertPolicies:[{name:$name,displayName:"main-policy"}]}' >"$PAGE1"
  if bash "$lookup" main-app >"$tmp/out" 2>"$tmp/err"; then
    printf 'FAIL: accepted malformed policy resource name: %q\n' "$name" >&2
    malformed_failures=$((malformed_failures + 1))
  elif [[ -s "$tmp/out" || ! -s "$tmp/err" ]]; then
    printf 'FAIL: malformed name failure output contract\n' >&2
    malformed_failures=$((malformed_failures + 1))
  fi
  list_requests 1
done
[[ "$malformed_failures" == 0 ]] || exit 1
reset_case
printf '{"alertPolicies":[{"name":"projects/123456789/alertPolicies/101","displayName":"main-policy"}]}\n' >"$PAGE1"
[[ "$(bash "$lookup" main-app)" == 101 ]]
list_requests 1
for args in '' 'main-app extra' 'co-signer Bad' 'co-signer' 'unknown'; do
  reset_case
  # 測試刻意拆分參數。
  # shellcheck disable=SC2086
  failure bash "$lookup" $args
  [[ ! -s "$LOG" ]]
done
cat >"$PAGE1" <<'JSON'
{"alertPolicies":[{"name":"projects/test-project/alertPolicies/999","displayName":"main-policy-copy"}],"nextPageToken":"second"}
JSON
cp "$tmp/good-page" "$PAGE2"
printf '{"documentation":{"content":"old"}}\n' >"$POLICY"
reset_case
bash "$update" main-app || { printf 'FAIL: automatic main-app update failed\n' >&2; exit 1; }
grep -Fxq 'PATCH https://monitoring.googleapis.com/v3/projects/test-project/alertPolicies/101?updateMask=documentation.content' "$LOG"
jq -e '.name == "projects/test-project/alertPolicies/101" and (.documentation.content | startswith("⚠️ Frozen Runner"))' "$PAYLOAD" >/dev/null
[[ "$(wc -l <"$LOG" | tr -d ' ')" == 4 ]]
reset_case
printf '{}\n' >"$POLICY"
bash "$update" co-signer echox || { printf 'FAIL: automatic co-signer update failed\n' >&2; exit 1; }
grep -Fxq 'PATCH https://monitoring.googleapis.com/v3/projects/test-project/alertPolicies/202?updateMask=documentation.content,documentation.mime_type' "$LOG"
jq -e '.name == "projects/test-project/alertPolicies/202" and (.documentation.content | contains("echox"))' "$PAYLOAD" >/dev/null
[[ "$(wc -l <"$LOG" | tr -d ' ')" == 4 ]]
reset_case
printf '{"alertPolicies":[]}\n' >"$PAGE2"
failure bash "$update" main-app
list_requests 2
reset_case
cp "$tmp/good-page" "$PAGE2"
jq '.alertPolicies += [{"name":"projects/test-project/alertPolicies/101","displayName":"main-policy"}]' "$PAGE1" >"$tmp/new"; mv "$tmp/new" "$PAGE1"
failure bash "$update" main-app
list_requests 2
reset_case
export PAGE2_STATUS=403
failure bash "$update" co-signer echox
list_requests 2
export PAGE2_STATUS=200
old_content=$'既有排查\n\n'
main_summary='⚠️ Frozen Runner｜主應用程式無法正常存取（health check 失敗）'
merchant_summary='⚠️ 商戶 other-merchant｜Co-Signer 無法正常存取（health check 失敗）'
jq -n --arg old "$old_content" '{name:"projects/test-project/alertPolicies/101",documentation:{content:$old,subject:"subject",links:[{displayName:"link",url:"https://example.com"}],mimeType:"text/plain"},conditions:[{displayName:"condition"}],notificationChannels:["channel"]}' >"$POLICY"
reset_case
bash "$update" 101 main-app
[[ "$(wc -l <"$LOG" | tr -d ' ')" == 2 ]]
! grep -q 'alertPolicies\($\|?\)' "$LOG"
grep -Fxq 'PATCH https://monitoring.googleapis.com/v3/projects/test-project/alertPolicies/101?updateMask=documentation.content' "$LOG"
jq -e --arg summary "$main_summary" --arg old "$old_content" 'keys == ["documentation","name"] and .name == "projects/test-project/alertPolicies/101" and (.documentation | keys == ["content"] and .content == ($summary + "\n\n" + $old))' "$PAYLOAD" >/dev/null
jq -n --slurpfile payload "$PAYLOAD" '{documentation:$payload[0].documentation}' >"$POLICY"
reset_case
bash "$update" 101 main-app
no_patch
jq -n --arg summary "$main_summary" --arg old "$old_content" '{documentation:{content:($summary + "\n" + $old)}}' >"$POLICY"
reset_case
bash "$update" 101 main-app
no_patch || { printf 'FAIL: identical summary with one newline triggered PATCH\n' >&2; exit 1; }
printf '{}\n' >"$POLICY"
reset_case
bash "$update" 202 co-signer other-merchant
grep -Fxq 'PATCH https://monitoring.googleapis.com/v3/projects/test-project/alertPolicies/202?updateMask=documentation.content,documentation.mime_type' "$LOG"
jq -e --arg summary "$merchant_summary" 'keys == ["documentation","name"] and .name == "projects/test-project/alertPolicies/202" and .documentation == {content:$summary,mimeType:"text/markdown"}' "$PAYLOAD" >/dev/null
for status in 404 403; do
  reset_case
  export GET_STATUS="$status"
  printf '{"error":{"code":%s,"status":"%s"}}\n' "$status" "$(if [[ "$status" == 404 ]]; then printf NOT_FOUND; else printf PERMISSION_DENIED; fi)" >"$POLICY"
  failure bash "$update" 101 main-app
  no_patch
done
export GET_STATUS=200 PATCH_STATUS=403
printf '{}\n' >"$POLICY"
# 使用既有說明，讓 PATCH 遮罩符合模擬端點。
printf '{"documentation":{"content":"old"}}\n' >"$POLICY"
reset_case
failure bash "$update" 101 main-app
[[ "$(wc -l <"$LOG" | tr -d ' ')" == 2 ]]
[[ "$(grep -c '^GET ' "$LOG")" == 1 && "$(grep -c '^PATCH ' "$LOG")" == 1 ]]
for args in '' 'abc main-app' 'main-app extra' 'co-signer Bad' 'co-signer' '101 main-app extra' '101 co-signer Bad' '101 co-signer' '101 unknown'; do
  reset_case
  # shellcheck disable=SC2086
  failure bash "$update" $args
  [[ ! -s "$LOG" ]]
done
printf 'alert documentation tests passed\n'
