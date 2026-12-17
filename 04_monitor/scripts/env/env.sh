#!/usr/bin/env bash
# 正式環境 專用的非機密人工交接欄位；不得填入權杖或 Secret 內容。
# 兩個應用程式共用通知設定。
# 沒有預設收件處；部署 Telegram 通知時填實際目的地。
TELEGRAM_CHAT_ID=""
# 核准的 正式環境 Slack 頻道名稱及 Telegram chat 識別碼。
# 沒有預設收件處；部署 Slack 通知時填含開頭 # 的頻道名稱，例如 '#production-alerts'。
MONITORING_SLACK_CHANNEL_NAME="#frozen-runner-alerts"
# 預設名稱：${PROJECT_NAME}-alert-topic-telegram
MONITORING_TELEGRAM_TOPIC=""
# 預設名稱：${PROJECT_NAME}-alert-channel-telegram
MONITORING_TELEGRAM_CHANNEL_DISPLAY_NAME=""
# 預設名稱：${PROJECT_NAME}-alert-channel-slack
MONITORING_SLACK_CHANNEL_DISPLAY_NAME=""
# 預設名稱：${PROJECT_NAME}-main-app-health-failure
MONITORING_MAIN_APP_POLICY_NAME=""
MAIN_APP_MONITORING_URL=""
