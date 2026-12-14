#!/usr/bin/env bash
# 更新既有 beta Telegram notifier 的映像，並把流量切到新 revision；不讀取 Secret，不改 IAM、Pub/Sub 或通知管道。
set +x +v
set -euo pipefail
[[ $# -eq 0 ]] || { printf 'Usage: 18_update-telegram-notifier.sh\n' >&2; exit 2; }
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/00_env.sh"
project="$GOOGLE_PROJECT_ID"
region="$GOOGLE_PROJECT_REGION"
service="${PROJECT_NAME}-telegram-notifier"
sa="${PROJECT_NAME}-monitor@${project}.iam.gserviceaccount.com"
source "${SCRIPT_DIR}/lib/telegram-build-resources.sh"
telegram_build_resource_names

describe_err="$(mktemp)"
archive=""
cleanup() { rm -rf "$archive" "$describe_err"; }
trap cleanup EXIT
# 查詢既有通知服務。只讀取流量與 revision 名稱，不讀取環境或秘密值；查詢失敗就停止。
if ! gcloud run services describe "$service" --project="$project" --region="$region" --format='yaml(status.traffic,status.latestReadyRevisionName)' 2>"$describe_err"; then
  if grep -q 'NOT_FOUND' "$describe_err"; then
    printf '通知服務不存在，請先執行 06_deploy-telegram-notifier.sh。\n' >&2
  else
    cat "$describe_err" >&2
  fi
  printf '尚未建置映像，服務未更新。\n' >&2
  exit 1
fi
ready="$(gcloud run services describe "$service" --project="$project" --region="$region" --format='value(status.latestReadyRevisionName)')" || exit 1
if [[ -n "$ready" ]]; then
  # 只讀取目前就緒 revision 的映像，供人工復原；不修改 revision，不讀取秘密值。
  gcloud run revisions describe "$ready" --project="$project" --region="$region" --format='value(status.imageDigest)' || exit 1
fi

image_digest="$(
  archive="$(mktemp -d)" || exit 1
  tar -czf "$archive/source.tgz" -C "${SCRIPT_DIR}/../../../cloud-run-functions/telegram-notifier" package.json package-lock.json index.js notifier.js Dockerfile || exit 1
  image_tag="${build_image}:$(basename "$archive" | tr '[:upper:]' '[:lower:]')"
  # 上傳白名單封存並建置映像。指定 bucket 不存在時 Cloud Build 會建立它，可能收費。不印出秘密值，不新增權限。
  build_result="$(gcloud builds submit "$archive/source.tgz" --project="$project" --region="$region" --gcs-source-staging-dir="gs://${build_bucket}/telegram-source" --config="${SCRIPT_DIR}/../../../cloud-run-functions/telegram-notifier/cloudbuild.yaml" --service-account="projects/$project/serviceAccounts/$sa" --substitutions="_IMAGE=$image_tag" --suppress-logs --format=json)" || exit 1
  jq -er --arg image "$image_tag" '[.results.images[]? | select(.name == $image) | .digest | select(type == "string" and test("^sha256:[0-9a-f]{64}$"))] | if length == 1 then .[0] else error("invalid image digest") end' <<<"$build_result" || exit 1
)" || { printf '建置未完成，服務未更新。\n' >&2; exit 1; }

# 先建立指定映像的 revision，不改 IAM、環境變數、Secret 或 Pub/Sub。--no-traffic 會把原本指向最新版的流量暫時固定到舊 revision。
revision="$(gcloud run services update "$service" --project="$project" --region="$region" --image="${build_image}@${image_digest}" --no-traffic --format='value(status.latestCreatedRevisionName)')" || {
  printf '映像已建置，服務尚未更新。不要假設已回滾。\n' >&2
  exit 1
}
if [[ -z "$revision" ]]; then
  printf '已建立 revision，但沒有取得名稱，流量未切換。先查再決定，不要直接重跑。\n' >&2
  exit 1
fi
# 把 100% 流量切到剛建立的 revision，不改映像、IAM、環境變數或 Pub/Sub。
if ! gcloud run services update-traffic "$service" --project="$project" --region="$region" --to-revisions="${revision}=100"; then
  printf '新 revision %s 已建立，流量尚未切換。不要假設已回滾，也不要直接重跑。\n' "$revision" >&2
  exit 1
fi
