# Co-Signer 健康檢查設計

## 目標與範圍

使用 Google Cloud 受管理服務監控每個商戶的 Safeheron API Co-Signer，異常時通知共用的 Slack 頻道。以現有 shell script 慣例管理設定，不建立自管的常駐監測服務。main-app 健康檢查不在本設計範圍。

## 架構

每個商戶建立獨立的 Service Directory service 與 endpoint，記錄該商戶 VM 的私人 IP 和 TCP port 9999。Cloud Monitoring Private Uptime Check 透過 Service Directory 對 endpoint 發送 `GET /check`，再由商戶專屬 Alerting Policy 引用共用的 Slack notification channel。不可將多個商戶 endpoint 放入同一個 Service Directory service，因為檢查會隨機選擇 endpoint。

Safeheron 提供的 GCP 安裝文件「健康检查」章節定義：`UP` 回傳 HTTP 200，代表 Co-Signer 已就緒；`INITIALIZING` 與 `DOWN` 回傳 HTTP 500，代表尚不可用或自身／依賴元件異常。檢查要求 HTTP 200 且 JSON `$.status` 為 `UP`。連線失敗、逾時、狀態碼或內容不符均視為檢查失敗。這是服務就緒檢查，不保證每筆交易端到端簽署成功。

## 資源與設定

- 共用資源：必要的 Google Cloud API、Service Directory namespace、私人網路存取所需 IAM 和 VPC 防火牆。防火牆僅允許 Google 文件指定的私人檢查來源，並限定目標 Co-Signer VM 與 TCP 9999，不開放公網。
- 商戶資源：各自的 Service Directory service／endpoint、Private Uptime Check 與 Alerting Policy。資源及告警名稱包含商戶 slug，以便識別。
- 共用 Slack：管理員先於 Google Cloud Console 完成 Slack workspace 授權並建立 notification channel；共用設定檔 `03_co-signer/scripts/env/env.sh` 記錄其完整 GCP 資源名稱。商戶設定不重複記錄；不得將 Slack token、webhook URL 或其他憑證寫入 repo。
- Slack notification channel 顯示名稱使用 `frozen-runner-slack`，描述為「Frozen Runner 服務告警共用的 Slack 通知管道。」；不在名稱或描述標示環境，未來其他服務可共用。完整資源名稱由 GCP 產生。
- VM 私人 IP：script 依商戶 slug 與 zone 查詢現有 VM 的私人 IP。一般停止、啟動及重設會保留私人 IP；VM 刪除重建後可能改變。既有 endpoint 與目前 IP 不符時，script 應報告漂移並停止，不自動覆寫；經確認後由操作人員更新，並重新驗證監控。

## 告警策略

參考 `echox-core-system-production` 的 `[prod] xrent-backend uptime failure` 政策：檢查週期 300 秒、逾時 10 秒、失敗條件持續 300 秒，至少兩個符合條件的檢查來源時序觸發，事件開啟時通知，不設定恢復通知。私人檢查使用的資源類型與標籤不同於參考政策的公開 URL；實作須確認適用的分組及時序條件，並測試至少兩個來源的判定，不能直接複製不適用的 filter。實際通知時間受檢查與評估排程影響，不保證故障後恰好五分鐘。

## 操作與安全

共用資源先設定一次；每個商戶在 VM 建立、Co-Signer 安裝、配對與啟用完成後，由操作人員另外執行監控設定 script，避免初始化期間誤報。script 對既有資源先查詢：不存在則建立，符合設定則略過，存在但不符則指出差異並停止，不自動覆寫。缺少 Slack channel、VM 或必要權限時應明確失敗，不輸出秘密值。

部署前須確認 Co-Signer 的 HTTP 介面能從 VM 私人 IP 存取，而非僅監聽 localhost；並依 Google 官方文件設定 Service Directory 私人網路存取、IAM 和防火牆。若無法連線，停止設定並釐清官方支援方式，不以公網暴露 port 繞過。

