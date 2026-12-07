# Beta Co-Signer

從 repo 根目錄執行。確認 `beta/global-env/env.sh` 指向 Beta，區域為 `asia-east1`。商戶非機密設定在 `scripts/env/env-merchant-<merchant>.sh`。不要執行正式站腳本，不要把密碼、Pairing Token 或私鑰寫進設定檔。

Beta 使用既有 `default` 網路，不建立專用 subnet、外部 MySQL 或資料庫使用者，因此不執行正式站的 `02`、`03`、`06`。測試期間依官方說明以 `start` 命令加上 `--enable-mysql`，`07` 輸出的三個 MySQL 欄位留空。安裝、配對與 Console 作業見 [新增商戶](../../docs/co-signer/NewMerchantCosigner.md) 與 [Safeheron Console](../../docs/co-signer/SafeheronConsole.md)；那些文件的建立指令仍以本頁為準。

## 腳本一覽

| 腳本（位於 `scripts/`） | 作用 |
| --- | --- |
| `00_env.sh` | 載入設定，不單獨執行。 |
| `00_enable-apis.sh` | 啟用 Cloud KMS、Compute、IAM API。 |
| `01_setup-exec-iam-account-role.sh` | 建立或核對暫時執行角色。 |
| `04_create-cloud-kms-keyring.sh` | 建立共用 key ring。 |
| `05_create-merchant-cloud-kms.sh` | 建立商戶服務帳戶與 CryptoKey。 |
| `07_print-merchant-co-signer-env.sh` | 輸出 MySQL 欄位留空的設定範本。 |
| `08_create-vm.sh` | 建立商戶 VM 與固定 IP。 |
| `09_add-vm-ssh-key.sh` | 設定臨時 SSH 公鑰及限制來源的防火牆。 |
| `10_remove-vm-ssh-key.sh` | 移除臨時 SSH 公鑰及防火牆規則。 |
| `11_setup-monitoring-shared.sh` | 確認共用管道並建立監控 namespace。 |
| `12_setup-merchant-monitoring.sh` | 設定商戶私人健康檢查與告警。 |
| `99_remove-exec-iam-account-role.sh` | 移除執行帳戶的這個角色 binding。 |

## 既有 VM

既有 VM 不要重建或重新配對。新建前須先確認商戶設定、目標 VM 和固定 IP 的現況。

## 新建

```bash
bash beta/03_co-signer/scripts/00_enable-apis.sh
bash beta/03_co-signer/scripts/01_setup-exec-iam-account-role.sh
bash beta/03_co-signer/scripts/04_create-cloud-kms-keyring.sh
bash beta/03_co-signer/scripts/05_create-merchant-cloud-kms.sh echox
bash beta/03_co-signer/scripts/07_print-merchant-co-signer-env.sh echox
bash beta/03_co-signer/scripts/08_create-vm.sh echox
```

將 `echox` 換成對應商戶設定的名稱。需要臨時 SSH 時執行 `09_add-vm-ssh-key.sh echox`，安裝後執行 `10_remove-vm-ssh-key.sh echox`。

VM、開機磁碟與固定 IP 的帳單 Label 分別是 `vm`、`storage`、`ip`。CryptoKey 是 `kms`。key ring、服務帳戶與防火牆不在對照表，不另外標記。

## 配對後監控

先完成 [共用通知](../01_share-resources/README.md#首次共用通知)。排查方式見 [監控操作手冊](../../docs/co-signer/MonitoringOperations.md#co-signer-健康監控)，指令用本頁路徑。

```bash
bash beta/03_co-signer/scripts/11_setup-monitoring-shared.sh
bash beta/03_co-signer/scripts/12_setup-merchant-monitoring.sh echox
```

`12` 只讀既有 VM 私人 IP，檢查私人 `GET /check` 與 TCP 9999。不開放公網，也不重建 VM。既有且只接 Slack 的相容政策，要加 Telegram 時改執行：

```bash
bash beta/03_co-signer/scripts/12_setup-merchant-monitoring.sh echox --migrate-telegram
```

## 清理

```bash
bash beta/03_co-signer/scripts/99_remove-exec-iam-account-role.sh
```
