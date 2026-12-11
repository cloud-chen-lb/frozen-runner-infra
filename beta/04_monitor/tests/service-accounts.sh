#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/beta/global-env" "$tmp/beta/04_monitor/scripts/env" "$tmp/beta/04_monitor/scripts/lib"
[[ ! -f "$root/scripts/lib/telegram-build-resources.sh" ]] || cp "$root/scripts/lib/telegram-build-resources.sh" "$tmp/beta/04_monitor/scripts/lib/"
cp "$root/scripts/00_env.sh" "$root/scripts/01_setup-exec-iam-account-role.sh" "$root/scripts/99_remove-exec-iam-account-role.sh" "$tmp/beta/04_monitor/scripts/"
for entry in 02_create-telegram-source-bucket 03_setup-telegram-service-accounts 04_setup-telegram-iam; do
  [[ ! -f "$root/scripts/$entry.sh" ]] || cp "$root/scripts/$entry.sh" "$tmp/beta/04_monitor/scripts/"
done
cat >"$tmp/beta/global-env/env.sh" <<'ENV'
GOOGLE_PROJECT_ID=test-project
GOOGLE_PROJECT_REGION=asia-east1
PROJECT_NAME=sample
EXEC_IAM_ACCOUNT=operator@example.com
ENV
: >"$tmp/beta/04_monitor/scripts/env/env.sh"
cat >"$tmp/bin/gcloud" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$LOG"
if [[ -n "${FAIL_ON:-}" && "$*" == *"$FAIL_ON"* ]]; then echo "${FAIL_MESSAGE:-PERMISSION_DENIED}" >&2; exit 1; fi
case "$*" in
  'projects describe '*) echo 123456 ;;
  'iam roles list '*) printf '%s\n' "${ROLES_JSON:-[]}" ;;
  'services list '*) [[ "${GAR_ENABLED:-yes}" != yes ]] || echo artifactregistry.googleapis.com ;;
  'artifacts repositories list '*) if [[ "${REPO_EXISTS:-yes}" != yes ]]; then echo '[]'; elif [[ -n "${REPO_LIST:-}" ]]; then printf '%s\n' "$REPO_LIST"; else echo '[{"name":"projects/test-project/locations/asia-east1/repositories/sample-container-repository"}]'; fi ;;
  'artifacts repositories get-iam-policy '*) if [[ -n "${REPO_STATE:-}" ]]; then cat "$REPO_STATE"; elif [[ -n "${REPO_POLICY:-}" ]]; then printf '%s\n' "$REPO_POLICY"; else echo '{}'; fi ;;
  'artifacts repositories remove-iam-policy-binding '*) if [[ -n "${REPO_STATE:-}" ]]; then jq '(.bindings[] | select(.role == "projects/test-project/roles/SampleTelegramDeploymentResourceOperator" and (has("condition") | not)) | .members) |= map(select(. != "user:operator@example.com"))' "$REPO_STATE" >"${REPO_STATE}.new"; mv "${REPO_STATE}.new" "$REPO_STATE"; fi ;;
  'iam service-accounts list '*) [[ "${EXISTS:-no}" != yes ]] || echo sample-monitor@test-project.iam.gserviceaccount.com ;;
  'secrets describe '*) if [[ "${SECRET_EXISTS:-no}" == yes ]]; then echo projects/123456/secrets/sample-telegram-bot-token; else echo 'NOT_FOUND: Secret not found' >&2; exit 1; fi ;;
  'storage buckets describe '*) echo "${BUCKET_NUMBER:-123456}" ;;
  'storage buckets list '*) [[ "${RESOURCES_EXIST:-no}" != yes ]] || echo test-project-sample-telegram-mon-source ;;
  'storage buckets create '*)
    for arg in "$@"; do
      case "$arg" in
        --labels|--labels=*|--update-labels|--update-labels=*)
          printf 'gcloud storage buckets create 不支援此參數：%s\n' "$arg" >&2
          exit 2 ;;
      esac
    done ;;
  'artifacts repositories describe '*) if [[ "${REPO_EXISTS:-yes}" != yes ]]; then echo 'NOT_FOUND: repository not found' >&2; exit 1; elif [[ -n "${REPO_JSON:-}" ]]; then printf '%s\n' "$REPO_JSON"; else echo '{"name":"projects/test-project/locations/asia-east1/repositories/sample-container-repository","format":"DOCKER"}'; fi ;;
  'projects get-iam-policy '*) if [[ -n "${PROJECT_POLICY:-}" ]]; then printf '%s\n' "$PROJECT_POLICY"; else echo '{}'; fi ;;
  'iam service-accounts get-iam-policy '*) if [[ -n "${SA_POLICY:-}" ]]; then printf '%s\n' "$SA_POLICY"; else echo '{}'; fi ;;
