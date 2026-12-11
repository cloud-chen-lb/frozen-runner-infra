#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/beta/04_monitor/scripts/env" "$tmp/beta/global-env"
cp "$root/scripts/00_env.sh" "$tmp/beta/04_monitor/scripts/00_env.sh"
loader="$tmp/beta/04_monitor/scripts/00_env.sh"
settings="$root/scripts/env/env.sh"
python3 - "$settings" <<'PY'
import re, sys
text = open(sys.argv[1]).read()
names = ('MONITORING_TELEGRAM_TOPIC', 'MONITORING_SLACK_CHANNEL_NAME',
         'MONITORING_TELEGRAM_CHANNEL_DISPLAY_NAME', 'MONITORING_SLACK_CHANNEL_DISPLAY_NAME',
         'MONITORING_MAIN_APP_POLICY_NAME')
for name in names:
    assert len(re.findall(r'^' + name + r'=""$', text, re.M)) == 1, name
PY
printf 'PROJECT_NAME=sample\nGOOGLE_PROJECT_ID=sample-project\n' > "$tmp/beta/global-env/env.sh"
cat > "$tmp/beta/04_monitor/scripts/env/env.sh" <<'SETTINGS'
MONITORING_TELEGRAM_TOPIC=""
MONITORING_TELEGRAM_CHANNEL_DISPLAY_NAME=""
MONITORING_SLACK_CHANNEL_DISPLAY_NAME=""
MONITORING_MAIN_APP_POLICY_NAME=""
TELEGRAM_CHAT_ID=""
MONITORING_SLACK_CHANNEL_NAME=""
SETTINGS
bash -c 'set -eu; SCRIPT_DIR=caller; source "$1"; [[ "$SCRIPT_DIR" = caller && "$MONITORING_TELEGRAM_TOPIC" = sample-alert-topic-telegram && "$MONITORING_TELEGRAM_CHANNEL_DISPLAY_NAME" = sample-alert-channel-telegram && "$MONITORING_SLACK_CHANNEL_DISPLAY_NAME" = sample-alert-channel-slack && "$MONITORING_MAIN_APP_POLICY_NAME" = sample-main-app-health-failure && -z "$TELEGRAM_CHAT_ID$MONITORING_SLACK_CHANNEL_NAME" ]]' _ "$loader"
cat > "$tmp/beta/04_monitor/scripts/env/env.sh" <<'SETTINGS'
MONITORING_TELEGRAM_TOPIC=custom-topic
MONITORING_TELEGRAM_CHANNEL_DISPLAY_NAME=custom-telegram
MONITORING_SLACK_CHANNEL_DISPLAY_NAME=custom-slack
MONITORING_MAIN_APP_POLICY_NAME=custom-policy
TELEGRAM_CHAT_ID=fixture-chat
MONITORING_SLACK_CHANNEL_NAME=fixture-channel
SETTINGS
bash -c 'set -eu; PROJECT_NAME=already; GOOGLE_PROJECT_ID=already-project; MERCHANT_SLUG=merchant; SCRIPT_DIR=caller; source "$1" --project-loaded; [[ "$PROJECT_NAME" = already && "$GOOGLE_PROJECT_ID" = already-project && "$MERCHANT_SLUG" = merchant && "$SCRIPT_DIR" = caller && "$MONITORING_TELEGRAM_TOPIC" = custom-topic && "$MONITORING_TELEGRAM_CHANNEL_DISPLAY_NAME" = custom-telegram && "$MONITORING_SLACK_CHANNEL_DISPLAY_NAME" = custom-slack && "$MONITORING_MAIN_APP_POLICY_NAME" = custom-policy && "$TELEGRAM_CHAT_ID" = fixture-chat && "$MONITORING_SLACK_CHANNEL_NAME" = fixture-channel ]]' _ "$loader"
printf 'MONITORING_TELEGRAM_TOPIC=override-topic\n' > "$tmp/override.sh"
SHARED_MONITORING_ENV_FILE="$tmp/override.sh" bash -c 'PROJECT_NAME=existing; source "$1" --project-loaded; [[ "$MONITORING_TELEGRAM_TOPIC" = override-topic ]]' _ "$loader"
printf 'beta_validate_inputs() { :; }\n' > "$tmp/beta/global-env/validate.sh"
cp "$tmp/beta/global-env/env.sh" "$tmp/global-good.sh"
printf 'PROJECT_NAME=sample\nfalse\nprintf reached > "%s"\n' "$tmp/global-after-failure" > "$tmp/beta/global-env/env.sh"
if bash -c 'set -e; source "$1"; printf reached > "$2"' _ "$loader" "$tmp/after-loader"; then
  printf 'FAIL: 直接載入不可忽略全域設定中的失敗\n' >&2
  exit 1
