#!/usr/bin/env bash
set +x +v +a
trap - DEBUG
unset SSLKEYLOGFILE token
set -o pipefail

if [[ ! -t 0 ]] || ! { : </dev/tty; } 2>/dev/null; then
  printf '請在互動式終端機執行此腳本。\n' >&2
  exit 1
fi

if ! IFS= read -r -s -p 'Bot Token: ' token </dev/tty; then
  printf '\n無法讀取 Token。\n' >&2
  exit 1
fi
printf '\n' >&2
if [[ ! "$token" =~ ^[0-9]+:[A-Za-z0-9_-]+$ ]]; then
  unset token
  printf 'Token 格式不符。\n' >&2
  exit 1
fi

if ! response="$(printf 'url = "https://api.telegram.org/bot%s/getUpdates"\n' "$token" |
  command curl --disable --noproxy '*' --silent --fail --max-time 15 --config - 2>/dev/null)"; then
  unset token
  printf '查詢失敗；請確認連線、Token，以及是否已有 webhook 或其他程式接收更新。\n' >&2
  exit 1
fi
unset token
if ! ids="$(printf '%s' "$response" | jq -er 'select(.ok == true and (.result | type == "array")) | [.result[] | (.message.chat // .my_chat_member.chat) | select(.type == "group" or .type == "supergroup") | .id] | unique | .[]' 2>/dev/null)"; then
  if printf '%s' "$response" | jq -e '.ok == true and (.result | type == "array")' >/dev/null 2>&1; then
    printf '沒有群組更新；請先在目標群組送出指令。\n' >&2
  else
    printf '查詢失敗；請確認連線及 Bot 設定。\n' >&2
  fi
  exit 1
fi
printf '%s\n' "$ids"
