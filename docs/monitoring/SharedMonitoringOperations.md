# 共用資源

> 本頁保留原有監控操作細節；腳本使用與目前流程以 [模組 README](../../01_share-resources/README.md) 為準。

本 module 建立主系統使用的 VPC、Private Services Access、Cloud
Router 與 Cloud NAT。所有指令都以 `global-env/env.sh` 的
`GOOGLE_PROJECT_ID` 為 GCP project target；`PROJECT_NAME` 只用於 resource
naming。

## 設定

先確認 repo root 的 `global-env/env.sh` 已設定非機密的
`PROJECT_NAME`、`GOOGLE_PROJECT_ID`、`GOOGLE_PROJECT_REGION`、
`EXEC_IAM_ACCOUNT`。再確認 `scripts/env/env.sh` 的非機密設定：

- `PRIVATE_SERVICES_RANGE_CIDR`
- 其餘 `*_NAME` 由 `PROJECT_NAME` 組成，不要改成另一個 project 的名稱。

## 建立

由 repo root 依序執行。每支 script 都會先載入並驗證 env：

```bash
bash 01_share-resources/scripts/01_setup-exec-iam-account-role.sh
bash 01_share-resources/scripts/02_enable-apis.sh
bash 01_share-resources/scripts/03_create-vpc.sh
bash 01_share-resources/scripts/04_create-private-services-access.sh
```

