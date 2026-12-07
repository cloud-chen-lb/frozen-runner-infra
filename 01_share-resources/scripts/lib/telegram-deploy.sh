#!/usr/bin/env bash
# 所有查詢失敗及既有資源漂移均停止，不覆寫既有設定。
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/monitoring-api.sh"
telegram_deploy() {
  local service=monitoring-telegram-notifier channel_name=monitoring-telegram-notifier
  local runtime_id=telegram-notifier-runtime trigger_id=telegram-notifier-trigger
  local runtime_sa="telegram-notifier-runtime@${project}.iam.gserviceaccount.com"
  local trigger_sa="telegram-notifier-trigger@${project}.iam.gserviceaccount.com"
  local accounts runs triggers channels number channel channel_id channel_owner channel_details run trigger topic_exists runtime_exists trigger_exists run_exists event_exists
  local source_dir="${SCRIPT_DIR}/../functions/telegram-notifier"
  accounts="$(gcloud iam service-accounts list --project="$project" --format=json)" || return 1
  runs="$(gcloud run services list --project="$project" --region="$region" --format=json)" || return 1
  triggers="$(gcloud eventarc triggers list --project="$project" --location="$region" --format=json)" || return 1
  channels="$(telegram_list_channels)" || return 1
  for data in "$accounts" "$runs" "$triggers" "$channels"; do
    jq -e 'type == "array" and all(.[]; type == "object")' >/dev/null <<<"$data" || return 1
  done
  number="$(gcloud projects describe "$project" --format='value(projectNumber)')" || return 1
  [[ "$number" =~ ^[0-9]+$ ]] || return 1
  topic_exists="$(jq --arg name "$topic" '[.[] | select(.name == $name)] | length' <<<"$topics")"
  runtime_exists="$(jq --arg email "$runtime_sa" '[.[] | select(.email == $email)] | length' <<<"$accounts")"
  trigger_exists="$(jq --arg email "$trigger_sa" '[.[] | select(.email == $email)] | length' <<<"$accounts")"
  run_exists="$(jq --arg name "$service" '[.[] | select(.metadata.name == $name or .name == $name)] | length' <<<"$runs")"
  event_exists="$(jq --arg name "$service" '[.[] | select(.name == $name or (.name | strings | endswith("/" + $name)))] | length' <<<"$triggers")"
  channel="$(jq -c --arg name "$channel_name" '[.[] | select(.displayName == $name)]' <<<"$channels")"
  for count in "$topic_exists" "$runtime_exists" "$trigger_exists" "$run_exists" "$event_exists" "$(jq length <<<"$channel")"; do
    [[ "$count" == 0 || "$count" == 1 ]] || { printf 'Ambiguous existing resource\n' >&2; return 1; }
  done
  if [[ "$(jq length <<<"$channel")" == 1 ]]; then
    channel="$(jq -c '.[0]' <<<"$channel")"
    telegram_validate_channel_metadata "$channel" || return 1
    channel_id="$(jq -r '.name | split("/") | .[3]' <<<"$channel")" || return 1
    channel_owner="$(jq -r '.name | split("/") | .[1]' <<<"$channel")" || return 1
    channel_details="$(_monitoring_api_send GET "https://monitoring.googleapis.com/v3/projects/${channel_owner}/notificationChannels/${channel_id}?fields=name,type,enabled,labels")" || return 1
    telegram_validate_channel "$channel_details" || return 1
    [[ "$(jq -r '.name | split("/") | .[3]' <<<"$channel_details")" == "$channel_id" ]] || { printf 'Notification channel configuration drift\n' >&2; return 1; }
    channel="$channel_details"
  else channel=''; fi
  if [[ "$run_exists" == 1 ]]; then
    run="$(gcloud run services describe "$service" --project="$project" --region="$region" --format=json)" || return 1
    jq -e --arg sa "$runtime_sa" --arg secret "$secret" --arg version "$version" --arg chat "$chat" --arg project "$project" --arg topic "$topic" --arg prefix "$PROJECT_NAME" '
      .metadata.annotations["run.googleapis.com/ingress"] == "internal" and
      .metadata.annotations["run.googleapis.com/invoker-iam-disabled"] != "true" and
      .spec.template.spec.serviceAccountName == $sa and
      ([.spec.template.spec.containers[].env[]? | select(.name == "TELEGRAM_BOT_TOKEN" and .valueFrom.secretKeyRef.name == $secret and .valueFrom.secretKeyRef.key == $version)] | length) == 1 and
      ([.spec.template.spec.containers[].env[]? | select((.name == "TELEGRAM_CHAT_ID" and .value == $chat) or (.name == "GOOGLE_PROJECT_ID" and .value == $project) or (.name == "MONITORING_TELEGRAM_TOPIC" and .value == $topic) or (.name == "PROJECT_NAME" and .value == $prefix))] | length) == 4
    ' >/dev/null <<<"$run" || { printf 'Cloud Run configuration drift\n' >&2; return 1; }
    telegram_check_run_policy "$service" "$trigger_sa" preflight || return 1
  fi
  if [[ "$event_exists" == 1 ]]; then
    trigger="$(gcloud eventarc triggers describe "$service" --project="$project" --location="$region" --format=json)" || return 1
    jq -e --arg sa "$trigger_sa" --arg topic "$topic" --arg service "$service" --arg region "$region" '
      .serviceAccount == $sa and .transport.pubsub.topic == $topic and
      .destination.cloudRun.service == $service and .destination.cloudRun.region == $region and
      (.destination.cloudRun.path | . == null or . == "" or . == "/") and
      (.eventFilters | type == "array" and length == 1 and .[0].attribute == "type" and .[0].value == "google.cloud.pubsub.topic.v1.messagePublished" and (.[0].operator // "") == "")
    ' >/dev/null <<<"$trigger" || { printf 'Eventarc configuration drift\n' >&2; return 1; }
  fi
  if [[ "$topic_exists" == 1 ]]; then
    telegram_check_policy pubsub "$topic" roles/pubsub.publisher "serviceAccount:service-${number}@gcp-sa-monitoring-notification.iam.gserviceaccount.com" || return 1
  fi
  telegram_check_policy secret "$secret" roles/secretmanager.secretAccessor "serviceAccount:$runtime_sa" || return 1
  [[ "$topic_exists" == 1 ]] || gcloud pubsub topics create "$topic" --project="$project" >/dev/null || return 1
  [[ "$runtime_exists" == 1 ]] || gcloud iam service-accounts create "$runtime_id" --project="$project" >/dev/null || return 1
  [[ "$trigger_exists" == 1 ]] || gcloud iam service-accounts create "$trigger_id" --project="$project" >/dev/null || return 1
  if [[ -z "$channel" ]]; then
    channel="$(gcloud beta monitoring channels create --project="$project" --type=pubsub --display-name="$channel_name" --channel-labels="topic=$topic" --format=json)" || return 1
    telegram_validate_channel "$channel" || return 1
  fi
  telegram_ensure_binding pubsub "$topic" roles/pubsub.publisher "serviceAccount:service-${number}@gcp-sa-monitoring-notification.iam.gserviceaccount.com" || return 1
  telegram_ensure_binding secret "$secret" roles/secretmanager.secretAccessor "serviceAccount:$runtime_sa" || return 1
  if [[ "$run_exists" == 0 ]]; then
    gcloud run deploy "$service" --project="$project" --region="$region" --source="$source_dir" --function=notifyTelegram --base-image=nodejs22 --ingress=internal --invoker-iam-check --no-allow-unauthenticated --service-account="$runtime_sa" --set-env-vars="GOOGLE_PROJECT_ID=$project,MONITORING_TELEGRAM_TOPIC=$topic,TELEGRAM_CHAT_ID=$chat,PROJECT_NAME=$PROJECT_NAME" --set-secrets="TELEGRAM_BOT_TOKEN=${secret}:${version}" >/dev/null || return 1
  fi
  telegram_check_run_policy "$service" "$trigger_sa" ensure || return 1
  if [[ "$event_exists" == 0 ]]; then
    gcloud eventarc triggers create "$service" --project="$project" --location="$region" --destination-run-service="$service" --destination-run-region="$region" --service-account="$trigger_sa" --event-filters=type=google.cloud.pubsub.topic.v1.messagePublished --transport-topic="$topic" >/dev/null || return 1
  fi
  printf 'Telegram notification channel: %s\n' "$(jq -r .name <<<"$channel")"
}

telegram_validate_channel_metadata() {
  jq -e --arg project "$project" --arg number "$number" '(.name | type == "string" and (capture("^projects/(?<owner>[^/]+)/notificationChannels/(?<id>[0-9]+)$") | .owner == $project or .owner == $number)) and .type == "pubsub" and .enabled == true' >/dev/null <<<"$1" || { printf 'Notification channel configuration drift\n' >&2; return 1; }
}

telegram_validate_channel() {
  telegram_validate_channel_metadata "$1" || return 1
  jq -e --arg topic "$topic" '.labels.topic == $topic' >/dev/null <<<"$1" || { printf 'Notification channel configuration drift\n' >&2; return 1; }
}

telegram_list_channels() (
  set +x +v
  local url="https://monitoring.googleapis.com/v3/projects/${project}/notificationChannels?fields=nextPageToken,notificationChannels(name,displayName,type,enabled),totalSize"
  local token='' next page result='[]' seen='[]' encoded
  while :; do
    encoded=''
    if [[ -n "$token" ]]; then encoded="&pageToken=$(printf '%s' "$token" | jq -sRr @uri)" || return 1; fi
    page="$(_monitoring_api_send GET "${url}${encoded}")" || return 1
    jq -e 'all(keys[]; . == "notificationChannels" or . == "nextPageToken" or . == "totalSize") and ((has("notificationChannels") | not) or (.notificationChannels | type == "array" and all(.[]; type == "object"))) and ((has("nextPageToken") | not) or (.nextPageToken | type == "string"))' >/dev/null <<<"$page" || return 1
    result="$(printf '%s\n%s\n' "$result" "$page" | jq -sc '.[0] + (.[1].notificationChannels // [])')" || return 1
    next="$(jq -r '.nextPageToken // ""' <<<"$page")" || return 1
    [[ -n "$next" ]] || break
    jq -e --arg next "$next" 'index($next) == null' >/dev/null <<<"$seen" || return 1
    seen="$(jq -c --arg next "$next" '. + [$next]' <<<"$seen")" || return 1
    token="$next"
  done
  printf '%s\n' "$result"
)

telegram_check_policy() {
  local kind="$1" resource="$2" role="$3" member="$4" policy
  case "$kind" in
    pubsub) policy="$(gcloud pubsub topics get-iam-policy "$resource" --project="$project" --format=json)" || return 1 ;;
    secret) policy="$(gcloud secrets get-iam-policy "$resource" --project="$project" --format=json)" || return 1 ;;
    run) policy="$(gcloud run services get-iam-policy "$resource" --project="$project" --region="$region" --format=json)" || return 1 ;;
    *) return 1 ;;
  esac
  jq -e --arg role "$role" --arg member "$member" '
    type == "object" and ((.bindings // []) | type == "array" and all(.[];
      type == "object" and .role == $role and (has("condition") | not) and
      (.members | type == "array" and all(.[]; . == $member))))
  ' >/dev/null <<<"$policy" || { printf 'Unexpected direct IAM binding on %s\n' "$kind" >&2; return 1; }
}