esac
MOCK
chmod +x "$tmp/bin/gcloud"
export PATH="$tmp/bin:$PATH" LOG="$tmp/log"
scripts="$tmp/beta/04_monitor/scripts"
assert_absent() {
  local result=0
  grep -Eq -- "$1" "$LOG" || result=$?
  if (( result != 1 )); then
    printf '禁止的指令或查詢錯誤：%s（grep 狀態 %s）\n' "$1" "$result" >&2
    exit 1
  fi
}
for entry in 02_create-telegram-source-bucket 03_setup-telegram-service-accounts 04_setup-telegram-iam; do
  [[ -f "$scripts/$entry.sh" ]] || { echo "入口尚未建立：$entry" >&2; exit 1; }
done
bucket="$scripts/02_create-telegram-source-bucket.sh"
accounts="$scripts/03_setup-telegram-service-accounts.sh"
iam="$scripts/04_setup-telegram-iam.sh"
: >"$LOG"
bash "$scripts/01_setup-exec-iam-account-role.sh" >/dev/null
grep -q 'iam roles create SampleMonitoringResourcesProvisioningOperator .*iam\.serviceAccounts\.getIamPolicy,iam\.serviceAccounts\.setIamPolicy' "$LOG" || { echo '缺少服務帳戶 IAM 讀寫權限' >&2; exit 1; }
grep -q 'iam roles create SampleMonitoringResourcesProvisioningOperator .*artifactregistry\.repositories\.getIamPolicy,artifactregistry\.repositories\.setIamPolicy' "$LOG" || { echo '缺少儲存庫 IAM 讀寫權限' >&2; exit 1; }
grep -q 'iam roles create SampleMonitoringResourcesProvisioningOperator .*serviceusage\.services\.enable' "$LOG" || { echo '缺少 API 啟用權限' >&2; exit 1; }
grep -q 'iam roles create SampleMonitoringResourcesProvisioningOperator .*compute\.firewalls\.create,compute\.firewalls\.update,compute\.networks\.updatePolicy' "$LOG" || { echo '缺少商戶防火牆權限' >&2; exit 1; }
grep -q 'iam roles create SampleMonitoringResourcesProvisioningOperator .*servicedirectory\.services\.create,servicedirectory\.endpoints\.list,servicedirectory\.endpoints\.create,servicedirectory\.endpoints\.update,servicedirectory\.networks\.attach' "$LOG" || { echo '缺少商戶 Service Directory 權限' >&2; exit 1; }
grep -q 'projects add-iam-policy-binding test-project .*--member=user:operator@example.com .*--role=roles/servicedirectory.networkAttacher .*--condition=None' "$LOG" || { echo '缺少 Service Directory 網路附加角色' >&2; exit 1; }
grep -q 'iam roles create SampleMonitoringResourcesProvisioningOperator .*storage\.buckets\.get,storage\.buckets\.list,storage\.buckets\.create,' "$LOG" || { echo '缺少來源 bucket 列出與建立權限' >&2; exit 1; }
grep -q 'iam roles create SampleTelegramDeploymentResourceOperator .*--permissions=storage.buckets.getIamPolicy,storage.buckets.setIamPolicy,storage.buckets.update,artifactregistry.repositories.downloadArtifacts' "$LOG" || { echo '缺少獨立資源角色' >&2; exit 1; }
grep -Fq -- "--condition=title=TelegramSourceBucketIam,expression=resource.type == 'storage.googleapis.com/Bucket' && resource.name == 'projects/_/buckets/test-project-sample-telegram-mon-source'" "$LOG" || { echo '缺少精確 bucket 條件' >&2; exit 1; }
: >"$LOG"
if FAIL_ON='iam roles list' bash "$scripts/01_setup-exec-iam-account-role.sh" >/dev/null 2>&1; then echo '角色查詢失敗不應建立角色' >&2; exit 1; fi
assert_absent 'iam roles create|add-iam-policy-binding'
: >"$LOG"
ROLES_JSON='[{"name":"projects/test-project/roles/SampleMonitoringResourcesProvisioningOperator"},{"name":"projects/test-project/roles/SampleTelegramDeploymentResourceOperator"}]' bash "$scripts/01_setup-exec-iam-account-role.sh" >/dev/null
grep -q '^iam roles update SampleTelegramDeploymentResourceOperator ' "$LOG" || { echo '既有資源角色未更新' >&2; exit 1; }
: >"$LOG"
ROLES_JSON='[{"name":"projects/test-project/roles/SampleTelegramDeploymentResourceOperator","deleted":true}]' bash "$scripts/01_setup-exec-iam-account-role.sh" >/dev/null
grep -q '^iam roles undelete SampleTelegramDeploymentResourceOperator ' "$LOG" || { echo '已刪除資源角色未恢復' >&2; exit 1; }
grep -q '^iam roles update SampleTelegramDeploymentResourceOperator ' "$LOG"
: >"$LOG"
bash "$bucket" >/dev/null
grep -q '^storage buckets create gs://test-project-sample-telegram-mon-source .*--uniform-bucket-level-access' "$LOG"
grep -q '^storage buckets update gs://test-project-sample-telegram-mon-source .*--update-labels=sample=gcs' "$LOG"
assert_absent 'iam service-accounts|services identity create|add-iam-policy-binding|artifacts repositories|--clear-labels|--labels='
: >"$LOG"
RESOURCES_EXIST=yes bash "$bucket" >/dev/null
grep -q '^storage buckets update gs://test-project-sample-telegram-mon-source .*--update-labels=sample=gcs' "$LOG"
assert_absent 'storage buckets create|--clear-labels|--labels='
for failure in 'projects describe' 'storage buckets list' 'storage buckets create' 'storage buckets describe' 'storage buckets update'; do
  : >"$LOG"
  if FAIL_ON="$failure" bash "$bucket" >/dev/null 2>&1; then echo "bucket 失敗未停止：$failure" >&2; exit 1; fi
  assert_absent 'add-iam-policy-binding'
