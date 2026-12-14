# Beta

從 repo 根目錄依序走。只使用 `beta/` 的設定與腳本，不要執行正式站同名腳本，也不要載入 `global-env/env.sh`。

缺值、權限不足或資源不符時，腳本會印出原因並停止。補上該項後從停下的步驟重跑；不要把尚未填的欄位當成整份流程不能開始。

## 前置設定

1. 安裝並登入 `gcloud`，確認目前帳戶就是 `EXEC_IAM_ACCOUNT`：

   ```bash
   gcloud auth login
   gcloud auth application-default login
   ```

2. 填 `beta/global-env/env.sh` 的 `PROJECT_NAME`、`GOOGLE_PROJECT_ID`、`GOOGLE_PROJECT_REGION`、`EXEC_IAM_ACCOUNT`。Beta 區域為 `asia-east1`。`PROJECT_NAME` 同時是帳單 Label 的 key。`MAIN_APP_MONITORING_URL` 在接 Main App 監控前再填。
3. 各模組自己的非機密設定放在該模組 `scripts/env/env.sh`。不要把 token、密碼或 Secret 值寫進設定檔。

## 建立順序

1. [共用資源](01_share-resources/README.md) 這一步不執行。
2. [Main App](02_main-app/README.md)
3. [Co-Signer](03_co-signer/README.md)
4. [監控](04_monitor/README.md)

## Beta 監控與通知

