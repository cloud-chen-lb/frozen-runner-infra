# 共用資源腳本

從專案根目錄執行，先取得操作授權。確認 `global-env/env.sh` 的 `PROJECT_NAME`、`GOOGLE_PROJECT_ID`、`GOOGLE_PROJECT_REGION`、`EXEC_IAM_ACCOUNT` 與 `01_share-resources/scripts/env/env.sh` 的 `PRIVATE_SERVICES_RANGE_CIDR` 及資源名稱。專案 ID 是實際目標；名稱僅用於資源命名。設定檔不放秘密值。

## 腳本一覽

| 腳本（位於 `scripts/`） | 作用 |
| --- | --- |
| `00_env.sh` | 載入設定供其他腳本使用，不單獨執行。 |
| `01_setup-exec-iam-account-role.sh` | 設定執行者共用資源佈建角色，包含 Slack 06/07 權限。 |
| `02_enable-apis.sh` | 啟用共用 API；須授權全部專案層級變更。 |
| `03_create-vpc.sh` | 建立或檢查共用 VPC。 |
| `04_create-private-services-access.sh` | 建立或檢查 Private Services Access。 |
| `05_setup-telegram-monitoring.sh` | 首次建立共用 Telegram 通知資源。 |
| `06_setup-slack-monitoring.sh` | 首次建立共用 Slack 通知管道。 |
| `07_test-slack-monitoring.sh` | 互動驗證既有 Slack 管道，建立並清理臨時測試政策。 |
| `99_remove-exec-iam-account-role.sh` | 撤銷執行者角色綁定，不刪除資源。 |

## 網路資源

先由具備服務啟用權限的授權管理員執行 `02`；其管理的全部 API 都必須納入授權。API 啟用後，由具備自訂角色建立／更新及專案 IAM 綁定權限的管理員執行 `01`，將角色授予 `EXEC_IAM_ACCOUNT`。管理員與執行者可以是不同帳號；不要為此授予執行者一般 IAM 管理權限。

```bash
bash 01_share-resources/scripts/02_enable-apis.sh
bash 01_share-resources/scripts/01_setup-exec-iam-account-role.sh
bash 01_share-resources/scripts/03_create-vpc.sh
bash 01_share-resources/scripts/04_create-private-services-access.sh
```

主服務 subnet 與 NAT 依 [主服務流程](../02_main-app/README.md) 設定；資源漂移時停止處理。

## 首次共用通知

確認是獲准的首次建立，再依序執行：

1. 若尚未依「網路資源」執行 `02_enable-apis.sh`，先確認授權涵蓋該腳本管理的全部專案層級 API 變更，再執行。已完成則跳過。

   ```bash
   bash 01_share-resources/scripts/02_enable-apis.sh
   ```

2. API 啟用後，由具備自訂角色及專案 IAM 綁定管理權限的授權管理員執行 `01_setup-exec-iam-account-role.sh`，更新並綁定 `EXEC_IAM_ACCOUNT` 的角色；即使先前已執行過舊版 `01` 也須更新。Slack App 設定可參考 [Slack 手冊第 1 節](../docs/monitoring/SlackMonitoring.md#1-建立-slack-app-並取得-token)，不要執行該手冊的 Beta 指令。由執行者將 `MONITORING_SLACK_CHANNEL_NAME` 填為含開頭 `#` 的實際頻道名稱，例如 `MONITORING_SLACK_CHANNEL_NAME='#ops-alerts'`，再以 `bash 01_share-resources/scripts/06_setup-slack-monitoring.sh` 首次建立管道。取得測試授權及必要權限後，執行 `bash 01_share-resources/scripts/07_test-slack-monitoring.sh`，確認 Slack 收件及臨時政策清理成功，再將輸出的完整管道資源名稱填入 `scripts/env/env.sh` 的 `MONITORING_SLACK_CHANNEL`。不用授權 Google Cloud Monitoring 的 Slack App；不要把 Bot Token 填入設定檔。管道已建立時不要重跑 `06`。
3. 依 [Telegram 手冊](../docs/monitoring/TelegramMonitoring.md) 完成 Bot、Secret 固定版本及有效 IAM 預檢。設定 `scripts/env/env.sh` 的 `MONITORING_TELEGRAM_TOPIC`、`TELEGRAM_CHAT_ID`、`TELEGRAM_TOKEN_SECRET`、`TELEGRAM_TOKEN_SECRET_VERSION`；`MONITORING_TELEGRAM_CHANNEL` 初次留空。確認前置條件後執行：

   ```bash
   bash 01_share-resources/scripts/05_setup-telegram-monitoring.sh
   ```

4. 將 `05` 輸出的完整管道名稱回填 `MONITORING_TELEGRAM_CHANNEL`，核對管道與有效 IAM，再依 [主服務](../02_main-app/README.md#健康監控) 或 [商戶](../03_co-signer/README.md#配對後監控) 流程接上。主服務 `24` 只更新既有健康檢查與告警政策，首次建立共用通知不會補建這兩項資源。失敗時先盤點部分變更，不假設回滾。

## 既有轉送更新

既有資源先唯讀盤點；查詢失敗、權限不足或預期資源缺失時停止，不改走首次建立。接 Main App 時須設定唯一的 `MONITORING_MAIN_APP_POLICY_NAME`，並依 [人工原始碼發布](../docs/monitoring/TelegramMonitoring.md#6-已部署轉送函式的人工原始碼發布) 完成授權、維護時段及逐項關卡；不可重跑 `05` 取代發布。其他驗收邊界見 [共用監控手冊](../docs/monitoring/SharedMonitoringOperations.md)；該手冊的 Google Cloud Monitoring App 授權步驟不適用於本次自建 Slack App 首次佈建。

## 撤銷執行者權限

僅在完成需網路權限的操作後執行：

```bash
bash 01_share-resources/scripts/99_remove-exec-iam-account-role.sh
```
