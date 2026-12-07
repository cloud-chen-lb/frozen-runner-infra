# Beta Co-Signer 實作計畫

> 本計畫僅保留為歷史紀錄。凡與[正式站優先實作計畫](2026-12-03-beta-production-first.md)衝突的流程、腳本及驗證方式，以後者為準；不要依本頁執行佈建。

> 下方步驟僅供查閱歷史，不得照此實作或執行。

**目標：** 保留正式站的 VM、IAM、KMS 操作體驗，Beta 不另建 subnet 或外部 MySQL。

**架構：** Beta 單獨的入口與設定只讓操作者執行核准的原腳本；先確認現有 VM，存在時只查驗，不進入新建或配對流程。

**技術：** Bash、gcloud、Compute Engine、Cloud KMS、Safeheron Co-Signer。

## 全域限制

- 規格：[`beta/README.md`](../../../beta/README.md)。固定 `echox-beta`、`asia-east1-a`、`default` subnet，參考 VM `frozen-runner-beta-apicosigner` 為 `e2-medium`、100 GB。
- 不建 Cloud SQL MySQL、資料庫帳號、Co-Signer 專用 subnet、監控、外部 callback 或跨 VPC 路由。不開放 MySQL port。
- 不讀取或記錄現有 VM 的金鑰、憑證、環境檔或 Pairing Token。所有實際 GCP 寫入、Git commit 和 worktree 均須另行授權。

### 任務 1：可重用的 Beta Co-Signer 入口

**檔案：** 新增 `beta/03_co-signer/run.sh`、`beta/03_co-signer/env/{cosigner,merchant}.sh`、`beta/03_co-signer/tests/scripts.sh`。小幅調整 `03_co-signer/scripts/{00_env,00_enable-apis,01_setup-exec-iam-account-role,05_create-merchant-cloud-kms,08_create-vm}.sh`，以保留正式站預設的方式支援模式或設定路徑；檢查並更新受影響測試。

**介面：** `bash beta/03_co-signer/run.sh {verify|enable-apis|setup-exec-iam|kms-keyring|kms-key|create-vm}`；固定 Beta 專案、區域、VM 及商戶設定，不接受任意腳本或商戶參數。若 Main App 尚未建立共用 `beta/env/global.sh`，Co-Signer 使用自己的 Beta global 設定；不可改讀正式站設定。

- [ ] 寫 `tests/scripts.sh` mock：`verify` 在成功找到 VM 時沒有寫入命令；`create-vm` 已存在且符合規格時跳過、存在但漂移時非零、查詢錯誤時非零且無 create。只有成功列出且確認無目標 VM、相依 IAM/KMS 已通過時，才允許 `instances create frozen-runner-beta-apicosigner`，斷言 `--project=echox-beta --zone=asia-east1-a --machine-type=e2-medium --boot-disk-size=100G`、NIC `subnet=default`。所有操作的 mock 斷言不執行 `gcloud sql`／不啟用 Cloud SQL API／不建立 subnet。
- [ ] 跑 `bash beta/03_co-signer/tests/scripts.sh`，預期缺少 Beta 入口而失敗。
- [ ] 設定 `COSIGNER_DB_MODE=local`、`VM_ZONE=asia-east1-a`、`VM_MACHINE_TYPE=e2-medium`、`VM_VPC_NETWORK=default`、`VM_NAME_OVERRIDE=frozen-runner-beta-apicosigner`。共用載入器預設 `external`：只在 `external` 要求 MySQL／專用 subnet 欄位；`local` 使用更小的 API 和 provisioning 權限集合，並讓外部 MySQL 與 subnet 腳本在 `local` 立即拒絕執行，以免意外走到正式站路徑。
- [ ] `05`、`08` 允許由 Beta 入口明確指定商戶設定路徑，原路徑為預設。`08` 的 VM 名稱用 `${VM_NAME_OVERRIDE:-${PROJECT_NAME}-${MERCHANT_SLUG}-cosigner}`，其餘映像、磁碟及服務帳號建立流程沿用。啟動原腳本前，以成功的結構化 `list` 判斷目標及保留 IP 是否存在；其讀回不符、權限不足或查詢失敗時不繼續。
- [ ] 跑 `bash beta/03_co-signer/tests/scripts.sh`、`bash 03_co-signer/tests/scripts.sh`、`bash -n beta/03_co-signer/run.sh`。另補正式站 `external` 的 mock 測試，確認原 VM 命名和外部 MySQL 前置檢查不變。

### 任務 2：操作手冊與驗收

**檔案：** 新增 `beta/03_co-signer/README.md`，更新 `beta/README.md` 的導航。

- [ ] 從 repo 根目錄逐條列出 `bash beta/03_co-signer/run.sh verify`，及僅供獲准新建的 `enable-apis` → `setup-exec-iam` → `kms-keyring` → `kms-key` → `create-vm`。既有 VM 健康時停在 `verify`，不重新安裝、配對或啟動 MySQL。
- [ ] 新 VM 安裝只使用 Safeheron Console 下載的對應版本文件／CLI 說明，依該版本的本機 MySQL 啟動方式操作。無法確認指令就停在人工交接，不猜參數、不把指令寫進自動化。驗收只核對本機 MySQL 與 Co-Signer 服務，不開公網連接埠、不打外部 callback。
- [ ] 在本機跑 `bash beta/03_co-signer/tests/scripts.sh` 和 `git diff --check`，審查未追蹤的新檔。操作手冊說清楚 mock 檢查與實際 GCP 驗收的差異。
