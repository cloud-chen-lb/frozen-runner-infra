# Safeheron Co-Signer

> 本頁保留原有操作與排查細節；腳本順序及首次／既有資源的分流以 [模組 README](../../03_co-signer/README.md) 為準，既有共用通知不可重跑首次建立腳本。

本模組使用 `global-env/env.sh` 的 active GCP project 與 region，建立共用
Cloud SQL、KMS keyring，以及每個商戶專屬的 KMS key、資料庫 user 和 Co-Signer VM。

## 執行前設定

確認 `global-env/env.sh` 至少包含：

```bash
PROJECT_NAME="frozen-runner"
GOOGLE_PROJECT_ID="your-gcp-project"
GOOGLE_PROJECT_REGION="asia-east1"
EXEC_IAM_ACCOUNT="your-account@example.com"
```

每個商戶需要建立 `scripts/env/env-merchant-<merchant>.sh`，例如：

```bash
VM_ZONE="asia-east1-a"
VM_MACHINE_TYPE="e2-medium"
VM_VPC_NETWORK="frozen-runner-cosigner-subnet"
VM_SSH_SOURCE_CIDR="203.0.113.0/24"
```

`<merchant>` 必須是小寫英數字與連字號組成，且以小寫字母開頭，例如 `echox`。

## 建立流程

先由 `01_share-resources` 準備 shared VPC 與 Private Services Access，再執行本模組
的建立流程。以下資源只需執行一次：

```bash
bash 03_co-signer/scripts/00_enable-apis.sh
bash 03_co-signer/scripts/01_setup-exec-iam-account-role.sh
bash 03_co-signer/scripts/02_create-cosigner-subnet.sh
bash 03_co-signer/scripts/03_create-mysql-instance.sh
bash 03_co-signer/scripts/04_create-cloud-kms-keyring.sh
```

接著將 `echox` 替換成實際商戶 slug，逐一執行：

```bash
bash 03_co-signer/scripts/05_create-merchant-cloud-kms.sh echox
bash 03_co-signer/scripts/06_create-mysql-database-user.sh echox
bash 03_co-signer/scripts/07_print-merchant-co-signer-env.sh echox \
  > 03_co-signer/co-signer.env
bash 03_co-signer/scripts/08_create-vm.sh echox
```

需要 SSH 安裝時，確認來源 CIDR 後執行：

```bash
bash 03_co-signer/scripts/09_add-vm-ssh-key.sh echox
```

完成連線與 Safeheron Co-Signer 安裝後，才移除臨時 SSH key 與規則：

```bash
bash 03_co-signer/scripts/10_remove-vm-ssh-key.sh echox
```

`06_create-mysql-database-user.sh` 建立資料庫與 user。若 user 尚未存在，
腳本會從終端機或 stdin 讀取 MySQL password，不會將 password 寫入 Git。

`07_print-merchant-co-signer-env.sh` 會輸出完整的 `co-signer.env` 格式，
自動填入 Cloud SQL private IP、資料庫名稱、user、GCP project、region 與商戶 KMS key。
輸出中的 `PAIRING_TOKEN` 與 `MYSQL_PASSWORD` 會保留佔位符，請手動填入：

```bash
PAIRING_TOKEN="{PAIRING-TOKEN}"
MYSQL_PASSWORD="{MYSQL-PASSWORD}"
```

`08_create-vm.sh` 建立商戶專屬 VM 與 reserved static IP。VM 建立完成後，
可使用該 static public IP 設定 Safeheron 的 IP allowlist。
`09_add-vm-ssh-key.sh` 會先建立每個 VM 專屬的 ingress firewall rule，只允許
`${VM_SSH_SOURCE_CIDR}` 的 `tcp:22` 流量，並將操作者的 `${HOME}/.ssh/id_rsa.pub`
加到指定商戶 VM。規則會鎖定 VM 現有的 service account，且重跑不會重複建立；即使 SSH
metadata 已包含該 key，也會補建缺少的規則。安裝完成後務必執行
`10_remove-vm-ssh-key.sh`，該腳本會移除相同規則與相同的 key，規則不存在時也不會失敗。

`VM_SSH_SOURCE_CIDR` 必須設定為實際操作者網路的 CIDR，禁止使用 `0.0.0.0/0`。

## Co-Signer 健康監控

監控腳本已有離線實作與模擬測試，但尚未在 GCP 驗證。**未取得明確正式環境操作
授權前，不得執行資源建立、部署或故障測試**；腳本失敗時可能已建立部分資源。

1. 取得必要授權後，依 [Slack 設定手冊](../monitoring/SlackMonitoring.md) 建立並測試共用通知管道，
   將完整資源名稱填入 `01_share-resources/scripts/env/env.sh` 的 `MONITORING_SLACK_CHANNEL`。共用
   API 由 `01_share-resources` 管理；監控共用前置資源只需設定一次。另依
   [Telegram 手冊](../monitoring/TelegramMonitoring.md) 建立 Bot、Secret、設定及執行有效 IAM 預檢。既有轉送函式改版須依手冊人工發布，不重跑初次設定；原生 Slack 獨立運作。
2. 獲准部署後，先執行共用設定；每個商戶的 VM 建立及 Co-Signer
   安裝、配對、啟用完成後，再以商戶 slug 執行商戶監控設定，避免初始化誤報。
