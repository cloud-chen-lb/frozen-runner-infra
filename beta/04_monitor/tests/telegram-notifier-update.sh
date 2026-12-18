#!/usr/bin/env bash
# 離線確認 18 只建置並更新既有 notifier 映像，不改接線。
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/beta/global-env" "$tmp/beta/04_monitor/scripts/lib" "$tmp/beta/04_monitor/scripts/env" "$tmp/cloud-run-functions/telegram-notifier"
cp "$root/scripts/18_update-telegram-notifier.sh" "$root/scripts/00_env.sh" "$root/scripts/lib/telegram-build-resources.sh" "$tmp/beta/04_monitor/scripts/"
cp "$root/scripts/lib/telegram-build-resources.sh" "$tmp/beta/04_monitor/scripts/lib/"
for f in package.json package-lock.json index.js notifier.js Dockerfile cloudbuild.yaml secret.txt; do printf '%s\n' "$f" >"$tmp/cloud-run-functions/telegram-notifier/$f"; done
cat >"$tmp/beta/global-env/env.sh" <<'ENV'
GOOGLE_PROJECT_ID=test-project
GOOGLE_PROJECT_REGION=asia-east1
PROJECT_NAME=sample
ENV
printf '%s\n' 'TELEGRAM_CHAT_ID=123' >"$tmp/beta/04_monitor/scripts/env/env.sh"
cat >"$tmp/bin/gcloud" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$LOG"
if [[ -n "${FAIL_ON:-}" && "$*" == *"$FAIL_ON"* ]]; then printf '%s\n' 'PERMISSION_DENIED' >&2; exit 1; fi
case "$*" in
  'run services describe '*)
    if [[ "${SERVICE_MISSING:-}" == yes ]]; then printf '%s\n' 'NOT_FOUND: Service not found' >&2; exit 1; fi
    if [[ "$*" == *'value(status.latestReadyRevisionName)'* ]]; then printf '%s\n' 'sample-telegram-notifier-old'; else printf '%s\n' 'status: {}'; fi ;;
  'run revisions describe '*) printf '%s\n' 'asia-east1-docker.pkg.dev/test-project/sample-container-repository/sample-telegram-notifier@sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb' ;;
  'builds submit '*)
    tar -tzf "$3" | sort >"$LABEL_STATE/archive-list"
    for arg in "$@"; do case "$arg" in --substitutions=_IMAGE=*) image="${arg#--substitutions=_IMAGE=}" ;; esac; done
    printf '{"results":{"images":[{"name":"%s","digest":"%s"}]}}\n' "${RESULT_IMAGE:-$image}" "${RESULT_DIGEST:-sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}" ;;
  'run services update '*) if [[ "${UPDATE_FAIL:-}" == yes ]]; then exit 1; fi; printf '%s\n' 'sample-telegram-notifier-new' ;;
  'run services update-traffic '*) if [[ "${TRAFFIC_FAIL:-}" == yes ]]; then exit 1; fi ;;
esac
MOCK
chmod +x "$tmp/bin/gcloud"
export PATH="$tmp/bin:$PATH" LOG="$tmp/log" LABEL_STATE="$tmp" FAIL_ON='' SERVICE_MISSING=no UPDATE_FAIL=no TRAFFIC_FAIL=no
entry="$tmp/beta/04_monitor/scripts/18_update-telegram-notifier.sh"
absent() { if grep -Eq "$1" "$LOG"; then printf 'unexpected command: %s\n' "$1" >&2; exit 1; fi; }
: >"$LOG"
if bash "$entry" extra >/dev/null 2>&1; then printf '%s\n' 'extra args should fail' >&2; exit 1; fi
[[ ! -s "$LOG" ]] || { printf '%s\n' 'extra args reached gcloud' >&2; exit 1; }
: >"$LOG"
SERVICE_MISSING=yes
if bash "$entry" >/dev/null 2>"$tmp/err"; then printf '%s\n' 'missing service should fail' >&2; exit 1; fi
grep -q '06_deploy-telegram-notifier.sh' "$tmp/err"
absent 'builds submit|run services update|run services update-traffic|add-iam-policy-binding|pubsub |monitoring channels |secrets '
SERVICE_MISSING=no
: >"$LOG"
FAIL_ON='run services describe'
if bash "$entry" >/dev/null 2>"$tmp/err"; then printf '%s\n' 'describe error should fail' >&2; exit 1; fi
grep -q 'PERMISSION_DENIED' "$tmp/err"
absent 'builds submit|run services update'
FAIL_ON=''
: >"$LOG"
bash "$entry" >/dev/null 2>"$tmp/success-err"
grep -q 'builds submit .*--project=test-project --region=asia-east1 --gcs-source-staging-dir=gs://test-project-sample-telegram-mon-source/telegram-source' "$LOG"
absent 'BETA_MONITORING|update-env-vars'
grep -q 'run services update sample-telegram-notifier --project=test-project --region=asia-east1 --image=asia-east1-docker.pkg.dev/test-project/sample-container-repository/sample-telegram-notifier@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa --no-traffic' "$LOG"
grep -q 'run services update-traffic sample-telegram-notifier --project=test-project --region=asia-east1 --to-revisions=sample-telegram-notifier-new=100' "$LOG"
absent 'add-iam-policy-binding|pubsub |monitoring channels |secrets |run deploy '
printf '%s\n' Dockerfile index.js notifier.js package-lock.json package.json | diff - "$LABEL_STATE/archive-list"
: >"$LOG"
UPDATE_FAIL=yes
if bash "$entry" >/dev/null 2>"$tmp/err"; then printf '%s\n' 'update failure should fail' >&2; exit 1; fi
grep -q '映像已建置，服務尚未更新' "$tmp/err"
absent 'run services update-traffic'
UPDATE_FAIL=no
TRAFFIC_FAIL=yes
: >"$LOG"
if bash "$entry" >/dev/null 2>"$tmp/err"; then printf '%s\n' 'traffic failure should fail' >&2; exit 1; fi
grep -q '流量尚未切換' "$tmp/err"
printf '%s\n' 'telegram notifier update mock tests passed'
