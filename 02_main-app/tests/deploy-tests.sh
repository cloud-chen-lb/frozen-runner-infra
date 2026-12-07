#!/usr/bin/env bash
# 用途：以 mock gcloud 驗證部署環境、IAM、trigger、輸入驗證與部署命令順序。
# 流程：建立暫存環境與 mock gcloud，測試錯誤輸入不觸發 GCP，以及成功路徑的 substitutions。
# 重要變數：ROOT_DIR、LOADER、PATH、各部署 mapping/VPC/runtime 變數；資源影響：只建立暫存檔與 log。
# 安全/驗證限制：涵蓋 delimiter、秘密 key、帳號格式與 drift 檢查，但不執行真實部署或 smoke test。
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
LOADER="${ROOT_DIR}/02_main-app/scripts/00_env.sh"

test_invalid_env_fails_before_gcloud() {
  local temp_dir gcloud_calls
  temp_dir="$(mktemp -d)"
  gcloud_calls="${temp_dir}/gcloud.calls"
  trap 'rm -rf "$temp_dir"' RETURN

  cat >"${temp_dir}/global-env.sh" <<'EOF'
PROJECT_NAME=frozen-runner
GOOGLE_PROJECT_ID=echox-project
GOOGLE_PROJECT_REGION=asia-east1
EXEC_IAM_ACCOUNT=
EOF
  cat >"${temp_dir}/module-env.sh" <<'EOF'
CLOUD_BUILD_SOURCE_BRANCH=main
DEPLOY_SMOKE_TEST_URL=https://example.invalid/health
APP_SECRET_MAPPING=APP_INTERNAL_ADMIN_PASSWORD=secret:latest
MIGRATION_SECRET_MAPPING=APP_DATABASE_URL=migration:latest
APP_RUNTIME_ENV_VARS=APP_INTERNAL_ADMIN_USERNAME=username
MIGRATION_RUNTIME_ENV_VARS=
POSTGRES_DATABASE_NAME=frozen_runner
POSTGRES_APP_USER=frozen_runner_app
POSTGRES_MIGRATION_USER=frozen_runner_migration
POSTGRES_VERSION=POSTGRES_16
POSTGRES_EDITION=ENTERPRISE
POSTGRES_CPU=1
POSTGRES_MEMORY_MB=3840
POSTGRES_STORAGE_GB=20
APP_SERVICE_ACCOUNT_NAME=cb-frozen-runner-mini
MIGRATION_SERVICE_ACCOUNT_NAME=cb-frozen-runner-migration
DEPLOY_SERVICE_ACCOUNT_NAME=cb-frozen-runner-deploy
EOF
  cat >"${temp_dir}/gcloud" <<EOF
#!/usr/bin/env bash
printf 'gcloud called\n' >>"${gcloud_calls}"
exit 99
EOF
  chmod +x "${temp_dir}/gcloud"

  if PATH="${temp_dir}:${PATH}" GLOBAL_ENV_FILE="${temp_dir}/global-env.sh" \
    MODULE_ENV_FILE="${temp_dir}/module-env.sh" bash "${ROOT_DIR}/02_main-app/scripts/18_setup-secrets.sh"; then
    printf 'Expected invalid deploy env to fail\n' >&2
    return 1
  fi
  [[ ! -s "${gcloud_calls}" ]]
}

test_valid_env_loads() {
  bash "${LOADER}" >/dev/null
}

test_valid_env_can_be_sourced() {
  (
    source "${LOADER}"
    [[ -n "${CLOUD_BUILD_SOURCE_BRANCH:-}" ]]
  )
}

test_main_app_minimum_instance_is_one() {
  (
    PROJECT_NAME=frozen-runner
    source "${ROOT_DIR}/02_main-app/scripts/env/env.sh"
    [[ "${APP_MIN_INSTANCE}" == 1 ]]
  )
}

