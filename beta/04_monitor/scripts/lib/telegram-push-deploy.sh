#!/usr/bin/env bash
# 建立 beta 共用 Telegram 通知資源，不讀取 Secret 內容。
telegram_push_deploy() {
  local service="${PROJECT_NAME}-telegram-notifier"
  local sa="${PROJECT_NAME}-monitor@${project}.iam.gserviceaccount.com"
  local sub="${PROJECT_NAME}-telegram-push" number found channel url name delimiter i item bucket_number build_bucket build_repo build_image image_digest secret_err
  source "${SCRIPT_DIR}/lib/telegram-build-resources.sh"
  telegram_build_resource_names
  local -a env_items
  # 僅接受目前 beta 專案的 topic；短名稱轉成通知管道所需的完整路徑。
  if [[ "$topic" != */* && -n "$topic" ]]; then
    topic="projects/$project/topics/$topic"
  fi
  if [[ "$topic" != "projects/$project/topics/"* || "${topic#"projects/$project/topics/"}" == */* || -z "${topic#"projects/$project/topics/"}" ]]; then
    printf 'Telegram topic 必須屬於 beta 專案 %s。\n' "$project" >&2
    return 1
  fi
  # 查詢目標專案編號，供服務代理的 IAM 綁定使用；不修改專案。
  number="$(gcloud projects describe "$project" --project="$project" --format='value(projectNumber)')" || return 1
  # 上傳前確認全域 bucket 名稱屬於目標專案，不讀取物件。
  bucket_number="$(gcloud storage buckets describe "gs://$build_bucket" --project="$project" --raw --format='value(projectNumber)')" || return 1
  [[ "$number" =~ ^[0-9]+$ && "$bucket_number" == "$number" ]] || { echo '無法確認來源 bucket 屬於目標專案。' >&2; return 1; }
  secret_err="$(mktemp)"
  # 部署前確認 Secret 容器已存在；不建立容器，不讀取秘密值。
  if ! gcloud secrets describe "$secret" --project="$project" --format='value(name)' >/dev/null 2>"$secret_err"; then
    if grep -q 'NOT_FOUND' "$secret_err"; then
      echo 'Secret 容器不存在，請先執行 03_setup-telegram-service-accounts.sh。' >&2
    else
      cat "$secret_err" >&2
    fi
    rm -f "$secret_err"
    return 1
  fi
  rm -f "$secret_err"
  # 補上 Secret Label，保留其他 Label，不讀取秘密值。
  gcloud secrets update "$secret" --project="$project" --update-labels="${PROJECT_NAME}=secret" >/dev/null || return 1
  # 只封裝已知非秘密來源檔案，建置完成後清除本機暫存。
  image_digest="$(
    archive="$(mktemp -d)" || exit 1
    trap 'rm -rf "$archive"' EXIT
    tar -czf "$archive/source.tgz" -C "${SCRIPT_DIR}/../../../cloud-run-functions/telegram-notifier" package.json package-lock.json index.js notifier.js Dockerfile || exit 1
    image_tag="${build_image}:$(basename "$archive" | tr '[:upper:]' '[:lower:]')"
    # 提交本機封存至指定 staging bucket，使用監控身分建置及寫入日誌，可能產生費用。
    build_result="$(gcloud builds submit "$archive/source.tgz" --project="$project" --region="$region" --gcs-source-staging-dir="gs://$build_bucket/telegram-source" --config="${SCRIPT_DIR}/../../../cloud-run-functions/telegram-notifier/cloudbuild.yaml" --service-account="projects/$project/serviceAccounts/$sa" --substitutions="_IMAGE=$image_tag" --suppress-logs --format=json)" || exit 1
    jq -er --arg image "$image_tag" '[.results.images[]? | select(.name == $image) | .digest | select(type == "string" and test("^sha256:[0-9a-f]{64}$"))] | if length == 1 then .[0] else error("invalid image digest") end' <<<"$build_result" || exit 1
  )" || return 1
  # 列出目標 topic 的名稱；查詢失敗停止，不修改資源。
  found="$(gcloud pubsub topics list --project="$project" --filter="name=$topic" --format='value(name)')" || return 1
  if [[ -z "$found" ]]; then
    # 建立通知 topic；訊息儲存與傳遞可能產生費用。
    gcloud pubsub topics create "$topic" --project="$project" --labels="${PROJECT_NAME}=pub-sub" >/dev/null || return 1
  else
    # 更新 topic 的專案 Label，保留其他 Label。
    gcloud pubsub topics update "$topic" --project="$project" --update-labels="${PROJECT_NAME}=pub-sub" >/dev/null || return 1
  fi
  # 查詢本流程擁有的通知管道；查詢失敗停止。
  found="$(gcloud beta monitoring channels list --project="$project" --format='json(name,displayName,type)')" || return 1
  channel="$(jq -ser --arg display "$MONITORING_TELEGRAM_CHANNEL_DISPLAY_NAME" --arg project "$project" --arg number "$number" '
    if length != 1 or (.[0] | type != "array") then error("invalid channel list") else .[0] end |
    if all(.[]; type == "object" and (.name | type == "string" and length > 0) and ((has("displayName") | not) or (.displayName | type == "string")) and (.type | type == "string")) then . else error("invalid channel record") end |
    [.[] | select(.displayName == $display and .type == "pubsub")] |
    if length == 0 then "" elif length == 1 then
      .[0].name as $name |
      if ($name | test("\\Aprojects/[^/]+/notificationChannels/[0-9]+\\z")) and (($name | split("/")[1]) as $owner | $owner == $project or $owner == $number)
      then $name else error("invalid channel name") end
    else error("duplicate channels") end
  ' <<<"$found")" || return 1
  if [[ -z "$channel" ]]; then
    # 建立 beta Pub/Sub 通知管道；通知及訊息傳遞可能產生費用。
    channel="$(gcloud beta monitoring channels create --project="$project" --type=pubsub --display-name="$MONITORING_TELEGRAM_CHANNEL_DISPLAY_NAME" --description='Beta 共用 Telegram 通知管道' --channel-labels="topic=$topic" --format='value(name)')" || return 1
  else
    # 更新此管道的 topic；影響後續告警通知目的地。
    gcloud beta monitoring channels update "$channel" --project="$project" --update-channel-labels="topic=$topic" --enabled >/dev/null || return 1
  fi
  # 授權已建立的 Monitoring 服務代理發布至此 topic，擴大發布權限。
  gcloud pubsub topics add-iam-policy-binding "$topic" --project="$project" --member="serviceAccount:service-${number}@gcp-sa-monitoring-notification.iam.gserviceaccount.com" --role=roles/pubsub.publisher --quiet >/dev/null || return 1
  # 授權共用監控身分讀取此 Secret 的版本；不讀取秘密值。
  gcloud secrets add-iam-policy-binding "$secret" --project="$project" --member="serviceAccount:$sa" --role=roles/secretmanager.secretAccessor --quiet >/dev/null || return 1
  env_items=("GOOGLE_PROJECT_ID=$project" "PROJECT_NAME=$PROJECT_NAME" "MONITORING_MAIN_APP_POLICY_NAME=$MONITORING_MAIN_APP_POLICY_NAME" "TELEGRAM_CHAT_ID=$chat")
  i=0
  while :; do
    delimiter="|${i}!"
    for item in "${env_items[@]}"; do [[ "$item" != *"$delimiter"* ]] || break; done
    [[ "$item" != *"$delimiter"* ]] && break
    i=$((i + 1))
  done
  local env_values="^${delimiter}^${env_items[0]}"
  for item in "${env_items[@]:1}"; do env_values+="${delimiter}${item}"; done
  # 部署剛建置的固定 digest，執行服務可能產生費用。
  gcloud run deploy "$service" --project="$project" --region="$region" --image="${build_image}@${image_digest}" --description='Beta 共用 Telegram 通知服務' --ingress=internal --invoker-iam-check --no-allow-unauthenticated --service-account="$sa" --update-labels="${PROJECT_NAME}=cloud-run-service" --update-env-vars="$env_values" --update-secrets="TELEGRAM_BOT_TOKEN=${secret}:latest" --quiet >/dev/null || return 1
  # 授權共用監控身分呼叫此 Cloud Run 服務，擴大此服務的呼叫權限。
  gcloud run services add-iam-policy-binding "$service" --project="$project" --region="$region" --member="serviceAccount:$sa" --role=roles/run.invoker --quiet >/dev/null || return 1
  # 查詢剛部署的服務網址，作為推播目的地及 OIDC audience。
  url="$(gcloud run services describe "$service" --project="$project" --region="$region" --format='value(status.url)')" || return 1
  # 列出目標訂閱名稱；查詢失敗停止，不修改訂閱。
  found="$(gcloud pubsub subscriptions list --project="$project" --filter="name=projects/$project/subscriptions/$sub" --format='value(name)')" || return 1
  if [[ -z "$found" ]]; then
    # 建立具 OIDC 驗證的 push 訂閱；訊息傳遞可能產生費用。
    gcloud pubsub subscriptions create "$sub" --project="$project" --topic="$topic" --labels="${PROJECT_NAME}=pub-sub" --push-endpoint="$url" --push-auth-service-account="$sa" --push-auth-token-audience="$url" >/dev/null || return 1
  else
    printf '既有訂閱的 topic 不可更新，沿用原 topic。\n' >&2
    # 更新推播目的地、驗證身分及 Label；保留其他 Label。
    gcloud pubsub subscriptions update "$sub" --project="$project" --update-labels="${PROJECT_NAME}=pub-sub" --push-endpoint="$url" --push-auth-service-account="$sa" --push-auth-token-audience="$url" --clear-push-no-wrapper-config >/dev/null || return 1
  fi
  printf 'Telegram notification channel: %s\n' "$channel"
}