telegram_ensure_binding() {
  local kind="$1" resource="$2" role="$3" member="$4" policy
  local -a command
  case "$kind" in
    pubsub) command=(pubsub topics) ;;
    secret) command=(secrets) ;;
    run) command=(run services) ;;
    *) return 1 ;;
  esac
  telegram_check_policy "$kind" "$resource" "$role" "$member" || return 1
  if [[ "$kind" == run ]]; then
    policy="$(gcloud "${command[@]}" get-iam-policy "$resource" --project="$project" --region="$region" --format=json)" || return 1
  else
    policy="$(gcloud "${command[@]}" get-iam-policy "$resource" --project="$project" --format=json)" || return 1
  fi
  jq -e 'type == "object" and ((.bindings // []) | type == "array")' >/dev/null <<<"$policy" || return 1
  if ! jq -e --arg role "$role" --arg member "$member" 'any(.bindings[]?; .role == $role and (has("condition") | not) and ((.members // []) | index($member) != null))' >/dev/null <<<"$policy"; then
    if [[ "$kind" == run ]]; then
      gcloud "${command[@]}" add-iam-policy-binding "$resource" --project="$project" --region="$region" --role="$role" --member="$member" >/dev/null || return 1
    else
      gcloud "${command[@]}" add-iam-policy-binding "$resource" --project="$project" --role="$role" --member="$member" >/dev/null || return 1
    fi
  fi
}

