#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat >"$tmp/global" <<'EOF'
PROJECT_NAME=runner
GOOGLE_PROJECT_ID=example-project
GOOGLE_PROJECT_REGION=asia-east1
EXEC_IAM_ACCOUNT=example
EOF
cat >"$tmp/module" <<'EOF'
ROLE_ID=x ROLE_TITLE=x ROLE_DESCRIPTION=x KMS_KEYRING=x MYSQL_VERSION=x MYSQL_EDITION=x
MYSQL_CPU=x MYSQL_MEMORY_MB=x MYSQL_STORAGE_GB=x MYSQL_NETWORK_NAME=x MYSQL_INSTANCE_NAME=x
NETWORK_NAME=x COSIGNER_SUBNET_NAME=x COSIGNER_SUBNET_CIDR=10.40.0.0/24
MAIN_APP_SUBNET_CIDR=10.20.0.0/24 PRIVATE_SERVICES_RANGE_CIDR=10.30.0.0/16
MONITORING_TELEGRAM_TOPIC=projects/example-project/topics/alerts
TELEGRAM_CHAT_ID=12345
TELEGRAM_TOKEN_SECRET=telegram-token
TELEGRAM_TOKEN_SECRET_VERSION=1
EOF
cat >"$tmp/bin/gcloud" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$LOG"
case "$MODE" in existing|path-root|path-empty|path-other|drift|public|numericlist|foreign|channel-drift|duplicate|topic-iam|secret-iam|run-iam|event-drift|multipage|repeat-page|estimated|slack|disabled|wrong-get|wrong-id|get-slack) full=1 ;; *) full=0 ;; esac
case "$*" in
  'auth print-access-token') printf 'fake-token\n' ;;
  'secrets versions describe '*) printf '{"state":"ENABLED"}\n' ;;
  'secrets describe '*) printf '{"name":"projects/example-project/secrets/telegram-token"}\n' ;;
  'pubsub topics list '*) if [[ "$MODE" == permission ]]; then exit 1; elif [[ "$full" == 1 ]]; then printf '[{"name":"projects/example-project/topics/alerts"}]\n'; else printf '[]\n'; fi ;;
  'iam service-accounts list '*) if [[ "$full" == 1 ]]; then printf '[{"email":"telegram-notifier-runtime@example-project.iam.gserviceaccount.com"},{"email":"telegram-notifier-trigger@example-project.iam.gserviceaccount.com"}]\n'; else printf '[]\n'; fi ;;
  'run services list '*) if [[ "$full" == 1 ]]; then printf '[{"metadata":{"name":"monitoring-telegram-notifier"}}]\n'; else printf '[]\n'; fi ;;
  'eventarc triggers list '*) if [[ "$full" == 1 ]]; then printf '[{"name":"projects/example-project/locations/asia-east1/triggers/monitoring-telegram-notifier"}]\n'; else printf '[]\n'; fi ;;
  'beta monitoring channels list '*) if [[ "$MODE" == existing || "$MODE" == drift || "$MODE" == public ]]; then printf '[{"name":"projects/example-project/notificationChannels/42","displayName":"monitoring-telegram-notifier","type":"pubsub","enabled":true,"labels":{"topic":"projects/example-project/topics/alerts"}}]\n'; else printf '[]\n'; fi ;;
  'run services describe '*) printf '{"metadata":{"annotations":{"run.googleapis.com/ingress":"%s"}},"spec":{"template":{"spec":{"serviceAccountName":"telegram-notifier-runtime@example-project.iam.gserviceaccount.com","containers":[{"env":[{"name":"TELEGRAM_BOT_TOKEN","valueFrom":{"secretKeyRef":{"name":"telegram-token","key":"1"}}},{"name":"TELEGRAM_CHAT_ID","value":"12345"},{"name":"GOOGLE_PROJECT_ID","value":"example-project"},{"name":"MONITORING_TELEGRAM_TOPIC","value":"projects/example-project/topics/alerts"},{"name":"PROJECT_NAME","value":"runner"}]}]}}}}\n' "$(if [[ "$MODE" == drift ]]; then printf all; else printf internal; fi)" ;;
  'eventarc triggers describe '*)
    extra='' path=''
    [[ "$MODE" != event-drift ]] || extra=',{"attribute":"subject","value":"other"}'
    case "$MODE" in path-root) path=',"path":"/"' ;; path-empty) path=',"path":""' ;; path-other) path=',"path":"/other"' ;; esac
    printf '{"serviceAccount":"telegram-notifier-trigger@example-project.iam.gserviceaccount.com","transport":{"pubsub":{"topic":"projects/example-project/topics/alerts"}},"destination":{"cloudRun":{"service":"monitoring-telegram-notifier","region":"asia-east1"%s}},"eventFilters":[{"attribute":"type","value":"google.cloud.pubsub.topic.v1.messagePublished"}%s]}\n' "$path" "$extra" ;;
  'projects describe '*) printf '123456\n' ;;
  'pubsub topics create '*) : ;;
  'iam service-accounts create '*) : ;;
  'beta monitoring channels create '*) if [[ "$MODE" == numericcreate ]]; then owner=123456; else owner=example-project; fi; printf '{"name":"projects/%s/notificationChannels/42","type":"pubsub","enabled":true,"labels":{"topic":"projects/example-project/topics/alerts"}}\n' "$owner" ;;
  'run services get-iam-policy '*) if [[ "$MODE" == public ]]; then printf '{"bindings":[{"role":"roles/run.invoker","members":["allUsers"]}]}\n'; elif [[ "$MODE" == run-iam ]]; then printf '{"bindings":[{"role":"roles/run.invoker","members":["user:other@example.com"]}]}\n'; elif [[ "$full" == 1 ]]; then printf '{"bindings":[{"role":"roles/run.invoker","members":["serviceAccount:telegram-notifier-trigger@example-project.iam.gserviceaccount.com"]}]}\n'; else printf '{"bindings":[]}\n'; fi ;;
  'pubsub topics get-iam-policy '*) if [[ "$MODE" == topic-iam ]]; then printf '{"bindings":[{"role":"projects/example-project/roles/custom","members":["user:other@example.com"]}]}\n'; elif [[ "$full" == 1 ]]; then printf '{"bindings":[{"role":"roles/pubsub.publisher","members":["serviceAccount:service-123456@gcp-sa-monitoring-notification.iam.gserviceaccount.com"]}]}\n'; else printf '{"bindings":[]}\n'; fi ;;
  'secrets get-iam-policy '*) if [[ "$MODE" == secret-iam ]]; then printf '{"bindings":[{"role":"roles/secretmanager.secretAccessor","members":["allUsers"]}]}\n'; elif [[ "$full" == 1 ]]; then printf '{"bindings":[{"role":"roles/secretmanager.secretAccessor","members":["serviceAccount:telegram-notifier-runtime@example-project.iam.gserviceaccount.com"]}]}\n'; else printf '{"bindings":[]}\n'; fi ;;
  'pubsub topics add-iam-policy-binding '*|'secrets add-iam-policy-binding '*|'run services add-iam-policy-binding '*) [[ "$MODE" != iamfail ]] ;;
  'run deploy '*) [[ "${MODE}" != deployfail ]] ;;
  'eventarc triggers create '*) [[ "${MODE}" != triggerfail ]] ;;
  *) printf 'Unexpected gcloud call: %s\n' "$*" >&2; exit 98 ;;
