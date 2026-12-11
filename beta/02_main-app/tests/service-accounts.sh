#!/usr/bin/env bash
# 確認 17 會授予兩個 runtime 帳戶 Cloud SQL Client，且不授予 deploy 帳戶。
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT
mkdir -p "$TEMP_DIR/bin"
cat > "$TEMP_DIR/bin/gcloud" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GCLOUD_CALLS"
exit 0
EOF
chmod +x "$TEMP_DIR/bin/gcloud"
export GCLOUD_CALLS="$TEMP_DIR/calls" PATH="$TEMP_DIR/bin:$PATH"

bash "$ROOT/beta/02_main-app/scripts/17_setup-service-accounts.sh"

for account in cb-frozen-runner-mini cb-frozen-runner-migration; do
  grep -q -F "projects add-iam-policy-binding echox-beta --member=serviceAccount:${account}@echox-beta.iam.gserviceaccount.com --role=roles/cloudsql.client --condition=None" "$GCLOUD_CALLS"
done
if grep -q -F 'serviceAccount:cb-frozen-runner-deploy@echox-beta.iam.gserviceaccount.com --role=roles/cloudsql.client' "$GCLOUD_CALLS"; then
  printf '%s\n' 'deploy 帳戶不應取得 Cloud SQL Client' >&2
  exit 1
fi
printf '%s\n' 'Beta service account Cloud SQL Client 測試通過'
