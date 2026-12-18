#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/beta/global-env" "$tmp/beta/04_monitor/scripts/lib" "$tmp/beta/04_monitor/scripts/env"
cp "$root/scripts/06_deploy-telegram-notifier.sh" "$tmp/beta/04_monitor/scripts/"
[[ ! -f "$root/scripts/lib/telegram-build-resources.sh" ]] || cp "$root/scripts/lib/telegram-build-resources.sh" "$tmp/beta/04_monitor/scripts/lib/"
mkdir -p "$tmp/cloud-run-functions/telegram-notifier"
for f in package.json package-lock.json index.js notifier.js Dockerfile cloudbuild.yaml secret.txt; do printf "%s\n" "$f" >"$tmp/cloud-run-functions/telegram-notifier/$f"; done
cp "$root/scripts/lib/telegram-push-deploy.sh" "$tmp/beta/04_monitor/scripts/lib/"
cp "$root/scripts/00_env.sh" "$tmp/beta/04_monitor/scripts/"
cat >"$tmp/beta/global-env/env.sh" <<'ENV'
GOOGLE_PROJECT_ID=test-project
GOOGLE_PROJECT_REGION=asia-east1
PROJECT_NAME=sample
ENV
cat >"$tmp/beta/04_monitor/scripts/env/env.sh" <<'ENV'
MONITORING_TELEGRAM_TOPIC=projects/test-project/topics/alerts
TELEGRAM_CHAT_ID=123
ENV
cat >"$tmp/bin/gcloud" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$LOG"
if [[ -n "$FAIL_ON" && "$*" == *"$FAIL_ON"* ]]; then echo 'PERMISSION_DENIED' >&2; exit 1; fi
case "$*" in
  'projects describe '*) echo 123456 ;;
  'builds submit '*) tar -tzf "$3" | sort >"$LABEL_STATE/archive-list"; for arg in "$@"; do case "$arg" in --substitutions=_IMAGE=*) image="${arg#--substitutions=_IMAGE=}" ;; esac; done; printf '{"results":{"images":[{"name":"%s","digest":"%s"}]}}\n' "${RESULT_IMAGE:-$image}" "${RESULT_DIGEST:-sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}" ;;
  'storage buckets describe '*) printf '%s\n' "${BUCKET_NUMBER:-123456}" ;;
  'artifacts repositories update '*|'storage buckets update '*)
    if [[ "$*" == 'artifacts repositories update '* ]]; then labels_file="$LABEL_STATE/repository-labels.json"; else labels_file="$LABEL_STATE/bucket-labels.json"; fi
    for arg in "$@"; do
      case "$arg" in
        --clear-labels) printf '%s\n' '{}' >"$labels_file" ;;
        --labels=*|--update-labels=*)
          values="${arg#*=}"
          if [[ "$arg" == --labels=* ]]; then printf '%s\n' '{}' >"$labels_file"; fi
          jq --arg values "$values" 'reduce ($values | split(",")[]) as $entry (. ; ($entry | split("=")) as $pair | .[$pair[0]] = $pair[1])' "$labels_file" >"$labels_file.next"
          mv "$labels_file.next" "$labels_file" ;;
        --remove-labels=*)
          jq --arg keys "${arg#*=}" 'delpaths([$keys | split(",")[] | [.]])' "$labels_file" >"$labels_file.next"
          mv "$labels_file.next" "$labels_file" ;;
      esac
    done ;;
  'secrets describe '*) if [[ "${SECRET_MISSING:-}" == yes ]]; then echo 'NOT_FOUND: Secret not found' >&2; exit 1; fi; echo projects/123456/secrets/sample-telegram-bot-token ;;
  'pubsub topics add-iam-policy-binding '*) grep -Eq '^beta monitoring channels (create|update) ' "$LOG" || { echo 'missing Monitoring service identity' >&2; exit 1; } ;;
  'iam service-accounts add-iam-policy-binding '*) grep -q '^beta services identity create .*pubsub.googleapis.com' "$LOG" || { echo 'missing Pub/Sub service identity' >&2; exit 1; } ;;
  *' list '*) if [[ "$EXISTS" == yes ]]; then
    case "$*" in
      'pubsub topics list '*) echo 'projects/test-project/topics/alerts' ;;
      'iam service-accounts list '*) echo 'sample-monitor@test-project.iam.gserviceaccount.com' ;;
      'beta monitoring channels list '*) if [[ -n "${CHANNELS:-}" ]]; then printf '%s\n' "$CHANNELS"; else echo '[{"name":"projects/test-project/notificationChannels/42","displayName":"sample-alert-channel-telegram","type":"pubsub"}]'; fi ;;
      'pubsub subscriptions list '*) echo 'projects/test-project/subscriptions/sample-telegram-push' ;;
    esac
  elif [[ "$*" == 'beta monitoring channels list '* ]]; then echo '[]'; fi ;;
  'run services describe '*) echo 'https://example.run.app' ;;
  'beta monitoring channels create '*) echo 'projects/test-project/notificationChannels/42' ;;