這些 scripts 會檢查既有資源契約與 drift；不符合時停止，不會直接覆寫。主服務 subnet 與 NAT 須依 [主服務網路流程](../../02_main-app/README.md#一次性基礎設施) 先執行 `12_create-main-app-subnet.sh`，再執行 `13_create-router-nat.sh`。

## 撤銷

完成所有需要 network 權限的操作後，撤銷本 module 給執行者的 custom role：

```bash
bash 01_share-resources/scripts/99_remove-exec-iam-account-role.sh
```

此 script 只移除 `NetworkProvisioningOperator` 對
`EXEC_IAM_ACCOUNT` 的 project binding，不移除 VPC、subnet、NAT 或 runtime
service account。

## 共用健康監控

Main App 與各商戶 Co-Signer 共用 Slack 和 Telegram 通知，但各有自己的健康檢查與告警政策。兩條通知路徑互相獨立，政策只在告警開啟時通知，不送恢復通知。

### 1. 確認環境並選擇流程

先取得正式操作授權，從 Infra 專案根目錄執行指令。確認 `global-env/env.sh` 的 `GOOGLE_PROJECT_ID`、`GOOGLE_PROJECT_REGION`、`PROJECT_NAME` 和目標環境一致，並準備 `bash`、`gcloud`、`curl` 和 `jq`。先唯讀盤點，不要用執行佈建腳本來判斷資源是否存在。

- **首次佈建共用通知**：確認這是核准的新設定，依序走步驟 2、3。接 Main App 再走步驟 4、5；只接 Co-Signer 就直接到步驟 6。
- **已部署共用通知**：核對既有 Slack 管道、Telegram 管道、Pub/Sub topic、Cloud Run 函式、Eventarc trigger、身分及 Secret 參照，不重跑 `05` 來改版。若只新增商戶，直接到步驟 6；若要接上 Main App，先確認步驟 4 的轉送函式版本，再做步驟 5。
- **預期已部署但找不到資源**：停止，請維運修復原資源；無權限、查詢失敗或設定不符，都不能當成資源不存在並改走首次佈建。

### 2. 設定 Slack 通知管道（共用一次）

1. 在公司 Slack 沿用或建立核准的告警頻道，記下含開頭 `#` 的頻道名稱，例如 `#ops-alerts`。
2. 在目標 GCP 專案開啟 **Monitoring → Alerting → Edit notification channels → Slack → Add New**。由工作區管理員授權 Google Cloud Monitoring，填入頻道名稱及顯示名稱（如 `frozen-runner-slack`）。私人頻道要先邀請 `@Google Cloud Monitoring` 加入。送出測試通知，確認頻道收到後儲存。不需要 Slack token 或 webhook。
3. 查出管道的完整資源名稱，填入 `01_share-resources/scripts/env/env.sh` 的 `MONITORING_SLACK_CHANNEL`。若同名管道不只一筆，先在 Console 確認，不要任選。

```bash
gcloud beta monitoring channels list --project=PROJECT_ID --type=slack \
  --format='table(name,displayName,type)'
```

將 `PROJECT_ID` 換成實際專案 ID。要填的是 `projects/.../notificationChannels/...`，不是 Slack 頻道名稱或連結。

### 3. 佈建 Telegram 共用通知（僅首次）

1. 由授權人員用 Telegram 的 `@BotFather` 建立專用 Bot，加入核准的業務群組並確認可發言。在群組送一則無敏感資訊的訊息，並核對群組 Chat ID。若需從 Bot 查詢，先確認沒有其他程式使用 webhook 或消費更新；有的話先協調，不要自行停用。下列查詢僅限可信任、未錄製或記錄輸入的互動式 Bash；如有其他追蹤或監看，勿執行。Token 只在隱藏提示輸入，不得貼到指令、設定檔、日誌、聊天或 Git。

   ```bash
   (
     set +x +v
     trap - DEBUG
     unset SSLKEYLOGFILE
     read -r -s -p 'Bot Token: ' token
     printf '\n' >&2
     [[ "$token" =~ ^[0-9]+:[A-Za-z0-9_-]+$ ]] || exit 1
     printf 'url = "https://api.telegram.org/bot%s/getUpdates"\nsilent\n' "$token" |
       command curl --disable --noproxy '*' --config - 2>/dev/null |
       jq -er '[.result[]?.message.chat | select(.type == "group" or .type == "supergroup") | .id] | unique | .[]'
   )
   ```

   沒有結果或出現多個 ID 時先和群組管理人核對，不要任選，也不要印出原始 API 回應。
2. 用 Secret Manager 儲存 Bot Token，記下 Secret 名稱和已啟用的**固定版本號**，不要用 `latest`。填寫 `01_share-resources/scripts/env/env.sh`：

   | 設定 | 填入的值 |
   | --- | --- |
   | `MONITORING_TELEGRAM_TOPIC` | 同專案的完整 topic 名稱，格式為 `projects/PROJECT_ID/topics/TOPIC` |
   | `TELEGRAM_CHAT_ID` | 已核對的業務群組 Chat ID |
   | `TELEGRAM_TOKEN_SECRET`、`TELEGRAM_TOKEN_SECRET_VERSION` | Secret 名稱和版本號，不填 Token 明文 |
   | `MONITORING_TELEGRAM_CHANNEL` | 首次建立前留空，執行 `05` 後回填 |

3. 管理員用 IAM Policy Analyzer／Policy Troubleshooter 核對下列直接及繼承的有效權限，包含條件、群組和 deny。預期會新建的資源先查父層，建立後再核對實際權限。無權查詢、不確定或有非預期授權時停止，不自動移除授權。

   | 資源 | 應核對的身分與授權 |
   | --- | --- |
   | 指定 Pub/Sub topic | `service-PROJECT_NUMBER@gcp-sa-monitoring-notification.iam.gserviceaccount.com` 的 `roles/pubsub.publisher` |
   | 指定 Secret | `telegram-notifier-runtime@PROJECT_ID.iam.gserviceaccount.com` 的 `roles/secretmanager.secretAccessor` |
   | `monitoring-telegram-notifier` | `telegram-notifier-trigger@PROJECT_ID.iam.gserviceaccount.com` 的 `roles/run.invoker`；入口為 `internal`，要求 IAM 驗證，不開放匿名呼叫 |

   `PROJECT_NUMBER` 是目標專案編號，不是專案 ID。若授權未涵蓋 `02_enable-apis.sh` 管理的全部專案層級 API 變更，不要執行它。

```bash
bash 01_share-resources/scripts/02_enable-apis.sh
bash 01_share-resources/scripts/05_setup-telegram-monitoring.sh
```

4. 將 `05` 輸出的 `Telegram notification channel:` 完整資源名稱填回 `MONITORING_TELEGRAM_CHANNEL`。確認管道已啟用、類型是 Pub/Sub，且指向指定 topic；再核對實際有效 IAM。指令失敗可能已留下部分資源，先查現況，不假設自動回滾。

### 4. 確認轉送函式已支援 Main App

只設定 Co-Signer 可跳到步驟 6。接 Main App 時，在 `01_share-resources/scripts/env/env.sh` 填入 `MONITORING_MAIN_APP_POLICY_NAME`：必須是同專案唯一的既有政策顯示名稱，且不符合 Co-Signer 命名規則。首次執行 `05` 建立的函式只轉送 Co-Signer；修改 `env.sh` 不會改到線上修訂版本。

若接收流量的修訂版本尚未支援並設定該政策名稱，管理員先取得發布授權與維護時段，依下列順序處理：

1. 盤點既有 `monitoring-telegram-notifier` 的專案、區域、執行身分、環境變數、Secret 參照、IAM，以及 Eventarc 的目的地、路徑、觸發身分和訂閱重試設定。只記錄 Secret 名稱與固定版本，不讀 Token。
2. 目前 `gcloud run deploy --function` 無法保證只更新。核對指令支援的旗標與盤點值後，管理員先單獨刪除**同名函式服務**；不要重跑 `05`，也不要刪除或重建 Slack、Pub/Sub、Eventarc、Secret 或服務帳戶。此期間 Telegram 暫停轉送，Slack 不受影響。

   ```bash
   gcloud run services delete monitoring-telegram-notifier --project="PROJECT_ID" --region="REGION"
   ```

3. **不要把刪除與部署串接。** 在同專案、同區域成功列出 Cloud Run 服務並確認名單沒有該服務（或用有權限的查詢確認結構化 `NOT_FOUND`），才可繼續。刪除取消或失敗、權限不足、查詢錯誤、逾時或無法確認都應停止。通過後，以同專案、同區域、同名服務從 Node.js 22 原始碼部署；不自建映像。依事前盤點替換下列範例值，不填 Token 明文；政策名稱等值若含逗號，須改用 `gcloud` 支援的字典分隔方式。

   ```bash
   gcloud run deploy monitoring-telegram-notifier --project="PROJECT_ID" --region="REGION" \
     --source=01_share-resources/functions/telegram-notifier --function=notifyTelegram --base-image=nodejs22 \
     --ingress=internal --invoker-iam-check --no-allow-unauthenticated \
     --service-account="telegram-notifier-runtime@PROJECT_ID.iam.gserviceaccount.com" \
     --set-env-vars="GOOGLE_PROJECT_ID=PROJECT_ID,MONITORING_TELEGRAM_TOPIC=projects/PROJECT_ID/topics/TOPIC,TELEGRAM_CHAT_ID=CHAT_ID,PROJECT_NAME=PROJECT_NAME,MONITORING_MAIN_APP_POLICY_NAME=POLICY_NAME" \
     --set-secrets="TELEGRAM_BOT_TOKEN=SECRET_NAME:VERSION"
   ```

4. 核對直接及有效 IAM，依事前盤點把 `roles/run.invoker` 恢復給**既有 Eventarc trigger 服務帳戶**，不公開、不擴大授權。確認新版接收 100% 流量、含精確的 `MONITORING_MAIN_APP_POLICY_NAME`，且其他四個環境變數、執行身分、`internal` 入口、IAM 驗證與 Secret 參照符合盤點。讀回既有 Eventarc trigger，確認目的地、路徑、身分、topic、訂閱及重試均未變更。查詢失敗或發現非預期 IAM／設定漂移時停止，不自動移除授權；未確認前不進步驟 5。

### 5. 接上 Main App 的既有健康監控

在 `02_main-app/scripts/env/env.sh` 設定 `MAIN_APP_MONITORING_HOST`，只填既有 Global Load Balancer 的 HTTPS 主機名稱，不含 `https://`、路徑或連接埠。確認步驟 2、3 的共用設定與步驟 4 的修訂版本均已就緒。

先跑唯讀預檢，核對 Uptime Check、告警政策及待變更欄位：

```bash
bash 02_main-app/scripts/24_setup-main-app-monitoring.sh
```

確認目標及變更、取得寫入授權後，才執行：

```bash
bash 02_main-app/scripts/24_setup-main-app-monitoring.sh --apply
```

只更新既有資源：經負載平衡器 `GET /api/health`、只接受 HTTP `200`、每 300 秒檢查、逾時 10 秒；告警持續 300 秒，且只在 `OPENED` 通知。`--apply` 將通知管道取代為正好兩個共用管道，不保留其他管道。缺少或無法唯一確認 Main App 檢查或政策時，請維運確認既有資源；不要重跑共用資源佈建，也不自動補建。若套用後讀回失敗，先確認現況，不假設回滾。

### 6. 接上各商戶的 Co-Signer 健康監控

共用通知就緒後，先執行一次 Co-Signer 前置設定：驗證共用通知管道和必要 API，再設定專用 Service Directory namespace。

```bash
bash 03_co-signer/scripts/11_setup-monitoring-shared.sh
```

每個商戶完成 VM 佈建、Co-Signer 安裝、配對及啟用，並確認可透過 VM 私人 IP 連到 `/check` 後，再執行下列指令（將 `MERCHANT_SLUG` 換成實際值）。不要對公網開放 TCP `9999`：

```bash
bash 03_co-signer/scripts/12_setup-merchant-monitoring.sh MERCHANT_SLUG
```

若商戶**已有僅 Slack 的告警政策**，取得遷移授權後由一位操作者改用下列指令，不與其他人同時修改同一政策：

```bash
bash 03_co-signer/scripts/12_setup-merchant-monitoring.sh MERCHANT_SLUG --migrate-telegram
```

每商戶獨立檢查私人 `GET /check`：需回 HTTP `200` 且 JSON `$.status` 為 `UP`；每 300 秒檢查、逾時 10 秒，至少兩個來源失敗持續 300 秒才開啟告警。既有 endpoint IP 不符時腳本停止而不覆寫；若執行失敗，先核對有無部分變更，不假設回滾。

### 7. 驗收兩條通知路徑

另取得正式驗收授權，以受控的 Cloud Monitoring 告警開啟事件分別確認 Main App 與 Co-Signer 都送達 Slack、Telegram，且可辨識來源。Slack 測試通知或直接發 Pub/Sub 只驗證個別環節，不算端到端；不要為了測試中斷正式服務或資料庫。正式端到端驗收尚未執行。

個別操作與排錯補充：[Slack](SlackMonitoring.md)、[Telegram](TelegramMonitoring.md)、[Main App](../../02_main-app/README.md#健康監控)、[商戶 Co-Signer](../co-signer/NewMerchantCosigner.md#商戶健康監控)。
