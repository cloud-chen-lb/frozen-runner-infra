# Beta 腳本目錄整理計畫

> 本計畫僅保留為歷史紀錄。凡與[正式站優先實作計畫](2026-12-03-beta-production-first.md)衝突的流程、腳本及驗證方式，以後者為準；不要依本頁執行佈建。

> 下方步驟僅供查閱歷史，不得照此實作或執行。

**目標：** Beta 以正式站的目錄、檔名及編號逐步操作。
**架構：** 具名 Bash 入口沿用原實作，設定與內部輔助檔各自集中；不再公開 `run.sh` 分派入口。
**技術：** Bash、Python、gcloud mock。

### Task 1: 對齊目錄及檔名

- [ ] 共用設定移至 `beta/global-env/env.sh`；各模組使用 `scripts/00_env.sh`、`scripts/env/env.sh`，Co-Signer 商戶使用 `scripts/env/env-merchant-echox.sh`。Python 預檢移至 `scripts/lib/`；拓撲文件內容併入 Main App 手冊。
- [ ] Main App 入口置於 `scripts/`：`03_create-vpc.sh`、`12_create-main-app-subnet.sh`、`13_create-router-nat.sh`、`20_create-auto-deploy-trigger.sh`、`22_verify-network.sh`、`23_get-public-ip.sh`。既有正式站腳本只允許調整 Beta helper 引用路徑，不改正式站預設或 GCP 旗標。
- [ ] Co-Signer 入口置於 `scripts/`：`00_enable-apis.sh`、`01_setup-exec-iam-account-role.sh`、`04_create-cloud-kms-keyring.sh`、`05_create-merchant-cloud-kms.sh`、`08_create-vm.sh`、`08_verify-vm.sh`。保留既有 VM 預檢及固定商戶；可沿用正式站 `echox` 參數介面，但不得接受其他商戶。
- [ ] 刪除舊入口，更新兩份手冊、Beta 導覽與 mocks。讓測試直接呼叫新入口，保留不接受任意參數及既有資源無寫入的驗證。
- [ ] 跑 Main App network／trigger／release／image-build 及 Co-Signer mocks、Bash 語法、路徑檢查與 `git diff --check`。不提交、不暫存、不變更 GCP、不改應用程式 repo。