telegram_check_run_policy() {
  local service="$1" sa="$2" mode="$3"
  telegram_check_policy run "$service" roles/run.invoker "serviceAccount:$sa" || return 1
  if [[ "$mode" == ensure ]]; then telegram_ensure_binding run "$service" roles/run.invoker "serviceAccount:$sa"; fi
}

# 僅在同專案政策顯示名稱唯一且不屬於 Co-Signer 時允許使用。
telegram_require_main_policy() {
  local project="$1" name="$2" policies owner number=''
  [[ -n "$name" && "$name" != *$'\n'* && "$name" != *$'\r'* ]] || { printf '缺少或無效的 Main App 政策名稱\n' >&2; return 1; }
  if [[ "$name" == "${PROJECT_NAME}-"*'-cosigner-health-failure' ]]; then
    local merchant="${name#"${PROJECT_NAME}-"}"
    merchant="${merchant%-cosigner-health-failure}"
    [[ ! "$merchant" =~ ^[a-z][a-z0-9-]{0,30}$ ]] || { printf 'Main App 政策名稱與 Co-Signer 衝突\n' >&2; return 1; }
  fi
  policies="$(monitoring_api_list "$project" alertPolicies)" || return 1
  owner="$(jq -er --arg name "$name" '[.[] | select(.displayName == $name)] | if length == 1 then .[0].name | split("/") | .[1] else error("ambiguous") end' 2>/dev/null <<<"$policies")" || { printf 'Main App 政策不存在或不唯一\n' >&2; return 1; }
  if [[ "$owner" != "$project" ]]; then
    [[ "$owner" =~ ^[0-9]+$ ]] || return 1
    number="$(gcloud projects describe "$project" --format='value(projectNumber)' 2>/dev/null)" || return 1
    [[ "$number" =~ ^[0-9]+$ && "$owner" == "$number" ]] || return 1
  fi
  jq -e --arg project "$project" --arg number "$number" --arg name "$name" '[.[] | select(.displayName == $name)] | length == 1 and (.[0].name | type == "string" and (split("/") | length == 4 and .[0] == "projects" and (.[1] == $project or ($number != "" and .[1] == $number)) and .[2] == "alertPolicies" and (.[3] | test("^[A-Za-z0-9_-]+$"))))' >/dev/null <<<"$policies" || { printf 'Main App 政策不存在、不唯一或不屬於目標專案\n' >&2; return 1; }
}

