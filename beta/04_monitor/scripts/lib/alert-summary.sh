#!/usr/bin/env bash

alert_summary() {
  local helper_dir
  helper_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
  node -e 'const { formatAlertSummary } = require(process.argv[1]); process.stdout.write(formatAlertSummary({isMainApp: process.argv[2] === "main-app", merchant: process.argv[3]}));' \
    "$helper_dir/../../../../cloud-run-functions/telegram-notifier/notifier.js" "$1" "${2:-}"
}