fi
[[ ! -e "$tmp/global-after-failure" && ! -e "$tmp/after-loader" ]]
cp "$tmp/global-good.sh" "$tmp/beta/global-env/env.sh"
cp "$tmp/beta/04_monitor/scripts/env/env.sh" "$tmp/module-good.sh"
printf 'false\nprintf reached > "%s"\n' "$tmp/module-after-failure" > "$tmp/beta/04_monitor/scripts/env/env.sh"
for mode in normal exec-role project-loaded; do
  if bash -c 'set -e; PROJECT_NAME=already; GOOGLE_PROJECT_ID=sample-project; if [[ "$2" = normal ]]; then source "$1"; else source "$1" "--$2"; fi; printf reached > "$3"' _ "$loader" "$mode" "$tmp/after-module"; then
    printf 'FAIL: %s 模式直接載入不可忽略共用設定中的失敗\n' "$mode" >&2
    exit 1
  fi
  [[ ! -e "$tmp/module-after-failure" && ! -e "$tmp/after-module" ]]
done
cp "$tmp/module-good.sh" "$tmp/beta/04_monitor/scripts/env/env.sh"
printf 'false\nprintf reached > "%s"\n' "$tmp/validate-after-failure" > "$tmp/beta/global-env/validate.sh"
if bash -c 'set -e; source "$1" --exec-role; printf reached > "$2"' _ "$loader" "$tmp/after-validation"; then
  printf 'FAIL: 直接載入不可忽略驗證檔中的失敗\n' >&2
  exit 1
fi
[[ ! -e "$tmp/validate-after-failure" && ! -e "$tmp/after-validation" ]]
printf 'beta_validate_inputs() { :; }\n' > "$tmp/beta/global-env/validate.sh"
printf 'PROJECT_NAME=other-project\nGOOGLE_PROJECT_ID=other-project\nMONITORING_TELEGRAM_TOPIC=override-topic\n' > "$tmp/override.sh"
for mode in normal exec-role; do
  if ! SHARED_MONITORING_ENV_FILE="$tmp/override.sh" bash -c 'set -e; if [[ "$2" = normal ]]; then source "$1"; else source "$1" --exec-role; fi; [[ "$PROJECT_NAME" = sample && "$GOOGLE_PROJECT_ID" = sample-project && "$MONITORING_TELEGRAM_TOPIC" = custom-topic ]]' _ "$loader" "$mode"; then
    printf 'FAIL: %s 模式不可使用商戶監控設定覆寫\n' "$mode" >&2
    exit 1
  fi
done
printf 'return 19\n' > "$tmp/override.sh"
if SHARED_MONITORING_ENV_FILE="$tmp/override.sh" bash -c 'PROJECT_NAME=existing; if source "$1" --project-loaded; then exit 0; else exit 1; fi' _ "$loader"; then
  printf 'FAIL: 條件判斷中不可忽略設定檔載入失敗\n' >&2
  exit 1
fi
printf 'return 19\n' > "$tmp/beta/global-env/env.sh"
if bash -c 'if source "$1"; then exit 0; else exit 1; fi' _ "$loader"; then
  printf 'FAIL: 條件判斷中不可忽略全域設定載入失敗\n' >&2
  exit 1
fi
printf 'PASS: 監控設定與載入器\n'
