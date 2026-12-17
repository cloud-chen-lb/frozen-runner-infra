# Safeheron Co-Signer 腳本

從專案根目錄執行，先取得明確授權。確認 `global-env/env.sh` 的 `PROJECT_NAME`、`GOOGLE_PROJECT_ID`、`GOOGLE_PROJECT_REGION`、`EXEC_IAM_ACCOUNT`，以及 `03_co-signer/scripts/env/env.sh` 的非機密資源設定。每商戶建立 `scripts/env/env-merchant-<merchant>.sh`，設定 `VM_ZONE`、`VM_MACHINE_TYPE`、`VM_VPC_NETWORK`、`VM_SSH_SOURCE_CIDR`；來源 CIDR 不可是 `0.0.0.0/0`。商戶 slug 以小寫字母開頭，僅含小寫英數及連字號。密碼、Pairing Token 和私鑰不得提交或放入設定檔。

## 腳本一覽

| 腳本（位於 `scripts/`） | 作用 |
| --- | --- |
| `00_env.sh` | 載入設定供其他腳本使用，不單獨執行。 |
| `00_enable-apis.sh` | 啟用模組所需 API。 |
| `01_setup-exec-iam-account-role.sh` | 設定執行者佈建角色。 |
| `02_create-cosigner-subnet.sh` | 建立共用 subnet。 |
| `03_create-mysql-instance.sh` | 建立共用 MySQL。 |
| `04_create-cloud-kms-keyring.sh` | 建立共用 KMS keyring。 |
| `05_create-merchant-cloud-kms.sh` | 建立商戶 KMS key。 |
| `06_create-mysql-database-user.sh` | 建立商戶資料庫及使用者，密碼由終端或 stdin 輸入。 |
| `07_print-merchant-co-signer-env.sh` | 輸出商戶 runtime 設定範本，秘密值為佔位符。 |
| `08_create-vm.sh` | 建立商戶 VM 與固定 IP。 |
| `09_add-vm-ssh-key.sh` | 設定限制來源的 SSH 防火牆與臨時公鑰。 |
| `10_remove-vm-ssh-key.sh` | 移除該 SSH 公鑰與防火牆規則。 |
| `99_remove-exec-iam-account-role.sh` | 撤銷執行者角色綁定，不刪除資源。 |

## 共用資源

先完成 [共用網路](../01_share-resources/README.md#網路資源) 的 VPC 與 Private Services Access，再依序執行：

```bash
bash 03_co-signer/scripts/00_enable-apis.sh
bash 03_co-signer/scripts/01_setup-exec-iam-account-role.sh
bash 03_co-signer/scripts/02_create-cosigner-subnet.sh
bash 03_co-signer/scripts/03_create-mysql-instance.sh
bash 03_co-signer/scripts/04_create-cloud-kms-keyring.sh
```

## 個別商戶

將 `MERCHANT_SLUG` 換成實際商戶：

```bash
bash 03_co-signer/scripts/05_create-merchant-cloud-kms.sh MERCHANT_SLUG
bash 03_co-signer/scripts/06_create-mysql-database-user.sh MERCHANT_SLUG
bash 03_co-signer/scripts/07_print-merchant-co-signer-env.sh MERCHANT_SLUG
bash 03_co-signer/scripts/08_create-vm.sh MERCHANT_SLUG
```

`07` 的密碼與 Pairing Token 是佔位符；實際 runtime 設定須安全保存，不得提交。VM 固定 IP 用於核准的 allowlist。安裝、配對、啟用及 Console 人工作業見 [新增商戶](../docs/co-signer/NewMerchantCosigner.md) 和 [Safeheron Console](../docs/co-signer/SafeheronConsole.md)。

### 安裝時的臨時 SSH

需要 SSH 安裝時先確認來源 CIDR，再執行：

```bash
bash 03_co-signer/scripts/09_add-vm-ssh-key.sh MERCHANT_SLUG
```

安裝完成後移除臨時公鑰及規則：

```bash
bash 03_co-signer/scripts/10_remove-vm-ssh-key.sh MERCHANT_SLUG
```

## 配對後監控

取得授權後依 [正式監控手冊](../04_monitor/README.md) 設定；商戶 VM 完成安裝、配對及啟用並確認私人 `/check` 可連線後：

```bash
bash 04_monitor/scripts/12_setup-cosigner-monitoring-shared.sh
bash 04_monitor/scripts/13_setup-merchant-monitoring.sh MERCHANT_SLUG
bash 04_monitor/scripts/14_attach-slack-to-merchant.sh MERCHANT_SLUG
bash 04_monitor/scripts/15_attach-telegram-to-merchant.sh MERCHANT_SLUG
```

`12` 只需共用設定一次；將 `MERCHANT_SLUG` 換成商戶代號，`14`／`15` 依所需通知選用。`13` 不接管道，setup／attach 不移除舊管道。不可將 TCP 9999 對公網開放。依資源 ID 人工判斷沿用或退役，詳見 [監控手冊](../docs/co-signer/MonitoringOperations.md#co-signer-健康監控)。

## 權限清理

完成所有佈建後才按需撤銷執行者角色綁定：

```bash
bash 03_co-signer/scripts/99_remove-exec-iam-account-role.sh
```
