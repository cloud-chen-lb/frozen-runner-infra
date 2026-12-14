# Beta 監控更新腳本：Slack 政策說明與 Telegram 部署

## 範圍與入口

在 `beta/04_monitor/scripts/` 提供三支日常維運腳本，不屬於首次佈建順序。不修改正式站，也不新增轉送服務。

- `16_get-alert-policy-id.sh main-app` 或 `16_get-alert-policy-id.sh co-signer <商戶代號>`：查詢並輸出對應的既有 Beta 健康告警政策 ID，供 `17` 使用；已知正確 ID 時可略過。
- `17_update-slack-alert-documentation.sh <政策 ID> main-app` 或 `17_update-slack-alert-documentation.sh <政策 ID> co-signer <商戶代號>`：每次只更新一筆指定的既有 Beta 健康告警政策說明。用查詢結果與相同的服務類型、商戶代號執行；`17` 不列出政策或推斷目標。
- `18_update-telegram-notifier.sh`：原 `16_update-telegram-notifier.sh` 改名，更新用法訊息、README 與測試引用，不保留舊入口。行為不變：建置映像、建立不接流量的 revision，再將 100% 流量切給剛建立的 revision。不需先跑 `16` 或 `17`。

## 政策 ID 查詢腳本的責任

`16` 與 `17` 都從 Beta 設定取得專案，不接受專案覆寫。`16` 使用既有政策列出權限，沿用 Main App 的 `MONITORING_MAIN_APP_POLICY_NAME` 與 Co-Signer 的 `${PROJECT_NAME}-${merchant}-cosigner-health-failure` 命名。依完整顯示名稱精確比對所有查詢頁面，只有唯一符合時才將政策 ID 輸出到標準輸出。查無、同名多筆或 API 錯誤時，將原因輸出到標準錯誤並停止，不輸出 ID。不讀取通知管道、不比對政策內容、不修改任何資源，也不呼叫其他更新腳本。

## Slack 腳本的責任

1. 使用維運人員既有的 Cloud Monitoring 政策讀取與更新權限，讀取指定政策以取得現有說明。政策不存在、查詢失敗或權限不足就停止。不新建政策，不調整 IAM。
2. 沿用 `formatAlertSummary`，保留 `【測試環境】`、商戶顯示名稱與未設定時的 `商戶 {代號}`。將摘要放在原文開頭，空一行後接未改動的原文。如果說明已以相同摘要開頭，不送出更新。不猜測或刪除不同的既有文字。
3. 使用 Cloud Monitoring `alertPolicies.patch`，將 `updateMask` 限定在 `documentation.content`；原先沒有說明物件時，才一併設定 `documentation.mime_type` 為 `text/markdown`。保留 `subject`、`links`、既有 `mimeType` 及其他政策欄位，不送出整份政策。更新失敗就停止並回報，不自動重試或回滾。

這支腳本不檢查、不建立、不附加 Slack 或 Pub/Sub 通知管道，不改條件、門檻、收件人或僅通知開啟事件的行為。不部署程式、不發測試訊息、不做政策稽核或寫入後比對。變更的是共用政策的說明；原本就使用該說明的通知會看到更新，Slack 是否收件仍由既有接線決定。Slack 的事件連結仍由 Cloud Monitoring 原生通知提供。

## README 要提供的操作步驟

以下為新版腳本實作後的流程。README 的「更新監控」需分開寫 Slack 和 Telegram，並更新腳本一覽。由具備各步驟既有權限的維運人員，確認 `beta/global-env/env.sh` 指向 Beta 專案，再從儲存庫根目錄執行。

### 更新 Slack 告警文案

1. **查 ID。** Main App 與每個 Co-Signer 的政策各自查詢。Co-Signer 範例的 `echox` 請換成目標商戶代號。`16` 需要列出告警政策的權限；成功時印出一個 ID。查詢失敗、查無或同名多筆就停止，不執行 `17`。已知並確認是目標 Beta 政策的 ID 可略過此步。

   ```bash
   # Main App
   bash beta/04_monitor/scripts/16_get-alert-policy-id.sh main-app
   # Co-Signer（以 echox 為例）
   bash beta/04_monitor/scripts/16_get-alert-policy-id.sh co-signer echox
   ```

2. **更新說明。** 選下面相符的指令，把 `POLICY_ID` 換成該政策查到的 ID；商戶代號要與查詢時一致。`17` 需要讀取及更新該政策的權限。多筆政策就逐筆執行，不批次猜測目標。

   ```bash
   # Main App
   bash beta/04_monitor/scripts/17_update-slack-alert-documentation.sh 'POLICY_ID' main-app
   # Co-Signer（以 echox 為例）
   bash beta/04_monitor/scripts/17_update-slack-alert-documentation.sh 'POLICY_ID' co-signer echox
   ```

3. **完成後不用再貼文或改設定。** 如果政策原本就有送 Slack，下一筆符合原通知條件的告警才會帶上摘要。不發測試訊息、不補接線。不重跑 `09` 或 `13`，也不用為 Slack 更新執行 `18`。若寫入結果不明，先查該政策說明再決定，不直接重跑。

### 更新 Telegram notifier

1. **直接跑 `18`。** Telegram 接線已存在時，由有既有 Cloud Build、映像寫入、Cloud Run 更新及使用既有監控服務帳戶權限的人執行；不用先查政策 ID 或跑 `17`。

   ```bash
   bash beta/04_monitor/scripts/18_update-telegram-notifier.sh
   ```

2. **成功就不用再設定。** `18` 建置映像、建立新 revision，再切換 100% 流量；不用手動切流或重跑 `06`。下一筆原本會送 Telegram 的告警才會用新版格式送到原群組；不發測試訊息、不重送舊告警。建置可能收費，會留下來源物件、日誌和映像；指定的 staging bucket 不存在時會建立。
3. **切流失敗或結果不明時，先查目前 revision 與流量。** 不直接重跑 `18`。保留原有的回復指令：需要退回時，將流量指回更新前承接流量的已知良好 revision，不重建映像、不自動回滾。

## 離線測試

- 查詢離線測試覆蓋兩種服務、精確名稱比對、分頁、查無、同名多筆與 API 失敗；確認只讀取政策清單，只有唯一結果才輸出 ID。
- Slack 離線測試覆蓋 Main App、Co-Signer、保留原說明、未有說明、不重複更新、讀取或寫入出錯；比對更新的指定政策、遮罩和請求內容，不呼叫真實 API。
- Telegram 沿用離線測試，驗證改名後仍會將流量切給剛建立的 revision。離線測試不代表實際收件成功；本工作不操作 GCP。