esac
MOCK
chmod +x "$tmp/bin/gcloud"
export PATH="$tmp/bin:$PATH" LOG="$tmp/log" LABEL_STATE="$tmp" FAIL_ON='' EXISTS=no SECRET_NAMES=''
printf '%s\n' '{"owner":"repository-owner"}' >"$LABEL_STATE/repository-labels.json"
printf '%s\n' '{"owner":"bucket-owner"}' >"$LABEL_STATE/bucket-labels.json"
entry="$tmp/beta/04_monitor/scripts/06_deploy-telegram-notifier.sh"
absent() { if grep -Eq "$1" "$LOG"; then printf 'unexpected command: %s\n' "$1" >&2; exit 1; fi; }
run() { : >"$LOG"; bash "$entry" >/dev/null; }
check_build_labels() {
  jq -e '. == {"owner":"repository-owner","sample":"artifact-registry"}' "$LABEL_STATE/repository-labels.json" >/dev/null || { echo 'repository labels not preserved' >&2; exit 1; }
  jq -e '. == {"owner":"bucket-owner","sample":"gcs"}' "$LABEL_STATE/bucket-labels.json" >/dev/null || { echo 'bucket labels not preserved' >&2; exit 1; }
}
envfile="$tmp/beta/04_monitor/scripts/env/env.sh"
sed -i.bak 's@projects/test-project/topics/alerts@projects/other-project/topics/alerts@' "$envfile"
: >"$LOG"
if bash "$entry" >/dev/null 2>&1; then echo 'expected non-beta topic rejection' >&2; exit 1; fi
[[ ! -s "$LOG" ]] || { echo 'non-beta topic reached gcloud' >&2; exit 1; }
sed -i.bak 's@projects/other-project/topics/alerts@projects/test-project/topics/alerts@' "$envfile"
unset MONITORING_MAIN_APP_POLICY_NAME TELEGRAM_TOKEN_SECRET TELEGRAM_TOKEN_SECRET_VERSION
sed -i.bak 's@MONITORING_TELEGRAM_TOPIC=projects/test-project/topics/alerts@MONITORING_TELEGRAM_TOPIC=@' "$envfile"
run
grep -q 'channels create .*--display-name=sample-alert-channel-telegram .*--channel-labels=topic=projects/test-project/topics/sample-alert-topic-telegram' "$LOG"
sed -i.bak 's@MONITORING_TELEGRAM_TOPIC=@MONITORING_TELEGRAM_TOPIC=projects/test-project/topics/alerts@' "$envfile"
run
grep -q 'pubsub topics create .*--project=test-project.*--labels=sample=pub-sub' "$LOG"
grep -q '^secrets update sample-telegram-bot-token .*--update-labels=sample=secret' "$LOG"
absent 'secrets create|secrets versions'
grep -q '^secrets add-iam-policy-binding sample-telegram-bot-token .*--role=roles/secretmanager.secretAccessor' "$LOG"
grep -q 'channels create .*--type=pubsub .*--channel-labels=topic=projects/test-project/topics/alerts' "$LOG"
grep -q 'run deploy .*--project=test-project --region=asia-east1.*--update-labels=sample=cloud-run-service' "$LOG"
grep -q 'builds submit .*--gcs-source-staging-dir=gs://test-project-sample-telegram-mon-source/' "$LOG"
grep -q 'run deploy .*--image=asia-east1-docker.pkg.dev/test-project/sample-container-repository/sample-telegram-notifier@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' "$LOG"
absent 'storage cp|run deploy .*--source=|builds submit gs://'
printf '%s\n' Dockerfile index.js notifier.js package-lock.json package.json | diff - "$LABEL_STATE/archive-list"
first_tag="$(sed -n 's/.*--substitutions=_IMAGE=\([^ ]*\).*/\1/p' "$LOG")"
run
second_tag="$(sed -n 's/.*--substitutions=_IMAGE=\([^ ]*\).*/\1/p' "$LOG")"
[[ -n "$first_tag" && "$first_tag" != "$second_tag" ]] || { echo '建置 tag 未保持唯一' >&2; exit 1; }
for bad_digest in invalid sha256:abc sha256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA; do
  : >"$LOG"
  if RESULT_DIGEST="$bad_digest" bash "$entry" >/dev/null 2>&1; then echo '接受無效 digest' >&2; exit 1; fi
  absent 'pubsub topics (create|update|add-iam-policy-binding)|channels (create|update)|run deploy|run services add-iam-policy-binding|subscriptions (create|update)'
