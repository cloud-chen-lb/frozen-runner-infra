#!/usr/bin/env bash
# 所有查詢失敗及既有資源漂移均停止，不覆寫既有設定。
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/monitoring-api.sh"

telegram_ensure_topic_label() {
  local id="${1##*/}" current pair
  # 唯讀查詢 Pub/Sub 主題 Label；不讀取訊息。
  current="$(gcloud pubsub topics describe "$id" --project="$project" --format=json)" || return 1
  pair="$(beta_ensure_label_json pub-sub "$current")" || return 1
  [[ -n "$pair" ]] || return 0
  # 只補主題的服務 Label，不清除其他 Label。
  gcloud pubsub topics update "$id" --project="$project" --update-labels="$pair" >/dev/null || return 1
  current="$(gcloud pubsub topics describe "$id" --project="$project" --format=json)" || return 1
  beta_label_matches pub-sub <<<"$current"
}

telegram_ensure_subscription_label() {
  local id="${1##*/}" current pair
  # 唯讀查詢訂閱 Label；不讀取訊息。
  current="$(gcloud pubsub subscriptions describe "$id" --project="$project" --format=json)" || return 1
  pair="$(beta_ensure_label_json pub-sub "$current")" || return 1
  [[ -n "$pair" ]] || return 0
  # 只補訂閱的服務 Label，不清除其他 Label。
  gcloud pubsub subscriptions update "$id" --project="$project" --update-labels="$pair" >/dev/null || return 1
  current="$(gcloud pubsub subscriptions describe "$id" --project="$project" --format=json)" || return 1
  beta_label_matches pub-sub <<<"$current"
}

telegram_ensure_run_label() {
  local current pair
  # 唯讀查詢 Cloud Run 服務 Label；不修改流量或設定。
  current="$(gcloud run services describe "$1" --project="$project" --region="$region" --format='json(metadata.labels)')" || return 1
  current="$(jq -c '{labels:(.metadata.labels // {})}' <<<"$current")" || return 1
  pair="$(beta_ensure_label_json cloud-run-service "$current")" || return 1
  [[ -n "$pair" ]] || return 0
  # 只補服務 Label，不清除其他 Label，也不建立新修訂版本以外的變更。
  gcloud run services update "$1" --project="$project" --region="$region" --update-labels="$pair" >/dev/null || return 1
  current="$(gcloud run services describe "$1" --project="$project" --region="$region" --format='json(metadata.labels)')" || return 1
  current="$(jq -c '{labels:(.metadata.labels // {})}' <<<"$current")" || return 1
  beta_label_matches cloud-run-service <<<"$current"
}

telegram_ensure_eventarc_label() {
  local current pair
  # 唯讀查詢 Eventarc 觸發條件 Label；不修改目的地。
  current="$(gcloud eventarc triggers describe "$1" --project="$project" --location="$region" --format=json)" || return 1
  pair="$(beta_ensure_label_json eventarc "$current")" || return 1
  [[ -n "$pair" ]] || return 0
  # 只補觸發條件 Label，不清除其他 Label。
  gcloud eventarc triggers update "$1" --project="$project" --location="$region" --update-labels="$pair" >/dev/null || return 1
  current="$(gcloud eventarc triggers describe "$1" --project="$project" --location="$region" --format=json)" || return 1
  beta_label_matches eventarc <<<"$current"
}

telegram_ensure_repo_label() {
  local current pair
  # 唯讀查詢映像倉庫 Label；不修改映像。
  current="$(gcloud artifacts repositories describe cloud-run-source-deploy --project="$project" --location="$region" --format=json)" || return 1
  pair="$(beta_ensure_label_json artifact-registry "$current")" || return 1
  [[ -n "$pair" ]] || return 0
  # 只補倉庫 Label，不清除其他 Label。
  gcloud artifacts repositories update cloud-run-source-deploy --project="$project" --location="$region" --update-labels="$pair" >/dev/null || return 1
  current="$(gcloud artifacts repositories describe cloud-run-source-deploy --project="$project" --location="$region" --format=json)" || return 1
  beta_label_matches artifact-registry <<<"$current"
}

