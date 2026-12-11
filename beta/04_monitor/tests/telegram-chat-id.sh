#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
python3 "$(dirname "$0")/telegram-chat-id.py" "$root/scripts/05_get-telegram-chat-id.sh"
