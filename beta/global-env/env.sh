#!/usr/bin/env bash
# Beta 環境的非機密人工輸入；請依核准的專案與執行身分填寫。
# PROJECT_NAME 用於推導資源名稱，也是帳單 Label 的 key。
PROJECT_NAME="frozen-runner"
# 目標 GCP 專案 ID 與資源區域。
GOOGLE_PROJECT_ID="echox-beta"
GOOGLE_PROJECT_REGION="asia-east1"
# 核准執行佈建的登入帳戶，不是服務帳戶金鑰。
EXEC_IAM_ACCOUNT="cloud.chen@getoken.io"
# 已核准交接的 Main App HTTPS 來源網址；未交接時保持空白。
MAIN_APP_MONITORING_URL="https://frozen-runner-beta.echox.io"
