# Beta 按照正式站流程做減法：實作計畫

> **狀態：已獲准實作，尚未完成。** 不新增、改寫或執行自動測試；交由使用者依手冊逐項操作驗收。以下核取方塊為實作紀錄。

> **原架構已停止執行。** 舊步驟中的正式站 Bash 委派、跨環境共用程式碼及只清除 Python 測試，與[修正後規格](../specs/2026-12-03-beta-production-first-design.md)不符，不再作為實作指示。環境層通知入口已確認放在 `beta/01_share-resources`；Main App 專用網路留在 `beta/02_main-app`。保留已知核准的資源拓撲及人工驗收要求。

**目標：** 移除 Beta 自創的部署及預檢流程，以正式站的編號、腳本與順序為基準，只保留書面核准的差異。

**架構：** 正式站維持既有預設，Beta 入口載入自己的環境設定後沿用同用途的建立及讀回邏輯。兩個操作模組各自驗收；共用通知採正式站既有做法，只佈建一份 Beta 管道供兩者使用。

**技術：** Bash、`gcloud`、`jq`、既有系統工具、Cloud Build、Cloud Run、Cloud Monitoring。不另外要求安裝 Python。

## 全域限制

- **最高優先要求：按照正式站流程做減法，不另造 Beta 專屬流程。** 以[已確認規格](../specs/2026-12-03-beta-production-first-design.md)為準；任務審查先比較正式站步驟，再審查新增程式碼。未核准的流程差異停下來確認。
- `beta/01_share-resources` 只管理 Beta 內確實共用的環境層資源。應用程式專用資源留在各自的模組。不改正式站預設，Beta 不載入正式站 Bash 或環境設定，不新增部署鎖、專用 Storage bucket、分支最新 SHA 核對或 GitHub 權限。
- **正式站與 Beta 本次新建的資源**一律遵循 [gcp-infra](../../../.opencode/skills/gcp-infra/SKILL.md)。在各建立步驟記明資源範圍、擁有者、使用者和依賴；名稱以該環境 `PROJECT_NAME` 加用途推導，支援描述欄位就說明用途及所屬環境／模組。環境檔只放非機密人工輸入，不放衍生值。`gcloud` 指令前註明目的與影響，指定專案及適用區域；先核對身分與範圍，只有查詢成功且明確不存在才建立。寫入後讀回，不相容就停，不自動刪除、重建或覆寫。依用途區分建置、部署、執行身分，沿用 `99_remove-exec-iam-account-role.sh` 撤銷本次新增的所有暫時角色與模擬身分 binding，不動既有 binding。此規範不要求重建或改名既有資源；正式 Resource Manager Tag 政策仍照 Beta 已核准範圍。
- 不做 TDD，不新增、改寫或執行自動測試或 mock。只移除確認屬於本次新增且實際依賴 Python 的測試，不補寫；若歸屬不明或包含既有工作就先停下確認，不刪除。單純用來阻擋 Python 被呼叫的 Bash 哨兵不算 Python 相依。實作後僅做靜態核對，實際驗收由使用者依操作手冊逐項執行。
- 未收到實作指示前不改任何腳本或測試。日後在既有工作區實作，先盤點兩個 repo 並保護既有變更，依任務前後快照審查（含未追蹤檔）。不操作 GCP、不讀取秘密、不暫存、不提交、不推送。

---

### Task 1: 共用設定、正式 Tag 與 Main App 網路

- [ ] 搬移 VPC／subnet／Router、NAT／出口 IP 的正式站 Beta 分支邏輯至 Beta 對應入口，移除委派。僅載入 Beta 設定與輔助程式，保留步驟編號、既有拓撲檢查與正式 Tag 讀回，不改正式站檔案。對照 `gcp-infra` 補 input 註解與資源範圍；只以靜態檢查驗證。

**正式站基準：** `01_share-resources/scripts/03_create-vpc.sh`、`02_main-app/scripts/{12_create-main-app-subnet,13_create-router-nat,23_get-public-ip}.sh`。

