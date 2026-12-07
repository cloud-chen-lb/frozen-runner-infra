#!/usr/bin/env bash
# 移除共用通知執行角色對執行帳戶的專案授權，不刪除角色或其他資源。
set -euo pipefail
[[ $# == 0 ]] || { printf '此入口不接受參數\n' >&2; exit 2; }
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/00_env.sh"
source "${SCRIPT_DIR}/../../global-env/exec-role.sh"
beta_exec_identity share_builder
beta_verify_exec_account
beta_revoke_exec_role
