# Main App 與 Co-Signer 共用告警設計

共用通知，不合併檢查或告警政策。Main App 與各商戶 Co-Signer 共用同一個 Slack 頻道、Telegram 群組及轉送函式；兩條通知路徑彼此獨立，兩類政策都只在告警開啟時通知。

## 資源歸屬

| 目錄 | 管理範圍 |
| --- | --- |
| `01_share-resources` | 共用 Slack／Telegram 通知設定及驗證；Telegram 部署腳本、函式原始碼、Pub/Sub、Eventarc、Cloud Run 與專用身分。Slack 保留原生整合，Bot Token 仍只由 Secret Manager 注入。 |
| `02_main-app` | 用 Infra 腳本驗證及明確更新既有 Main App Uptime Check 與告警政策；不在應用程式部署時自動更新。 |
| `03_co-signer` | 保留 Co-Signer 專用 Service Directory namespace、各商戶 endpoint、私人檢查及獨立告警政策。沿用 `/check`、HTTP `200` 加 JSON `status=UP`、雙來源失敗門檻與原有通知行為。 |

共用資源若已部署，單純搬移程式、設定和操作手冊不重建 GCP 資源。函式版本少有變更，由管理員依 `01` 手冊從原始碼發布 Cloud Run functions，沿用 Node.js 22 與 Google 代管建置，不自行建置或管理映像。只有 `gcloud` 能保證只更新既有函式時才採原地更新；目前的 `gcloud run deploy --function` 也能建立服務，不用它實作 `--update-notifier`。保留原有初次設定入口與唯讀驗證，不以重跑初次設定取代版本發布。

無法保證只更新時，管理員須另獲正式操作授權，在維護時段手動刪除並重建同專案、同區域、同名的轉送函式。重建只限函式，資源 ID 可能變更；保留 Slack、Pub/Sub、Eventarc、Secret、執行與觸發服務帳戶，不重建它們、不更動重試設定。管理員須確認重建後函式仍為 `internal` 且要求 IAM 驗證、直接授權符合原設定，以及既有 Eventarc 仍指向正確的服務及路徑。重建期間 Telegram 轉送會暫停，原生 Slack 通知不受影響。不納入補送、額外重試或備援。腳本不得自動刪除或重建已部署函式。

## Main App 更新規則

- 僅更新已確認屬於目標專案且指向同一個 Load Balancer HTTPS 主機的既有 Uptime Check，以及引用該檢查的既有告警政策。兩個資源都須在第一次寫入前完成驗證；比對不唯一、資源不存在或資源歸屬不符時停止，不寫入；不提供自動建立或 `--create`。
- 檢查經 Global Load Balancer 執行 `GET /api/health`，不直打 `run.app`；僅接受 HTTP `200`、每 300 秒檢查、逾時 10 秒。成功端點預期回 `{"status":"ok"}`；監控以 HTTP 狀態判定。端點檢查 Main App 與 PostgreSQL，不取代 Co-Signer 檢查，也不接到容器重啟探針。
- 明確更新時，將既有政策的持續時間設為 300 秒、通知事件精確設為 `OPENED`、通知管道精確設為兩個共用管道（不追加或保留其他管道）。保留專案、檢查資源與政策的 ID、Load Balancer 主機、政策名稱及其餘既有評估條件；不套用 Co-Signer 雙來源規則。無法確認需更新的條件時停止。保留或依主服務健康手冊補上 Logs Explorer 連結，不新增日誌告警。本規格取代原手冊「保留既有通知管道」的做法，實作計畫須納入手冊同步。
- Telegram 函式在保留現有主題、專案及 `open` 過濾下，只額外接受經確認且在該專案唯一的 Main App 政策顯示名稱（事件的 `policy_name`），該名稱不得符合現有 Co-Signer 命名規則。由管理員依 `01` 手冊發布時注入 `MONITORING_MAIN_APP_POLICY_NAME`，函式不即時查詢 Monitoring，`02` 不更新 Cloud Run。名稱變更須同步更新轉送設定，不接受模糊匹配。訊息區分 `Main App` 與 `Co-Signer: <merchant>`，保留事件識別碼，不轉貼原始載荷。

## 前置檢查與錯誤指引

`02` 與 `03` 使用 `01` 的共用設定及唯讀驗證，在寫入前確認 Slack 和 Telegram 通知管道存在、啟用、同專案、類型正確，且 Telegram Pub/Sub 管道指向指定的共用主題、主題存在。前置驗證失敗就停止，不自動補建、不修改任何資源。

| 狀況 | 錯誤訊息及下一步 |
| --- | --- |
| 缺共用設定 | 顯示目標專案及缺少的設定名稱，指向 `01` 對應的設定步驟。 |
| 查詢有權限且確認共用資源不存在 | 顯示目標專案及缺少的資源，指向 `01` 對應的查核步驟。若預期已部署但服務帳戶、主題或其他資源缺失，請維運先確認及修復原資源，不引導執行初次建立。 |
| 權限不足、查詢失敗或設定不符 | 區分無權查詢、查詢失敗與已查到但不符的欄位；不一律報成 `01` 尚未執行，不輸出憑證。 |
| 共用資源已通過，但 Main App 專屬資源不存在或比對不唯一 | 指出缺少或無法唯一確認的是 Uptime Check 還是告警政策，請維運提供可確認的既有目標；不提示重跑 `01`，也不建立新資源。 |

## 遷移與驗收

1. 離線驗證程式搬移不改資源識別、Main App 與 Co-Signer 開啟事件都能轉送，關閉、其他政策或其他專案事件不轉送。替身驗證各類前置錯誤、缺失及歧義時均無寫入，以及 Main App 重跑不新增資源。
2. 另獲正式操作授權後，唯讀盤點既有共用資源及 Main App 的檢查／政策。管理員依 `01` 手冊發布新版轉送函式後，先讀回確認新版已接收流量，且執行與觸發身分、`internal` 入口、IAM 驗證及授權、Secret 參照、Eventarc 目的地及重試設定皆符合既有設定。`02 --apply` 寫入前須執行共用唯讀驗證，確認接收流量的修訂版本已設定精確的 Main App 政策名稱；失敗或無法確認就停止，不更新 Main App 監控。驗證通過才更新既有 Main App 監控資源並讀回核對，不變更既有 Co-Signer 政策。若讀回失敗，標示結果待確認，不宣告成功或假設已復原。
3. 另獲端到端驗收授權後，以受控 Cloud Monitoring 開啟告警確認 Main App 與 Co-Signer 各自送到 Slack 和 Telegram，並能辨識來源。僅直接發布 Pub/Sub 訊息不算完整驗收，不以中斷正式服務或資料庫觸發測試。

參考：[Main App 健康檢查手冊](../../../../frozen-runner/docs/cicd/prod/health-check.md)、[Co-Signer Telegram 告警設計](2026-12-01-cosigner-telegram-notifications-design.md)。