esac
EOF
cat >"$tmp/bin/curl" <<'EOF'
#!/usr/bin/env bash
url="${!#}"
printf '%s\n' "$url" >>"$CURL_LOG"
if [[ "$url" == 'https://monitoring.googleapis.com/v3/projects/'*'/notificationChannels/42?fields=name,type,enabled,labels' ]]; then
  owner=example-project; topic=alerts; id=42; type=pubsub
  [[ "$MODE" != numericlist ]] || owner=123456
  [[ "$MODE" != channel-drift ]] || topic=other
  [[ "$MODE" != wrong-get ]] || owner=999999
  [[ "$MODE" != wrong-id ]] || id=43
  [[ "$MODE" != get-slack ]] || type=slack
  printf '{"name":"projects/%s/notificationChannels/%s","type":"%s","enabled":true,"labels":{"topic":"projects/example-project/topics/%s","unrelated":"synthetic-private-label"}}\n200\n' "$owner" "$id" "$type" "$topic"
  exit 0
fi
[[ "$url" == 'https://monitoring.googleapis.com/v3/projects/example-project/notificationChannels?fields=nextPageToken,notificationChannels(name,displayName,type,enabled),totalSize'* ]] || exit 1
case "$MODE" in
  existing|path-root|path-empty|path-other|drift|public|numericlist|foreign|channel-drift|duplicate|topic-iam|secret-iam|run-iam|event-drift|multipage|repeat-page|estimated|slack|disabled|wrong-get|wrong-id|get-slack)
    owner=example-project; type=pubsub; enabled=true
    [[ "$MODE" != numericlist ]] || owner=123456
    [[ "$MODE" != foreign ]] || owner=999999
    [[ "$MODE" != slack ]] || type=slack
    [[ "$MODE" != disabled ]] || enabled=false
    channel="$(printf '{"name":"projects/%s/notificationChannels/42","displayName":"monitoring-telegram-notifier","type":"%s","enabled":%s}' "$owner" "$type" "$enabled")"
    if [[ "$MODE" == duplicate ]]; then printf '{"notificationChannels":[%s,%s],"totalSize":2}\n200\n' "$channel" "$channel"
    elif [[ "$MODE" == repeat-page ]]; then printf '{"notificationChannels":[],"nextPageToken":"same"}\n200\n'
    elif [[ "$MODE" == estimated && "$url" != *'&pageToken=next%2Fpage' ]]; then printf '{"notificationChannels":[],"totalSize":20,"nextPageToken":"next/page"}\n200\n'
    elif [[ "$MODE" == estimated ]]; then printf '{"notificationChannels":[%s],"totalSize":30}\n200\n' "$channel"
    elif [[ "$MODE" == multipage && "$url" != *'&pageToken=next%2Fpage' ]]; then printf '{"notificationChannels":[],"totalSize":1,"nextPageToken":"next/page"}\n200\n'
    else printf '{"notificationChannels":[%s],"totalSize":1}\n200\n' "$channel"; fi ;;
  *) printf '{"notificationChannels":[],"totalSize":0}\n200\n' ;;