test_service_account_ids_reject_non_bare_before_gcloud() {
  local temp_dir log variable value
  temp_dir="$(mktemp -d)"
  log="${temp_dir}/gcloud.log"
  trap 'rm -rf "$temp_dir"' RETURN
  cat >"${temp_dir}/global-env.sh" <<'EOF'
PROJECT_NAME=frozen-runner
GOOGLE_PROJECT_ID=echox-project
GOOGLE_PROJECT_REGION=asia-east1
EXEC_IAM_ACCOUNT=cloud.chen@getoken.io
EOF
  cat >"${temp_dir}/module-env.sh" <<'EOF'
CLOUD_BUILD_SOURCE_BRANCH=main
DEPLOY_SMOKE_TEST_URL=
APP_SECRET_MAPPING=APP_INTERNAL_ADMIN_PASSWORD=secret:latest
MIGRATION_SECRET_MAPPING=APP_DATABASE_URL=migration:latest
APP_RUNTIME_ENV_VARS=APP_INTERNAL_ADMIN_USERNAME=username
MIGRATION_RUNTIME_ENV_VARS=
POSTGRES_DATABASE_NAME=frozen_runner
POSTGRES_APP_USER=frozen_runner_app
POSTGRES_MIGRATION_USER=frozen_runner_migration
POSTGRES_VERSION=POSTGRES_16
POSTGRES_EDITION=ENTERPRISE
POSTGRES_CPU=1
POSTGRES_MEMORY_MB=3840
POSTGRES_STORAGE_GB=20
APP_SERVICE_ACCOUNT_NAME=cb-frozen-runner-mini
MIGRATION_SERVICE_ACCOUNT_NAME=cb-frozen-runner-migration
DEPLOY_SERVICE_ACCOUNT_NAME=cb-frozen-runner-deploy
APP_VPC_ARGS='--network=frozen-runner-vpc --subnet=frozen-runner-main-app-subnet --vpc-egress=all-traffic'
MIGRATION_VPC_ARGS='--network=frozen-runner-vpc --subnet=frozen-runner-main-app-subnet --vpc-egress=all-traffic'
PRODUCTION_TRIGGER_NAME=frozen-runner-production-deploy-trigger
PRODUCTION_APP_NAME=frozen-runner-main-app
PRODUCTION_MIGRATION_JOB_NAME=frozen-runner-db-migration
EOF
  cat >"${temp_dir}/gcloud" <<EOF
#!/usr/bin/env bash
printf 'gcloud called\n' >>"${log}"
exit 99
EOF
  chmod +x "${temp_dir}/gcloud"

  for variable in APP_SERVICE_ACCOUNT_NAME MIGRATION_SERVICE_ACCOUNT_NAME DEPLOY_SERVICE_ACCOUNT_NAME; do
    while IFS= read -r value; do
      cat >"${temp_dir}/module-env.sh" <<EOF
CLOUD_BUILD_SOURCE_BRANCH=main
DEPLOY_SMOKE_TEST_URL=
APP_VPC_ARGS='--network=frozen-runner-vpc --subnet=frozen-runner-main-app-subnet --vpc-egress=all-traffic'
MIGRATION_VPC_ARGS='--network=frozen-runner-vpc --subnet=frozen-runner-main-app-subnet --vpc-egress=all-traffic'
APP_RUNTIME_ENV_VARS=APP_INTERNAL_ADMIN_USERNAME=username
MIGRATION_RUNTIME_ENV_VARS=
APP_SECRET_MAPPING=APP_INTERNAL_ADMIN_PASSWORD=frozen-runner-app-internal-admin-password:latest,APP_ALERT_API_BEARER_TOKEN=frozen-runner-app-alert-api-bearer-token:latest,APP_DATA_ENCRYPTION_SECRET=frozen-runner-app-data-encryption-secret:latest,APP_DATABASE_URL=frozen-runner-app-database-url:latest,APP_MAILGUN_API_KEY=frozen-runner-app-mailgun-api-key:latest
MIGRATION_SECRET_MAPPING=APP_DATABASE_URL=frozen-runner-migration-database-url:latest
APP_RUNTIME_ENV_VARS=APP_INTERNAL_ADMIN_USERNAME=frozen-runner-app-internal-admin-username,APP_ALERT_API_IP_ALLOWLIST=frozen-runner-app-alert-api-ip-allowlist,APP_PUBLIC_BASE_URL=frozen-runner-app-public-base-url,APP_FROZEN_ALERT_BASE_URL=frozen-runner-app-frozen-alert-base-url,APP_MAIL_PROVIDER=frozen-runner-app-mail-provider,APP_MAILGUN_DOMAIN=frozen-runner-app-mailgun-domain,APP_MAILGUN_API_URL=frozen-runner-app-mailgun-api-url,APP_EMAIL_FROM=frozen-runner-app-email-from
MIGRATION_RUNTIME_ENV_VARS=
POSTGRES_DATABASE_NAME=frozen_runner
POSTGRES_APP_USER=frozen_runner_app
POSTGRES_MIGRATION_USER=frozen_runner_migration
POSTGRES_VERSION=POSTGRES_16
POSTGRES_EDITION=ENTERPRISE
POSTGRES_CPU=1
POSTGRES_MEMORY_MB=3840
POSTGRES_STORAGE_GB=20
APP_SERVICE_ACCOUNT_NAME=cb-frozen-runner-mini
MIGRATION_SERVICE_ACCOUNT_NAME=cb-frozen-runner-migration
DEPLOY_SERVICE_ACCOUNT_NAME=cb-frozen-runner-deploy
EOF
      case "${variable}" in
        APP_SERVICE_ACCOUNT_NAME) printf 'APP_SERVICE_ACCOUNT_NAME=%s\n' "${value}" >>"${temp_dir}/module-env.sh" ;;
        MIGRATION_SERVICE_ACCOUNT_NAME) printf 'MIGRATION_SERVICE_ACCOUNT_NAME=%s\n' "${value}" >>"${temp_dir}/module-env.sh" ;;
        DEPLOY_SERVICE_ACCOUNT_NAME) printf 'DEPLOY_SERVICE_ACCOUNT_NAME=%s\n' "${value}" >>"${temp_dir}/module-env.sh" ;;
      esac
      if PATH="${temp_dir}:${PATH}" GLOBAL_ENV_FILE="${temp_dir}/global-env.sh" \
        MODULE_ENV_FILE="${temp_dir}/module-env.sh" \
        bash "${ROOT_DIR}/02_main-app/scripts/21_run-production-deploy.sh" v1.2.3; then
        printf 'Expected invalid %s=%s to fail\n' "${variable}" "${value}" >&2
        return 1
      fi
    done <<'EOF'
