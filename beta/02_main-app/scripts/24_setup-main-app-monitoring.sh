#!/usr/bin/env bash
set +x +v
set -euo pipefail

if [[ $# -gt 1 ]] || [[ $# == 1 && "$1" != --apply ]]; then
  printf 'Usage: %s [--apply]\n' "$0" >&2
  exit 2
fi

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/00_env.sh"
source "${SCRIPT_DIR}/../../01_share-resources/scripts/lib/monitoring-prerequisites.sh"
source "${SCRIPT_DIR}/../../01_share-resources/scripts/lib/telegram-deploy.sh"
source "${SCRIPT_DIR}/lib/main-app-monitoring.sh"
monitoring_load_shared_settings "${SCRIPT_DIR}/../../01_share-resources/scripts/env/env.sh"
apply=false
[[ $# == 0 ]] || apply=true
main_app_monitoring "${apply}"
