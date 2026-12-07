#!/usr/bin/env bash
# Beta 專用的非機密人工交接欄位；不得填入權杖或 Secret 內容。
# 通知管道完整識別碼由建立並驗證後回填，兩個應用程式共用。
MONITORING_SLACK_CHANNEL=""
MONITORING_TELEGRAM_CHANNEL=""
MONITORING_TELEGRAM_TOPIC=""
# 核准的 Beta Slack 頻道名稱及 Telegram chat 識別碼。
MONITORING_SLACK_CHANNEL_NAME=""
TELEGRAM_CHAT_ID=""
# 既有 Beta Secret 的名稱與已啟用版本編號，不是 Secret 值。
TELEGRAM_TOKEN_SECRET=""
TELEGRAM_TOKEN_SECRET_VERSION=""