done
: >"$LOG"
if BUCKET_NUMBER=999 RESOURCES_EXIST=yes bash "$bucket" >/dev/null 2>&1; then echo '接受外專案 bucket' >&2; exit 1; fi
assert_absent 'storage buckets update|add-iam-policy-binding'
: >"$LOG"
bash "$accounts" >/dev/null
grep -q '^iam service-accounts create sample-monitor --project=test-project ' "$LOG"
grep -q '^beta services identity create .*--service=pubsub.googleapis.com' "$LOG"
grep -q '^secrets create sample-telegram-bot-token .*--replication-policy=automatic .*--labels=sample=secret' "$LOG"
assert_absent 'storage buckets|artifacts repositories|add-iam-policy-binding|secrets versions'
: >"$LOG"
EXISTS=yes SECRET_EXISTS=yes bash "$accounts" >/dev/null
grep -q '^secrets update sample-telegram-bot-token .*--update-labels=sample=secret' "$LOG"
assert_absent 'iam service-accounts create|secrets create|storage buckets|artifacts repositories|add-iam-policy-binding|secrets versions'
: >"$LOG"
if FAIL_ON='secrets describe' bash "$accounts" >/dev/null 2>&1; then echo 'Secret 查詢失敗不應建立' >&2; exit 1; fi
assert_absent 'secrets create|secrets update'
for failure in 'iam service-accounts list' 'iam service-accounts create' 'beta services identity create'; do
  : >"$LOG"
  if FAIL_ON="$failure" bash "$accounts" >/dev/null 2>&1; then echo "帳戶失敗未停止：$failure" >&2; exit 1; fi
  assert_absent 'add-iam-policy-binding'
