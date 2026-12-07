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

1. [共用通知](01_share-resources/README.md)
2. [Main App](02_main-app/README.md)
3. [Co-Signer](03_co-signer/README.md)

Slack 與 Telegram 的設定方式用正式站同一份說明，路徑改走 Beta：

- [Slack](../docs/monitoring/SlackMonitoring.md)
- [Telegram](../docs/monitoring/TelegramMonitoring.md)

## 清理

各模組完成後，移除該模組執行角色對執行帳戶的 binding。不刪除已建立的角色或其他資源：

```bash
bash beta/01_share-resources/scripts/99_remove-exec-iam-account-role.sh
bash beta/02_main-app/scripts/99_remove-exec-iam-account-role.sh
bash beta/03_co-signer/scripts/99_remove-exec-iam-account-role.sh
```
