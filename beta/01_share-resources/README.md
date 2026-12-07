# 共用通知

從 repo 根目錄執行。確認 `beta/global-env/env.sh` 已指向 Beta 專案，並填 `scripts/env/env.sh` 裡這一步需要的非機密欄位。不要載入正式站設定，也不要把 token 或 Secret 值寫進檔案。

Slack App、Bot Token、收件測試見 [Slack 手冊](../../docs/monitoring/SlackMonitoring.md)。Telegram Bot、Chat ID、Secret 版本見 [Telegram 手冊](../../docs/monitoring/TelegramMonitoring.md)。兩份手冊的操作方式相同；指令路徑用本頁的 `beta/` 路徑，不要執行手冊裡沒有 `beta/` 的正式站指令。Beta 沒有 `02_enable-apis.sh`。

## 腳本一覽

| 腳本（位於 `scripts/`） | 作用 |
| --- | --- |
| `00_env.sh` | 載入 Beta 設定供其他腳本使用，不單獨執行。 |
| `01_setup-exec-iam-account-role.sh` | 建立或更新暫時執行角色，並授予執行帳戶。 |
| `06_setup-slack-monitoring.sh` | 首次建立共用 Slack 通知管道。 |
| `07_test-slack-monitoring.sh` | 互動驗證既有 Slack 管道，建立並清理臨時測試政策。 |
| `05_setup-telegram-monitoring.sh` | 首次建立共用 Telegram 通知資源。 |
| `99_remove-exec-iam-account-role.sh` | 移除執行帳戶的這個角色 binding，不刪除資源。 |

## 首次共用通知

`01` 本身要由已能建立自訂角色並修改專案 IAM 的帳戶執行。

```bash
bash beta/01_share-resources/scripts/01_setup-exec-iam-account-role.sh
```

1. 依 [Slack 手冊](../../docs/monitoring/SlackMonitoring.md) 確認 Beta 工作區、頻道與 Bot Token。把頻道名稱填入 `MONITORING_SLACK_CHANNEL_NAME`，`MONITORING_SLACK_CHANNEL` 留空，然後執行：

   ```bash
   bash beta/01_share-resources/scripts/06_setup-slack-monitoring.sh
   bash beta/01_share-resources/scripts/07_test-slack-monitoring.sh
   ```

   收件通過後，把輸出的完整管道資源名稱填回 `MONITORING_SLACK_CHANNEL`。管道已建立時不要重跑 `06`。

2. 依 [Telegram 手冊](../../docs/monitoring/TelegramMonitoring.md) 準備 Bot、Chat ID，以及既有 Secret 的名稱與已啟用版本。填 `MONITORING_TELEGRAM_TOPIC`、`TELEGRAM_CHAT_ID`、`TELEGRAM_TOKEN_SECRET`、`TELEGRAM_TOKEN_SECRET_VERSION`；`MONITORING_TELEGRAM_CHANNEL` 初次留空。然後執行：

   ```bash
   bash beta/01_share-resources/scripts/05_setup-telegram-monitoring.sh
   ```

3. 把 `05` 輸出的完整管道名稱回填 `MONITORING_TELEGRAM_CHANNEL`。兩個應用程式共用這一組識別碼。接著依 [Main App 監控](../02_main-app/README.md#健康監控) 或 [Co-Signer 監控](../03_co-signer/README.md#配對後監控) 接上。

失敗時先看腳本印出的缺項或已建立資源，不要假設回滾，也不要直接重跑。

## 撤銷執行者權限

```bash
bash beta/01_share-resources/scripts/99_remove-exec-iam-account-role.sh
```

只移除這個執行角色對 `EXEC_IAM_ACCOUNT` 的 binding。通知服務自己的執行身分不在這一步撤銷。
