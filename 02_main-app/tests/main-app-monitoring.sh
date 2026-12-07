#!/usr/bin/env bash
set -euo pipefail

# 未知參數必須在任何外部呼叫之前拒絕；替身對所有呼叫一律失敗。
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf -- "${tmp}"' EXIT
for cmd in gcloud curl; do
  cat > "${tmp}/${cmd}" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "unexpected external call: ${0##*/}" >&2
exit 99
EOF
  chmod +x "${tmp}/${cmd}"
done
status=0
PATH="${tmp}:${PATH}" bash "${root}/02_main-app/scripts/24_setup-main-app-monitoring.sh" --invalid >"${tmp}/out" 2>"${tmp}/err" || status=$?
if [[ "${status}" != 2 ]] || grep -q 'unexpected external call' "${tmp}/err"; then
  printf 'FAIL: unknown argument must exit 2 without external calls (status %s)\n' "${status}" >&2
  exit 1
fi
printf 'PASS: unknown argument rejected without external calls\n'
cat >"${tmp}/global-env" <<'EOF'
PROJECT_NAME=test-project
GOOGLE_PROJECT_ID=example-project
GOOGLE_PROJECT_REGION=asia-east1
EXEC_IAM_ACCOUNT=test@example.com
EOF
cat >"${tmp}/module-env" <<'EOF'
POSTGRES_DATABASE_NAME=test
POSTGRES_APP_USER=test
POSTGRES_MIGRATION_USER=test
POSTGRES_VERSION=test
POSTGRES_EDITION=test
POSTGRES_CPU=1
POSTGRES_MEMORY_MB=1
POSTGRES_STORAGE_GB=1
MAIN_APP_MONITORING_HOST=''
EOF
cat >"${tmp}/shared-env" <<'EOF'
MONITORING_MAIN_APP_POLICY_NAME='Main App'
EOF
status=0
GLOBAL_ENV_FILE="${tmp}/global-env" MODULE_ENV_FILE="${tmp}/module-env" SHARED_MONITORING_ENV_FILE="${tmp}/shared-env" PATH="${tmp}:${PATH}" bash "${root}/02_main-app/scripts/24_setup-main-app-monitoring.sh" >"${tmp}/out" 2>"${tmp}/err" || status=$?
[[ "${status}" == 1 ]] && grep -q 'Main App 監控設定' "${tmp}/err" && ! grep -q 'unexpected external call' "${tmp}/err" || { printf 'FAIL: entry must validate host before external calls\n' >&2; exit 1; }

