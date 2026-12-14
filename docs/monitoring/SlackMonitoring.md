# Beta Slack 告警操作手冊

> 本頁的設定與指令只適用 **Beta**。正式站日後會以目前的 Beta 監控流程為基準另行遷移與驗收；正式站尚未遷移，不要在正式站執行本頁指令，也不要只換專案 ID 套用。

Main App 與所有商戶 Co-Signer 共用一個 Slack 頻道。首次佈建時，使用**自建 Slack App 的 Bot User OAuth Token** 建立 Cloud Monitoring 原生 `slack` 通知管道。不需要安裝或授權 Google Cloud Monitoring 的 Slack App，也不需要 Incoming Webhook 或轉送函式。Slack 與 Telegram 仍是獨立的通知路徑。

首次設定依序完成第 0–4 節，其中 `08` 收件測試可略過。若 Beta 原本就能收到 Slack 告警、只想改文案，直接看[第 5 節](#5-更新既有-slack-告警文案)，不用重建管道或重新接線。

## 0. 準備 Beta 專案與操作權限

- 所有指令從儲存庫根目錄執行。確認 `beta/global-env/env.sh` 的 `GOOGLE_PROJECT_ID` 指向 Beta 專案，`EXEC_IAM_ACCOUNT` 為核准的操作帳戶；不要載入正式站設定。
- 準備 Bash、Google Cloud CLI（`07`、`08` 與接線腳本會用到 `gcloud beta`）、`jq` 與 `curl`。由管理員預先啟用所需 API（例如 Cloud Monitoring、Cloud Logging）；Beta 沒有通用的 API 啟用腳本。
- 只使用 Slack，不需執行 Telegram 的 `02`–`06`、`11`、`15` 或 `18`。如需建立健康檢查及政策，先依 [Beta 監控首次設定](../../beta/04_monitor/README.md#首次設定)確認 `01` 與各服務的前置作業。

## 1. 建立 Slack App 並取得 Token

由獲授權的人在 Beta 告警頻道所在的工作區建立**自建 Slack App**。用下面的 manifest，不要手選功能，也不要安裝 Google Cloud Monitoring 的 Slack App。同一個工作區已有核准使用的共用 App 時可沿用。Token 不要貼到工單、聊天、設定檔或版本控制；首次建管道時才在 `07` 的隱藏提示輸入。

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
5. 記下 Slack 顯示的頻道名稱（例如 `#beta-alerts`），不要貼頻道網址。私人頻道要在頻道內執行 `/invite @frozen-runner-alerts`，確認加入的是這個 Bot。公開頻道即使有 `chat:write.public`，仍建議邀請。Bot 已加入頻道不代表 Cloud Monitoring 已能發送。

## 2. 用自建 App 建立 Cloud Monitoring 通知管道

在 [`beta/04_monitor/scripts/env/env.sh`](../../beta/04_monitor/scripts/env/env.sh) 填入**含開頭 `#`** 的實際頻道名稱，例如 `MONITORING_SLACK_CHANNEL_NAME='#beta-alerts'`。不要填 Slack 頻道 ID、網址或 Token。

由管理員確認 `EXEC_IAM_ACCOUNT` 已有 Beta 專案讀取及 Monitoring 通知管道列出、讀取、建立權限；執行 `07` 時，目前啟用的 `gcloud` 帳戶必須是該帳戶。在可信任、未錄製或監看的互動式終端執行：

```bash
bash beta/04_monitor/scripts/07_setup-slack-monitoring.sh
```

`07` 會沿用唯一符合的既有管道，不重輸 Token；同名或同頻道的管道有多筆或設定不符時停止，不覆寫。若需首次建立，確認畫面上的專案和頻道後輸入 `y`，再依隱藏提示輸入 Bot Token。不要貼出 Token 或啟用 HTTP 除錯紀錄。建立結果不明時，先唯讀查核現況，不要直接重跑。

## 3. 選用：測試 Slack 收件

先取得建立及清理測試資源的授權，請管理員核對目標專案中的有效 IAM 權限：

- `resourcemanager.projects.get`：查證專案編號。
- `monitoring.notificationChannels.list`：查詢既有通知管道。
- `monitoring.alertPolicies.create`、`monitoring.alertPolicies.delete`：建立及清理臨時政策。
- `monitoring.timeSeries.list`：唯讀查詢指標時間序列。
- `serviceusage.services.use`：使用目標專案作為 API 用量專案。

以上不是授權指令，也不保證適用所有組織限制。參考 [時間序列清單 API](https://cloud.google.com/monitoring/api/ref_v3/rest/v3/projects.timeSeries/list)、[管道清單 API](https://cloud.google.com/monitoring/api/ref_v3/rest/v3/projects.notificationChannels/list) 與 [政策刪除 API](https://cloud.google.com/monitoring/api/ref_v3/rest/v3/projects.alertPolicies/delete)。

準備 `gcloud`、`curl`、`jq` 與系統工具 `od`、`tr`、`date`，在互動終端執行：

```bash
bash beta/04_monitor/scripts/08_test-slack-monitoring.sh
```

`08` 依頻道名稱及 `MONITORING_SLACK_CHANNEL_DISPLAY_NAME`（預設 `${PROJECT_NAME}-alert-channel-slack`）尋找唯一已啟用的 Beta 管道，並查詢最近 20 分鐘 Cloud SQL 的 `logging.googleapis.com/log_entry_count` 指標；沒有正值或查詢失敗時不建立政策。核對專案和管道後輸入 `y`，腳本才會建立只綁定該 Slack 管道的臨時政策，不寫入測試日誌，也不修改既有健康檢查或政策。

指標評估及通知可能延遲；等待指定頻道收到本次政策名稱的通知，再輸入 `received`。若尚未收到，請保持提示開啟、讓臨時政策繼續存在，並使用印出的完整政策識別碼進行唯讀查核；按 Enter 會結束並清理政策。只有確認收件且政策刪除成功才顯示通過。

臨時政策會在結束或中斷時盡力清理；若建立結果不明、識別碼無法核對，或刪除失敗，請由具 `monitoring.alertPolicies.list` 權限的人依輸出的唯一政策名稱先唯讀查核，再依授權流程處理，不要直接重跑。此測試不依賴既有健康檢查或服務告警政策。

只看到管道建立成功，或直接用 Slack API 發文成功，都不等於通過收件測試。即使收到測試訊息，也不代表 Main App 或 Co-Signer 政策已接上 Slack。**Beta 不用回填管道資源名稱**；下一節的接線腳本會查找既有管道。

## 4. 將既有 Slack 管道接上服務告警

由有通知管道列出、告警政策列出與更新權限的維運人員執行。共用 Slack 管道只需建一次；接線則按 Main App 或每個商戶分別執行。已有健康檢查與政策就不要為了接線重跑建立腳本。

- **Main App**：網址與前置設定備妥後，還沒建政策才跑 `09_setup-main-app-monitoring.sh`；政策已存在時直接跑 `10`。
- **Co-Signer**：商戶 VM 配對後，尚未建立監控時先依 [Beta 監控首次設定](../../beta/04_monitor/README.md#首次設定)跑一次共用 `12`，再為該商戶跑 `13`。政策已存在時直接跑 `14`，並將 `echox` 換成實際商戶代號。

`09` 和 `13` 建立新政策需要本機 Node.js 22，不需執行 `npm install`。新政策即使尚未接上 Slack，也會帶有預設告警摘要；更新既有政策時保留既有說明。

```bash
bash beta/04_monitor/scripts/10_attach-slack-to-main-app.sh
bash beta/04_monitor/scripts/14_attach-slack-to-merchant.sh echox
```

`10`、`14` 只附加 Slack，保留政策原有的通知管道，不建立健康檢查、政策或通知管道。需要 Telegram 時，另依 [Beta Telegram 手冊](TelegramMonitoring.md)接線。實際服務告警是否送達，須另行驗證。

## 5. 更新既有 Slack 告警文案

僅在需要更改既有文案或補上舊政策缺少的摘要時使用 `17`，不要只為了文案重跑會改檢查條件的 `09` 或 `13`。

1. 準備本機 Node.js 22（不需執行 `npm install`），由有告警政策列出、讀取與更新權限的維運人員按目標選一條指令；商戶範例的 `echox` 換成實際代號。`17` 自動精確查詢政策 ID，每次只更新一筆；查無、同名多筆或查詢失敗時停止，不讀取或更新政策。

   ```bash
   bash beta/04_monitor/scripts/17_update-slack-alert-documentation.sh main-app
   bash beta/04_monitor/scripts/17_update-slack-alert-documentation.sh co-signer echox
   ```

2. 需要單獨唯讀查詢 ID 時，可選擇執行 `16`：

   ```bash
   bash beta/04_monitor/scripts/16_get-alert-policy-id.sh main-app
   bash beta/04_monitor/scripts/16_get-alert-policy-id.sh co-signer echox
   ```

   已確認目標 Beta 政策 ID 時，也可在 `17` 的服務類型前加入 `POLICY_ID`，例如 `bash beta/04_monitor/scripts/17_update-slack-alert-documentation.sh 'POLICY_ID' main-app`；此手動路徑不列出政策。

3. `17` 只更新政策說明，保留原文、不重複加入相同摘要，也不變更檢查條件、門檻或通知管道。已接上 Slack 的政策，下一筆符合原通知條件的告警才會帶上新版文案；GCP 事件連結仍由 Cloud Monitoring 原生通知提供。不用重跑首次設定，也不會發測試訊息。若寫入結果不明，先查該政策的說明，不要直接重跑。

官方參考：[Google Cloud：使用 Slack App 建立通知管道](https://cloud.google.com/monitoring/alerts/using-channels-api#example-create-a-slack-notification-channel)。