cb-frozen-runner-mini@echox-project.iam.gserviceaccount.com
cb-frozen-runner-mini.echox-project
cb-frozen-runner-mini/slash
bad_name
cb-frozen-runner-mini_bad
EOF
  done
  [[ ! -s "${log}" ]]
}

test_role_lifecycle_arguments() {
  local temp_dir log
  temp_dir="$(mktemp -d)"
  log="${temp_dir}/gcloud.log"
  trap 'rm -rf "$temp_dir"' RETURN
  cat >"${temp_dir}/gcloud" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"${log}"
if [[ "\$1 \$2 \$3" == "iam roles describe" && -z "\${ROLE_EXISTS:-}" ]]; then exit 1; fi
EOF
  chmod +x "${temp_dir}/gcloud"
  PATH="${temp_dir}:${PATH}" bash "${ROOT_DIR}/02_main-app/scripts/01_setup-exec-iam-account-role.sh"
  create_permissions="$(grep -F 'iam roles create MainAppProvisioningOperator' "${log}")"
  ! grep -F -- 'artifactregistry.repositories.getIamPolicy' <<<"${create_permissions}"
  ! grep -F -- 'artifactregistry.repositories.setIamPolicy' <<<"${create_permissions}"
  ROLE_EXISTS=1 PATH="${temp_dir}:${PATH}" bash "${ROOT_DIR}/02_main-app/scripts/01_setup-exec-iam-account-role.sh"
  update_permissions="$(grep -F 'iam roles update MainAppProvisioningOperator' "${log}")"
  PATH="${temp_dir}:${PATH}" bash "${ROOT_DIR}/02_main-app/scripts/99_remove-exec-iam-account-role.sh"
  grep -F 'projects remove-iam-policy-binding echox-project --member=user:cloud.chen@getoken.io --role=projects/echox-project/roles/MainAppProvisioningOperator' "${log}"
  [[ "${create_permissions#*--permissions=}" == "${update_permissions#*--permissions=}" ]]
  grep -F 'projects add-iam-policy-binding echox-project --member=user:cloud.chen@getoken.io --role=projects/echox-project/roles/MainAppProvisioningOperator' "${log}"
  ! grep -Eiq '(^|[[:space:]])password=|--password|private[_-]?key|\.json($|[[:space:]])|BEGIN .*PRIVATE KEY' "${log}"
}