**檔案：** `beta/global-env/env.sh`、`beta/02_main-app/scripts/{00_env,03_create-vpc,12_create-main-app-subnet,13_create-router-nat,22_verify-network,23_get-public-ip}.sh`、`beta/02_main-app/scripts/env/env.sh`、`beta/02_main-app/scripts/lib/strict.sh`；移除 `beta/02_main-app/scripts/lib/network.py`。共用輸入及 Tag 函式放 `beta/global-env/validate.sh`，僅支援兩模組共同需要的驗證，不作為新操作入口。

- [ ] 保留兩個模組的 `00_env.sh` 為入口，先清除繼承的 `PROJECT_NAME` 並載入 `beta/global-env/env.sh`，用 `[[ ${PROJECT_NAME:-} =~ ^[a-z]([a-z0-9-]*[a-z0-9])?$ ]]` 擋掉無效值，讓各服務再檢查組合名稱的長度限制。網路名稱以 `${PROJECT_NAME}-vpc`、`${PROJECT_NAME}-main-app-{subnet,router,egress-ip,nat}` 組合，不把衍生值放回 env。
- [ ] `validate.sh` 提供 `beta_resolve_project_tag`：接收核准的 `BETA_PROJECT_TAG_KEY`（環境輸入為 `tagKeys/` 加數字）；以 `gcloud resource-manager tags values list --parent="$BETA_PROJECT_TAG_KEY" --project="$GOOGLE_PROJECT_ID" --format=json` 及 `jq` 精確比對 `.shortName == $project_name`，只接受一個合法的 `tagValues/` 識別；失敗、空值、多筆均停止。回傳識別供同一操作步驟使用，不建立 Tag key 或 value。各資源依官方支援方式於建立時附加或建立後直接綁定，並使用該資源的完整名稱與適用位置查回**直接**綁定；失敗明示結果待確認，不回滾資源。必要例外記在 `beta/README.md`，不對共用專案附加 Tag。
- [ ] 沿用正式站 VPC→subnet→Router／固定 IP／NAT 的建立方式。讀回驗證目標 VPC 為自訂模式、專用 `10.20.0.0/24`、NAT 只涵蓋該 subnet 且使用同一預留 IPv4；保留拓撲人工核准及既有重疊、非預期連接、查詢錯誤時停止的保護，不複製 Python 分派器。VPC、subnet、Router、預留 IP 都套正式 Tag；NAT 設定列例外。

### Task 2: 單一 Main App 自動部署

**正式站基準：** `02_main-app/scripts/20_create-production-trigger.sh`、`../frozen-runner/cicd/prod/{cloudbuild-release.yaml,cloudbuild-deploy.yaml,Dockerfile}`。

**檔案：** `beta/02_main-app/scripts/20_create-auto-deploy-trigger.sh`、`../frozen-runner/cicd/beta/{cloudbuild-auto-deploy.yaml,release.sh}`；移除 `../frozen-runner/cicd/beta/check-db.mjs`，不改正式站部署檔。

- [ ] 20 入口先驗證 Task 1 的 `PROJECT_NAME`，trigger 名稱為 `${PROJECT_NAME}-auto-deploy`。Bash／`jq` 核對 repo、建置服務帳號、`^develop$` push、`cicd/beta/cloudbuild-auto-deploy.yaml`、啟用狀態及 `_PROJECT_NAME`、`_PROJECT_TAG_KEY` 兩個必要的非機密 substitutions；沒有同名才建立，漂移不修改。保留手冊中的既有 trigger 盤點，不刪除其他 trigger。
- [ ] 建置沿用正式站 Dockerfile 的 `app`／`migration` target，兩張映像使用同一個 `COMMIT_SHA` 並推送。以 `IMAGE:COMMIT_SHA` 交接，移除專用 digest 解析及檔案。Cloud Build 的 `_PROJECT_NAME` 只能由 trigger 傳值，部署腳本在第一筆寫入前驗證；衍生網路與工作負載名稱，不用硬編碼的名稱繞過驗證。
- [ ] 沿用 `gcloud run jobs deploy` → `gcloud run jobs execute --wait` → `gcloud run deploy`；migration 失敗停止。App／migration 各用對應執行身分與 Secret，同用 Beta VPC `all-traffic`，掛載既有 `echox-beta:asia-east1:echox-beta-postgresql` 並走 socket。比照 Task 1，以 `_PROJECT_TAG_KEY` 與 `_PROJECT_NAME` 在第一次資源寫入前解析正式 Tag，依 Cloud Run 官方方式綁定 service、job 並讀回；保留 `/api/health` HTTP 啟動探測並讀回新 `Ready` 修訂版本，不變更入口設定。移除兩個額外預檢 Job。