telegram_ensure_secret_label() {
  local current pair
  # 唯讀查詢 Secret 中繼資料 Label；不讀取秘密值。
  current="$(gcloud secrets describe "$1" --project="$project" --format=json)" || return 1
  pair="$(beta_ensure_label_json secret "$current")" || return 1
  [[ -n "$pair" ]] || return 0
  # 只補 Secret Label，不清除其他 Label，也不讀取或建立版本。
  gcloud secrets update "$1" --project="$project" --update-labels="$pair" >/dev/null || return 1
  current="$(gcloud secrets describe "$1" --project="$project" --format=json)" || return 1
  beta_label_matches secret <<<"$current"
}

telegram_buckets() (
  set -o pipefail
  # 唯讀列出 Beta 專案的儲存空間名稱，不修改儲存空間。
  gcloud storage buckets list --project="$project" --format=json | jq -ce 'if type == "array" and all(.[]; (.name | type == "string" and length > 0)) then [.[] | .name] | sort | if length == (unique | length) then . else error("duplicate bucket") end else error("invalid bucket list") end'
)

telegram_repos() (
  set -o pipefail
  # 唯讀列出部署區域的 Artifact Registry 儲存庫，不修改儲存庫。
  gcloud artifacts repositories list --project="$project" --location="$region" --format=json | jq -ce 'if type == "array" and all(.[]; (.name | type == "string" and length > 0)) then [.[] | .name] | sort | if length == (unique | length) then . else error("duplicate repository") end else error("invalid repository list") end'
)

telegram_tag_platform_resources() {
  local buckets repos bucket='' repo='' location='' info
  buckets="$(jq -cn --argjson before "$1" --argjson after "$2" '$after - $before')" || return 1
  repos="$(jq -cn --argjson before "$3" --argjson after "$4" '$after - $before')" || return 1
  [[ "$(jq length <<<"$buckets")" -le 1 && "$(jq length <<<"$repos")" -le 1 ]] || { printf '來源部署新增多個平台資源，須人工確認；不刪除資源。\n' >&2; return 1; }
  if [[ "$(jq length <<<"$buckets")" == 1 ]]; then
    bucket="$(jq -r '.[0]' <<<"$buckets")"
    [[ "$bucket" == "run-sources-${project}-${region}" ]] || { printf '新增的儲存空間名稱不符，停止。\n' >&2; return 1; }
    # 唯讀查詢新增儲存空間的實際位置；不修改內容。
    info="$(gcloud storage buckets describe "gs://${bucket}" --project="$project" --format=json)" || return 1
    location="$(jq -er '.location | strings | select(test("^[A-Za-z0-9-]+$")) | ascii_downcase' <<<"$info")" || return 1
    [[ "$location" == "$region" ]] || { printf '新增的儲存空間位置不符，停止。\n' >&2; return 1; }
  fi
  if [[ "$(jq length <<<"$repos")" == 1 ]]; then
    repo="$(jq -r '.[0]' <<<"$repos")"
    [[ "$repo" == "projects/${project}/locations/${region}/repositories/cloud-run-source-deploy" ]] || { printf '新增的儲存庫名稱或位置不符，停止。\n' >&2; return 1; }
  fi
  [[ -z "$repo" ]] || telegram_ensure_repo_label || return 1
}