- 使用既有 shell 腳本搭配 `gcloud` 與 `curl` 呼叫 Cloud Monitoring API，建立私人檢查時明確指定 `checkerType: VPC_CHECKERS`，不新增 Python 相依套件。正式部署時，`gcloud` 取得的短效 access token 只經由管線作為 `curl` 的授權請求標頭，僅傳給 `https://monitoring.googleapis.com`，不跟隨重新導向，不讓 token 出現在畫面、檔案、日誌、命令列參數或 shell 追蹤輸出。取用 token 失敗時停止，不送出資源變更請求。
- 由 Google 在首次建立私人檢查時建立所需的 Monitoring 服務代理並嘗試授權。腳本不修改 IAM 政策，也不把 IAM 政策沒有列到服務代理視為代理不存在。確認 Google 自動授權失敗時，停止並列出管理員須補的角色（`roles/servicedirectory.viewer` 和 `roles/servicedirectory.pscAuthorizedService`）及重跑方式；其他錯誤不得一律當成服務代理缺權限。

## 驗證

- 以 mock 測試資源建立、重跑、缺少資源與權限、設定漂移，以及不同商戶各自獨立檢查與共用通知管道。
- 驗證 HTTP 狀態和 JSON 內容的檢查設定、週期、逾時、告警持續時間與來源時序數。
- 本次僅完成腳本及離線測試。以替身取代 `gcloud` 與 `curl`，使用假的 token 測試驗證資訊傳遞及失敗處理；不讀取真實憑證、不變更 GCP 資源，也不傳送 Slack 訊息。
- 實際啟用時先確認私人路徑可連線且健康檢查成功，再以核准的安全方式模擬故障，確認持續失敗後 Slack 收到正確商戶告警；恢復後確認檢查恢復正常。不以 VM 存活作為 Co-Signer 健康的替代證據。
- 文件說明新增商戶、Slack 授權、故障排查及 VM 重建後的 endpoint 更新流程；實際 GCP 變更須另行執行，不由測試觸發。

## Slack 設定手冊

實作時須提供繁體中文操作手冊，讓使用者不需要自行推測如何取得設定值。手冊須依序說明：

1. 確認具備 Slack workspace 管理員或擁有者權限，以及 GCP 專案中建立 Monitoring 通知管道的必要權限；確認使用的是預定接收告警的 GCP 專案和 Slack 頻道。
2. 在 Google Cloud Console 開啟 Monitoring → Alerting → Edit notification channels，在 Slack 區段新增管道，登入並授權正確的 workspace，填入 Slack 頻道名稱與 GCP 管道顯示名稱。若使用私人 Slack 頻道，依 Google 官方文件邀請 Google Cloud Monitoring app 加入該頻道。
3. 使用 Console 的測試通知功能，並實際確認 Slack 頻道收到訊息；測試失敗時先檢查 workspace、頻道、授權及私人頻道邀請，不繼續視為設定完成。
4. 說明如何以只讀方式取得建立完成的 notification channel 完整資源名稱 `projects/PROJECT_ID/notificationChannels/CHANNEL_ID`，而非 Slack 頻道名稱。若以 gcloud 查詢，命令只顯示資源名稱、顯示名稱與類型，不列出憑證或敏感標籤；提供明確可執行的命令或 Console 操作路徑，並在實作驗證時確認可用。
5. 將該資源名稱填入 `03_co-signer/scripts/env/env.sh` 的共用設定，說明它供所有商戶共用，不可放入 Slack token 或 webhook URL。完成商戶告警設定後，再以核准的安全方式驗證實際故障通知，區分管道測試與完整告警測試。

手冊須連結 [Google Cloud 通知管道官方文件](https://docs.cloud.google.com/monitoring/support/notification-options)，並說明介面與所需權限可能依組織設定而不同。

## 參考資料

- Safeheron Console 提供的「在 GCP 云环境中安装 API Co-Signer」文件，健康检查章節。
- [Google Cloud：Private uptime checks](https://docs.cloud.google.com/monitoring/uptime-checks/private-checks)
- [Google Cloud：通知管道](https://docs.cloud.google.com/monitoring/support/notification-options)
- [Google Cloud：VM 停止、暫停與重設](https://docs.cloud.google.com/compute/docs/instances/suspend-stop-reset-instances-overview)