esac
EOF
chmod +x "$tmp/bin/gcloud" "$tmp/bin/curl"
export LOG="$tmp/log" CURL_LOG="$tmp/curl-log" GLOBAL_ENV_FILE="$tmp/global" MODULE_ENV_FILE="$tmp/module" PATH="$tmp/bin:$PATH" MODE=permission
if bash "$root/01_share-resources/scripts/05_setup-telegram-monitoring.sh" >"$tmp/out" 2>&1; then
  printf 'Permission failure must stop deployment\n' >&2; exit 1
fi
grep -q 'Cannot list Pub/Sub topics' "$tmp/out" || { cat "$tmp/out" >&2; exit 1; }
if grep -Eq 'create|deploy|add-iam-policy-binding|secrets versions access' "$LOG"; then
  printf 'Unexpected write or secret access after permission failure\n' >&2; exit 1
fi
printf 'Telegram deployment permission failure test passed\n'
for MODE in fresh numericcreate iamfail deployfail triggerfail; do
  export MODE
  : >"$LOG"
  if bash "$root/01_share-resources/scripts/05_setup-telegram-monitoring.sh" >"$tmp/out" 2>&1; then
    [[ "$MODE" == fresh || "$MODE" == numericcreate ]] || { printf '%s should fail\n' "$MODE" >&2; exit 1; }
    grep -Eq 'projects/(example-project|123456)/notificationChannels/42' "$tmp/out"
    if [[ "$MODE" == numericcreate ]]; then grep -q 'projects/123456/notificationChannels/42' "$tmp/out"; fi
    grep -q 'run deploy monitoring-telegram-notifier .*--ingress=internal .*--invoker-iam-check .*--no-allow-unauthenticated' "$LOG"
    grep -q 'eventarc triggers create monitoring-telegram-notifier ' "$LOG"
  else
    [[ "$MODE" != fresh && "$MODE" != numericcreate ]] || { cat "$tmp/out" >&2; exit 1; }
    ! grep -q 'notificationChannels/42' "$tmp/out"
  fi
  ! grep -Eq 'secrets versions access|allUsers|allAuthenticatedUsers' "$LOG"
