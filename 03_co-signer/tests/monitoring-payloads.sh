#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
output="$(bash "${ROOT_DIR}/03_co-signer/scripts/lib/monitoring-payloads.sh" 2>&1)" && exit 1
[[ "$output" == *Usage:* ]] || { printf 'FAIL: missing usage for empty arguments\n' >&2; exit 1; }
payload="$(bash "${ROOT_DIR}/03_co-signer/scripts/lib/monitoring-payloads.sh" uptime example-project asia-east1 namespace merchant)"
jq -e '
  .checkerType == "VPC_CHECKERS" and
  .monitoredResource.type == "servicedirectory_service" and
  .monitoredResource.labels.service_name == "merchant" and
  .period == "300s" and .timeout == "10s" and
  .httpCheck.path == "/check" and .httpCheck.requestMethod == "GET" and
  .httpCheck.acceptedResponseStatusCodes == [{"statusValue":200}] and
  .contentMatchers == [{"content":"\"UP\"","matcher":"MATCHES_JSON_PATH","jsonPathMatcher":{"jsonPath":"$.status","jsonMatcher":"EXACT_MATCH"}}]
' >/dev/null <<<"${payload}"
bash "${ROOT_DIR}/03_co-signer/scripts/lib/monitoring-payloads.sh" alert example-project merchant check-AB_cd projects/example-project/notificationChannels/123 asia-east1 namespace merchant projects/example-project/notificationChannels/456 >/dev/null
if bash "${ROOT_DIR}/03_co-signer/scripts/lib/monitoring-payloads.sh" alert example-project merchant check-id projects/example-project/notificationChannels/bad/123 asia-east1 namespace merchant projects/example-project/notificationChannels/456 >/dev/null 2>&1; then exit 1; fi
if bash "${ROOT_DIR}/03_co-signer/scripts/lib/monitoring-payloads.sh" alert example-project merchant check-id projects/example-project/notificationChannels/123 asia-east1 namespace merchant projects/other/notificationChannels/456 >/dev/null 2>&1; then exit 1; fi
bash "${ROOT_DIR}/03_co-signer/scripts/lib/monitoring-payloads.sh" uptime example-project asia-east1 namespace x >/dev/null
if bash "${ROOT_DIR}/03_co-signer/scripts/lib/monitoring-payloads.sh" uptime example-project asia-east1 namespace 'bad"service' >/dev/null 2>&1; then
  printf 'Expected invalid identifier to fail\n' >&2
  exit 1
fi
payload="$(bash "${ROOT_DIR}/03_co-signer/scripts/lib/monitoring-payloads.sh" alert example-project merchant check-id projects/example-project/notificationChannels/123 asia-east1 namespace merchant projects/example-project/notificationChannels/456)"
jq -e '
  .conditions[0].conditionThreshold as $c |
  ($c.filter | contains("check-id") and contains("servicedirectory_service")) and
  $c.duration == "300s" and $c.thresholdValue == 1 and $c.trigger == {"count":1} and
  $c.aggregations[0].crossSeriesReducer == "REDUCE_COUNT_FALSE" and
  $c.aggregations[0].alignmentPeriod == "300s" and
  .alertStrategy.notificationPrompts == ["OPENED"] and
  .notificationChannels == ["projects/example-project/notificationChannels/123","projects/example-project/notificationChannels/456"]
' >/dev/null <<<"${payload}"