# 快照包含服務、接收流量的 revision、Eventarc、重試設定與直接 IAM；不輸出至終端。
telegram_existing_snapshot() (
  set +x +v
  set -o pipefail
  local project="$1" region="$2" expected_policy="${3:-}" require_policy="${4:-no}"
  local service=monitoring-telegram-notifier topic="${MONITORING_TELEGRAM_TOPIC:-}"
  local runtime_sa="telegram-notifier-runtime@${project}.iam.gserviceaccount.com" trigger_sa="telegram-notifier-trigger@${project}.iam.gserviceaccount.com"
  local accounts runs triggers topics number run rev revision trigger subscription sub channel channels channel_id owner details secret version chat iam_run iam_topic iam_secret
  [[ "$project" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ && "$region" =~ ^[a-z0-9-]+$ && "$topic" == "projects/${project}/topics/"* && "$PROJECT_NAME" =~ ^[a-z][a-z0-9-]*$ ]] || return 1
  accounts="$(gcloud iam service-accounts list --project="$project" --format=json)" || return 1
  runs="$(gcloud run services list --project="$project" --region="$region" --format=json)" || return 1
  triggers="$(gcloud eventarc triggers list --project="$project" --location="$region" --format=json)" || return 1
  topics="$(gcloud pubsub topics list --project="$project" --format=json)" || return 1
  number="$(gcloud projects describe "$project" --format='value(projectNumber)')" || return 1
  [[ "$number" =~ ^[0-9]+$ ]] || return 1
  jq -e --arg a "$runtime_sa" --arg b "$trigger_sa" 'type == "array" and ([.[] | select(.email == $a)] | length) == 1 and ([.[] | select(.email == $b)] | length) == 1' >/dev/null <<<"$accounts" || return 1
  jq -e --arg n "$service" 'type == "array" and ([.[] | select(.metadata.name == $n or .name == $n)] | length) == 1' >/dev/null <<<"$runs" || return 1
  jq -e --arg n "$service" 'type == "array" and ([.[] | select(.name == $n or (.name | strings | endswith("/" + $n)))] | length) == 1' >/dev/null <<<"$triggers" || return 1
  jq -e --arg n "$topic" 'type == "array" and ([.[] | select(.name == $n)] | length) == 1' >/dev/null <<<"$topics" || return 1
  channels="$(telegram_list_channels)" || return 1
  channel="$(jq -ce '[.[] | select(.displayName == "monitoring-telegram-notifier")] | select(length == 1) | .[0]' <<<"$channels")" || return 1
  telegram_validate_channel_metadata "$channel" || return 1
  channel_id="$(jq -r '.name | split("/") | .[3]' <<<"$channel")"; owner="$(jq -r '.name | split("/") | .[1]' <<<"$channel")"
  details="$(_monitoring_api_send GET "https://monitoring.googleapis.com/v3/projects/${owner}/notificationChannels/${channel_id}?fields=name,type,enabled,labels")" || return 1
  telegram_validate_channel "$details" || return 1
  [[ "$(jq -r '.name' <<<"$details")" == "$(jq -r '.name' <<<"$channel")" ]] || return 1
  run="$(gcloud run services describe "$service" --project="$project" --region="$region" --format=json)" || return 1
  jq -e --arg sa "$runtime_sa" --arg topic "$topic" --arg project "$project" --arg prefix "$PROJECT_NAME" '
    .metadata.name == "monitoring-telegram-notifier" and .metadata.annotations["run.googleapis.com/ingress"] == "internal" and .metadata.annotations["run.googleapis.com/invoker-iam-disabled"] != "true" and
    .spec.template.spec.serviceAccountName == $sa and (.spec.template.spec.containers | length == 1) and
    ([.spec.template.spec.containers[0].env[]? | select(.name == "GOOGLE_PROJECT_ID" and .value == $project)] | length) == 1 and
    ([.spec.template.spec.containers[0].env[]? | select(.name == "MONITORING_TELEGRAM_TOPIC" and .value == $topic)] | length) == 1 and
    ([.spec.template.spec.containers[0].env[]? | select(.name == "PROJECT_NAME" and .value == $prefix)] | length) == 1 and
    ([.spec.template.spec.containers[0].env[]? | select(.name == "TELEGRAM_CHAT_ID" and (.value | strings | test("^-?[0-9]+$")))] | length) == 1 and
    ([.spec.template.spec.containers[0].env[]? | select(.name == "TELEGRAM_BOT_TOKEN" and (.valueFrom.secretKeyRef.name | strings | test("^[A-Za-z0-9_-]+$")) and (.valueFrom.secretKeyRef.key | strings | test("^[1-9][0-9]*$")))] | length) == 1 and
    ([.spec.template.spec.containers[0].env[]?.name] | length == (unique | length)) and
    (.status.latestReadyRevisionName | strings | length > 0) and
    ([.status.traffic[]? | select((.percent // 0) > 0)] | length == 1 and .[0].percent == 100 and .[0].revisionName == $ARGS.named.ready)
  ' --arg ready "$(jq -r '.status.latestReadyRevisionName // ""' <<<"$run")" >/dev/null <<<"$run" || { printf 'Cloud Run 設定或流量無法確認\n' >&2; return 1; }
  secret="$(jq -r '.spec.template.spec.containers[0].env[] | select(.name == "TELEGRAM_BOT_TOKEN") | .valueFrom.secretKeyRef.name' <<<"$run")"
  version="$(jq -r '.spec.template.spec.containers[0].env[] | select(.name == "TELEGRAM_BOT_TOKEN") | .valueFrom.secretKeyRef.key' <<<"$run")"
  chat="$(jq -r '.spec.template.spec.containers[0].env[] | select(.name == "TELEGRAM_CHAT_ID") | .value' <<<"$run")"
  [[ -z "${TELEGRAM_TOKEN_SECRET:-}" || "$secret" == "$TELEGRAM_TOKEN_SECRET" ]] && [[ -z "${TELEGRAM_TOKEN_SECRET_VERSION:-}" || "$version" == "$TELEGRAM_TOKEN_SECRET_VERSION" ]] && [[ -z "${TELEGRAM_CHAT_ID:-}" || "$chat" == "$TELEGRAM_CHAT_ID" ]] || return 1
  gcloud secrets describe "$secret" --project="$project" --format=json | jq -e --arg name "projects/${project}/secrets/${secret}" '.name == $name' >/dev/null || return 1
  gcloud secrets versions describe "$version" --secret="$secret" --project="$project" --format=json | jq -e '.state == "ENABLED"' >/dev/null || return 1
  rev="$(jq -r '.status.latestReadyRevisionName' <<<"$run")"
  [[ "$rev" =~ ^monitoring-telegram-notifier-[a-z0-9-]+$ ]] || return 1
  revision="$(gcloud run revisions describe "$rev" --project="$project" --region="$region" --format=json)" || return 1
  printf '%s\n%s\n' "$run" "$revision" | jq -se --arg rev "$rev" 'length == 2 and .[1].metadata.name == $rev and .[1].spec == .[0].spec.template.spec' >/dev/null || { printf '接收流量的修訂版本與服務設定不一致\n' >&2; return 1; }
  if [[ "$require_policy" == yes ]]; then
    jq -e --arg policy "$expected_policy" '[.spec.containers[0].env[]? | select(.name == "MONITORING_MAIN_APP_POLICY_NAME" and .value == $policy)] | length == 1' >/dev/null <<<"$revision" || { printf '接收流量的修訂版本未設定 Main App 政策\n' >&2; return 1; }
  fi
  trigger="$(gcloud eventarc triggers describe "$service" --project="$project" --location="$region" --format=json)" || return 1
  jq -e --arg sa "$trigger_sa" --arg topic "$topic" --arg service "$service" --arg region "$region" '
    .serviceAccount == $sa and .transport.pubsub.topic == $topic and .destination.cloudRun.service == $service and .destination.cloudRun.region == $region and
    (.destination.cloudRun.path | . == null or . == "" or . == "/") and
    (.eventFilters | type == "array" and length == 1 and .[0].attribute == "type" and .[0].value == "google.cloud.pubsub.topic.v1.messagePublished" and (.[0].operator // "") == "")
  ' >/dev/null <<<"$trigger" || { printf 'Eventarc 設定不符\n' >&2; return 1; }
  sub="$(jq -r '.transport.pubsub.subscription // ""' <<<"$trigger")"
  [[ "$sub" == "projects/${project}/subscriptions/"* && "${sub#projects/${project}/subscriptions/}" =~ ^[A-Za-z][A-Za-z0-9._~%+-]+$ ]] || return 1
  subscription="$(gcloud pubsub subscriptions describe "$sub" --project="$project" --format=json)" || return 1
  jq -e --arg sub "$sub" --arg topic "$topic" '.name == $sub and .topic == $topic' >/dev/null <<<"$subscription" || return 1
  iam_run="$(gcloud run services get-iam-policy "$service" --project="$project" --region="$region" --format=json)" || return 1
  iam_topic="$(gcloud pubsub topics get-iam-policy "$topic" --project="$project" --format=json)" || return 1
  iam_secret="$(gcloud secrets get-iam-policy "$secret" --project="$project" --format=json)" || return 1
  local value role member
  for value in run topic secret; do
    case "$value" in
      run) role=roles/run.invoker; member="serviceAccount:$trigger_sa"; value="$iam_run" ;;
      topic) role=roles/pubsub.publisher; member="serviceAccount:service-${number}@gcp-sa-monitoring-notification.iam.gserviceaccount.com"; value="$iam_topic" ;;
      secret) role=roles/secretmanager.secretAccessor; member="serviceAccount:$runtime_sa"; value="$iam_secret" ;;
    esac
    jq -e --arg role "$role" --arg member "$member" '.bindings | type == "array" and length > 0 and all(.[]; .role == $role and (has("condition") | not) and .members == [$member])' >/dev/null <<<"$value" || { printf '直接 IAM 授權缺失或不符\n' >&2; return 1; }
  done
  printf '%s\n' "$run" "$revision" "$trigger" "$subscription" "$details" "$iam_run" "$iam_topic" "$iam_secret" | jq -sc 'if length == 8 then {run:.[0],revision:.[1],trigger:.[2],subscription:.[3],channel:.[4],iam_run:.[5],iam_topic:.[6],iam_secret:.[7]} else error("Invalid snapshot") end'
)

# 供其他模組使用；僅讀取，從實際接收流量的修訂版本驗證名稱。
telegram_require_active_main_app_notifier() (
  set +x +v
  [[ $# == 3 ]] || return 1
  local project="$1" region="$2" name="$3"
  telegram_require_main_policy "$project" "$name" || return 1
  telegram_existing_snapshot "$project" "$region" "$name" yes >/dev/null
)