done
[[ -s "$CURL_LOG" ]] || { printf 'Missing field-masked Monitoring API query\n' >&2; exit 1; }
! grep -q 'beta monitoring channels list ' "$LOG"
for MODE in path-other path-empty existing path-root numericlist multipage estimated drift public foreign channel-drift duplicate topic-iam secret-iam run-iam event-drift repeat-page slack disabled wrong-get wrong-id get-slack; do
  export MODE
  : >"$LOG"
  : >"$CURL_LOG"
  if bash "$root/01_share-resources/scripts/05_setup-telegram-monitoring.sh" >"$tmp/out" 2>&1; then
    [[ "$MODE" == existing || "$MODE" == path-root || "$MODE" == path-empty || "$MODE" == numericlist || "$MODE" == multipage || "$MODE" == estimated ]] || { printf '%s should fail\n' "$MODE" >&2; exit 1; }
    grep -Eq 'projects/(example-project|123456)/notificationChannels/42' "$tmp/out"
    if [[ "$MODE" == numericlist ]]; then grep -q 'projects/123456/notificationChannels/42' "$tmp/out"; fi
  else
    [[ "$MODE" != existing && "$MODE" != path-root && "$MODE" != path-empty && "$MODE" != numericlist && "$MODE" != multipage && "$MODE" != estimated ]] || { printf '%s: ' "$MODE" >&2; cat "$tmp/out" >&2; exit 1; }
    if [[ "$MODE" == path-other ]]; then grep -q 'Eventarc configuration drift' "$tmp/out"; fi
  fi
  if grep -q 'synthetic-private-label' "$tmp/out"; then printf '%s leaked channel labels\n' "$MODE" >&2; exit 1; fi
  case "$MODE" in
    foreign|slack|disabled|duplicate|repeat-page) if grep -q '/notificationChannels/42?' "$CURL_LOG"; then printf '%s must not read channel labels\n' "$MODE" >&2; exit 1; fi ;;
    numericlist) grep -Fq '/projects/123456/notificationChannels/42?fields=name,type,enabled,labels' "$CURL_LOG" ;;
  esac
  if grep -Eq ' create | deploy |add-iam-policy-binding' "$LOG"; then
    printf '%s unexpectedly mutated resources\n' "$MODE" >&2; exit 1
  fi
done
printf 'Telegram deployment mutation tests passed\n'
# 參數必須在載入設定或呼叫任何 GCP 替身之前拒絕。
printf 'touch "%s"\n' "$tmp/config-loaded" >"$tmp/forbidden-config"
saved_global="$GLOBAL_ENV_FILE"
export GLOBAL_ENV_FILE="$tmp/forbidden-config"
for argument in --update-notifier --unknown; do
  : >"$LOG"
  : >"$CURL_LOG"
  rc=0
  bash "$root/01_share-resources/scripts/05_setup-telegram-monitoring.sh" "$argument" >"$tmp/out" 2>&1 || rc=$?
  [[ "$rc" == 2 && ! -s "$LOG" && ! -s "$CURL_LOG" && ! -e "$tmp/config-loaded" ]] || { printf '%s must be rejected before config and cloud calls (status %s)\n' "$argument" "$rc" >&2; exit 1; }
done
export GLOBAL_ENV_FILE="$saved_global"
MODE=fresh
export MODE
: >"$LOG"
if bash "$root/01_share-resources/scripts/05_setup-telegram-monitoring.sh" --update-notifier >"$tmp/out" 2>&1; then
  printf 'Update must reject missing existing resources\n' >&2; exit 1
fi
if grep -Eq ' create | deploy |add-iam-policy-binding' "$LOG"; then
  printf 'Update must not create missing resources\n' >&2; exit 1
fi