done
: >"$LOG"
EXISTS=yes RESOURCES_EXIST=yes bash "$iam" >/dev/null
assert_absent 'storage buckets (create|update)|iam service-accounts create|services identity create|artifacts repositories (create|update)|roles/run.builder|get-default-service-account'
grep -q '^storage buckets add-iam-policy-binding gs://test-project-sample-telegram-mon-source .*--member=serviceAccount:sample-monitor@test-project.iam.gserviceaccount.com .*--role=roles/storage.objectViewer .*--condition=None' "$LOG"
grep -q '^artifacts repositories add-iam-policy-binding sample-container-repository .*--member=serviceAccount:sample-monitor@test-project.iam.gserviceaccount.com .*--role=roles/artifactregistry.writer .*--condition=None' "$LOG"
grep -q '^artifacts repositories add-iam-policy-binding sample-container-repository .*--member=user:operator@example.com .*--role=projects/test-project/roles/SampleTelegramDeploymentResourceOperator .*--condition=None' "$LOG" || { echo '缺少部署者的指定儲存庫下載授權' >&2; exit 1; }
grep -q '^projects add-iam-policy-binding test-project .*--member=serviceAccount:sample-monitor@test-project.iam.gserviceaccount.com .*--role=roles/logging.logWriter .*--condition=None' "$LOG"
grep -q '^iam service-accounts add-iam-policy-binding sample-monitor@test-project.iam.gserviceaccount.com .*--member=user:operator@example.com .*--role=roles/iam.serviceAccountUser .*--condition=None' "$LOG"
grep -q '^iam service-accounts add-iam-policy-binding sample-monitor@test-project.iam.gserviceaccount.com .*--member=serviceAccount:service-123456@gcp-sa-pubsub.iam.gserviceaccount.com .*--role=roles/iam.serviceAccountTokenCreator .*--condition=None' "$LOG"
[[ "$(grep -c 'add-iam-policy-binding' "$LOG")" == 6 ]]
[[ "$(grep 'add-iam-policy-binding' "$LOG" | head -n 1)" == *roles/iam.serviceAccountTokenCreator* ]]
for failure in 'iam service-accounts list' 'projects describe' 'artifacts repositories describe' 'storage buckets describe'; do
  : >"$LOG"
  if EXISTS=yes FAIL_ON="$failure" bash "$iam" >/dev/null 2>&1; then echo "IAM 前置查詢失敗未停止：$failure" >&2; exit 1; fi
  assert_absent 'add-iam-policy-binding'
done
: >"$LOG"
if EXISTS=no bash "$iam" >/dev/null 2>&1; then echo '缺少帳戶卻繼續授權' >&2; exit 1; fi
assert_absent 'add-iam-policy-binding'
: >"$LOG"
if EXISTS=yes BUCKET_NUMBER=999 bash "$iam" >/dev/null 2>&1; then echo '接受外專案 bucket' >&2; exit 1; fi
assert_absent 'add-iam-policy-binding'
for repo in \
  '{"name":"projects/other/locations/asia-east1/repositories/sample-container-repository","format":"DOCKER"}' \
  '{"name":"projects/test-project/locations/us-central1/repositories/sample-container-repository","format":"DOCKER"}' \
  '{"name":"projects/test-project/locations/asia-east1/repositories/sample-container-repository","format":"MAVEN"}' \
  '{"name":"projects/test-project/locations/asia-east1/repositories/sample-container-repository","format":"DOCKER","mode":"REMOTE_REPOSITORY"}'; do
  : >"$LOG"
  if EXISTS=yes REPO_JSON="$repo" bash "$iam" >/dev/null 2>&1; then echo '接受錯誤儲存庫' >&2; exit 1; fi
  assert_absent 'add-iam-policy-binding'
