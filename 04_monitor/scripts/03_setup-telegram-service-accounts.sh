#!/usr/bin/env bash
# 建立 正式環境 共用監控服務帳戶、Pub/Sub 服務代理及 Telegram Secret 容器。不設定 IAM，不讀取秘密，不建立 Secret 版本。
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/00_env.sh"
project="$GOOGLE_PROJECT_ID"
sa="${PROJECT_NAME}-monitor@${project}.iam.gserviceaccount.com"
# 查詢目標服務帳戶是否存在；查詢失敗即停止。
found="$(gcloud iam service-accounts list --project="$project" --filter="email=$sa" --format='value(email)')"
if [[ -z "$found" ]]; then
  # 建立 正式環境 共用監控服務帳戶，不建立金鑰。
  gcloud iam service-accounts create "${PROJECT_NAME}-monitor" --project="$project" --description='正式環境 共用監控及 Telegram 通知身分' >/dev/null
fi
# 建立或取得 Pub/Sub 服務代理，不讀取權杖。
gcloud beta services identity create --project="$project" --service=pubsub.googleapis.com >/dev/null
secret="${PROJECT_NAME}-telegram-bot-token"
secret_err="$(mktemp)"
# 查詢 Secret 容器是否存在；查詢失敗即停止，不讀取秘密值。
if gcloud secrets describe "$secret" --project="$project" --format='value(name)' >/dev/null 2>"$secret_err"; then
  # 已存在則補上 Label，保留其他 Label，不變更複寫設定。
  gcloud secrets update "$secret" --project="$project" --update-labels="${PROJECT_NAME}=secret" >/dev/null
elif grep -q 'NOT_FOUND' "$secret_err"; then
  # 建立自動複寫 Secret 容器，不建立秘密版本。
  gcloud secrets create "$secret" --project="$project" --replication-policy=automatic --labels="${PROJECT_NAME}=secret" >/dev/null
else
  cat "$secret_err" >&2
  rm -f "$secret_err"
  exit 1
fi
rm -f "$secret_err"
