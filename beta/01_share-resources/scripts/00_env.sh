#!/usr/bin/env bash
# 只讀取 Beta 全域設定及本模組非機密輸入；不操作雲端資源。
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
unset PROJECT_NAME
source "${SCRIPT_DIR}/../../global-env/env.sh"
source "${SCRIPT_DIR}/../../global-env/validate.sh"
source "${SCRIPT_DIR}/env/env.sh"
beta_validate_inputs
[[ "$GOOGLE_PROJECT_ID" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] || { printf 'GOOGLE_PROJECT_ID 格式無效\n' >&2; return 1 2>/dev/null || exit 1; }