done
: >"$LOG"
if EXISTS=yes FAIL_ON='roles/iam.serviceAccountTokenCreator' bash "$iam" >/dev/null 2>&1; then echo 'Pub/Sub 授權失敗未停止' >&2; exit 1; fi
[[ "$(grep -c 'add-iam-policy-binding' "$LOG")" == 1 ]]
: >"$LOG"
bash "$scripts/99_remove-exec-iam-account-role.sh" >/dev/null
assert_absent 'remove-iam-policy-binding'
assert_absent 'roles/storage.objectViewer|roles/artifactregistry.writer|roles/logging.logWriter'
export PROJECT_POLICY='{"bindings":[{"role":"projects/test-project/roles/SampleMonitoringResourcesProvisioningOperator","members":["user:operator@example.com"]}]}'
export REPO_POLICY='{"bindings":[{"role":"projects/test-project/roles/SampleTelegramDeploymentResourceOperator","members":["user:operator@example.com"]}]}'
export SA_POLICY='{"bindings":[{"role":"roles/iam.serviceAccountUser","members":["user:operator@example.com"]},{"role":"roles/iam.serviceAccountUser","members":["user:operator@example.com"],"condition":{"title":"temporary","expression":"true"}}]}'
: >"$LOG"
EXISTS=yes bash "$scripts/99_remove-exec-iam-account-role.sh" >/dev/null
grep -q '^artifacts repositories remove-iam-policy-binding sample-container-repository .*--member=user:operator@example.com .*--role=projects/test-project/roles/SampleTelegramDeploymentResourceOperator .*--condition=None' "$LOG" || { echo '缺少儲存庫撤權' >&2; exit 1; }
grep -q '^projects remove-iam-policy-binding test-project .*--member=user:operator@example.com .*--condition=None' "$LOG"
grep -q '^iam service-accounts remove-iam-policy-binding sample-monitor@test-project.iam.gserviceaccount.com .*--member=user:operator@example.com .*--role=roles/iam.serviceAccountUser .*--condition=None' "$LOG"
PROJECT_POLICY='{"bindings":[{"role":"projects/test-project/roles/SampleMonitoringResourcesProvisioningOperator","members":["user:operator@example.com"],"condition":{"title":"temporary","expression":"true"}}]}'
SA_POLICY='{"bindings":[{"role":"roles/iam.serviceAccountUser","members":["user:operator@example.com"],"condition":{"title":"temporary","expression":"true"}}]}'
REPO_POLICY='{"bindings":[{"role":"roles/artifactregistry.reader","members":["user:operator@example.com"]},{"role":"projects/test-project/roles/SampleTelegramDeploymentResourceOperator","members":["user:operator@example.com"],"condition":{"title":"other","expression":"true"}}]}'
: >"$LOG"
EXISTS=yes bash "$scripts/99_remove-exec-iam-account-role.sh" >/dev/null
assert_absent 'remove-iam-policy-binding'
for failure in 'projects get-iam-policy' 'iam service-accounts list' 'iam service-accounts get-iam-policy'; do
  : >"$LOG"
  if EXISTS=yes FAIL_ON="$failure" bash "$scripts/99_remove-exec-iam-account-role.sh" >/dev/null 2>&1; then echo "查詢失敗未停止：$failure" >&2; exit 1; fi
done
PROJECT_POLICY='{"bindings":[{"role":"projects/test-project/roles/SampleMonitoringResourcesProvisioningOperator","members":["user:operator@example.com"]},{"role":"projects/test-project/roles/SampleTelegramDeploymentResourceOperator","members":["user:operator@example.com"],"condition":{"title":"TelegramSourceBucketIam","expression":"resource.type == '\''storage.googleapis.com/Bucket'\'' && resource.name == '\''projects/_/buckets/test-project-sample-telegram-mon-source'\''"}}]}'
SA_POLICY='{}'
: >"$LOG"
EXISTS=yes bash "$scripts/99_remove-exec-iam-account-role.sh" >/dev/null
grep -Fq -- "--condition=title=TelegramSourceBucketIam,expression=resource.type == 'storage.googleapis.com/Bucket' && resource.name == 'projects/_/buckets/test-project-sample-telegram-mon-source'" "$LOG"
[[ "$(grep 'remove-iam-policy-binding' "$LOG" | tail -n 1)" == *SampleMonitoringResourcesProvisioningOperator* ]]
PROJECT_POLICY='{"bindings":[{"role":"roles/servicedirectory.networkAttacher","members":["user:operator@example.com"]},{"role":"roles/servicedirectory.networkAttacher","members":["user:operator@example.com"],"condition":{"title":"other","expression":"true"}}]}'
: >"$LOG"
EXISTS=yes bash "$scripts/99_remove-exec-iam-account-role.sh" >/dev/null
grep -q '^projects remove-iam-policy-binding test-project .*--member=user:operator@example.com .*--role=roles/servicedirectory.networkAttacher .*--condition=None' "$LOG" || { echo '未撤銷網路附加角色' >&2; exit 1; }
[[ "$(grep -c 'roles/servicedirectory.networkAttacher' "$LOG")" == 1 ]]
for failure in 'services list' 'artifacts repositories list' 'artifacts repositories get-iam-policy'; do
  : >"$LOG"
  if EXISTS=yes FAIL_ON="$failure" bash "$scripts/99_remove-exec-iam-account-role.sh" >/dev/null 2>&1; then echo "撤權查詢失敗未停止：$failure" >&2; exit 1; fi
  assert_absent 'remove-iam-policy-binding'
done
for mode in disabled absent; do
  : >"$LOG"
  if [[ "$mode" == disabled ]]; then GAR_ENABLED=no EXISTS=yes bash "$scripts/99_remove-exec-iam-account-role.sh" >/dev/null; else REPO_EXISTS=no EXISTS=yes bash "$scripts/99_remove-exec-iam-account-role.sh" >/dev/null; fi
  assert_absent 'artifacts repositories remove-iam-policy-binding'
