# Co-Signer Telegram 告警通知設計

## 目標與範圍

- Telegram 是業務必須使用的正式通知管道，Slack 保留給維運。每個商戶的同一條 Co-Signer 告警政策必須同時綁定兩個管道，沿用僅在事件開啟時通知的設定，不修改健康檢查與告警判定條件。
- 所有商戶共用一套 Telegram 轉送資源。第一版採同一 GCP 專案、單區域部署。不把 Cloud Run functions 中斷納入設計：不新增跨區備援、死信主題或補送流程；不另外提供送達保證，也不更動平台原有的重試行為。

## 資源與部署

Cloud Monitoring 直接透過既有 Slack 通知管道送給維運，同時透過 Pub/Sub 通知管道將事件發布到專用主題。Eventarc 以 Pub/Sub 發布事件觸發 Cloud Run 函式，再由函式呼叫 Telegram Bot API 送至共用業務群組。兩條通知路徑彼此獨立，不依賴 Slack 轉發。

- JavaScript 原始碼及相依套件宣告放在 `03_co-signer/functions/telegram-notifier/`，由版本控制管理；不在 Console 手動貼程式。部署腳本沿用專案的編號 shell 腳本慣例，使用 `gcloud` 建立或確認共用資源，並從該目錄部署函式。Cloud Monitoring 資源若缺少適用 CLI，沿用現有 shell 與 Monitoring API 的呼叫方式。
- 操作者先在 Telegram 建立專用 Bot，加入業務群組並確認有發言權限。Bot Token 由有權限的操作者存入 Secret Manager；群組 Chat ID 作為函式部署設定。部署腳本只引用 Secret Manager 資源，不讀取或傳遞權杖明文。
- 專案共用設定記錄 Slack 與 Pub/Sub 的完整 Monitoring 通知管道資源名稱。共用及商戶流程在變更監控資源前驗證兩者存在、啟用、類型與專案正確；Pub/Sub 管道還必須指向專用主題。缺少任一管道都停止，不允許 Slack-only。既有僅綁 Slack 的政策透過明確的遷移操作追加 Pub/Sub 管道，不由一般重跑覆寫，也不更動既有告警條件或其他欄位。

## 安全與訊息處理

- Cloud Run 使用 `internal` 入口及 IAM 驗證，不開放匿名呼叫或公開 webhook。Eventarc 在同專案透過預設服務網址觸發；專用觸發服務帳戶僅在該服務取得 `roles/run.invoker`。專用執行服務帳戶僅在指定 Secret 取得讀取權限。Monitoring 通知服務代理僅在指定 Pub/Sub 主題取得發布權限，部署前確認沒有非預期的繼承授權。
- 函式只處理來自指定主題、符合預期專案及本專案 Co-Signer 政策命名的開啟事件。只送出業務辨識告警所需的商戶與事件資訊，目的群組由部署設定固定，不接受事件指定。不得記錄 Bot Token、含權杖的請求網址或原始告警內容。Telegram API 拒絕請求時應回報失敗，不回報已送達。

## 驗收與授權

- 離線以模擬事件及替身驗證正常轉送、拒絕不符條件的事件、API 失敗不回報成功，以及告警政策同時綁定兩個管道。驗證重跑不會重複建立資源，且遷移只新增指定管道。
- 取得明確授權後才操作 GCP 或 Telegram。實際驗收確認公網與未授權身分無法呼叫函式、Eventarc 可以觸發，並由核准的 Monitoring 測試告警確認 Slack 和 Telegram 都收到；單獨發布 Pub/Sub 測試事件不算完整驗收。

官方參考：[Cloud Run 入口設定](https://cloud.google.com/run/docs/securing/ingress)、[Cloud Monitoring 通知管道](https://cloud.google.com/monitoring/support/notification-options)、[Telegram Bot API](https://core.telegram.org/bots/api)。
