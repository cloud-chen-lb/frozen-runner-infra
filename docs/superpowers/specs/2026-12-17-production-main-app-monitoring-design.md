# 正式站 Main App 監測同步設計

## 範圍

正式站 Main App 同步 beta 的健康檢查 Token、告警生命週期及 Telegram 診斷功能。沿用正式站既有專案、健康檢查目標與通知管道；不調整負載平衡器、告警門檻、商戶政策或 Slack 自訂摘要。不新增 Slack Webhook。本次先做本地變更與離線測試，不部署、不提交。

## 健康檢查

- 正式站首次建立 Main App Uptime Check 時，`04_monitor/scripts/09_setup-main-app-monitoring.sh` 必須在終端機無回顯地請操作人員輸入正式站的 `X-UPTIME-TOKEN`。空白、取消或沒有終端機就停止，不寫入資源。
- 建立請求使用 Cloud Monitoring 的 `maskHeaders: true`；不使用 Secret Manager，不將值放進命令列參數、檔案或日誌。
- 已有健康檢查時不詢問、不覆蓋標頭，也不刪除重建。若需補設或輪替，操作人員在正式站 Cloud Monitoring Console 設定加密標頭；不將 Token 貼到對話中。

## 告警與轉送

- `09` 設定 Main App 的 `OPENED` 與 `CLOSED` 通知；`10`、`11` 分別設定既有 Slack 與 Telegram 管道每 30 分鐘提醒。保留其他管道及其設定；已符合設定時不重複寫入。
- Slack 繼續由 Cloud Monitoring 原生發送，保留原有摘要。事件狀態由 GCP 通知標示，不新增依狀態切換的 Slack 自訂文案。
- Telegram 沿用 Pub/Sub → Cloud Run。正式站與 beta 共用 `cloud-run-functions/telegram-notifier/` 的程式與行為，移除 `betaMonitoring` 和 `BETA_MONITORING`，不新增替代旗標。兩邊的 `06`／`18` 不再設定此旗標；共用程式也不讀取既有服務可能殘留的舊值。GCP 專案、告警政策名稱、Telegram 聊天室和憑證仍由各自部署流程注入，維持資源隔離，不用來切換功能。
- 兩個環境的 Main App 首次告警沿用原摘要，Telegram 提醒顯示「事件仍開啟」。關閉文案改以 [Telegram 關閉文案設計](2026-12-17-telegram-closed-copy-design.md) 為準。提醒時間由 Cloud Monitoring 政策控制，不在 notifier 內排程。既有商戶的通知狀態與文案不變。
- 兩個環境的 Telegram 處理器一律產生結構化日誌與追蹤 ID，涵蓋所有進入的請求與處理結果。只記允許欄位，不記完整請求或回應、網址、標頭、聊天內容或 Token。沿用既有事件連結驗證與備援原因代碼，不放寬驗證。

## 驗證與上線邊界

- 離線驗證首次建立與既有檢查分支、Token 保護、雙管道提醒，以及兩個環境不設定旗標時的 Telegram 文案與診斷日誌；回歸測試商戶告警和跨專案事件拒收。
- 沿用 beta 已有做法和正式站的既有腳本，不新增部署流程。各腳本只建立或更新自己負責的資源，不新增格式稽核、漂移比對、部署後驗證或自動修復；首次建立時詢問 Token 是唯一新增的互動。正式站更新與線上驗收須另行核准，不觸發正式站故障做測試。