# 以下替身僅提供合成資源；任何預期外的呼叫皆失敗。
lib="${root}/02_main-app/scripts/lib/main-app-monitoring.sh"
[[ -f "${lib}" ]] || { printf 'FAIL: monitoring logic missing\n' >&2; exit 1; }
source "${lib}"
export GOOGLE_PROJECT_ID=example-project GOOGLE_PROJECT_REGION=asia-east1
export MAIN_APP_MONITORING_HOST=app.example.com MONITORING_MAIN_APP_POLICY_NAME='Main App'
export MONITORING_SLACK_CHANNEL=projects/example-project/notificationChannels/1
export MONITORING_TELEGRAM_CHANNEL=projects/example-project/notificationChannels/2
export MOCK_DIR="${tmp}"
gcloud() {
  [[ "$*" == "projects describe example-project --format=value(projectNumber)" ]] || return 99
  [[ "${SCENARIO:-}" != number_fail ]] || return 1
  printf '123456789\n'
}
cat >"${tmp}/check" <<'EOF'
{"name":"projects/example-project/uptimeCheckConfigs/check-1","monitoredResource":{"type":"uptime_url","labels":{"project_id":"example-project","host":"app.example.com"}},"httpCheck":{"useSsl":true,"path":"/old","requestMethod":"GET","headers":{"X-Test":"synthetic"},"validateSsl":true},"period":"60s","timeout":"5s"}
EOF
cat >"${tmp}/policy" <<'EOF'
{"name":"projects/example-project/alertPolicies/123","displayName":"Main App","conditions":[{"name":"projects/example-project/alertPolicies/123/conditions/456","conditionThreshold":{"filter":"metric.type = \"monitoring.googleapis.com/uptime_check/check_passed\" AND metric.label.check_id = \"check-1\" AND resource.type = \"uptime_url\"","duration":"60s","comparison":"COMPARISON_GT","thresholdValue":0}},{"name":"projects/example-project/alertPolicies/123/conditions/789","conditionThreshold":{"filter":"metric.type = \"custom.googleapis.com/test\" AND resource.type = \"global\"","duration":"120s","comparison":"COMPARISON_GT","thresholdValue":7}}],"notificationChannels":["projects/example-project/notificationChannels/3"],"alertStrategy":{"autoClose":"86400s","notificationPrompts":["CLOSED"]}}
EOF
cp "${tmp}/check" "${tmp}/check-original"
cp "${tmp}/policy" "${tmp}/policy-original"
monitoring_require_shared() { [[ "$*" == 'example-project' ]] || return 1; printf 'shared\n' >>"${MOCK_DIR}/calls"; [[ "${SCENARIO:-}" != shared_fail ]]; }
telegram_require_active_main_app_notifier() { [[ "$#" == 3 && "$1" == example-project && "$2" == asia-east1 && "$3" == 'Main App' ]] || return 1; printf 'gate\n' >>"${MOCK_DIR}/calls"; [[ "${SCENARIO:-}" != gate_fail ]]; }
monitoring_api_list() {
  printf 'list %s\n' "$2" >>"${MOCK_DIR}/calls"
  case "$2" in
    uptimeCheckConfigs) jq -sc '{uptimeCheckConfigs:.} | .uptimeCheckConfigs' "${MOCK_DIR}/check" ;;
    alertPolicies) jq -sc '.' "${MOCK_DIR}/policy" ;;
    *) return 1 ;;
  esac
}
monitoring_api_main_app_resource() {
  local method="$1" collection="$3" file
  case "${collection}" in uptimeCheckConfigs) file=check ;; alertPolicies) file=policy ;; *) return 1 ;; esac
  printf '%s %s\n' "${method}" "${file}" >>"${MOCK_DIR}/calls"
  case "${method}" in
    GET) [[ "${SCENARIO:-}" != read_fail || ! -f "${MOCK_DIR}/wrote" ]] || return 1
      [[ "${SCENARIO:-}" != policy_read_fail || "${file}" != policy || ! -f "${MOCK_DIR}/wrote" ]] || return 1
      cat "${MOCK_DIR}/${file}" ;;
    PATCH) [[ "${SCENARIO:-}" != policy_fail || "${file}" != policy ]] || return 1
      [[ "${SCENARIO:-}" != check_fail || "${file}" != check ]] || return 1
      printf '%s\n' "$5" >"${MOCK_DIR}/${file}.payload"
      if [[ "$file" == check ]]; then
        jq -s '.[0] as $old | .[1] as $patch | $old | .httpCheck=$patch.httpCheck | .period=$patch.period | .timeout=$patch.timeout' "${MOCK_DIR}/${file}" "${MOCK_DIR}/${file}.payload" >"${MOCK_DIR}/${file}.new"
      else
        jq -s '.[0] as $old | .[1] as $patch | $old | .conditions=$patch.conditions | .notificationChannels=$patch.notificationChannels | .alertStrategy.notificationPrompts=$patch.alertStrategy.notificationPrompts' "${MOCK_DIR}/${file}" "${MOCK_DIR}/${file}.payload" >"${MOCK_DIR}/${file}.new"
      fi
      mv "${MOCK_DIR}/${file}.new" "${MOCK_DIR}/${file}"
      touch "${MOCK_DIR}/wrote"
      cat "${MOCK_DIR}/${file}" ;;
    *) return 1 ;;
  esac
}
: >"${tmp}/calls"
if MAIN_APP_MONITORING_HOST='example.-invalid.com' main_app_monitoring true >"${tmp}/out" 2>"${tmp}/err"; then
  printf 'FAIL: invalid DNS label accepted\n' >&2; exit 1