test_run_rejects_invalid_tag_before_gcloud() {
  local temp_dir log
  temp_dir="$(mktemp -d)"
  log="${temp_dir}/gcloud.log"
  trap 'rm -rf "$temp_dir"' RETURN
  cat >"${temp_dir}/gcloud" <<EOF
#!/usr/bin/env bash
printf 'gcloud called\n' >>"${log}"
exit 99
EOF
  chmod +x "${temp_dir}/gcloud"
  if PATH="${temp_dir}:${PATH}" bash "${ROOT_DIR}/02_main-app/scripts/21_run-production-deploy.sh" 'v1;echo pwned'; then
    return 1
  fi
  [[ ! -s "${log}" ]]
}

test_run_rejects_delimiter_in_substitution_before_gcloud() {
  local temp_dir log
  temp_dir="$(mktemp -d)"
  log="${temp_dir}/gcloud.log"
  trap 'rm -rf "$temp_dir"' RETURN
  cat >"${temp_dir}/module-env.sh" <<'EOF'
CLOUD_BUILD_SOURCE_BRANCH=main
DEPLOY_SMOKE_TEST_URL=
APP_SECRET_MAPPING=APP_INTERNAL_ADMIN_PASSWORD=secret:latest
MIGRATION_SECRET_MAPPING=APP_DATABASE_URL=migration:latest
APP_RUNTIME_ENV_VARS=APP_INTERNAL_ADMIN_USERNAME=username
MIGRATION_RUNTIME_ENV_VARS=
APP_SERVICE_ACCOUNT_NAME=cb-frozen-runner-mini
MIGRATION_SERVICE_ACCOUNT_NAME=cb-frozen-runner-migration
DEPLOY_SERVICE_ACCOUNT_NAME=cb-frozen-runner-deploy
APP_VPC_ARGS='--network=frozen-runner-vpc;touch'
MIGRATION_VPC_ARGS='--network=frozen-runner-vpc --subnet=frozen-runner-main-app-subnet --vpc-egress=all-traffic'
EOF
  cat >"${temp_dir}/global-env.sh" <<'EOF'
PROJECT_NAME=frozen-runner
GOOGLE_PROJECT_ID=echox-project
GOOGLE_PROJECT_REGION=asia-east1
EXEC_IAM_ACCOUNT=cloud.chen@getoken.io
EOF
  cat >"${temp_dir}/gcloud" <<EOF
#!/usr/bin/env bash
printf 'gcloud called\n' >>"${log}"
exit 99
EOF
  chmod +x "${temp_dir}/gcloud"
  if PATH="${temp_dir}:${PATH}" GLOBAL_ENV_FILE="${temp_dir}/global-env.sh" \
    MODULE_ENV_FILE="${temp_dir}/module-env.sh" \
    bash "${ROOT_DIR}/02_main-app/scripts/21_run-production-deploy.sh" v1.2.3; then
    return 1
  fi
  [[ ! -s "${log}" ]]
}

