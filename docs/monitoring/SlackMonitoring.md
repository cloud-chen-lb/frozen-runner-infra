# 用自建 Slack App 設定共用告警

> Beta 的 Slack App、Token 與收件方式跟本頁相同。指令改走 [Beta 共用通知](../../beta/01_share-resources/README.md)，不要執行本頁沒有 `beta/` 的正式站路徑。Beta 沒有 `02_enable-apis.sh`。

Main App 與所有商戶 Co-Signer 共用一個 Slack 頻道。首次佈建時，使用**自建 Slack App 的 Bot User OAuth Token** 建立 Cloud Monitoring 原生 `slack` 通知管道。不需要安裝或授權 Google Cloud Monitoring 的 Slack App，也不需要 Incoming Webhook 或轉送函式。Slack 與 Telegram 仍是獨立的通知路徑。

> 監控目前只做過離線測試。進行正式環境的 Slack 授權、建立通知管道或部署前，請先取得明確的操作授權。

## 1. 建立 Slack App 並取得 Token

由獲授權的人在告警頻道所在的工作區建立**自建 Slack App**。用下面的 manifest，不要手選功能，也不要安裝 Google Cloud Monitoring 的 Slack App。同一個工作區只建一次；Beta 若使用同一工作區，沿用這個 App。Token 不要貼到工單、聊天、設定檔或版本控制；執行 `06` 時才在隱藏提示輸入。