done
PROJECT_POLICY='{}'
SA_POLICY='{}'
REPO_POLICY='{"bindings":[{"role":"projects/test-project/roles/SampleTelegramDeploymentResourceOperator","members":["user:operator@example.com"]},{"role":"roles/artifactregistry.reader","members":["user:operator@example.com"]}]}'
: >"$LOG"
EXISTS=no bash "$scripts/99_remove-exec-iam-account-role.sh" >/dev/null
grep -q '^artifacts repositories remove-iam-policy-binding sample-container-repository .*--role=projects/test-project/roles/SampleTelegramDeploymentResourceOperator .*--condition=None' "$LOG" || { echo '專案角色皆不存在仍須撤除儲存庫綁定' >&2; exit 1; }
grep -q '^artifacts repositories list --project=test-project --location=asia-east1 --format=json' "$LOG"
assert_absent 'roles/artifactregistry.reader|roles/artifactregistry.writer'
: >"$LOG"
REPO_POLICY='{"bindings":[{"role":"roles/artifactregistry.reader","members":["user:operator@example.com"]},{"role":"projects/test-project/roles/SampleTelegramDeploymentResourceOperator","members":["user:operator@example.com"],"condition":{"title":"other","expression":"true"}}]}' EXISTS=no bash "$scripts/99_remove-exec-iam-account-role.sh" >/dev/null
assert_absent 'remove-iam-policy-binding'
for failure in 'services list' 'artifacts repositories list' 'artifacts repositories get-iam-policy'; do
  : >"$LOG"
  if EXISTS=no FAIL_ON="$failure" bash "$scripts/99_remove-exec-iam-account-role.sh" >/dev/null 2>&1; then echo "無專案綁定時查詢失敗未停止：$failure" >&2; exit 1; fi
  assert_absent 'remove-iam-policy-binding'
done
: >"$LOG"
if FAIL_ON='artifacts repositories list' FAIL_MESSAGE='NOT_FOUND: backend error' EXISTS=no bash "$scripts/99_remove-exec-iam-account-role.sh" >/dev/null 2>&1; then echo '查詢錯誤文字不應視為不存在' >&2; exit 1; fi
assert_absent 'remove-iam-policy-binding'
: >"$LOG"
GAR_ENABLED=no EXISTS=no bash "$scripts/99_remove-exec-iam-account-role.sh" >/dev/null
assert_absent 'artifacts repositories'
: >"$LOG"
REPO_EXISTS=no EXISTS=no bash "$scripts/99_remove-exec-iam-account-role.sh" >/dev/null
assert_absent 'artifacts repositories (get-iam-policy|remove-iam-policy-binding)'
: >"$LOG"
REPO_LIST='[{"name":"projects/test-project/locations/asia-east1/repositories/sample-container-repository-other"}]' EXISTS=no bash "$scripts/99_remove-exec-iam-account-role.sh" >/dev/null
assert_absent 'artifacts repositories (get-iam-policy|remove-iam-policy-binding)'
: >"$LOG"
REPO_POLICY='{}' EXISTS=no bash "$scripts/99_remove-exec-iam-account-role.sh" >/dev/null
assert_absent 'remove-iam-policy-binding'
printf '%s\n' '{"bindings":[{"role":"projects/test-project/roles/SampleTelegramDeploymentResourceOperator","members":["user:operator@example.com","user:other@example.com"]},{"role":"roles/artifactregistry.reader","members":["user:operator@example.com"]}]}' >"$tmp/repo-state"
: >"$LOG"
REPO_STATE="$tmp/repo-state" EXISTS=no bash "$scripts/99_remove-exec-iam-account-role.sh" >/dev/null
jq -e '.bindings | any(.role == "roles/artifactregistry.reader" and .members == ["user:operator@example.com"]) and any(.role == "projects/test-project/roles/SampleTelegramDeploymentResourceOperator" and .members == ["user:other@example.com"])' "$tmp/repo-state" >/dev/null
: >"$LOG"
REPO_STATE="$tmp/repo-state" EXISTS=no bash "$scripts/99_remove-exec-iam-account-role.sh" >/dev/null
assert_absent 'remove-iam-policy-binding'
printf 'service account mock tests passed\n'
