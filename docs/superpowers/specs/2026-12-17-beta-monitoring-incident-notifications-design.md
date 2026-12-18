# Beta Main App：故障通知與健康檢查驗證

## 範圍

只調整 beta Main App 的 Slack、Telegram 通知與 Uptime Check 建立流程。保留現有健康檢查的目標與告警門檻，不變更商戶、其他政策、Global LB 設定或正式站。不新增定期健康廣播，也不另寫提醒排程。

## 首次建立 Uptime Check 時輸入 Token

- `beta/04_monitor/scripts/09_setup-main-app-monitoring.sh` 只在查詢成功且確認 `frozen-runner-main-app-health` 不存在時，才從終端機提示操作人員輸入管理員提供的 `X-UPTIME-TOKEN`，輸入不回顯。未連接終端機、輸入空白或取消時，停止且不建立檢查、不變更告警政策。
- 建立時在同一個 Cloud Monitoring API 請求設定 `httpCheck.headers.X-UPTIME-TOKEN` 與 `httpCheck.maskHeaders: true`。Token 只經程序記憶體及管線傳送，不放進指令參數、環境變數、檔案或日誌，也不用 Secret Manager。API 錯誤不得印出可能含有 Token 的原始回應。
- 若檢查已存在，重跑不提示、不讀取 Token，也不更新 `headers` 或 `maskHeaders`。既有檢查若尚未加 header，或之後需要輪替，透過 Cloud Monitoring Console 手動設定加密的 Custom Header，不刪除重建。更換 Token 時，由操作人員與 Global LB 管理員協調兩端設定；腳本不管理 LB 規則。

## 通知行為

| 情況 | Slack 與 Telegram 的訊息 |
| --- | --- |
| Cloud Monitoring 開啟事件 | Slack 發送原生開啟通知；Telegram 發送服務異常摘要。 |
| 同一事件維持開啟 | Cloud Monitoring 每 30 分鐘發送提醒；Telegram 標示「事件仍開啟」，不宣稱已重新確認服務狀態。 |
| Cloud Monitoring 關閉事件 | Slack 發送原生關閉通知，沿用 GCP 文案。Telegram 關閉文案以 [Telegram 關閉文案設計](2026-12-17-telegram-closed-copy-design.md) 為準。 |

事件關閉後不再排送新提醒。不另外查詢健康指標或建立資料缺失告警。需要確認服務是否真的恢復時，到 Uptime checks 核對最新結果與時間；沒有新資料就是狀態未知。

## 保留兩條現有通知路徑

Slack 沿用 Cloud Monitoring 原生管道；Telegram 沿用 Pub/Sub → Cloud Run。兩邊不共用轉送，不新增 Slack Webhook、秘密或 IAM 權限。只更新 beta Main App 政策的 `notificationPrompts` 為 `OPENED` 與 `CLOSED`，並為已接上的 Slack 和 Pub/Sub 管道設定 `renotifyInterval: 1800s`。保留既有通知管道、條件與其他政策設定。

Telegram 轉送僅為已設定的 beta Main App 政策辨識 `state: closed` 與 `renotify: true`，其他政策維持原行為。若 Telegram 發送失敗，沿用既有 Pub/Sub 重送；不新增去重儲存。

## 事件連結

Slack 連結由 GCP 原生通知提供。Telegram 依現有規則驗證 GCP 傳入的 `incident.url`，通過才顯示可點擊連結；欄位缺漏或驗證不符時沿用備援文案及通過驗證的事件編號，不放寬驗證。

## Beta Telegram hook 請求與回應日誌

每筆進到 beta Telegram hook 的請求都寫結構化 Cloud Logging 日誌，不限 Main App，也不只記錄錯誤。用同一個由 hook 產生的追蹤 ID 串起下列紀錄：

- **收到請求**：記錄 HTTP 方法與 Pub/Sub 訊息 ID（若通過安全格式驗證）。解碼後可附通過既有備援顯示規則的事件編號、事件狀態與是否有網址，不記錄原始請求內容。
- **呼叫 Telegram**：每次實際呼叫記錄 `sendMessage` 操作、回應 HTTP 狀態、Bot API 的 `ok` 結果與耗時。沒有收到回應時記錄固定原因，例如逾時或連線失敗。不記錄 Telegram 請求網址或回應內文。
- **回應 Pub/Sub**：記錄 hook 回傳的 HTTP 狀態、總耗時及處理結果。成功、略過、格式錯誤或發送失敗都要記錄；略過時附固定原因，避免將「回傳 `204`」誤認為「Telegram 已送出」。未進入 hook 就被 Cloud Run 拒絕的請求，查平台的請求日誌。

連結未通過檢查時，在回應紀錄附上固定的 `link_fallback_reason`，例如 `missing_url`、`invalid_url`、`invalid_incident_id`、`unexpected_origin`、`unexpected_path`、`unexpected_project` 或 `url_has_credentials`；保留現有驗證與備援文案。日誌只寫明確允許的欄位，不記錄原始網址、完整通知、請求及回應原文、標頭、聊天內容、聊天 ID 或 Token。這項變更不影響既有通知路由或回應狀態，也不部署到正式站。

## 驗收與停止條件

1. 離線驗證開啟、提醒、關閉和連結備援，確認其他政策的路由與文案不受影響。驗證成功、略過、格式錯誤、Telegram HTTP 錯誤及連線失敗都有可對照的請求與回應日誌；有有效連結時不填備援原因，日誌也不含原始網址、通知內容或 Token。用測試值驗證首次建立時有終端機提示、建立請求包含 header 且啟用加密，空白、取消或無終端機時不寫入；既有檢查不提示且不更新 header。驗證測試值不出現在程序參數或日誌。
2. 經維運核准，在 beta 讓 Main App 達到原告警門檻並保持異常到第一個提醒週期，確認 Slack 和 Telegram 都收到首次告警和同一事件的提醒，並核對兩邊的事件連結。若 Telegram 使用備援文案，到 Cloud Logging 查對應的 `link_fallback_reason`。手動發布 Pub/Sub 訊息只能驗證轉送，不能取代這項測試。
3. 恢復 beta 健康檢查，確認兩邊都收到關閉通知，且下一個提醒週期沒有新提醒。確認文件與 Telegram 文案不把關閉稱為「已確認恢復」。
4. 若任一管道收不到開啟、提醒或關閉通知，停止試行，由維運人員依變更前記錄還原該政策的通知設定。線上驗收另行取得操作核准，正式站不在本次範圍內。