telegram_tag_transport() {
  local trigger sub details
  # 唯讀取得新 Eventarc 觸發條件的傳輸訂閱；不修改觸發條件。
  trigger="$(gcloud eventarc triggers describe "$1" --project="$project" --location="$region" --format=json)" || return 1
  sub="$(jq -er '.transport.pubsub.subscription | strings' <<<"$trigger")" || return 1
  [[ "$sub" == "projects/${project}/subscriptions/"* && "${sub#projects/${project}/subscriptions/}" =~ ^[A-Za-z][A-Za-z0-9._~%+-]+$ ]] || return 1
  # 唯讀確認傳輸訂閱的完整名稱與主題；不修改訂閱。
  details="$(gcloud pubsub subscriptions describe "$sub" --project="$project" --format=json)" || return 1
  jq -e --arg sub "$sub" --arg topic "$topic" '.name == $sub and .topic == $topic' <<<"$details" >/dev/null || return 1
  telegram_ensure_subscription_label "$sub"
}

telegram_deploy() {
  local service="${PROJECT_NAME}-telegram-notifier" channel_name="${PROJECT_NAME}-telegram-notifier"
  local runtime_id="${PROJECT_NAME}-telegram-runtime" trigger_id="${PROJECT_NAME}-telegram-trigger"
  local runtime_sa="${PROJECT_NAME}-telegram-runtime@${project}.iam.gserviceaccount.com"
  local trigger_sa="${PROJECT_NAME}-telegram-trigger@${project}.iam.gserviceaccount.com"
  local accounts runs triggers channels number channel channel_id channel_owner channel_details run trigger topic_exists runtime_exists trigger_exists run_exists event_exists
  local source_dir="${SCRIPT_DIR}/../functions/telegram-notifier"
  [[ ${#service} -le 49 && ${#runtime_id} -ge 6 && ${#runtime_id} -le 30 && ${#trigger_id} -ge 6 && ${#trigger_id} -le 30 ]] || { printf 'Telegram 衍生資源名稱長度超出限制。\n' >&2; return 1; }
  # 唯讀列出專案服務帳戶以核對既有身分；不修改帳戶或權限。
  accounts="$(gcloud iam service-accounts list --project="$project" --format=json)" || return 1
  # 唯讀列出指定區域的 Cloud Run 服務以核對既有資源；不修改服務。
  runs="$(gcloud run services list --project="$project" --region="$region" --format=json)" || return 1
  # 唯讀列出指定位置的 Eventarc 觸發條件以核對既有資源；不修改設定。
  triggers="$(gcloud eventarc triggers list --project="$project" --location="$region" --format=json)" || return 1
  channels="$(telegram_list_channels)" || return 1
  for data in "$accounts" "$runs" "$triggers" "$channels"; do
    jq -e 'type == "array" and all(.[]; type == "object")' >/dev/null <<<"$data" || return 1
  done
  # 唯讀查詢目標專案資訊與編號以核對資源歸屬；不修改專案。
  number="$(gcloud projects describe "$project" --project="$project" --format='value(projectNumber)')" || return 1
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
    telegram_validate_handoff "$channel" || return 1
  else
    [[ -z "${MONITORING_TELEGRAM_CHANNEL:-}" ]] || { printf '交接的 Telegram 管道不存在或名稱不符。\n' >&2; return 1; }
    channel=''
  fi
  if [[ "$run_exists" == 1 ]]; then
    # 唯讀查詢指定區域 Cloud Run 服務設定以核對部署；不修改服務。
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
    # 唯讀查詢 Eventarc 觸發條件與目的地以核對通知路徑；不修改設定。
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
  if [[ "$topic_exists" == 0 ]]; then
    # 建立 Pub/Sub 主題供通知使用；訊息傳遞與儲存可能產生費用。
    gcloud pubsub topics create "$topic" --project="$project" --labels="$(beta_label_pair pub-sub)" >/dev/null || return 1
  fi
  telegram_ensure_topic_label "$topic" || return 1
  telegram_ensure_secret_label "$secret" || return 1
  if [[ "$runtime_exists" == 0 ]]; then
    # 建立執行階段服務帳戶；新增可獲授權的身分，不直接授予角色。服務帳戶不能加帳單 Label。
    gcloud iam service-accounts create "$runtime_id" --project="$project" --description="Beta Telegram notification runtime" >/dev/null || return 1
  fi
  if [[ "$trigger_exists" == 0 ]]; then
    # 建立觸發條件服務帳戶；新增可獲授權的身分，不直接授予角色。服務帳戶不能加帳單 Label。
    gcloud iam service-accounts create "$trigger_id" --project="$project" --description="Beta Telegram notification trigger" >/dev/null || return 1
  fi
  if [[ -z "$channel" ]]; then
    # 建立 Monitoring 通知管道並設定通知目的地；後續通知或訊息傳遞可能產生費用。
    channel="$(gcloud beta monitoring channels create --project="$project" --type=pubsub --display-name="$channel_name" --description="Beta Telegram notification channel" --channel-labels="topic=$topic" --format=json)" || return 1
    telegram_validate_channel "$channel" || return 1
  fi
  telegram_ensure_binding pubsub "$topic" roles/pubsub.publisher "serviceAccount:service-${number}@gcp-sa-monitoring-notification.iam.gserviceaccount.com" || return 1
  telegram_ensure_binding secret "$secret" roles/secretmanager.secretAccessor "serviceAccount:$runtime_sa" || return 1
  if [[ "$run_exists" == 0 ]]; then
    local buckets_before buckets_after repos_before repos_after
    buckets_before="$(telegram_buckets)" || return 1
    repos_before="$(telegram_repos)" || return 1
    # 從來源建置並部署 Cloud Run 服務，設定執行身分與秘密參照；建置和服務使用可能產生費用。
    gcloud run deploy "$service" --project="$project" --region="$region" --source="$source_dir" --function=notifyTelegram --base-image=nodejs22 --ingress=internal --invoker-iam-check --no-allow-unauthenticated --service-account="$runtime_sa" --labels="$(beta_label_pair cloud-run-service)" --set-env-vars="GOOGLE_PROJECT_ID=$project,MONITORING_TELEGRAM_TOPIC=$topic,TELEGRAM_CHAT_ID=$chat,PROJECT_NAME=$PROJECT_NAME" --set-secrets="TELEGRAM_BOT_TOKEN=${secret}:${version}" >/dev/null || return 1
    buckets_after="$(telegram_buckets)" || return 1
    repos_after="$(telegram_repos)" || return 1
    telegram_tag_platform_resources "$buckets_before" "$buckets_after" "$repos_before" "$repos_after" || return 1
  fi
  telegram_ensure_run_label "$service" || return 1
  telegram_check_run_policy "$service" "$trigger_sa" ensure || return 1
  if [[ "$event_exists" == 0 ]]; then
    # 建立 Eventarc 觸發條件及相關傳遞資源，啟用事件傳送；事件與訊息傳遞可能產生費用。
    gcloud eventarc triggers create "$service" --project="$project" --location="$region" --destination-run-service="$service" --destination-run-region="$region" --service-account="$trigger_sa" --labels="$(beta_label_pair eventarc)" --event-filters=type=google.cloud.pubsub.topic.v1.messagePublished --transport-topic="$topic" >/dev/null || return 1
  fi
  telegram_ensure_eventarc_label "$service" || return 1
  telegram_tag_transport "$service" || return 1
  printf 'Telegram notification channel: %s\n' "$(jq -r .name <<<"$channel")"
}

telegram_validate_channel_metadata() {
  jq -e --arg project "$project" --arg number "$number" '(.name | type == "string" and (capture("^projects/(?<owner>[^/]+)/notificationChannels/(?<id>[0-9]+)$") | .owner == $project or .owner == $number)) and .type == "pubsub" and .enabled == true' >/dev/null <<<"$1" || { printf 'Notification channel configuration drift\n' >&2; return 1; }
}

telegram_validate_channel() {
  telegram_validate_channel_metadata "$1" || return 1
  jq -e --arg topic "$topic" '.labels.topic == $topic' >/dev/null <<<"$1" || { printf 'Notification channel configuration drift\n' >&2; return 1; }
}

telegram_validate_handoff() {
  local handoff="${MONITORING_TELEGRAM_CHANNEL:-}" owner id actual_id
  [[ -n "$handoff" ]] || return 0
  [[ "$handoff" =~ ^projects/([^/]+)/notificationChannels/([0-9]+)$ ]] || return 1
  owner="${BASH_REMATCH[1]}"; id="${BASH_REMATCH[2]}"
  [[ "$owner" == "$project" || "$owner" == "$number" ]] || return 1
  actual_id="$(jq -r '.name | split("/") | .[3]' <<<"$1")" || return 1
  [[ "$id" == "$actual_id" ]] || { printf 'Telegram 管道交接識別碼不符。\n' >&2; return 1; }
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
    pubsub)
      # 唯讀查詢 Pub/Sub 主題 IAM 政策以核對權限；不修改綁定。
      policy="$(gcloud pubsub topics get-iam-policy "$resource" --project="$project" --format=json)" || return 1 ;;
    secret)
      # 唯讀查詢 Secret IAM 政策以核對存取權限；不讀取秘密內容或修改綁定。
      policy="$(gcloud secrets get-iam-policy "$resource" --project="$project" --format=json)" || return 1 ;;
    run)
      # 唯讀查詢 Cloud Run 服務 IAM 政策以核對呼叫權限；不修改綁定。
      policy="$(gcloud run services get-iam-policy "$resource" --project="$project" --region="$region" --format=json)" || return 1 ;;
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
    # 唯讀查詢指定資源的 IAM 政策以核對既有權限；不修改綁定。
    policy="$(gcloud "${command[@]}" get-iam-policy "$resource" --project="$project" --region="$region" --format=json)" || return 1
  else
    # 唯讀查詢指定資源的 IAM 政策以核對既有權限；不修改綁定。
    policy="$(gcloud "${command[@]}" get-iam-policy "$resource" --project="$project" --format=json)" || return 1
  fi
  jq -e 'type == "object" and ((.bindings // []) | type == "array")' >/dev/null <<<"$policy" || return 1
  if ! jq -e --arg role "$role" --arg member "$member" 'any(.bindings[]?; .role == $role and (has("condition") | not) and ((.members // []) | index($member) != null))' >/dev/null <<<"$policy"; then
    if [[ "$kind" == run ]]; then
      # 修改指定資源的 IAM 政策，將指定角色授予成員並擴大其權限。
      gcloud "${command[@]}" add-iam-policy-binding "$resource" --project="$project" --region="$region" --role="$role" --member="$member" >/dev/null || return 1
    else
      # 修改指定資源的 IAM 政策，將指定角色授予成員並擴大其權限。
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
    # 唯讀查詢目標專案資訊與編號以核對資源歸屬；不修改專案。
    number="$(gcloud projects describe "$project" --project="$project" --format='value(projectNumber)' 2>/dev/null)" || return 1
    [[ "$number" =~ ^[0-9]+$ && "$owner" == "$number" ]] || return 1
  fi
  jq -e --arg project "$project" --arg number "$number" --arg name "$name" '[.[] | select(.displayName == $name)] | length == 1 and (.[0].name | type == "string" and (split("/") | length == 4 and .[0] == "projects" and (.[1] == $project or ($number != "" and .[1] == $number)) and .[2] == "alertPolicies" and (.[3] | test("^[A-Za-z0-9_-]+$"))))' >/dev/null <<<"$policies" || { printf 'Main App 政策不存在、不唯一或不屬於目標專案\n' >&2; return 1; }
}