fi
[[ ! -s "${tmp}/calls" ]] || { printf 'FAIL: invalid DNS label caused external calls\n' >&2; exit 1; }
: >"${tmp}/calls"
main_app_monitoring false >"${tmp}/out" 2>"${tmp}/err" || { printf 'FAIL: read-only inventory\n' >&2; exit 1; }
! grep -q PATCH "${tmp}/calls" || { printf 'FAIL: read-only wrote\n' >&2; exit 1; }
grep -q 'httpCheck.path' "${tmp}/out" && grep -q 'conditionThreshold.duration' "${tmp}/out" || { printf 'FAIL: missing pending field names\n' >&2; exit 1; }
: >"${tmp}/calls"
main_app_monitoring true >"${tmp}/out" 2>"${tmp}/err" || { printf 'FAIL: apply\n' >&2; exit 1; }
[[ "$(grep -c '^PATCH ' "${tmp}/calls")" == 2 ]] || { printf 'FAIL: expected two patches\n' >&2; exit 1; }
[[ "$(cat "${tmp}/calls")" == $'shared\nlist uptimeCheckConfigs\nlist alertPolicies\nGET check\nGET policy\ngate\nPATCH check\nGET check\nPATCH policy\nGET policy' ]] || { printf 'FAIL: unsafe call order\n' >&2; exit 1; }
jq -e '.httpCheck.path == "/api/health" and .period == "300s" and .timeout == "10s"' "${tmp}/check" >/dev/null
jq -e '.httpCheck.headers == {"X-Test":"synthetic"} and .httpCheck.validateSsl == true' "${tmp}/check" >/dev/null
jq -se 'def unchanged: del(.httpCheck.path,.httpCheck.requestMethod,.httpCheck.acceptedResponseStatusCodes,.period,.timeout); (.[0] | unchanged) == (.[1] | unchanged)' "${tmp}/check-original" "${tmp}/check" >/dev/null
jq -e '.conditions[0].name == "projects/example-project/alertPolicies/123/conditions/456" and .conditions[0].conditionThreshold.duration == "300s" and .alertStrategy.autoClose == "86400s" and .alertStrategy.notificationPrompts == ["OPENED"] and (.notificationChannels|length == 2)' "${tmp}/policy" >/dev/null
jq -se '.[0].conditions[1] == .[1].conditions[1] and (.[0].conditions | length) == (.[1].conditions | length)' "${tmp}/policy-original" "${tmp}/policy" >/dev/null
jq -se 'def unchanged: del(.conditions[0].conditionThreshold.duration,.notificationChannels,.alertStrategy.notificationPrompts); (.[0] | unchanged) == (.[1] | unchanged)' "${tmp}/policy-original" "${tmp}/policy" >/dev/null
: >"${tmp}/calls"
main_app_monitoring true >"${tmp}/out" 2>"${tmp}/err" || { printf 'FAIL: rerun\n' >&2; exit 1; }
! grep -q PATCH "${tmp}/calls" || { printf 'FAIL: rerun wrote\n' >&2; exit 1; }
jq '.notificationChannels |= reverse' "${tmp}/policy" >"${tmp}/new"
mv "${tmp}/new" "${tmp}/policy"
: >"${tmp}/calls"
main_app_monitoring true >"${tmp}/out" 2>"${tmp}/err" || exit 1
! grep -q PATCH "${tmp}/calls" || { printf 'FAIL: reordered channels should not write\n' >&2; exit 1; }
jq '.period="60s"' "${tmp}/check" >"${tmp}/new"
mv "${tmp}/new" "${tmp}/check"
main_app_monitoring false >"${tmp}/out" 2>"${tmp}/err" || exit 1
grep -q 'period' "${tmp}/out" && ! grep -q 'httpCheck.path' "${tmp}/out" || { printf 'FAIL: inventory reported unchanged fields\n' >&2; exit 1; }
printf 'PASS: read-only, apply and idempotency\n'