### Task 3: Co-Signer 沿用正式站 VM 建立順序

**正式站基準：** `03_co-signer/scripts/{00_enable-apis,01_setup-exec-iam-account-role,04_create-cloud-kms-keyring,05_create-merchant-cloud-kms,08_create-vm,99_remove-exec-iam-account-role}.sh`。

**檔案：** `beta/03_co-signer/scripts/{00_enable-apis,00_env,01_setup-exec-iam-account-role,04_create-cloud-kms-keyring,05_create-merchant-cloud-kms,08_create-vm,08_verify-vm}.sh`、`beta/03_co-signer/scripts/env/{env,env-merchant-echox}.sh`；移除 `beta/03_co-signer/scripts/lib/preflight.py`。

- [ ] `00_env.sh` 沿用 Task 1 的驗證；`08_verify-vm.sh` 及 `08_create-vm.sh` 用準確專案／名稱／zone 的 `gcloud` JSON 做唯讀比對。查詢失敗立即停止；VM 存在且相符不重建、不配對，漂移停止。不存在且獲准才沿用正式站建立路徑：`default` 網路、`asia-east1-a`、`e2-medium`、100 GB。略過正式站 02、03、06、07 的專用 subnet／外部 MySQL 相關步驟。
- [ ] 沿用正式站 API、IAM、KMS 與 VM 命令，Beta 不讀正式站 env，保持既有綁定；依 Google 支援清單對新 VM、保留 IP、服務帳號、KMS key ring 等可標記資源套 Tag，必要且不受支援的 KMS CryptoKey 等逐項記載。沿用正式站 `99` 清理由本次建立的 binding，保留 VM 內本機 MySQL 的套件文件交接，不猜命令。

### Task 4: 在 `beta/01_share-resources` 建置 Beta 共用通知

**正式站基準：** `01_share-resources/scripts/{02_enable-apis,05_setup-telegram-monitoring,06_setup-slack-monitoring,07_test-slack-monitoring,99_remove-exec-iam-account-role}.sh`、`docs/monitoring/{SlackMonitoring,TelegramMonitoring,SharedMonitoringOperations}.md`。

**檔案：** `beta/01_share-resources/scripts/{00_env,05_setup-telegram-monitoring,06_setup-slack-monitoring,07_test-slack-monitoring}.sh`、`beta/01_share-resources/scripts/lib/`、`beta/01_share-resources/functions/telegram-notifier/`、`beta/01_share-resources/README.md`、`beta/global-env/env.sh`（非機密 Beta 輸入）。正式站檔案僅作參考；已處理的正式站 Python 移除另計。

- [ ] 以正式站 Slack 建立／人工收件驗證及 Telegram Secret 參照→Pub/Sub→轉送為範本，將執行所需腳本及轉送程式複製到 `beta/01_share-resources`，不依賴正式站路徑。由此模組佈建一次；兩個應用程式只使用同一組 `MONITORING_SLACK_CHANNEL`、`MONITORING_TELEGRAM_CHANNEL`。以 `projects/${GOOGLE_PROJECT_ID}/notificationChannels/` 核對管道所屬專案（數字專案編號須經查證），並核對核准的 Beta 目的地，禁止正式站管道；不印出秘密或要求操作人員貼出秘密值。
- [ ] 保留既有通知預檢、同名漂移處理和測試政策清理。依 Task 1 的 Tag 合約標記新建且受支援的資源（例如 Pub/Sub、Secret、Cloud Run 服務、測試告警政策）；通知管道等必要例外記入清單。只對確實需要的受支援資源加入 Tag 控制，不新建正式站流程沒有的功能。
- [ ] **正式站新增的 Python 呼叫一併移除**：`07_test-slack-monitoring.sh` 改用既有系統工具從 `/dev/urandom` 取 16 位元組並轉為 32 位小寫十六進位，產生失敗或格式不符就停，從工具檢查移除 `python3`。`monitoring-api.sh` 使用同一個 Unix 時間戳計算結束與往前 1,200 秒的起點，對 GNU／BSD `date` 使用相容寫法輸出 UTC RFC 3339；保留原查詢時間窗、錯誤處理與通知流程，不新增工具相依套件。