1. 用該工作區的帳號開啟 [建立 Slack App](https://api.slack.com/apps?new_app=1)，選 **From a manifest**。
2. 選目標工作區。切到 **JSON**，貼上這份內容後建立。格式見 [Slack App manifest](https://docs.slack.dev/reference/app-manifest)。Bot scope 只保留 [Google 官方範例](https://cloud.google.com/monitoring/alerts/using-channels-api#example-create-a-slack-notification-channel)要求的 `chat:write` 與 `chat:write.public`，沒有 User Token Scope，也沒有 Incoming Webhook。

   ```json
   {
     "display_information": {
       "name": "frozen-runner-alerts",
       "description": "Send frozen-runner Cloud Monitoring alerts to Slack."
     },
     "features": {
       "bot_user": {
         "display_name": "frozen-runner-alerts",
         "always_online": false
       }
     },
     "oauth_config": {
       "scopes": {
         "bot": [
           "chat:write",
           "chat:write.public"
         ]
       }
     },
     "settings": {
       "org_deploy_enabled": false,
       "socket_mode_enabled": false,
       "token_rotation_enabled": false,
       "incoming_webhooks": {
         "incoming_webhooks_enabled": false
       }
     }
   }
   ```

3. 建立後到 **Install App**，選 **Install to Workspace**，由工作區管理員依公司流程選 **Allow**。之後若改了 manifest 的權限，必須重新安裝，否則 Token 不會帶上新權限。
4. 在 **OAuth & Permissions** 的 **OAuth Tokens** 複製 **Bot User OAuth Token**。必須是 `xoxb-` 開頭。不要用 App-Level Token（`xapp-`）、Signing Secret，也不要用 User OAuth Token（`xoxp-`）。
5. 記下不含 `#` 的頻道名稱，不要貼頻道網址。私人頻道要在頻道內執行 `/invite @frozen-runner-alerts`，確認加入的是這個 Bot。公開頻道即使有 `chat:write.public`，仍建議邀請。Bot 已加入頻道不代表 Cloud Monitoring 已能發送。

## 2. 用自建 App 建立 Cloud Monitoring 通知管道

準備 `gcloud`（使用 `beta` 指令）與 `jq`。確認目標專案已啟用 Cloud Monitoring、Cloud Logging 等必要 API；依[共用資源流程](../../01_share-resources/README.md#網路資源)，API 啟用後由具備自訂角色建立／更新及專案 IAM 綁定權限的授權管理員執行 `01_share-resources/scripts/01_setup-exec-iam-account-role.sh`，更新並綁定 `EXEC_IAM_ACCOUNT` 的 `ShareResourcesProvisioningOperator`。即使曾執行舊版腳本也須更新。管理員與執行 `06`、`07` 的帳號可以不同；請確認實際操作者的有效權限，不需授予一般 IAM 管理權限。將目標頻道名稱填入 `01_share-resources/scripts/env/env.sh` 的 `MONITORING_SLACK_CHANNEL_NAME`，首次建立時 `MONITORING_SLACK_CHANNEL` 留空。於可信任、未錄製或監看的互動式終端執行：

```bash
bash 01_share-resources/scripts/06_setup-slack-monitoring.sh
```

腳本先唯讀檢查既有 Slack 管道；同名或同頻道時停止，不覆寫。確認後以隱藏提示讀取 Bot Token，透過 stdin 傳送，不放入參數或設定檔。不要貼出 Token 或啟用 HTTP 除錯紀錄。建立失敗或結果無效時先人工唯讀確認現況，不要直接重跑。

## 3. 測試通知並回填管道名稱

先取得建立及清理測試資源的授權，請管理員核對目標專案中的有效 IAM 權限：

- `resourcemanager.projects.get`：查證專案編號。
- `monitoring.notificationChannels.list`：查詢既有通知管道。
- `monitoring.alertPolicies.create`、`monitoring.alertPolicies.delete`：建立及清理臨時政策。
- `monitoring.alertPolicies.list`：結果不明時唯讀診斷政策。
- `monitoring.timeSeries.list`：唯讀查詢指標時間序列。
- `serviceusage.services.use`：使用目標專案作為 API 用量專案。

以上不是授權指令，也不保證適用所有組織限制。參考 [時間序列清單 API](https://cloud.google.com/monitoring/api/ref_v3/rest/v3/projects.timeSeries/list)、[管道清單 API](https://cloud.google.com/monitoring/api/ref_v3/rest/v3/projects.notificationChannels/list) 與 [政策刪除 API](https://cloud.google.com/monitoring/api/ref_v3/rest/v3/projects.alertPolicies/delete)。

準備 `gcloud`、`curl`、`jq` 與系統工具 `od`、`tr`、`date`，在互動終端執行：

```bash
bash 01_share-resources/scripts/07_test-slack-monitoring.sh
```

腳本唯讀核對專案編號，依頻道名稱與 `${PROJECT_NAME}-slack` 尋找唯一已啟用管道；已填 `MONITORING_SLACK_CHANNEL` 時也會核對一致性。接著唯讀查詢目標專案最近 20 分鐘 Cloud SQL 的 `logging.googleapis.com/log_entry_count` 指標；沒有正值或查詢失敗時不建立政策。確認後只建立綁定該管道的臨時指標告警政策，不寫入測試日誌。政策採用五分鐘加總、門檻大於零及持續一分鐘，通知註明這是收件測試，不代表服務故障。

指標評估及通知可能延遲；等待指定頻道收到本次政策名稱的通知，再輸入 `received`。若尚未收到，請保持提示開啟、讓臨時政策繼續存在，並使用印出的完整政策識別碼進行唯讀查核；按 Enter 會結束並清理政策。只有確認收件且政策刪除成功才顯示通過。

臨時政策會在結束或中斷時盡力清理；若建立結果不明、識別碼無法核對，或刪除失敗，依輸出的唯一政策名稱先唯讀查核並依授權流程處理，不要直接重跑。此測試不依賴既有健康檢查或服務告警政策；不要重跑 `06`。

只看到管道建立成功，或直接用 Slack API 發文成功，都不算通過本節測試。

使用 `07` 通過後輸出的完整資源名稱，將它手動填入 [`01_share-resources/scripts/env/env.sh`](../../01_share-resources/scripts/env/env.sh)：

```bash
# 範例：請換成查詢回傳的完整名稱
MONITORING_SLACK_CHANNEL="projects/example-project/notificationChannels/1234567890"
```

若 `NAME` 中使用的是同一專案的數字編號，直接照貼即可。這個值只是 **Google Cloud 資源名稱**，不是 Slack 的 `#頻道名稱`、Slack 頻道 ID、token 或 webhook URL。所有商戶共用這一筆設定，不用在各商戶設定檔重填。不要將 Slack 憑證寫入本專案的設定或版本控制，排錯時也不要印出完整的通知管道物件。

收到測試訊息，只代表 Google Cloud 能發訊息到 Slack，**不代表服務告警已啟用**。回到 [01 共用通知流程](../../01_share-resources/README.md#首次共用通知) 完成 Telegram 與後續服務監控；實際告警通知另須核准後驗證。

## 既有告警政策遷移至雙管道

**首次部署跳過本節。** 這只適用於已存在、且僅綁定 Slack 管道的 Co-Signer 政策，不是更換 Slack 管道的指令。先確認既有共用管道及有效 IAM；`05` 僅限獲准首次建立，不用於既有資源更新。將完整管道資源名稱填入 `MONITORING_TELEGRAM_CHANNEL`，並完成共用 `11`。保留既有 `MONITORING_SLACK_CHANNEL`。一般重跑遇到僅有 Slack 的政策會停止，不會自動遷移。

取得明確部署授權後，在核准時段由**一位操作者**執行以下指令，將 `MERCHANT_SLUG` 換成實際商戶 slug；同一政策不可同時由其他人或 Console 修改，避免並行覆寫：

```bash
bash 03_co-signer/scripts/12_setup-merchant-monitoring.sh MERCHANT_SLUG --migrate-telegram
```

遷移只接受其餘設定相符的既有政策，僅更新通知管道並讀回驗證，不建立其他資源。失敗時先人工確認政策現況，勿假設更新已回滾；如有設定漂移或其他管道，先依核准流程處理。

官方參考：[Google Cloud：使用 Slack App 建立通知管道](https://cloud.google.com/monitoring/alerts/using-channels-api#example-create-a-slack-notification-channel)。