for matchers in '[]' '[{}]' '[{"content":""}]' '[{"matcher":"CONTAINS_STRING"}]' '[{"content":"","matcher":"CONTENT_MATCHER_OPTION_UNSPECIFIED"}]'; do
  jq --argjson matchers "$matchers" '.contentMatchers=$matchers' "${tmp}/check-original" >"${tmp}/check"
  cp "${tmp}/policy-original" "${tmp}/policy"
  : >"${tmp}/calls"
  main_app_monitoring true >"${tmp}/out" 2>"${tmp}/err" || { printf 'FAIL: inert contentMatchers rejected: %s\n' "$matchers" >&2; exit 1; }
  jq -e --argjson matchers "$matchers" '.contentMatchers == $matchers' "${tmp}/check" >/dev/null || { printf 'FAIL: contentMatchers changed\n' >&2; exit 1; }
done
for matchers in '[{"content":"ok"}]' '[{"matcher":"NOT_CONTAINS_STRING"}]' '[{"content":"","matcher":"MATCHES_REGEX"}]' '[{"jsonPathMatcher":{}}]' '[{}, {"content":"ok"}]' '[null]' '{}'; do
  jq --argjson matchers "$matchers" '.contentMatchers=$matchers' "${tmp}/check-original" >"${tmp}/check"
  cp "${tmp}/policy-original" "${tmp}/policy"
  : >"${tmp}/calls"
  if main_app_monitoring true >"${tmp}/out" 2>"${tmp}/err"; then printf 'FAIL: unsafe contentMatchers accepted: %s\n' "$matchers" >&2; exit 1; fi
  ! grep -q '^PATCH ' "${tmp}/calls" || { printf 'FAIL: unsafe contentMatchers wrote\n' >&2; exit 1; }
done
printf 'PASS: inert and unsafe content matchers\n'

cp "${tmp}/check-original" "${tmp}/check"
jq 'del(.notificationChannels)' "${tmp}/policy-original" >"${tmp}/policy"
: >"${tmp}/calls"
main_app_monitoring true >"${tmp}/out" 2>"${tmp}/err" || { printf 'FAIL: policy without channels must be updatable\n' >&2; exit 1; }
jq -e '.notificationChannels | length == 2' "${tmp}/policy" >/dev/null

