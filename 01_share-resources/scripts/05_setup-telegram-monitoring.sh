#!/usr/bin/env bash
# 建立共用 Telegram 告警路徑；不讀取 Secret 內容。
set +x +v
set -euo pipefail
[[ $# -eq 0 ]] || { printf 'Usage: 05_setup-telegram-monitoring.sh\n' >&2; exit 2; }
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
[[ "${MONITORING_PROFILE:-production}" != beta ]] || { printf 'Beta 通知流程尚未完成安全驗證，禁止寫入。\n' >&2; exit 1; }
source "${SCRIPT_DIR}/00_env.sh"
if [[ -f "${SCRIPT_DIR}/../../beta/global-env/env.sh" ]]; then
  beta_project="$(source "${SCRIPT_DIR}/../../beta/global-env/env.sh"; printf '%s' "$GOOGLE_PROJECT_ID")"
  [[ "$GOOGLE_PROJECT_ID" != "$beta_project" ]] || { printf 'Beta 通知流程尚未完成安全驗證，禁止寫入。\n' >&2; exit 1; }
fi
source "${SCRIPT_DIR}/lib/monitoring-api.sh"
project="$GOOGLE_PROJECT_ID" region="$GOOGLE_PROJECT_REGION"
topic="${MONITORING_TELEGRAM_TOPIC:-}" secret="${TELEGRAM_TOKEN_SECRET:-}" version="${TELEGRAM_TOKEN_SECRET_VERSION:-}" chat="${TELEGRAM_CHAT_ID:-}"
[[ "$project" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ && "$topic" =~ ^projects/${project}/topics/[A-Za-z][A-Za-z0-9._~%+-]{2,254}$ && "$secret" =~ ^[A-Za-z0-9_-]+$ && "$version" =~ ^[1-9][0-9]*$ && "$chat" =~ ^-?[0-9]+$ && "$PROJECT_NAME" =~ ^[a-z0-9-]+$ ]] || { printf 'Invalid Telegram configuration\n' >&2; exit 1; }
for dep in gcloud jq curl; do command -v "$dep" >/dev/null || exit 1; done
gcloud secrets describe "$secret" --project="$project" --format=json >/dev/null
metadata="$(gcloud secrets versions describe "$version" --secret="$secret" --project="$project" --format=json)"
jq -e '.state == "ENABLED"' >/dev/null <<<"$metadata" || { printf 'Secret version is not enabled\n' >&2; exit 1; }
topics="$(gcloud pubsub topics list --project="$project" --format=json)" || { printf 'Cannot list Pub/Sub topics\n' >&2; exit 1; }
jq -e 'type == "array" and all(.[]; type == "object" and (.name | type == "string"))' >/dev/null <<<"$topics"
source "${SCRIPT_DIR}/lib/telegram-deploy.sh"
telegram_deploy