**要從頭設定 Telegram 並接上監控？** 直接從 [Telegram 告警操作手冊第 0 節](../docs/monitoring/TelegramMonitoring.md#0-準備-beta-專案與操作權限) 開始。手冊含前置權限、每個值的來源、部署與驗收；不必先在本頁填好通知設定，也不必回本頁接著操作。以下保留不使用 Telegram 或單獨維護監控時的指引。

以下指令從 repo 根目錄執行，都在 `04_monitor`。Slack 和 Telegram 是各自選用的通知資源，可只設定其中一種或都不設定；不要依正式站文件部署通知資源，也不要為了另一種通知往回重跑。`09` 與 `13` 建立健康檢查與告警，`12` 只建立共用 namespace，三者都不接通知管道；未接管道時不會送出通知。告警只在異常開啟時通知。Uptime Check、告警政策及通知管道不能加 `${PROJECT_NAME}=${資源類型}` Label。

### 通知資源（各自選用）

- Slack：依 [監控指引](04_monitor/README.md#首次設定) 填入含開頭 `#` 的實際頻道名稱，執行 `07` 建立管道並選擇性驗收。不需要 Telegram 就跳過 `02`–`06`。
- Telegram：首次設定依上述手冊執行 `01 → 02 → 03 → 04 → 05 → 06`；僅使用 Slack 時略過 `02`–`06`。

### Main App

設定 `beta/global-env/env.sh` 的 `MAIN_APP_MONITORING_URL`；可選的 `MONITORING_MAIN_APP_POLICY_NAME` 預設為 `${PROJECT_NAME}-main-app-health-failure`。首次執行會建立 HTTPS `GET /api/health` 的 Uptime Check 與告警政策；日後可用同一指令更新：

```bash
bash beta/04_monitor/scripts/09_setup-main-app-monitoring.sh
```

腳本建立 HTTPS `/api/health` 檢查及告警。既有檢查的主機與協定無法更新，請依提示確認。檢查建立後再接上。`10`、`11` 不接受商戶代號。只需要一種通知就只執行對應指令。

```bash
bash beta/04_monitor/scripts/10_attach-slack-to-main-app.sh
bash beta/04_monitor/scripts/11_attach-telegram-to-main-app.sh
```

若變更 `MONITORING_MAIN_APP_POLICY_NAME` 且使用 Telegram，請依 [Telegram 手冊 Main App 段落](../docs/monitoring/TelegramMonitoring.md#main-app09) 以相同共用名稱重跑 `06` 與 `09` 並實際驗收；不代表既有政策會自動更名或遷移。

### 每個 Co-Signer 商戶

首次設定 Co-Signer 監控時，先建立所有 beta 商戶共用的設定。此指令不帶商戶名稱，不必為每個新商戶重跑：

```bash
bash beta/04_monitor/scripts/12_setup-cosigner-monitoring-shared.sh
```

每新增商戶並完成配對後，設定該商戶的 `beta/03_co-signer/scripts/env/env-merchant-<merchant>.sh`，包含 `VM_ZONE`；可用 `VM_NAME_OVERRIDE` 指定 VM，否則使用 `${PROJECT_NAME}-<merchant>-cosigner`。再指定商戶執行：

```bash
bash beta/04_monitor/scripts/13_setup-merchant-monitoring.sh example-merchant
```

將 `example-merchant` 換成實際商戶代號。每個商戶各有一組私人 Uptime Check 與告警。需要 Slack 就執行 `bash beta/04_monitor/scripts/14_attach-slack-to-merchant.sh example-merchant`；需要 Telegram 就執行 `15_attach-telegram-to-merchant.sh` 的同樣商戶代號。這兩支不接受 `main-app`。只需要一種就只跑一種。既有 endpoint 網路及 Uptime Check 目標不會刪除重建，請依提示確認。

### 操作人員前置作業

預先啟用所需 API 並配置操作人員既有 IAM。Telegram 的 `01`–`06` 與 `99` 可由同一 `EXEC_IAM_ACCOUNT` 執行：必須已有自訂角色及專案 IAM 管理，以及 `02`／`03` 佈建所需權限。`01` 補服務帳戶與儲存庫 IAM 讀寫，以及指定 bucket 的條件 IAM 權限；`04` 只在指定儲存庫修改授權。先前失敗先重跑 `01` 再重跑 `04`。Main App 需 Monitoring API；Co-Signer 需 `monitoring.googleapis.com`、`servicenetworking.googleapis.com`、`compute.googleapis.com`。`12` 會啟用 `servicedirectory.googleapis.com`。`01` 的 API 啟用權無法限單一 API，會套用到專案內所有 API，`99` 撤銷角色時不會停用已啟用的 API。執行時依組織設定可能需 `serviceusage.services.use`。

Main App 操作人員需具備 Uptime Check 與告警政策的列出、建立及更新權限。

Co-Signer 共用設定 `12` 需要專案讀取及 IAM policy 讀取／設定、Service Directory namespace 列出／建立權限；`13` 需要專案及 VM 讀取、Compute 防火牆列出／讀取／建立／更新、網路 policy 更新及全域作業讀取、Service Directory service 和 endpoint 列出／建立及 endpoint 讀取／更新、網路專案的 `servicedirectory.networks.attach`，以及 Monitoring Uptime Check 和告警政策列出／建立／更新權限。管理員應依實際專案與網路範圍配置，不要把服務代理角色授予操作人員。

執行 `12` 前，Google Monitoring 服務代理 `service-PROJECT_NUMBER@gcp-sa-monitoring-notification.iam.gserviceaccount.com` 必須已存在；腳本會為其補上 Service Directory 所需角色，但不建立該代理。若不存在，可依 [Google 說明](https://docs.cloud.google.com/monitoring/alerts/troubleshoot-missing-notifications) 在 Console 開始新增 Pub/Sub 通知管道後取消以觸發建立，再重跑 `12`。

## 清理

各模組完成後，先核對授權紀錄與腳本實際移除範圍；僅在確認 binding 是本次佈建新增且已核准撤銷時，才執行相應模組的 `99`。不要撤銷既有或仍需使用的授權。監控操作人員所需權限須另依實際授權與使用需求處理，不因佈建完成一併撤銷。以下指令不刪除已建立的角色或其他資源：

```bash
bash beta/02_main-app/scripts/99_remove-exec-iam-account-role.sh
bash beta/03_co-signer/scripts/99_remove-exec-iam-account-role.sh
bash beta/04_monitor/scripts/99_remove-exec-iam-account-role.sh
```

共用通知的 `99` 撤銷指定執行者的無條件部署角色、來源 bucket 條件角色、指定 GAR 下載角色及監控帳戶使用權，不移除服務或建置身分的授權。`01` 須有既存 `iam.roles.list`；`99` 須有撤權後仍可用的 `serviceusage.services.list`，GAR API 啟用時須有 `artifactregistry.repositories.list`，目標儲存庫存在時須有其 `artifactregistry.repositories.getIamPolicy`，僅須撤除目標綁定時才需 `artifactregistry.repositories.setIamPolicy`。Slack-only 不需 GAR IAM 寫入或管理權。Telegram 應保持 GAR API 啟用直到 `99` 完成；若事前停用，重新啟用後重跑 `99` 檢查殘留綁定。