for owners in numeric_check numeric_policy mixed mixed_condition numeric_label numeric_bad numeric_bad_policy numeric_bad_condition number_fail; do
  cp "${tmp}/check-original" "${tmp}/check"
  cp "${tmp}/policy-original" "${tmp}/policy"
  case "$owners" in
    numeric_check|mixed|numeric_bad|number_fail) jq '.name |= sub("projects/example-project/";"projects/123456789/")' "${tmp}/check" >"${tmp}/new"; mv "${tmp}/new" "${tmp}/check" ;;
  esac
  case "$owners" in
    numeric_policy|mixed) jq '.name |= sub("projects/example-project/";"projects/123456789/") | .conditions[].name |= sub("projects/example-project/";"projects/123456789/")' "${tmp}/policy" >"${tmp}/new"; mv "${tmp}/new" "${tmp}/policy" ;;
    mixed_condition) jq '.conditions[0].name |= sub("projects/example-project/";"projects/123456789/")' "${tmp}/policy" >"${tmp}/new"; mv "${tmp}/new" "${tmp}/policy" ;;
    numeric_label) jq '.monitoredResource.labels.project_id="123456789"' "${tmp}/check" >"${tmp}/new"; mv "${tmp}/new" "${tmp}/check" ;;
    numeric_bad_policy) jq '.name |= sub("projects/example-project/";"projects/999999999/")' "${tmp}/policy" >"${tmp}/new"; mv "${tmp}/new" "${tmp}/policy" ;;
    numeric_bad_condition) jq '.conditions[0].name |= sub("projects/example-project/";"projects/999999999/")' "${tmp}/policy" >"${tmp}/new"; mv "${tmp}/new" "${tmp}/policy" ;;
    numeric_bad) jq '.name |= sub("123456789";"999999999")' "${tmp}/check" >"${tmp}/new"; mv "${tmp}/new" "${tmp}/check" ;;
  esac
  : >"${tmp}/calls"
  if [[ "$owners" == numeric_bad || "$owners" == numeric_bad_policy || "$owners" == numeric_bad_condition || "$owners" == number_fail ]]; then
    if SCENARIO="$owners" main_app_monitoring true >"${tmp}/out" 2>"${tmp}/err"; then printf 'FAIL: %s accepted\n' "$owners" >&2; exit 1; fi
    ! grep -q '^PATCH ' "${tmp}/calls" || exit 1
  else
    SCENARIO="$owners" main_app_monitoring true >"${tmp}/out" 2>"${tmp}/err" || { printf 'FAIL: %s rejected\n' "$owners" >&2; exit 1; }
    [[ "$(grep -c '^PATCH ' "${tmp}/calls")" == 2 ]] || exit 1
  fi
done

for scenario in shared_fail gate_fail missing_check duplicate_check missing_policy duplicate_policy wrong_check wrong_resource unsafe_filter ratio_filter content_matcher masked_headers redacted_headers content_type custom_content_type duplicate_condition bad_condition_name conflicting_strategy check_fail read_fail policy_fail policy_read_fail; do
  cp "${tmp}/check-original" "${tmp}/check"
  cp "${tmp}/policy-original" "${tmp}/policy"
  rm -f "${tmp}/wrote"
  : >"${tmp}/calls"
  case "${scenario}" in
    missing_check) jq '.monitoredResource.labels.host="other.example.com"' "${tmp}/check" >"${tmp}/new"; mv "${tmp}/new" "${tmp}/check" ;;
    duplicate_check) cat "${tmp}/check-original" >>"${tmp}/check" ;;
    missing_policy) jq '.displayName="other"' "${tmp}/policy" >"${tmp}/new"; mv "${tmp}/new" "${tmp}/policy" ;;
    duplicate_policy) cat "${tmp}/policy-original" >>"${tmp}/policy" ;;
    wrong_check) jq '.conditions[0].conditionThreshold.filter |= sub("check-1";"check-2")' "${tmp}/policy" >"${tmp}/new"; mv "${tmp}/new" "${tmp}/policy" ;;
    wrong_resource) jq '.conditions[0].conditionThreshold.filter |= sub("uptime_url";"global")' "${tmp}/policy" >"${tmp}/new"; mv "${tmp}/new" "${tmp}/policy" ;;
    unsafe_filter) jq '.conditions[0].conditionThreshold.filter += " AND resource.label.host = \"app.example.com\" OR resource.label.host = \"other\""' "${tmp}/policy" >"${tmp}/new"; mv "${tmp}/new" "${tmp}/policy" ;;
    ratio_filter) jq '.conditions[0].conditionThreshold.denominatorFilter="metric.type = \"custom.googleapis.com/other\""' "${tmp}/policy" >"${tmp}/new"; mv "${tmp}/new" "${tmp}/policy" ;;
    content_matcher) jq '.contentMatchers=[{"content":"ok"}]' "${tmp}/check" >"${tmp}/new"; mv "${tmp}/new" "${tmp}/check" ;;
    masked_headers) jq '.httpCheck.maskHeaders=true' "${tmp}/check" >"${tmp}/new"; mv "${tmp}/new" "${tmp}/check" ;;
    redacted_headers) jq '.httpCheck.headers["X-Test"]="******"' "${tmp}/check" >"${tmp}/new"; mv "${tmp}/new" "${tmp}/check" ;;
    content_type) jq '.httpCheck.contentType="URL_ENCODED"' "${tmp}/check" >"${tmp}/new"; mv "${tmp}/new" "${tmp}/check" ;;
    custom_content_type) jq '.httpCheck.customContentType="application/json"' "${tmp}/check" >"${tmp}/new"; mv "${tmp}/new" "${tmp}/check" ;;
    duplicate_condition) jq '.conditions += [.conditions[0]]' "${tmp}/policy" >"${tmp}/new"; mv "${tmp}/new" "${tmp}/policy" ;;
    bad_condition_name) jq '.conditions[1].name += "/bad"' "${tmp}/policy" >"${tmp}/new"; mv "${tmp}/new" "${tmp}/policy" ;;
    conflicting_strategy) jq '.alertStrategy.notificationChannelStrategy=[{"notificationChannelNames":["projects/example-project/notificationChannels/3"]}]' "${tmp}/policy" >"${tmp}/new"; mv "${tmp}/new" "${tmp}/policy" ;;
  esac
  if SCENARIO="${scenario}" main_app_monitoring true >"${tmp}/out" 2>"${tmp}/err"; then
    printf 'FAIL: %s unexpectedly succeeded\n' "${scenario}" >&2; exit 1
  fi
  case "${scenario}" in
    check_fail|read_fail) [[ "$(grep -c '^PATCH ' "${tmp}/calls")" == 1 ]] ;;
    policy_fail|policy_read_fail) [[ "$(grep -c '^PATCH ' "${tmp}/calls")" == 2 ]] && grep -q '已讀回確認' "${tmp}/out" && grep -q '待確認' "${tmp}/err" ;;
    *) ! grep -q '^PATCH ' "${tmp}/calls" ;;
  esac || { printf 'FAIL: %s wrote unexpectedly\n' "${scenario}" >&2; exit 1; }
