#!/usr/bin/env bash
# 建立共用 Telegram 告警路徑；不讀取 Secret 內容。
set +x +v
set -euo pipefail
[[ $# -eq 0 ]] || { printf 'Usage: 05_setup-telegram-monitoring.sh\n' >&2; exit 2; }
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/00_env.sh"
source "${SCRIPT_DIR}/lib/monitoring-api.sh"
project="$GOOGLE_PROJECT_ID" region="$GOOGLE_PROJECT_REGION"
topic="${MONITORING_TELEGRAM_TOPIC:-}" secret="${TELEGRAM_TOKEN_SECRET:-}" version="${TELEGRAM_TOKEN_SECRET_VERSION:-}" chat="${TELEGRAM_CHAT_ID:-}"
[[ "$project" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ && "$topic" =~ ^projects/${project}/topics/[A-Za-z][A-Za-z0-9._~%+-]{2,254}$ && "$secret" =~ ^[A-Za-z0-9_-]+$ && "$version" =~ ^[1-9][0-9]*$ && "$chat" =~ ^-?[0-9]+$ && "$PROJECT_NAME" =~ ^[a-z0-9-]+$ ]] || { printf 'Invalid Telegram configuration\n' >&2; exit 1; }
for dep in gcloud jq curl; do command -v "$dep" >/dev/null || exit 1; done
beta_verify_exec_account || { printf '執行身分未核准。\n' >&2; exit 1; }
# 唯讀查詢指定 Secret 的中繼資料以確認存在；不讀取秘密內容。
metadata="$(gcloud secrets describe "$secret" --project="$project" --format=json)" || exit 1
# 唯讀查詢專案編號以核對 Secret 中繼資料的擁有者；不修改專案。
number="$(gcloud projects describe "$project" --project="$project" --format='value(projectNumber)')" || exit 1
[[ "$number" =~ ^[0-9]+$ ]] || exit 1
jq -e --arg project "$project" --arg number "$number" --arg secret "$secret" '.name == ("projects/" + $project + "/secrets/" + $secret) or .name == ("projects/" + $number + "/secrets/" + $secret)' >/dev/null <<<"$metadata" || { printf 'Secret 不屬於指定專案或名稱不符。\n' >&2; exit 1; }
# 唯讀查詢指定 Secret 版本的中繼資料及啟用狀態；不讀取秘密內容。
metadata="$(gcloud secrets versions describe "$version" --secret="$secret" --project="$project" --format=json)"
jq -e '.state == "ENABLED"' >/dev/null <<<"$metadata" || { printf 'Secret version is not enabled\n' >&2; exit 1; }
# 唯讀列出專案 Pub/Sub 主題以核對既有資源；不修改主題。
topics="$(gcloud pubsub topics list --project="$project" --format=json)" || { printf 'Cannot list Pub/Sub topics\n' >&2; exit 1; }
jq -e 'type == "array" and all(.[]; type == "object" and (.name | type == "string"))' >/dev/null <<<"$topics"
source "${SCRIPT_DIR}/lib/telegram-deploy.sh"
telegram_deploy