### Task 5: Main App 監控沿用正式站 24

**檔案：** 新增 `beta/02_main-app/scripts/24_setup-main-app-monitoring.sh`；修改 `beta/global-env/env.sh`、`beta/02_main-app/README.md`；僅在需要重用時修改 `02_main-app/scripts/lib/main-app-monitoring.sh`，正式站繼續只找既有資源。

- [ ] 24 入口保留正式站預覽／`--apply` 介面。讀取 `MAIN_APP_MONITORING_URL`；未填印出「待入口交接」後停止該步驟，不查寫 Main App 監控，也不阻擋 Co-Signer。接受交接與核准的 HTTPS 基底網址，不含帳密、路徑、query 或 fragment；監控路徑固定 `GET /api/health` 且 `.httpCheck.acceptedResponseStatusCodes=[{"statusValue":200}]`。
- [ ] 查詢成功後依 Beta 設定配對檢查與政策：一筆沿用正式站讀回及有限更新、零筆只建立缺少的資源、重名或不可識別就停。必要且不支援的 Uptime Check 列例外；新告警政策附正式 Tag 並讀回，使用 Task 4 的兩個 Beta 管道。不建立或修改入口。

### Task 6: Co-Signer 監控沿用正式站 11／12

**檔案：** 新增 `beta/03_co-signer/scripts/{11_setup-monitoring-shared,12_setup-merchant-monitoring}.sh`；現有 `03_co-signer/scripts/{11_setup-monitoring-shared,12_setup-merchant-monitoring}.sh` 僅在必要時抽共用、保留正式站預設；修改 `beta/03_co-signer/README.md`。

- [ ] 沿用 11 確認通知與監控共用設定、12 以既有 VM 私人 IP 設定 Service Directory、限定目標的私網防火牆及 Cloud Monitoring 檢查。使用 Beta 專用通知、既有 VM 不重建，不依賴 Main App 網址，不開公網連接埠。對新告警政策、支援正式 Tag 的防火牆規則等標記並讀回；Service Directory／Uptime Check 等必要例外逐項記錄。

### Task 7: 清除新增的 Python 測試相依、交付逐項操作手冊

**檔案：** `beta/{README.md,02_main-app/README.md,03_co-signer/README.md}`，以及既有三份 Beta 實作計畫，於文件頂端標示本計畫取代衝突的流程。

- [ ] 確認本次新增且實際依賴 Python 的測試後移除，不補寫。盤點的候選是 `01_share-resources/tests/{share-role-slack,slack-setup,slack-smoke-test}.sh`、`beta/02_main-app/tests/{scripts,trigger,release}.sh`、`beta/03_co-signer/tests/scripts.sh`。未確認歸屬先保留並回報；不動其他既有測試或 Bash 哨兵。只同步移除文件對已移除案例的執行指引。
- [ ] 手冊從 repo 根目錄列正式站對應命令、Beta 範圍、略過條件、`99` 暫時權限清理及例外清單。每步寫清前置條件、指令、預期讀回、可略過及必須停止的情況，供使用者親自試。正式站新增的共用監控另列可比對的通知與時間窗檢查；不安排透過製造故障驗收正式站。
- [ ] 授權後的驗收手冊只辦一次初始固定出口核對、資料庫連通確認與受控的 Beta 告警驗收，不新增自動部署工作流程。核對實際來源 IP 和預留 IP、新修訂版本就緒、`/api/health` 的 HTTP 200、私網 `/check` 的 HTTP 200 與 `UP`，再以 Cloud Monitoring 受控事件確認 Beta Slack／Telegram 收件。未交接時 Main App 持續監控不得宣告通過。
- [ ] 只做靜態檢查：對本次變更的操作腳本用 `bash -n`，檢查兩個 repo 的 `git diff --check` 及未追蹤檔；搜尋正式站及 Beta 本次新增／修改的腳本是否仍呼叫 Python，檢查已移除檔案是否仍有引用。對照 `gcp-infra` 核對新資源的範圍、命名、描述、權限、先查後建與讀回；不執行測試、mock 或資源操作，不暫存、不提交、不推送。