test_run_rejects_invalid_secret_overrides_before_gcloud() {
  local temp_dir log override
  temp_dir="$(mktemp -d)"
  log="${temp_dir}/gcloud.log"
  trap 'rm -rf "${temp_dir}"' RETURN
  cat >"${temp_dir}/gcloud" <<EOF
#!/usr/bin/env bash
printf 'gcloud called\n' >>"${log}"
exit 99
EOF
  chmod +x "${temp_dir}/gcloud"

  for override in \
    '--_APP_SECRET_MAPPING=APP_INTERNAL_ADMIN_PASSWORD=literal' \
    '--_APP_SECRET_MAPPING=NOT_ALLOWED=secret:latest' \
    '--_APP_SECRET_MAPPING=APP_INTERNAL_ADMIN_PASSWORD=secret:latest,' \
    $'--_APP_SECRET_MAPPING=APP_INTERNAL_ADMIN_PASSWORD=secret:latest\nAPP_DATABASE_URL=db:latest' \
    '--_APP_SECRET_MAPPING=APP_INTERNAL_ADMIN_PASSWORD=secret:latest;touch' \
    '--_MIGRATION_SECRET_MAPPING=APP_INTERNAL_ADMIN_PASSWORD=db:latest'; do
      if PATH="${temp_dir}:${PATH}" bash "${ROOT_DIR}/02_main-app/scripts/21_run-production-deploy.sh" \
      v1.2.3 "${override}"; then
      printf 'Expected invalid secret override to fail: %q\n' "${override}" >&2
      return 1
    fi
  done
  [[ ! -s "${log}" ]]
}

test_run_rejects_runtime_env_delimiters_before_gcloud() {
  local temp_dir log override
  temp_dir="$(mktemp -d)"
  log="${temp_dir}/gcloud.log"
  trap 'rm -rf "${temp_dir}"' RETURN
  cat >"${temp_dir}/gcloud" <<EOF
#!/usr/bin/env bash
printf 'gcloud called\n' >>"${log}"
exit 99
EOF
  chmod +x "${temp_dir}/gcloud"

  for override in '--_APP_RUNTIME_ENV_VARS=APP_PUBLIC_BASE_URL=https://example.invalid;touch' $'--_MIGRATION_RUNTIME_ENV_VARS=APP_DATABASE_URL=db\n'; do
    if PATH="${temp_dir}:${PATH}" bash "${ROOT_DIR}/02_main-app/scripts/21_run-production-deploy.sh" \
      v1.2.3 "${override}"; then
      printf 'Expected invalid runtime env override to fail: %q\n' "${override}" >&2
      return 1
    fi
  done
  [[ ! -s "${log}" ]]
}

test_trigger_drift_fails_without_create() {
  local temp_dir log
  temp_dir="$(mktemp -d)"
  log="${temp_dir}/gcloud.log"
  trap 'rm -rf "$temp_dir"' RETURN
  cat >"${temp_dir}/gcloud" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"${log}"
if [[ "\$1 \$2 \$3" == "builds triggers describe" ]]; then
  case "\$*" in
    *"--format=value(repositoryEventConfig.repository)"*) printf 'drift-repository\n' ;;
    *"--format=value(repositoryEventConfig.push.branch)"*) printf 'main\n' ;;
    *"--format=value(filename)"*) printf 'cicd/prod/cloudbuild-deploy.yaml\n' ;;
     *"--format=value(serviceAccount)"*) printf 'drift-account\n' ;;
     *"--format=value(substitutions._REGION)"*) printf 'asia-east1\n' ;;
    *) printf 'frozen-runner-production-deploy-trigger\n' ;;
  esac
  exit 0
fi
printf 'unexpected gcloud command\n' >&2
exit 99
EOF
  chmod +x "${temp_dir}/gcloud"
  if PATH="${temp_dir}:${PATH}" bash "${ROOT_DIR}/02_main-app/scripts/20_create-production-trigger.sh"; then
    return 1
  fi
  ! grep -F 'builds triggers create' "${log}"
}

