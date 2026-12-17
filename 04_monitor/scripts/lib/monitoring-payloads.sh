#!/usr/bin/env bash
# 產生私人健康檢查 payload；不讀取憑證、不呼叫 GCP。
set -euo pipefail
if [[ "${1:-}" == uptime && $# != 5 ]] || [[ "${1:-}" == alert && $# != 7 ]] || [[ "${1:-}" != uptime && "${1:-}" != alert ]]; then
  printf 'Usage: %s uptime <project> <region> <namespace> <service> | alert <project> <merchant-name> <check-id> <region> <namespace> <service>\n' "$0" >&2
  exit 1
fi
values=("$2" "$3")
if [[ "$1" == alert ]]; then
  [[ "$4" =~ ^[a-zA-Z0-9_-]+$ ]] || { printf 'Invalid check identifier\n' >&2; exit 1; }
  values+=("$5" "$6" "$7")
else
  values+=("$4" "$5")
fi
for value in "${values[@]}"; do
  [[ "${value}" =~ ^[a-z]([a-z0-9-]*[a-z0-9])?$ ]] || { printf 'Invalid resource identifier\n' >&2; exit 1; }
done
if [[ "$1" == alert ]]; then
  jq -n --arg project "$2" --arg merchant "$3" --arg check "$4" --arg region "$5" --arg namespace "$6" --arg service "$7" '
    ($merchant + "-cosigner-health-failure") as $name |
    {displayName:$name,enabled:true,combiner:"OR",alertStrategy:{notificationPrompts:["OPENED"]},conditions:[{displayName:$name,conditionThreshold:{filter:("resource.type=\"servicedirectory_service\" AND resource.label.project_id=\""+$project+"\" AND resource.label.location=\""+$region+"\" AND resource.label.namespace_name=\""+$namespace+"\" AND resource.label.service_name=\""+$service+"\" AND metric.type=\"monitoring.googleapis.com/uptime_check/check_passed\" AND metric.label.check_id=\""+$check+"\""),aggregations:[{alignmentPeriod:"300s",perSeriesAligner:"ALIGN_NEXT_OLDER",crossSeriesReducer:"REDUCE_COUNT_FALSE",groupByFields:["resource.label.project_id","resource.label.location","resource.label.namespace_name","resource.label.service_name"]}],comparison:"COMPARISON_GT",thresholdValue:1,duration:"300s",evaluationMissingData:"EVALUATION_MISSING_DATA_NO_OP",trigger:{count:1}}}]}'
  exit 0
fi
cat <<EOF
{"displayName":"${5}-cosigner-health","checkerType":"VPC_CHECKERS","monitoredResource":{"type":"servicedirectory_service","labels":{"project_id":"${2}","location":"${3}","namespace_name":"${4}","service_name":"${5}"}},"period":"300s","timeout":"10s","httpCheck":{"path":"/check","requestMethod":"GET","acceptedResponseStatusCodes":[{"statusValue":200}]},"contentMatchers":[{"content":"\"UP\"","matcher":"MATCHES_JSON_PATH","jsonPathMatcher":{"jsonPath":"\$.status","jsonMatcher":"EXACT_MATCH"}}]}
EOF