done
: >"$LOG"
if RESULT_IMAGE=old-image bash "$entry" >/dev/null 2>&1; then echo '接受錯誤映像' >&2; exit 1; fi
absent 'pubsub topics (create|update|add-iam-policy-binding)|channels (create|update)|run deploy|run services add-iam-policy-binding|subscriptions (create|update)'
run
absent 'artifacts repositories update|storage buckets update'
grep -q 'run deploy .*MONITORING_MAIN_APP_POLICY_NAME=sample-main-app-health-failure' "$LOG"
absent 'BETA_MONITORING'
grep -q 'run deploy .*--update-secrets=TELEGRAM_BOT_TOKEN=sample-telegram-bot-token:latest ' "$LOG"
grep -q 'subscriptions create .*--push-auth-service-account=sample-monitor@test-project.iam.gserviceaccount.com.*--push-auth-token-audience=https://example.run.app' "$LOG"
absent 'iam service-accounts|services identity create'
grep -q 'pubsub topics add-iam-policy-binding projects/test-project/topics/alerts .*service-123456@gcp-sa-monitoring-notification.iam.gserviceaccount.com.*roles/pubsub.publisher' "$LOG"
absent 'eventarc|secrets versions'
sed -i.bak 's@projects/test-project/topics/alerts@alerts@' "$envfile"
run
grep -q 'channels create .*--channel-labels=topic=projects/test-project/topics/alerts' "$LOG"
sed -i.bak 's@MONITORING_TELEGRAM_TOPIC=alerts@MONITORING_TELEGRAM_TOPIC=projects/test-project/topics/alerts@' "$envfile"
for owner in test-project 123456; do
  EXISTS=yes SECRET_NAMES="projects/$owner/secrets/sample-telegram-bot-token" run
  grep -q 'secrets update sample-telegram-bot-token .*--update-labels=sample=secret' "$LOG"
  grep -q 'channels update .*--update-channel-labels=topic=projects/test-project/topics/alerts --enabled' "$LOG"
  grep -q 'subscriptions update .*--push-endpoint=https://example.run.app' "$LOG"
  absent 'topics create|secrets create|subscriptions create'
done
bad=0
for CHANNELS in \
  '{}' \
  '[{}]' \
  '[{"displayName":"other","type":"email"}]' \
  '[{"name":null,"displayName":"other","type":"email"}]' \
  '[{"name":"projects/test-project/notificationChannels/99","displayName":null,"type":"email"}]' \
  '[{"name":"projects/test-project/notificationChannels/99","displayName":42,"type":"email"}]' \
  '[{"displayName":"sample-alert-channel-telegram","type":"pubsub"}]' \
  '[{"name":"","displayName":"sample-alert-channel-telegram","type":"pubsub"}]' \
  '[{"name":"\n","displayName":"sample-alert-channel-telegram","type":"pubsub"}]' \
  '[{"name":"projects/test-project/notificationChannels/42\n","displayName":"sample-alert-channel-telegram","type":"pubsub"}]' \
  '[{"name":"projects/other-project/notificationChannels/42","displayName":"sample-alert-channel-telegram","type":"pubsub"}]' \
  '[{"name":"projects/test-project/notificationChannels/abc","displayName":"sample-alert-channel-telegram","type":"pubsub"}]' \
  '[{"name":"42","displayName":"sample-alert-channel-telegram","type":"pubsub"}]'; do
  export CHANNELS
  : >"$LOG"
  if EXISTS=yes bash "$entry" >/dev/null 2>&1; then printf '不應接受管道回應：%s\n' "$CHANNELS" >&2; bad=1; fi
  if grep -Eq 'channels (create|update)|run deploy' "$LOG"; then printf '不應寫入管道或部署：%s\n' "$CHANNELS" >&2; bad=1; fi