test_deploy_order_and_substitution_delimiter() {
  local temp_dir log
  temp_dir="$(mktemp -d)"
  log="${temp_dir}/gcloud.log"
  trap 'rm -rf "$temp_dir"' RETURN
  cat >"${temp_dir}/gcloud" <<EOF
#!/usr/bin/env bash
printf '<%s> ' "\$@" >>"${log}"
printf '\n' >>"${log}"
exit 0
EOF
  chmod +x "${temp_dir}/gcloud"
  PATH="${temp_dir}:${PATH}" bash "${ROOT_DIR}/02_main-app/scripts/21_run-production-deploy.sh" v1.2.3
  run_lines="$(grep -n '<builds> <triggers> <run>' "${log}")"
  [[ -n "${run_lines}" ]]
  grep -F -- '<--region=asia-east1>' "${log}"
  grep -F -- '<--project=echox-project>' "${log}"
  grep -F -- '<--branch=master>' "${log}"
  grep -F -- '<--substitutions=^;^_IMAGE_TAG=v1.2.3;_REGION=asia-east1' "${log}"
  grep -F -- ';_APP_SECRET_MAPPING=APP_INTERNAL_ADMIN_PASSWORD=frozen-runner-app-internal-admin-password:latest' "${log}"
  grep -F -- ';_MIGRATION_SECRET_MAPPING=APP_DATABASE_URL=frozen-runner-migration-database-url:latest;' "${log}"
  grep -F -- ';_APP_RUNTIME_ENV_VARS=NEXT_PUBLIC_APP_DEFAULT_LOCALE=zh-TW' "${log}"
  grep -F -- ';_MIGRATION_RUNTIME_ENV_VARS=' "${log}"
}

test_service_account_contract() {
  local yaml
  yaml="/Users/leadbest/Documents/Work/frozen-runner/cicd/prod/cloudbuild-deploy.yaml"
  grep -F 'serviceAccount: projects/${PROJECT_ID}/serviceAccounts/${_DEPLOYER_SERVICE_ACCOUNT}@${PROJECT_ID}.iam.gserviceaccount.com' "${yaml}"
  grep -F 'migration_service_account="${_MIGRATOR_SERVICE_ACCOUNT}@${PROJECT_ID}.iam.gserviceaccount.com"' "${yaml}"
  grep -F 'app_service_account="${_APP_SERVICE_ACCOUNT}@${PROJECT_ID}.iam.gserviceaccount.com"' "${yaml}"
  ! grep -E '(_DEPLOYER_SERVICE_ACCOUNT|_APP_SERVICE_ACCOUNT|_MIGRATOR_SERVICE_ACCOUNT).*\.iam\.gserviceaccount\.com.*\.iam\.gserviceaccount\.com' "${yaml}"
  ! grep -E 'serviceAccount:.*frozen-runner|docker\.pkg\.dev/frozen-runner' "${yaml}"
}

test_trigger_substitution_contract() {
  local temp_dir log
  temp_dir="$(mktemp -d)"
  log="${temp_dir}/gcloud.log"
  trap 'rm -rf "${temp_dir}"' RETURN
  cat >"${temp_dir}/gcloud" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"${log}"
if [[ "\$1 \$2 \$3" == "builds triggers describe" ]]; then
  exit 1
fi
exit 0
EOF
  chmod +x "${temp_dir}/gcloud"
  PATH="${temp_dir}:${PATH}" bash "${ROOT_DIR}/02_main-app/scripts/20_create-production-trigger.sh"
  grep -F '_DEPLOYER_SERVICE_ACCOUNT=cb-frozen-runner-deploy' "${log}"
  grep -F '_APP_SERVICE_ACCOUNT=cb-frozen-runner-mini' "${log}"
  grep -F '_MIGRATOR_SERVICE_ACCOUNT=cb-frozen-runner-migration' "${log}"
  ! grep -E 'iam\.gserviceaccount\.com.*iam\.gserviceaccount\.com' "${log}"
}

test_trigger_does_not_load_main_app_mappings() {
  ! grep -F '02_main-app/scripts/env/env.sh' "${ROOT_DIR}/02_main-app/scripts/20_create-production-trigger.sh"
  grep -F 'APP_RUNTIME_ENV_VARS' "${ROOT_DIR}/02_main-app/scripts/env/env.sh"
}