# 獨立替身只接受列明的唯讀查詢，禁止任何寫入與外連。
mkdir "$tmp/update-bin"
cat >"$tmp/update-bin/gcloud" <<'EOF'
#!/usr/bin/env bash
set -eu
printf '%s\n' "$*" >>"$LOG"
revision=old
policy=',{"name":"MONITORING_MAIN_APP_POLICY_NAME","value":"Main health"}'
[[ "$MODE" != old-policy ]] || policy=''
case "$*" in
  'auth print-access-token') printf 'fake-token\n' ;;
  'projects describe '*) printf '123456\n' ;;
  'secrets describe '*) if [[ "$MODE" == secret-result ]]; then printf '{"name":"projects/other-project/secrets/telegram-token"}\n'; else printf '{"name":"projects/example-project/secrets/telegram-token"}\n'; fi ;;
  'secrets versions describe '*) printf '{"state":"ENABLED"}\n' ;;
  'pubsub topics list '*) printf '[{"name":"projects/example-project/topics/alerts"}]\n' ;;
  'iam service-accounts list '*) printf '[{"email":"telegram-notifier-runtime@example-project.iam.gserviceaccount.com"},{"email":"telegram-notifier-trigger@example-project.iam.gserviceaccount.com"}]\n' ;;
  'run services list '*) if [[ "$MODE" == missing ]]; then printf '[]\n'; elif [[ "$MODE" == duplicate-run ]]; then printf '[{"metadata":{"name":"monitoring-telegram-notifier"}},{"metadata":{"name":"monitoring-telegram-notifier"}}]\n'; else printf '[{"metadata":{"name":"monitoring-telegram-notifier"}}]\n'; fi ;;
  'eventarc triggers list '*) printf '[{"name":"projects/example-project/locations/asia-east1/triggers/monitoring-telegram-notifier"}]\n' ;;
  'run services describe '*)
    [[ "$MODE" != readfail ]] || exit 1
    ingress=internal; sa=telegram-notifier-runtime; secret=telegram-token
    [[ "$MODE" != ingress ]] || ingress=all
    [[ "$MODE" != identity ]] || sa=other
    [[ "$MODE" != secret ]] || secret=other
    rev="monitoring-telegram-notifier-$revision"
    [[ "$MODE" != old-traffic ]] || rev=monitoring-telegram-notifier-older
    annotation=''; [[ "$MODE" != annotated ]] || annotation=',"client.knative.dev/user-image":"generated-image","run.googleapis.com/operation-id":"generated-id"'
    printf '{"metadata":{"name":"monitoring-telegram-notifier","annotations":{"run.googleapis.com/ingress":"%s"%s}},"spec":{"traffic":[{"latestRevision":true,"percent":100}],"template":{"spec":{"serviceAccountName":"%s@example-project.iam.gserviceaccount.com","containers":[{"image":"image-%s","env":[{"name":"TELEGRAM_BOT_TOKEN","valueFrom":{"secretKeyRef":{"name":"%s","key":"1"}}},{"name":"TELEGRAM_CHAT_ID","value":"12345"},{"name":"GOOGLE_PROJECT_ID","value":"example-project"},{"name":"MONITORING_TELEGRAM_TOPIC","value":"projects/example-project/topics/alerts"},{"name":"PROJECT_NAME","value":"runner"}%s]}]}}},"status":{"latestReadyRevisionName":"monitoring-telegram-notifier-%s","traffic":[{"revisionName":"%s","percent":100}]}}\n' "$ingress" "$annotation" "$sa" "$revision" "$secret" "$policy" "$revision" "$rev" ;;
  'run revisions describe '*)
    [[ "$MODE" != stale ]] || policy=''
    printf '{"metadata":{"name":"monitoring-telegram-notifier-%s"},"spec":{"serviceAccountName":"telegram-notifier-runtime@example-project.iam.gserviceaccount.com","containers":[{"image":"image-%s","env":[{"name":"TELEGRAM_BOT_TOKEN","valueFrom":{"secretKeyRef":{"name":"telegram-token","key":"1"}}},{"name":"TELEGRAM_CHAT_ID","value":"12345"},{"name":"GOOGLE_PROJECT_ID","value":"example-project"},{"name":"MONITORING_TELEGRAM_TOPIC","value":"projects/example-project/topics/alerts"},{"name":"PROJECT_NAME","value":"runner"}%s]}]}}\n' "$revision" "$revision" "$policy" ;;
  'eventarc triggers describe '*)
    topic=alerts; [[ "$MODE" != trigger ]] || topic=other
    printf '{"serviceAccount":"telegram-notifier-trigger@example-project.iam.gserviceaccount.com","transport":{"pubsub":{"topic":"projects/example-project/topics/%s","subscription":"projects/example-project/subscriptions/event-sub"}},"destination":{"cloudRun":{"service":"monitoring-telegram-notifier","region":"asia-east1"}},"eventFilters":[{"attribute":"type","value":"google.cloud.pubsub.topic.v1.messagePublished"}]}\n' "$topic" ;;
  'pubsub subscriptions describe '*) printf '{"name":"projects/example-project/subscriptions/event-sub","topic":"projects/example-project/topics/alerts","retryPolicy":{"minimumBackoff":"10s","maximumBackoff":"600s"}}\n' ;;
  'run services get-iam-policy '*) if [[ "$MODE" == iam-missing ]]; then printf '{"bindings":[]}\n'; else printf '{"bindings":[{"role":"roles/run.invoker","members":["serviceAccount:telegram-notifier-trigger@example-project.iam.gserviceaccount.com"]}]}\n'; fi ;;
  'pubsub topics get-iam-policy '*) printf '{"bindings":[{"role":"roles/pubsub.publisher","members":["serviceAccount:service-123456@gcp-sa-monitoring-notification.iam.gserviceaccount.com"]}]}\n' ;;
  'secrets get-iam-policy '*) printf '{"bindings":[{"role":"roles/secretmanager.secretAccessor","members":["serviceAccount:telegram-notifier-runtime@example-project.iam.gserviceaccount.com"]}]}\n' ;;
  *) : >"$UNEXPECTED"; printf 'Unexpected gcloud call: %s\n' "$*" >&2; exit 98 ;;