# 快照包含服務、接收流量的 revision、Eventarc、重試設定與直接 IAM；不輸出至終端。
telegram_existing_snapshot() (
  set +x +v
  set -o pipefail
  local project="$1" region="$2" expected_policy="${3:-}" require_policy="${4:-no}"
  local service="${PROJECT_NAME}-telegram-notifier" topic="${MONITORING_TELEGRAM_TOPIC:-}"
  local runtime_sa="${PROJECT_NAME}-telegram-runtime@${project}.iam.gserviceaccount.com" trigger_sa="${PROJECT_NAME}-telegram-trigger@${project}.iam.gserviceaccount.com"
  local accounts runs triggers topics number run rev revision trigger subscription sub channel channels channel_id owner details secret version chat iam_run iam_topic iam_secret
  [[ "$project" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ && "$region" =~ ^[a-z0-9-]+$ && "$topic" == "projects/${project}/topics/"* && "$PROJECT_NAME" =~ ^[a-z][a-z0-9-]*$ ]] || return 1
  # 唯讀列出專案服務帳戶以核對既有身分；不修改帳戶或權限。
  accounts="$(gcloud iam service-accounts list --project="$project" --format=json)" || return 1
  # 唯讀列出指定區域的 Cloud Run 服務以核對既有資源；不修改服務。
  runs="$(gcloud run services list --project="$project" --region="$region" --format=json)" || return 1
  # 唯讀列出指定位置的 Eventarc 觸發條件以核對既有資源；不修改設定。
  triggers="$(gcloud eventarc triggers list --project="$project" --location="$region" --format=json)" || return 1
  # 唯讀列出專案 Pub/Sub 主題以核對既有資源；不修改主題。
  topics="$(gcloud pubsub topics list --project="$project" --format=json)" || return 1
  # 唯讀查詢目標專案資訊與編號以核對資源歸屬；不修改專案。
  number="$(gcloud projects describe "$project" --project="$project" --format='value(projectNumber)')" || return 1
  [[ "$number" =~ ^[0-9]+$ ]] || return 1
  jq -e --arg a "$runtime_sa" --arg b "$trigger_sa" 'type == "array" and ([.[] | select(.email == $a)] | length) == 1 and ([.[] | select(.email == $b)] | length) == 1' >/dev/null <<<"$accounts" || return 1
  jq -e --arg n "$service" 'type == "array" and ([.[] | select(.metadata.name == $n or .name == $n)] | length) == 1' >/dev/null <<<"$runs" || return 1
  jq -e --arg n "$service" 'type == "array" and ([.[] | select(.name == $n or (.name | strings | endswith("/" + $n)))] | length) == 1' >/dev/null <<<"$triggers" || return 1
  jq -e --arg n "$topic" 'type == "array" and ([.[] | select(.name == $n)] | length) == 1' >/dev/null <<<"$topics" || return 1
  channels="$(telegram_list_channels)" || return 1
  channel="$(jq -ce --arg name "$service" '[.[] | select(.displayName == $name)] | select(length == 1) | .[0]' <<<"$channels")" || return 1
  telegram_validate_channel_metadata "$channel" || return 1
  channel_id="$(jq -r '.name | split("/") | .[3]' <<<"$channel")"; owner="$(jq -r '.name | split("/") | .[1]' <<<"$channel")"
  details="$(_monitoring_api_send GET "https://monitoring.googleapis.com/v3/projects/${owner}/notificationChannels/${channel_id}?fields=name,type,enabled,labels")" || return 1
  telegram_validate_channel "$details" || return 1
  telegram_validate_handoff "$details" || return 1
  [[ "$(jq -r '.name' <<<"$details")" == "$(jq -r '.name' <<<"$channel")" ]] || return 1
  # 唯讀查詢指定區域 Cloud Run 服務設定以核對部署；不修改服務。
  run="$(gcloud run services describe "$service" --project="$project" --region="$region" --format=json)" || return 1
  jq -e --arg sa "$runtime_sa" --arg topic "$topic" --arg project "$project" --arg prefix "$PROJECT_NAME" --arg service "$service" '
    .metadata.name == $service and .metadata.annotations["run.googleapis.com/ingress"] == "internal" and .metadata.annotations["run.googleapis.com/invoker-iam-disabled"] != "true" and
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
  # 唯讀查詢指定 Secret 的中繼資料以確認存在；不讀取秘密內容。
  gcloud secrets describe "$secret" --project="$project" --format=json | jq -e --arg project "$project" --arg number "$number" --arg secret "$secret" '.name == ("projects/" + $project + "/secrets/" + $secret) or .name == ("projects/" + $number + "/secrets/" + $secret)' >/dev/null || return 1
  # 唯讀查詢指定 Secret 版本的中繼資料及啟用狀態；不讀取秘密內容。
  gcloud secrets versions describe "$version" --secret="$secret" --project="$project" --format=json | jq -e '.state == "ENABLED"' >/dev/null || return 1
  rev="$(jq -r '.status.latestReadyRevisionName' <<<"$run")"
  [[ "$rev" == "${service}-"* && "${rev#"${service}-"}" =~ ^[a-z0-9-]+$ ]] || return 1
  # 唯讀查詢 Cloud Run 修訂版本設定以核對實際部署；不修改服務。
  revision="$(gcloud run revisions describe "$rev" --project="$project" --region="$region" --format=json)" || return 1
  printf '%s\n%s\n' "$run" "$revision" | jq -se --arg rev "$rev" 'length == 2 and .[1].metadata.name == $rev and .[1].spec == .[0].spec.template.spec' >/dev/null || { printf '接收流量的修訂版本與服務設定不一致\n' >&2; return 1; }
  if [[ "$require_policy" == yes ]]; then
    jq -e --arg policy "$expected_policy" '[.spec.containers[0].env[]? | select(.name == "MONITORING_MAIN_APP_POLICY_NAME" and .value == $policy)] | length == 1' >/dev/null <<<"$revision" || { printf '接收流量的修訂版本未設定 Main App 政策\n' >&2; return 1; }
  fi
  # 唯讀查詢 Eventarc 觸發條件與目的地以核對通知路徑；不修改設定。
  trigger="$(gcloud eventarc triggers describe "$service" --project="$project" --location="$region" --format=json)" || return 1
  jq -e --arg sa "$trigger_sa" --arg topic "$topic" --arg service "$service" --arg region "$region" '
    .serviceAccount == $sa and .transport.pubsub.topic == $topic and .destination.cloudRun.service == $service and .destination.cloudRun.region == $region and
    (.destination.cloudRun.path | . == null or . == "" or . == "/") and
    (.eventFilters | type == "array" and length == 1 and .[0].attribute == "type" and .[0].value == "google.cloud.pubsub.topic.v1.messagePublished" and (.[0].operator // "") == "")
  ' >/dev/null <<<"$trigger" || { printf 'Eventarc 設定不符\n' >&2; return 1; }
  sub="$(jq -r '.transport.pubsub.subscription // ""' <<<"$trigger")"
  [[ "$sub" == "projects/${project}/subscriptions/"* && "${sub#projects/${project}/subscriptions/}" =~ ^[A-Za-z][A-Za-z0-9._~%+-]+$ ]] || return 1
  # 唯讀查詢 Pub/Sub 訂閱及其主題，以核對通知路徑；不修改訂閱。
  subscription="$(gcloud pubsub subscriptions describe "$sub" --project="$project" --format=json)" || return 1
  jq -e --arg sub "$sub" --arg topic "$topic" '.name == $sub and .topic == $topic' >/dev/null <<<"$subscription" || return 1
  # 唯讀查詢 Cloud Run 服務 IAM 政策以核對呼叫權限；不修改綁定。
  iam_run="$(gcloud run services get-iam-policy "$service" --project="$project" --region="$region" --format=json)" || return 1
  # 唯讀查詢 Pub/Sub 主題 IAM 政策以核對權限；不修改綁定。
  iam_topic="$(gcloud pubsub topics get-iam-policy "$topic" --project="$project" --format=json)" || return 1
  # 唯讀查詢 Secret 的 IAM 政策以核對存取權限；不讀取秘密內容或修改綁定。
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