done
[[ "$bad" == 0 ]] || exit 1
for owner in test-project 123456; do
  CHANNELS="[{\"name\":\"projects/$owner/notificationChannels/42\",\"displayName\":\"sample-alert-channel-telegram\",\"type\":\"pubsub\"}]" EXISTS=yes run
  grep -q "channels update projects/$owner/notificationChannels/42 " "$LOG"
done
unset CHANNELS
EXISTS=yes SECRET_NAMES='' CHANNELS='[{"name":"projects/test-project/notificationChannels/99","type":"email"},{"name":"projects/test-project/notificationChannels/42","displayName":"sample-alert-channel-telegram","type":"pubsub"}]' run
grep -q 'channels update projects/test-project/notificationChannels/42 ' "$LOG"
absent 'channels create'
EXISTS=yes SECRET_NAMES='' CHANNELS='[{"name":"projects/test-project/notificationChannels/99","displayName":"sample-alert-channel-telegram","type":"email"}]' run
grep -q 'channels create .*--display-name=sample-alert-channel-telegram' "$LOG"
EXISTS=yes SECRET_NAMES='' CHANNELS='[{"name":"projects/test-project/notificationChannels/41","displayName":"sample-alert-channel-telegram","type":"pubsub"},{"name":"projects/test-project/notificationChannels/42","displayName":"sample-alert-channel-telegram","type":"pubsub"}]'
export EXISTS SECRET_NAMES CHANNELS
: >"$LOG"
if bash "$entry" >/dev/null 2>&1; then echo 'expected duplicate channel rejection' >&2; exit 1; fi
absent 'channels (create|update)|run deploy'
unset CHANNELS
EXISTS=no
: >"$LOG"
if BUCKET_NUMBER=999 bash "$entry" >/dev/null 2>&1; then echo 'foreign bucket accepted' >&2; exit 1; fi
absent 'storage cp|run deploy|subscriptions (create|update)'
: >"$LOG"
if SECRET_MISSING=yes bash "$entry" >/dev/null 2>&1; then echo '缺少 Secret 容器仍繼續部署' >&2; exit 1; fi
absent 'builds submit|secrets create|secrets update|run deploy'
EXISTS=no SECRET_NAMES='' MONITORING_MAIN_APP_POLICY_NAME=custom-policy run
grep -q 'MONITORING_MAIN_APP_POLICY_NAME=custom-policy' "$LOG"
sed -i.bak 's@MONITORING_TELEGRAM_TOPIC=projects/test-project/topics/alerts@MONITORING_TELEGRAM_TOPIC=custom-topic@' "$envfile"
for policy in 'Health, Beta' 'Health, Beta |0!|'; do
  MONITORING_TELEGRAM_CHANNEL_DISPLAY_NAME=custom-telegram MONITORING_MAIN_APP_POLICY_NAME="$policy" run
  grep -q 'channels create .*--display-name=custom-telegram .*--channel-labels=topic=projects/test-project/topics/custom-topic' "$LOG"
  python3 - "$LOG" "$policy" <<'PY'
import sys
line = next(line for line in open(sys.argv[1]) if line.startswith('run deploy '))
encoded = line.split('--update-env-vars=', 1)[1].split(' --update-secrets=', 1)[0]
assert encoded.startswith('^')
delimiter, values = encoded[1:].split('^', 1)
assert delimiter == ('|1!' if '|0!' in sys.argv[2] else '|0!')
entries = dict(item.split('=', 1) for item in values.split(delimiter))
assert entries['MONITORING_MAIN_APP_POLICY_NAME'] == sys.argv[2]
assert entries['TELEGRAM_CHAT_ID'] == '123'
PY
done
for failure in 'pubsub topics list' 'secrets describe' 'channels list' 'channels create' 'run deploy' 'storage buckets describe' 'builds submit'; do
  : >"$LOG"
  if FAIL_ON="$failure" bash "$entry" >/dev/null 2>&1; then echo "expected failure: $failure" >&2; exit 1; fi
  absent 'subscriptions (create|update)'
done
: >"$LOG"
if FAIL_ON='builds submit' bash "$entry" >/dev/null 2>&1; then echo '上傳失敗未停止' >&2; exit 1; fi
absent 'pubsub topics (create|update|add-iam-policy-binding)|channels (create|update)|run deploy|run services add-iam-policy-binding|subscriptions (create|update)'
printf 'telegram deployment mock tests passed\n'
