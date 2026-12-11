#!/usr/bin/env bash
# 建立或更新 Beta Telegram 建置來源 bucket；不設定 IAM 或讀取秘密。
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/00_env.sh"
project="$GOOGLE_PROJECT_ID"
region="$GOOGLE_PROJECT_REGION"
source "${SCRIPT_DIR}/lib/telegram-build-resources.sh"
telegram_build_resource_names
# 查詢專案編號，供確認 bucket 擁有權使用。
number="$(gcloud projects describe "$project" --project="$project" --format='value(projectNumber)')"
# 列出本專案的指定 bucket，查詢失敗即停止。
found="$(gcloud storage buckets list --project="$project" --filter="name=$build_bucket" --format='value(name)')"
if [[ -z "$found" ]]; then
  # 建立專用來源 bucket，啟用統一 bucket 層級存取，可能產生費用。
  gcloud storage buckets create "gs://$build_bucket" --project="$project" --location="$region" --uniform-bucket-level-access >/dev/null
fi
# 確認全域 bucket 名稱確實屬於目標專案，再進行任何更新或授權。
bucket_number="$(gcloud storage buckets describe "gs://$build_bucket" --project="$project" --raw --format='value(projectNumber)')"
[[ "$number" =~ ^[0-9]+$ && "$bucket_number" == "$number" ]] || { echo '無法確認來源 bucket 屬於目標專案。' >&2; exit 1; }
# 新建與既有 bucket 一律在更新時補上 Label 並啟用統一存取，保留其他 Label。
gcloud storage buckets update "gs://$build_bucket" --project="$project" --uniform-bucket-level-access --update-labels="${PROJECT_NAME}=gcs" >/dev/null
