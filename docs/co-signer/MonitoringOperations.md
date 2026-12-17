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

尚未在正式 GCP 驗證，取得授權後依 [正式監控手冊](../../04_monitor/README.md) 準備通知及權限。商戶 VM 完成安裝、配對與啟用，確認私人 `/check` 可連線後執行；不可將 TCP 9999 對公網開放。

```bash
bash 04_monitor/scripts/12_setup-cosigner-monitoring-shared.sh
bash 04_monitor/scripts/13_setup-merchant-monitoring.sh MERCHANT_SLUG
bash 04_monitor/scripts/14_attach-slack-to-merchant.sh MERCHANT_SLUG
bash 04_monitor/scripts/15_attach-telegram-to-merchant.sh MERCHANT_SLUG
```

`12` 共用一次，`13` 每商戶建立健康檢查和告警但不接管道，`14`／`15` 按需要選用。依資源 ID 判斷既有資源可沿用或需人工退役；setup 和 attach 不移除舊管道。正式驗收及退場需另行授權，測試通知不等於端到端驗收。

## 安全注意事項

- `co-signer.env` 是本機產生的 runtime 設定，已加入 `.gitignore`，不可提交。
- Pairing token、MySQL password、private key 與 service-account JSON 不得放入 Git。
- 執行前確認 `global-env/env.sh` 指向正確的 GCP project。
- `scripts/env/env.sh` 與 `scripts/env/env-merchant-<merchant>.sh` 只放非機密資源設定。

## 本地驗證

執行 `04_monitor/tests/*.sh` 與 `04_monitor/tests/telegram-push.test.cjs` 的本機模擬測試；不執行真實 GCP。
