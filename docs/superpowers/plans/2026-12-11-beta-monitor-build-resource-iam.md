# Beta 監控建置資源隔離 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 讓 beta Telegram 的共用 `monitor` 明確建置固定資源，不新增專案層級資料存取權。

**Architecture:** `02` 建來源 bucket，`03` 建服務身分，`04` 只設定 IAM，`05` 查 Chat ID，`06` 提交指定來源、映像及身分的建置並部署接線；`99` 不變。以[原設計的執行順序](../specs/2026-12-10-beta-telegram-simplification-design.md#telegram-首次佈建授權與部署順序)及下方任務 4、5 為準。

**Tech Stack:** Bash、gcloud、tar、GCP IAM。

## 全域限制

只改 beta；不呼叫真實 GCP、不讀實際環境設定值或認證資料、不變更預設帳戶、不暫存、不提交、不開 worktree。不擴大權限作為部署失敗回退。不自動移除既有雲端授權或資源。實作前確認工作區狀態，僅對任務範圍內的非機敏檔案建立前後快照，包含未追蹤檔案。

任務 1–3 保留當時的規劃與入口名稱供追溯；任務 3 的建置及 IAM 架構沿用，但舊入口分工與編號由任務 4、5 修正。`01`、`07`、`08`、`09`、`10`、商戶 `12`、`99` 的入口與行為不因拆分而改變。

### Task 1: 固定 Telegram 原始碼及映像資源（舊草稿，已由任務 3 取代）

**檔案：** `beta/01_share-resources/scripts/{04_setup-service-accounts.sh,lib/telegram-push-deploy.sh,lib/telegram-build-resources.sh}`、`beta/01_share-resources/tests/{service-accounts.sh,telegram-deploy.sh}`、beta 共用 README、Telegram 手冊。`01` 不使用新權限，`99` 不變。

**介面：** `04`、`05` 共用新 helper `telegram_build_resource_names`，由 `PROJECT_NAME`、`project`、`region` 組合 `build_bucket=${project}-telegram-source`、`build_repo=${PROJECT_NAME}-telegram-build`。映像 URI `${region}-docker.pkg.dev/${project}/${build_repo}/${PROJECT_NAME}-telegram-notifier`。

- [ ] 在既有 gcloud 替身測試新增斷言：`04` 只對指定 bucket 綁 `roles/storage.objectViewer`、指定 repo 綁 `roles/artifactregistry.writer`，只給 `monitor` 專案層級 `roles/logging.logWriter`；不查詢預設建置帳戶或授予 `roles/run.builder`。涵蓋查詢失敗停止、重跑保留標籤、`99` 不移除常駐角色。`05` 驗證 tar 封存檔、上傳到固定 bucket、`--source` 使用該物件、`--image` 使用固定 repo、`--build-service-account=projects/test-project/serviceAccounts/sample-monitor@test-project.iam.gserviceaccount.com`。上傳或建置失敗不繼續接線。先見紅燈。
- [ ] `04` 建立或沿用區域 Docker 儲存庫及啟用 uniform bucket-level access 的專用來源 bucket；使用明確範圍的成功查詢區分不存在及其他錯誤，不接手外專案 bucket。建立、更新以 `${PROJECT_NAME}=artifact-registry`、`${PROJECT_NAME}=gcs` 保存既有標籤。授予上述角色，保留原有 Pub/Sub 代理與帳戶層級 `actAs`。授權前準備建置資源；不再查預設帳戶。官方範圍依據：Artifact Registry Access Control、Cloud Storage IAM、Cloud Logging Access Control。
- [ ] `05` 用本機暫存 tar.gz 封裝 `package.json`、`package-lock.json`、`index.js`、`notifier.js`（不封裝目錄內其他檔案），清理本機暫存，使用每次部署的唯一物件路徑及不覆寫上傳。`gcloud run deploy` 維持 `--function=notifyTelegram`，使用 `--source=gs://...`、`--image`、`--build-service-account`，保留原執行身分及設定。不再依賴部署回傳中繼資料貼標。確認官方 CLI 旗標及安裝的 SDK 相容性。
- [ ] 兩支替身測試重跑轉綠；另執行 merchant monitoring 替身。同步文件：先由管理員重跑 `04`；資料授權在專用資源上，日誌例外、來源物件保留與真實 beta 權限仍需驗收；不把不確定的線上結果寫成已證實。

### Task 2: 服務帳戶資源層級技能守則

- [ ] 用獨立代理在變更前重現「期限壓力、專用帳戶、官方快捷範例」造成的專案級授權漏洞。
- [ ] 更新現有 `.opencode/skills/gcp-infra/SKILL.md`：個別資源綁定、可存取範圍、專案例外證據及核准、舊授權／繼承權限不等於腳本設定。
- [ ] 在新情境重測，確認能辨別固定部署目標不等於 IAM 隔離。此目錄既有 Git 忽略規則不改。

### Task 3: 從固定 bucket 建置並部署共用 GAR 映像（已核准修正）

**檔案：** `beta/01_share-resources/scripts/{04_setup-service-accounts.sh,lib/telegram-push-deploy.sh,lib/telegram-build-resources.sh}`、`beta/01_share-resources/functions/telegram-notifier/{Dockerfile,cloudbuild.yaml}`、`beta/01_share-resources/tests/{service-accounts.sh,telegram-deploy.sh}`、beta 共用 README、Telegram 手冊。若要確保 `05` 不能建立 bucket，移除 `01` 中只服務舊隱含原始碼部署的 bucket 建立權限及描述；不新增角色權限。`99` 不變。

**介面：** `build_bucket="${project}-${PROJECT_NAME}-telegram-mon-source"`；`build_repo="${PROJECT_NAME}-container-repository"`；`build_image="${region}-docker.pkg.dev/${project}/${build_repo}/${PROJECT_NAME}-telegram-notifier"`。Dockerfile 以 Node 22 安裝 lockfile，透過既有 Functions Framework 的 `notifyTelegram` HTTP target 啟動；Cloud Build config 用 `_IMAGE` 注入唯一的完整 tag，`images: ['${_IMAGE}']`，`options.logging: CLOUD_LOGGING_ONLY`。

- [ ] 擴充替身測試，先確認紅燈。涵蓋固定名稱、不建立或更新 GAR、同專案區域 Docker 類型、bucket 查詢失敗時不授權、共享物件權限邊界、`99` 保留常駐綁定；檢查不該發生行為時不用單獨 `! grep`。部署測試涵蓋封存白名單（fixture 包含不應上傳的檔案）、兩次使用不同 tag、固定 staging bucket、實際 digest 傳遞、build／digest 失敗不部署或接線，無 `run --source` 或明文 token。
- [ ] `04` 先確認共用 GAR 是同專案／區域的標準 Docker repo，查詢失敗就停止，不建立或更新 GAR。以既有 owner 查詢準備指定 bucket，保留其他 Label，完成前置資源後才設定 IAM；`monitor` 授予指定 bucket 的 objectViewer、共用 GAR 的 writer，專案只授予 logWriter；其他原有綁定與 `99` 不變。
- [ ] `05` 白名單壓縮本機原始碼與 Dockerfile 到臨時 `.tgz`，用 `gcloud builds submit 本機封存檔 --gcs-source-staging-dir=gs://固定bucket/固定前綴 --config=... --service-account=... --substitutions=_IMAGE=固定映像:唯一tag --suppress-logs --format=json` 讓 SDK 直接上傳一次，再以實際回傳 digest 呼叫 `gcloud run deploy --image=固定映像@sha256:...`。不要使用 `builds submit gs://...`（安裝版 SDK 會重寫 GCS 來源），不使用 `storage cp`，不使用 `--source`、`--function`、`--base-image` 或 `latest` 於映像部署。以暫存目錄及 trap 清除本機檔案，不刪雲端來源或映像。原有通知接線與執行設定不變。
- [ ] 同步操作文件，說明新依賴順序、GAR 授權邊界、映像部署、建置日誌與實際 beta 未驗收。不加新人工設定；執行相關替身、通知程式單元測試、Bash 與指定差異檢查；以有限快照審查，不提交。

### Task 4: 拆分管理員入口

**檔案：** 新增 `beta/01_share-resources/scripts/{02_create-telegram-source-bucket,03_setup-telegram-service-accounts,04_setup-telegram-iam}.sh`；移除舊 `beta/01_share-resources/scripts/04_setup-service-accounts.sh`；修改 `beta/01_share-resources/tests/service-accounts.sh`。

**介面：** 新入口皆從同目錄 `00_env.sh` 取得 beta 專案設定。`02` 與 `04` 設定 `project`、`region` 後載入 `lib/telegram-build-resources.sh` 呼叫 `telegram_build_resource_names`。輸出資源名稱與 IAM 一律沿用原 `04`，`06` 不新增傳入參數。

- [ ] **先改離線測試。** 在 fixture 複製新入口，不碰實際 `env.sh`。把舊測試依相依階段拆開，保留 `99` 測試。對新建、既有與 `FAIL_ON` 失敗路徑逐一清空 `$LOG` 並執行對應入口。核心斷言如下：

  ```bash
  bash "$scripts/02_create-telegram-source-bucket.sh"
  grep -q '^storage buckets create gs://test-project-sample-telegram-mon-source ' "$LOG"
  grep -q '^storage buckets update gs://test-project-sample-telegram-mon-source .*--update-labels=sample=gcs' "$LOG"
  assert_absent 'iam service-accounts|services identity create|add-iam-policy-binding|artifacts repositories|--clear-labels|--labels='
  : >"$LOG"
  bash "$scripts/03_setup-telegram-service-accounts.sh"
  grep -q '^iam service-accounts create sample-monitor ' "$LOG"
  grep -q '^beta services identity create .*--service=pubsub.googleapis.com' "$LOG"
  assert_absent 'storage buckets|artifacts repositories|add-iam-policy-binding'
  : >"$LOG"
  EXISTS=yes RESOURCES_EXIST=yes bash "$scripts/04_setup-telegram-iam.sh"
  assert_absent 'storage buckets (create|update)|iam service-accounts create|services identity create|artifacts repositories (create|update)|roles/run.builder|get-default-service-account'
  ```

  `04` 保留舊測試對五筆 binding 的成員、角色、資源及無條件授權斷言。補上可明確辨認的失敗：`EXISTS=no`、bucket `describe` 失敗、外專案 bucket、GAR 查詢失敗與非指定 Docker repo；各情境用 `assert_absent 'add-iam-policy-binding'` 防止前置失敗卻修改 IAM。`02` 保留拒絕建立指令的 `--labels` 的替身及既有 bucket 不重建測試。
- [ ] **確認紅燈。** 跑 `bash beta/01_share-resources/tests/service-accounts.sh`；應因缺少新入口而失敗。
- [ ] **移置原有實作。** 保留原檔一致的 `set -euo pipefail` 及緊鄰 gcloud 命令的影響註解。`02` 移入舊 `04` 的 bucket `list/create/describe/update`，保留專案編號比對，先建立再加標籤。`03` 移入 `monitor` 的 `list/create` 與 `gcloud beta services identity create`；不做 GCS 或 IAM。`04` 載入同一組資源名稱，讀取 `monitor` 的存在狀態、專案編號、GAR 和 bucket；保留舊 Docker repo 條件及 bucket 專案比對，通過才執行舊 binding。`03` 先完成服務代理建立；`04` 不使用 `services identity create` 模擬讀取，Pub/Sub 代理的 token creator 綁定先於其他 binding，讓 IAM 拒絕該身分時立即停止。`monitor` 的存在條件用既有 `list` 命令配上 `[[ "$found" == "$sa" ]]`，錯誤印出先執行 `03` 並退出。設定新入口為可執行，從工作區移除舊入口；不要用 `git mv` 自動暫存。
- [ ] **確認綠燈。** 重跑 `service-accounts.sh`，逐檔 `bash -n`，審查三支腳本的前後快照，確認未改 `01` 或 `99`、未引入查詢失敗回退或擴權。

### Task 5: 重新編號 Telegram 入口並同步操作文件

**檔案：** 將 `beta/01_share-resources/scripts/06_get-telegram-chat-id.sh` 移為 `05_get-telegram-chat-id.sh`、同目錄的 `05_setup-telegram-monitoring.sh` 移為 `06_deploy-telegram-notifier.sh`。修改同目錄 `lib/monitoring-channels.sh`、`beta/01_share-resources/tests/{telegram-chat-id,telegram-deploy,monitoring-channels}.sh`、`beta/01_share-resources/README.md`、`docs/monitoring/TelegramMonitoring.md`。

**介面：** Chat ID 與部署腳本的輸入、環境欄位及 Cloud Build／Cloud Run／Pub/Sub 行為維持原樣。`monitoring_resolve_channel` 在找不到 Telegram 管道時指向 `06_deploy-telegram-notifier.sh`，Slack 提示仍指向 `07`。

- [ ] **先更新測試路徑及錯誤提示預期。** `telegram-chat-id.sh` 呼叫新 `05`；`telegram-deploy.sh` 複製並執行新 `06`；`monitoring-channels.sh` 將對舊 `05` 的預期改為 `grep -F '06_deploy-telegram-notifier.sh' "$tmp/err"` 並保留失敗不輸出資源的斷言。紅燈先跑 `telegram-deploy.sh` 與 `monitoring-channels.sh`，確認是缺少新程式或提示仍舊。
- [ ] **改名與同步提示。** 保留工作區現有內容與執行權限，以檔案搬移而非 Git 暫存操作。`06` 的用途註解寫「建置、部署 beta Telegram 通知服務並接線；不讀取 Secret 值」，`Usage:` 改用 `06_deploy-telegram-notifier.sh`；檢查 `05` 是否有寫死舊檔名的用法。`lib/monitoring-channels.sh` 的 `pubsub)` 設 `hint='06_deploy-telegram-notifier.sh'`；不改查詢邏輯。不要修改 `lib/telegram-push-deploy.sh`。
- [ ] **更新有效操作文件。** README 腳本一覽增列新 `02` 到 `06` 的操作者、前置條件與副作用。Telegram 手冊管理員區塊依序列出 `01`、`02`、`03`、`04`，收件設定使用 `05`，部署與輪替使用 `06`；修正手冊表格中斷。僅使用 Slack 時不跑 `02`–`06`，不需為 Slack 準備來源 bucket 或 GAR；Telegram 沿用 Main App 準備的共用 GAR，Secret 有效版本由受權人員另行準備。文件中舊的「beta 沒有 `02_enable-apis.sh`」不能誤讀為 beta 無 `02`；維持無 API 入口的現況。清查 beta 操作提示與連結，正式站的 `01_share-resources/scripts/05_setup-telegram-monitoring.sh` 路徑不替換。
- [ ] **確認綠燈與整體審查。** 從 repo 根目錄跑下列離線驗證。Chat ID PTY 若重現已知偶發現象，記錄實際失敗並診斷，不更動使用者的設定或捏造全綠結果。

  ```bash
  set -e
  for test in service-accounts telegram-deploy monitoring-channels telegram-chat-id main-app-monitoring slack-monitoring; do
    bash "beta/01_share-resources/tests/$test.sh"
  done
  bash beta/03_co-signer/tests/merchant-monitoring.sh
  node --test beta/01_share-resources/tests/telegram-push.test.cjs
  for script in beta/01_share-resources/scripts/{02_create-telegram-source-bucket,03_setup-telegram-service-accounts,04_setup-telegram-iam,05_get-telegram-chat-id,06_deploy-telegram-notifier}.sh; do
    bash -n "$script"
    test -x "$script"
  done
  status=0
  rg -n '04_setup-service-accounts\.sh|05_setup-telegram-monitoring\.sh|06_get-telegram-chat-id\.sh' beta/01_share-resources docs/monitoring/TelegramMonitoring.md -g '!**/env/**' || status=$?
  test "$status" -eq 1
  ```

  對任務前後快照做整體審查，並回報真實 beta 的 `02 → 03 → 04 → 05 → 06` 尚待操作者驗收。不得執行任何實際 GCP 指令。

### Task 6: 同一部署帳戶完成 Beta 授權、部署和撤權

**檔案：** `beta/01_share-resources/scripts/{01_setup-exec-iam-account-role,04_setup-telegram-iam,99_remove-exec-iam-account-role,lib/telegram-build-resources}.sh`、`beta/01_share-resources/tests/service-accounts.sh`、`beta/README.md`、`beta/01_share-resources/README.md`、`docs/monitoring/TelegramMonitoring.md` 與原 spec。保留既有暫存及工作區變更，不操作雲端。

- [ ] 先在離線替身針對 `01`、`04` 和 `99` 寫紅燈測試：`01` 以原有無條件部署角色以外的獨立條件授予 bucket IAM；`04` 對部署者只在指定 GAR 授予映像讀取；`99` 撤該條件與該 repo 綁定，不移除原生 Reader、其他 condition 或常駐服務帳戶綁定。涵蓋無 GAR API、無 repo、查詢失敗與重跑。
- [ ] 共用 helper 產生角色 ID `TelegramDeploymentResourceOperator`、固定 condition title `TelegramSourceBucketIam` 及 expression `resource.type == 'storage.googleapis.com/Bucket' && resource.name == 'projects/_/buckets/BUCKET'`（BUCKET 取既有推導值）。`01` 建立或更新角色，權限僅 `storage.buckets.getIamPolicy,storage.buckets.setIamPolicy,artifactregistry.repositories.downloadArtifacts`；與主角色分開用明確條件綁給 `EXEC_IAM_ACCOUNT`。角色狀態查詢錯誤不是不存在。`04` 用既有 repo IAM 管理權新增相同角色的 repo 層級無條件綁定給同一人；不變更常駐服務帳戶角色。
- [ ] `99` 以精確的角色、主體與 condition title／expression 撤條件綁定。在撤共用部署角色之前，成功查詢已啟用 API；未啟用 GAR 時略過 repo，否則查同區域指定 repo 的存在與政策，僅移除該角色的無條件部署者綁定，查詢失敗停止。保留原 actAs 和共用部署角色的撤銷行為。不得新增狀態檔、到期、命令列參數或專案層級 IAM 寫入權限。官方參考：Cloud Storage bucket IAM、IAM resource attributes、Cloud Run deployment permissions、Artifact Registry repository-level IAM。
- [ ] 同步原操作文件：同一 `EXEC_IAM_ACCOUNT`，原有自訂角色、專案 IAM、`02`／`03` 佈建、監控帳戶與指定 GAR IAM 是前置權限，不由部署角色擴張；來源 bucket 的 IAM 寫入由 `01` 補；先前失敗從 `01` 更新角色後重跑 `04`。驗收用現有替身、Bash 語法、執行權限和限定前後快照，不宣稱真實 beta 驗收。