done
printf 'PASS: preflight and partial failures\n'

(
  source "${root}/01_share-resources/scripts/lib/monitoring-api.sh"
  _monitoring_api_send() { printf '%s %s\n' "$1" "$2" >>"${MOCK_DIR}/transport"; printf '{}\n'; }
  rm -f "${MOCK_DIR}/transport"
  if monitoring_api_main_app_resource PATCH example-project alertPolicies 123 '{"name":"projects/example-project/alertPolicies/123","httpCheck":{}}' >/dev/null; then
    printf 'FAIL: policy endpoint accepted check payload\n' >&2; exit 1
  fi
  if monitoring_api_main_app_resource PATCH example-project uptimeCheckConfigs abc $'{"unexpected":true}\n{"name":"projects/example-project/uptimeCheckConfigs/abc","httpCheck":{},"period":"300s","timeout":"10s"}' >/dev/null; then
    printf 'FAIL: multiple JSON payloads accepted\n' >&2; exit 1
  fi
  [[ ! -e "${MOCK_DIR}/transport" ]] || exit 1
  monitoring_api_main_app_resource PATCH example-project uptimeCheckConfigs abc '{"name":"projects/example-project/uptimeCheckConfigs/abc","httpCheck":{},"period":"300s","timeout":"10s"}' >/dev/null
  monitoring_api_main_app_resource PATCH example-project alertPolicies 123 '{"name":"projects/example-project/alertPolicies/123","conditions":[],"notificationChannels":["a","b"],"alertStrategy":{"notificationPrompts":["OPENED"]}}' >/dev/null
  monitoring_api_main_app_resource PATCH example-project uptimeCheckConfigs abc '{"name":"projects/123456789/uptimeCheckConfigs/abc","httpCheck":{},"period":"300s","timeout":"10s"}' >/dev/null || { printf 'FAIL: fixed path rejected verified project number\n' >&2; exit 1; }
  monitoring_api_main_app_resource PATCH example-project alertPolicies 123 '{"name":"projects/123456789/alertPolicies/123","conditions":[],"notificationChannels":["a","b"],"alertStrategy":{"notificationPrompts":["OPENED"]}}' >/dev/null || { printf 'FAIL: policy path rejected verified project number\n' >&2; exit 1; }
  before="$(wc -l <"${MOCK_DIR}/transport")"
  if monitoring_api_main_app_resource PATCH example-project uptimeCheckConfigs abc '{"name":"projects/999999999/uptimeCheckConfigs/abc","httpCheck":{},"period":"300s","timeout":"10s"}' >/dev/null; then printf 'FAIL: accepted foreign project number\n' >&2; exit 1; fi
  if SCENARIO=number_fail monitoring_api_main_app_resource PATCH example-project alertPolicies 123 '{"name":"projects/123456789/alertPolicies/123","conditions":[],"notificationChannels":["a","b"],"alertStrategy":{"notificationPrompts":["OPENED"]}}' >/dev/null; then printf 'FAIL: accepted unverified project number\n' >&2; exit 1; fi
  [[ "$(wc -l <"${MOCK_DIR}/transport")" == "$before" ]] || { printf 'FAIL: unsafe payload was sent\n' >&2; exit 1; }
  grep -Fxq 'PATCH https://monitoring.googleapis.com/v3/projects/example-project/uptimeCheckConfigs/abc?updateMask=httpCheck,period,timeout' "${MOCK_DIR}/transport"
  grep -Fxq 'PATCH https://monitoring.googleapis.com/v3/projects/example-project/alertPolicies/123?updateMask=conditions,notificationChannels,alertStrategy.notificationPrompts' "${MOCK_DIR}/transport"
)
printf 'PASS: fixed-path payload isolation\n'
(
  source "${root}/01_share-resources/scripts/lib/telegram-deploy.sh"
  PROJECT_NAME=test-project
  monitoring_api_list() { printf '[{"displayName":"Main App","name":"projects/%s/alertPolicies/123"}]\n' "${POLICY_OWNER}"; }
  POLICY_OWNER=123456789 telegram_require_main_policy example-project 'Main App' || { printf 'FAIL: notifier gate rejected verified number\n' >&2; exit 1; }
  if POLICY_OWNER=999999999 telegram_require_main_policy example-project 'Main App' 2>/dev/null; then printf 'FAIL: notifier gate accepted foreign number\n' >&2; exit 1; fi
  if SCENARIO=number_fail POLICY_OWNER=123456789 telegram_require_main_policy example-project 'Main App' 2>/dev/null; then printf 'FAIL: notifier gate accepted unverified number\n' >&2; exit 1; fi
)
cat >"${tmp}/gcloud" <<'EOF'
#!/usr/bin/env bash
[[ "$*" == 'auth print-access-token' ]] || exit 99
printf 'fake-token\n'
EOF
cat >"${tmp}/curl" <<'EOF'
#!/usr/bin/env bash
IFS= read -r header
[[ "$header" == 'Authorization: Bearer fake-token' ]] || exit 99
printf '%s\n' "$@" >"${MOCK_DIR}/curl-args"
cat <&3 >"${MOCK_DIR}/curl-payload"
printf '{}\n200'
EOF
chmod +x "${tmp}/gcloud" "${tmp}/curl"
export PATH="${tmp}:${PATH}"
(
  unset -f gcloud
  source "${root}/01_share-resources/scripts/lib/monitoring-api.sh"
  _monitoring_api_send PATCH 'https://monitoring.googleapis.com/test' '{"marker":"private-payload"}' '' private >/dev/null
  ! grep -q 'private-payload' "${MOCK_DIR}/curl-args" || { printf 'FAIL: payload exposed in curl arguments\n' >&2; exit 1; }
  jq -e '.marker == "private-payload"' "${MOCK_DIR}/curl-payload" >/dev/null
)
printf 'PASS: payload excluded from process arguments\n'
