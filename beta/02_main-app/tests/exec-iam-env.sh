#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT
mkdir -p "$TEMP_DIR/bin"
cat > "$TEMP_DIR/global.sh" <<'EOF'
PROJECT_NAME=beta-test
GOOGLE_PROJECT_ID=beta-test-project
GOOGLE_PROJECT_REGION=asia-east1
EXEC_IAM_ACCOUNT=test@example.com
EOF
cat > "$TEMP_DIR/module.sh" <<'EOF'
POSTGRES_DATABASE_NAME=app
POSTGRES_APP_USER=app
POSTGRES_MIGRATION_USER=migration
EOF
cat > "$TEMP_DIR/bin/gcloud" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GCLOUD_CALLS"
EOF
chmod +x "$TEMP_DIR/bin/gcloud"
export GLOBAL_ENV_FILE="$TEMP_DIR/global.sh" MODULE_ENV_FILE="$TEMP_DIR/module.sh"
export GCLOUD_CALLS="$TEMP_DIR/calls" PATH="$TEMP_DIR/bin:$PATH"

bash "$ROOT/beta/02_main-app/scripts/01_setup-exec-iam-account-role.sh"
grep -q 'iam roles update BetaTestMainAppProvisioningOperator ' "$GCLOUD_CALLS"
grep -q 'projects add-iam-policy-binding beta-test-project --member=user:test@example.com --role=projects/beta-test-project/roles/BetaTestMainAppProvisioningOperator' "$GCLOUD_CALLS"

sed -i.bak '/POSTGRES_APP_USER=/d' "$TEMP_DIR/module.sh"
if bash "$ROOT/beta/02_main-app/scripts/00_env.sh" >"$TEMP_DIR/output" 2>&1; then
  printf '%s\n' '缺少必要資料庫使用者時應失敗' >&2
  exit 1
fi
grep -q 'POSTGRES_APP_USER is not configured' "$TEMP_DIR/output"
printf '%s\n' 'Beta IAM 環境設定測試通過'