test_deploy_yaml_migrates_before_app() {
  local yaml migration_line app_line
  yaml="/Users/leadbest/Documents/Work/frozen-runner/cicd/prod/cloudbuild-deploy.yaml"
  migration_line="$(grep -n 'gcloud run jobs deploy' "${yaml}" | cut -d: -f1)"
  app_line="$(grep -n 'gcloud run deploy' "${yaml}" | cut -d: -f1)"
  [[ -n "${migration_line}" && -n "${app_line}" && ${migration_line} -lt ${app_line} ]]
  grep -F 'gcloud run jobs execute' "${yaml}"
}

test_deploy_yaml_resource_and_load_balancer_contract() {
  local yaml
  yaml="/Users/leadbest/Documents/Work/frozen-runner/cicd/prod/cloudbuild-deploy.yaml"
  for substitution in _APP_LOAD_BALANCER_URL _APP_MIN_INSTANCE _APP_MAX_INSTANCE _APP_CPU \
    _APP_MEMORY _APP_TIMEOUT _APP_CONCURRENCY; do
    grep -F "  ${substitution}: \"\"" "${yaml}"
  done
  grep -F 'app_ingress_args=(--default-url --ingress=all)' "${yaml}"
  grep -F 'app_ingress_args=(--no-default-url --ingress=internal-and-cloud-load-balancing)' "${yaml}"
  for flag in min max cpu memory timeout concurrency; do
    grep -F "app_resource_args+=(--${flag}" "${yaml}"
  done
  grep -F 'curl --fail --silent --show-error --max-time 15 "${_APP_LOAD_BALANCER_URL}"' "${yaml}"
  ! grep -F 'APP_LOAD_BALANCER_URL' "${ROOT_DIR}/02_main-app/scripts/21_run-production-deploy.sh"
  ! grep -F 'APP_LOAD_BALANCER_URL' "${ROOT_DIR}/02_main-app/scripts/20_create-production-trigger.sh"
}

test_deploy_yaml_settings_are_independent() {
  local yaml
  yaml="/Users/leadbest/Documents/Work/frozen-runner/cicd/prod/cloudbuild-deploy.yaml"
  for setting in MIN_INSTANCE MAX_INSTANCE CPU MEMORY TIMEOUT CONCURRENCY; do
    grep -F "\${_APP_${setting}}" "${yaml}"
  done
  grep -F '[[ -z "${_APP_MIN_INSTANCE}" ]] || app_resource_args+=(--min' "${yaml}"
  grep -F '[[ -z "${_APP_MAX_INSTANCE}" ]] || app_resource_args+=(--max' "${yaml}"
}

test_verify_does_not_smoke_without_explicit_url() {
  local temp_dir log
  temp_dir="$(mktemp -d)"
  log="${temp_dir}/gcloud.log"
  trap 'rm -rf "$temp_dir"' RETURN
  cat >"${temp_dir}/gcloud" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"${log}"
if [[ "\$1 \$2 \$3 \$4" == "run jobs executions list" ]]; then
  printf 'frozen-runner-db-migration-00001\n'
fi
exit 0
EOF
  chmod +x "${temp_dir}/gcloud"
  PATH="${temp_dir}:${PATH}" bash "${ROOT_DIR}/02_main-app/scripts/22_verify-deployment.sh" v1.2.3
  ! grep -F 'curl ' "${log}"
  ! grep -F 'password\|private' "${log}"
}

test_invalid_env_fails_before_gcloud
test_valid_env_loads
test_valid_env_can_be_sourced
test_main_app_minimum_instance_is_one
test_service_account_ids_reject_non_bare_before_gcloud
test_role_lifecycle_arguments
test_run_rejects_invalid_tag_before_gcloud
test_run_rejects_delimiter_in_substitution_before_gcloud
test_run_rejects_invalid_secret_overrides_before_gcloud
test_run_rejects_runtime_env_delimiters_before_gcloud
test_trigger_drift_fails_without_create
test_deploy_order_and_substitution_delimiter
test_service_account_contract
test_trigger_substitution_contract
test_trigger_does_not_load_main_app_mappings
test_deploy_yaml_migrates_before_app
test_deploy_yaml_resource_and_load_balancer_contract
test_deploy_yaml_settings_are_independent
test_verify_does_not_smoke_without_explicit_url
printf 'cloudbuild deploy scripts tests passed\n'