3. 部署前確認 `/check` 可透過 VM 私人 IP 存取，而非只監聽 localhost。設計中的
   商戶專屬防火牆只允許私人檢查來源 `35.199.192.0/19`，以 VM 實際 service account
   限定目標，且只開放 `tcp:9999`；不可為排錯將該 port 對公網開放。

首次建立時依 [首次共用通知流程](../../01_share-resources/README.md#首次共用通知) 確認專案、權限與管道；`05_setup-telegram-monitoring.sh` 僅限獲明確授權的首次建立。既有共用資源不重跑 `05`，更新依 [既有轉送更新流程](../../01_share-resources/README.md#既有轉送更新) 的人工發布關卡處理。若需執行共用 API 腳本，須先取得涵蓋其全部專案層級變更的明確授權。

共用通知就緒且獲准後，設定一次共用監控：

```bash
bash 03_co-signer/scripts/11_setup-monitoring-shared.sh
```

每商戶安裝、配對及啟用完成，且私人 `/check` 可連線後執行：

```bash
bash 03_co-signer/scripts/12_setup-merchant-monitoring.sh echox
```

相依指令為 Bash、`gcloud`、`curl`、`jq`。Monitoring API 認證使用
`gcloud auth print-access-token` 與 curl 標頭管線，不用 Python；token 不進入命令參數、
檔案、日誌或 shell 追蹤，請勿自行輸出 token。API 只連固定
`https://monitoring.googleapis.com`，不跟隨重新導向。

每商戶有獨立的 Service Directory service／endpoint、私人健康檢查及告警政策，
共用 Slack 與 Telegram 管道。既有僅 Slack 政策須經授權明確遷移，見 [Telegram 手冊](../monitoring/TelegramMonitoring.md)。檢查要求 `GET /check` 回傳 HTTP 200 且 JSON `$.status` 為字串
`UP`；這是就緒檢查，不保證每筆交易簽署成功。設計為每五分鐘檢查、逾時 10 秒，
至少兩個來源時序失敗並持續五分鐘才開啟事件通知；Google API 對設定的接受情況、私人檢查來源時序及政策行為仍待
驗證，且受排程影響，不保證故障後五分鐘內通知，也不設定恢復通知。

VM 一般停止、啟動或重設會保留私人 IP，但刪除重建後可能改變。若 endpoint
與目前 VM 私人 IP 不符，腳本指出漂移並停止，不自動覆寫或刪除重建。操作人員應先
確認專案、商戶、VM 的目前私人 IP、網路及 endpoint，再經授權手動更新 endpoint，
重新執行商戶腳本並驗證私人連線與健康檢查。手動更新前先確認 Google 文件及實際介面，
不要擅自刪除或覆寫其他 endpoint。

排查時先確認 Slack workspace、頻道授權及私人頻道邀請，再確認必要 API、IAM、VM
私人 IP、服務監聽位置與防火牆；權限或網路查詢失敗不能當作資源不存在。Slack 測試
通知不等於完整告警驗證；停用服務或模擬故障須事先明確核准，不得擅自停止正式
Co-Signer，也不得輸出憑證或敏感管道資料。

私人 Uptime Check 建立失敗時，即使腳本只顯示一般錯誤、沒有 IAM 提示，仍應請具備
權限的管理員依 [Google 私人檢查文件](https://docs.cloud.google.com/monitoring/uptime-checks/private-checks#authorize-service-account)
排查呼叫者權限、服務代理與 Service Directory 授權。確認需要補授權時，服務代理為
`service-PROJECT_NUMBER@gcp-sa-monitoring-notification.iam.gserviceaccount.com`，相關角色為
`roles/servicedirectory.viewer` 與 `roles/servicedirectory.pscAuthorizedService`；不得僅憑
一般錯誤推論服務代理不存在或缺少角色，亦不得由腳本變更 IAM。
若 Google 自動授權明確失敗，請管理員確認後手動授予這兩個角色，再重跑腳本。

正式端到端驗證須另獲明確核准：先確認私人檢查可連到 `/check`，再使用受控的
Monitoring 測試告警確認 Slack 和 Telegram 均收到開啟通知；不得製造正式環境故障。
另須確認公網及未授權身分無法呼叫 Cloud Run、Eventarc 能觸發且只傳送業務必要內容；
Pub/Sub 測試訊息只驗證轉送，測試通知本身不能證明此流程有效。

## 安全注意事項

- `co-signer.env` 是本機產生的 runtime 設定，已加入 `.gitignore`，不可提交。
- Pairing token、MySQL password、private key 與 service-account JSON 不得放入 Git。
- 執行前確認 `global-env/env.sh` 指向正確的 GCP project。
- `scripts/env/env.sh` 與 `scripts/env/env-merchant-<merchant>.sh` 只放非機密資源設定。

## 本地驗證

```bash
for f in 03_co-signer/scripts/*.sh 03_co-signer/tests/*.sh; do bash -n "$f" || exit 1; done
bash 03_co-signer/tests/monitoring-tests.sh
bash 03_co-signer/tests/monitoring-firewall.sh
bash 01_share-resources/tests/monitoring-api.sh
bash 03_co-signer/tests/monitoring-payloads.sh
bash 01_share-resources/tests/monitoring-apis.sh
git diff --check
```

上述監控測試使用假資料與模擬雲端命令。
舊版 `03_co-signer/tests/scripts.sh` 依賴本機商戶設定，執行前須確認隔離及所有雲端命令
均已模擬，否則跳過，不可使用實際認證。
