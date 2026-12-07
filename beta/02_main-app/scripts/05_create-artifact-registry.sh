#!/usr/bin/env bash
# 用途：建立帶帳單 Label 的 Beta Docker Artifact Registry repository。
# 流程：載入環境，以 PROJECT_NAME 組成 repository 名稱並先查詢再建立。
# 重要變數：PROJECT_NAME、GOOGLE_PROJECT_ID、GOOGLE_PROJECT_REGION；資源影響：建立容器 registry。
# 安全/驗證限制：不修改既有 repository 或其 Label。
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  printf 'Usage: %s\n' "${BASH_SOURCE[0]}" >&2
}

if [[ "$#" -ne 0 ]]; then
  usage
  exit 1
fi

source "${SCRIPT_DIR}/00_env.sh"

REPOSITORY_NAME="${PROJECT_NAME}-container-repository"
# 唯讀確認 Beta 映像儲存庫是否存在，不修改資源。
if gcloud artifacts repositories describe "$REPOSITORY_NAME" \
  --location="$GOOGLE_PROJECT_REGION" --project="$GOOGLE_PROJECT_ID" >/dev/null 2>&1; then
  printf 'Artifact Registry repository already exists: %s\n' "$REPOSITORY_NAME"
  exit 0
else
  # 建立 Beta Docker 映像儲存庫並加上帳單 Label；儲存映像可能產生費用。
  gcloud artifacts repositories create "$REPOSITORY_NAME" \
    --repository-format=docker \
    --description="Beta Main App 與 migration 容器映像儲存庫。" \
    --labels="${PROJECT_NAME}=artifact-registry" \
    --location="$GOOGLE_PROJECT_REGION" \
    --project="$GOOGLE_PROJECT_ID"
fi
# 唯讀確認新建映像儲存庫的帳單 Label。
repository="$(gcloud artifacts repositories describe "$REPOSITORY_NAME" \
  --location="$GOOGLE_PROJECT_REGION" --project="$GOOGLE_PROJECT_ID" --format='json(labels)')"
jq -e --arg key "$PROJECT_NAME" '.labels[$key] == "artifact-registry"' <<<"$repository" >/dev/null || {
  printf '無法確認 Artifact Registry 的 %s Label。\n' "$PROJECT_NAME" >&2; exit 1
}