esac
EOF
cat >"$tmp/update-bin/curl" <<'EOF'
#!/usr/bin/env bash
set -eu
case " $* " in *' --request GET '*) ;; *) : >"$UNEXPECTED"; printf 'Unexpected non-GET curl request\n' >&2; exit 98 ;; esac
url="${!#}"
case "$url" in
  'https://monitoring.googleapis.com/v3/projects/example-project/alertPolicies'*)
    case "$MODE" in
      duplicate-policy) printf '{"alertPolicies":[{"name":"projects/example-project/alertPolicies/1","displayName":"Main health"},{"name":"projects/example-project/alertPolicies/2","displayName":"Main health"}]}\n200\n' ;;
      missing-policy) printf '{"alertPolicies":[]}\n200\n' ;;
      *) printf '{"alertPolicies":[{"name":"projects/example-project/alertPolicies/1","displayName":"Main health"}]}\n200\n' ;;
    esac ;;
  *'/notificationChannels?fields='*) printf '{"notificationChannels":[{"name":"projects/example-project/notificationChannels/42","displayName":"monitoring-telegram-notifier","type":"pubsub","enabled":true}]}\n200\n' ;;
  *'/notificationChannels/42?fields='*) printf '{"name":"projects/example-project/notificationChannels/42","type":"pubsub","enabled":true,"labels":{"topic":"projects/example-project/topics/alerts"}}\n200\n' ;;
  *) : >"$UNEXPECTED"; exit 98 ;;
esac
EOF
chmod +x "$tmp/update-bin/gcloud" "$tmp/update-bin/curl"
printf '\nMONITORING_MAIN_APP_POLICY_NAME="Main health"\n' >>"$tmp/module"
export PATH="$tmp/update-bin:$PATH" UNEXPECTED="$tmp/unexpected"
for MODE in active annotated missing duplicate-run missing-policy duplicate-policy ingress identity secret secret-result trigger iam-missing stale old-policy old-traffic readfail; do
  export MODE
  rm -f "$UNEXPECTED"
  : >"$LOG"
  if bash -c 'set -euo pipefail; source "$GLOBAL_ENV_FILE"; source "$MODULE_ENV_FILE"; source "$1/01_share-resources/scripts/lib/monitoring-api.sh"; source "$1/01_share-resources/scripts/lib/telegram-deploy.sh"; telegram_require_active_main_app_notifier example-project asia-east1 "Main health"' _ "$root" >"$tmp/out" 2>&1; then
    [[ "$MODE" == active || "$MODE" == annotated ]] || { printf '%s must fail\n' "$MODE" >&2; exit 1; }
  else
    [[ "$MODE" != active && "$MODE" != annotated ]] || { cat "$tmp/out" >&2; exit 1; }
  fi
  [[ ! -e "$UNEXPECTED" ]] || { printf '%s made an unexpected request\n' "$MODE" >&2; exit 1; }
  case "$MODE" in
    missing|duplicate-run) expected='run services list ' ;;
    ingress|identity|secret|old-traffic|readfail) expected='run services describe ' ;;
    secret-result) expected='secrets describe ' ;;
    trigger) expected='eventarc triggers describe ' ;;
    iam-missing) expected='run services get-iam-policy ' ;;
    stale|old-policy) expected='run revisions describe ' ;;
    active|annotated) expected='secrets get-iam-policy ' ;;
    *) expected='auth print-access-token' ;;
  esac
  grep -q "^$expected" "$LOG" || { printf '%s did not reach expected check\n' "$MODE" >&2; exit 1; }
done
printf 'Telegram active revision gate tests passed\n'
MODE=active
export MODE
: >"$LOG"
if bash -c 'set -euo pipefail; source "$GLOBAL_ENV_FILE"; source "$MODULE_ENV_FILE"; source "$1/01_share-resources/scripts/lib/telegram-deploy.sh"; telegram_require_active_main_app_notifier example-project asia-east1 "runner-example-cosigner-health-failure"' _ "$root" >"$tmp/out" 2>&1; then
  printf 'Co-Signer policy name must be rejected\n' >&2; exit 1
fi
[[ ! -s "$LOG" ]] || { printf 'Conflicting policy must fail before cloud reads\n' >&2; exit 1; }
