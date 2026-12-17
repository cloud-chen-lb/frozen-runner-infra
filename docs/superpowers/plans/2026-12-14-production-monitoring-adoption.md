# 正式監控移植實作計畫

> **執行要求：** 使用 `superpowers:subagent-driven-development`（預設）或 `superpowers:executing-plans` 逐項執行。用核取方塊追蹤進度。

**目標：** 正式監控只走移植自 Beta 的根目錄 `04_monitor/`，完全移除正式舊版入口。

**架構：** 保留 Beta 的腳本編號、監控條件和職責，只調整正式設定來源、目錄深度和環境文案。現有程式邏輯不抽共用架構，也不跨環境執行 Beta 入口。

**技術：** Bash、gcloud、jq、Node.js 22、Markdown。

## 全域限制

- 不改 `beta/` 或共用 notifier 的業務邏輯，不改既有商戶設定，不讀取或填入秘密值。
- 複製到 `04_monitor/` 的腳本不重寫。允許的腳本調整只有：notifier 相對路徑深度、在模組 env 宣告空的 `MAIN_APP_MONITORING_URL`、把代表 Beta 環境的稱呼改成正式環境，以及刪除指向不存在的 `validate.sh` 的 `--exec-role` 分支。不重新命名函式、不改其他控制流程、監控條件、`gcloud` 參數或職責。Beta 的同一死分支一併刪除，因為該檔案在 Beta 也不存在；除此之外不改 `beta/`。
- `06` 仍負責首次建置、部署與接線；`18` 仍只更新既有 notifier 映像與流量，不改 IAM、Pub/Sub 或通知管道。`09`、`13` 仍只建立或更新健康檢查與告警，不接管道。`10`、`11`、`14`、`15` 仍只加管道。`17` 仍只更新既有政策說明。`99` 仍只撤銷本目錄授予執行者的權限。
- 不執行正式佈建或資源退場；不新增掃描、回滾或自動刪除。
- 先記錄分支、工作區狀態、既有刪除與 `04_monitor/` 的未追蹤檔案；不得覆蓋現有非機密設定。不要操作無關的 `echox/`、`x/`。
- 未獲明確授權不開 worktree、不提交。每項完成後檢查規格與程式品質，最後審查整體差異（含未追蹤檔案）。

### 任務一：讓正式 `04_monitor/` 可獨立執行

**檔案：** 路徑只改 `04_monitor/scripts/{17_update-slack-alert-documentation.sh,18_update-telegram-notifier.sh}` 與 `04_monitor/scripts/lib/{alert-summary.sh,telegram-push-deploy.sh}`。`MAIN_APP_MONITORING_URL` 只加在 `04_monitor/scripts/env/env.sh`。環境稱呼可改已複製腳本的註解、操作者訊息和資源說明字串。測試只改 `04_monitor/tests/` 的夾具路徑。不改 `09`、`13`、`06`、attach 或 `99` 的流程。

**介面：** `09` 繼續讀 `MAIN_APP_MONITORING_URL`，不改其檢查或告警邏輯。`13` 繼續讀正式 Co-Signer 設定。`06` 與 `18` 繼續各自建置同一份 notifier 原始碼，但不合併流程。`09`、`13`、`17` 繼續從同一 notifier 取得文案。

- [x] 先將正式測試 fixture 改成根目錄結構：`$tmp/04_monitor`、`$tmp/global-env`、`$tmp/cloud-run-functions`、`$tmp/03_co-signer`。其中四支需要複製實際 notifier 的 shell 測試，將 `$root/../../cloud-run-functions` 改為 `$root/../cloud-run-functions`；`telegram-push.test.cjs` 的 import 改為 `../../cloud-run-functions/telegram-notifier/...`。`main-app-monitoring.sh` 的假網址只移到測試夾具裡的模組 env，不寫進正式 `04_monitor/scripts/env/env.sh`；保留 mock 對 `--resource-labels` 的主機值檢查（若尚未涵蓋就補上）。
- [x] 執行 `bash 04_monitor/tests/main-app-monitoring.sh` 與 `bash 04_monitor/tests/telegram-deploy.sh`。預期至少在錯誤的 notifier 路徑上重現失敗。
- [x] `17`、`18` 和部署 helper 只把來源路徑改成 `${SCRIPT_DIR}/../../cloud-run-functions/...`；`alert-summary.sh` 只把路徑改成 `$helper_dir/../../../cloud-run-functions/...`。不改這些檔案的其他流程。在 `04_monitor/scripts/env/env.sh` 宣告 `MAIN_APP_MONITORING_URL=""`；正式網址未確認，不填測試假網址或 Beta 值。假網址只放測試夾具。文件標註 `09` 只在有網址時執行。環境稱呼只替換「Beta 環境」字樣，不改函式名、`gcloud beta` 或 `--project-loaded`。正式與 Beta 的 `00_env.sh` 刪除 `--exec-role` 及對不存在的 `validate.sh`、`beta_validate_inputs` 的呼叫；保留 `--project-loaded` 與載入失敗行為。對應測試不再建立假的 `validate.sh`。
- [x] 執行正式 suites：`for test in 04_monitor/tests/*.sh; do bash "$test" || exit; done` 以及 `node --test 04_monitor/tests/telegram-push.test.cjs`。不執行真實 GCP 腳本；確認 fixture 中雲端呼叫由 mock 接管。

### 任務二：移除正式舊版並更新手冊

**檔案：** `01_share-resources/{README.md,scripts,tests}`、`02_main-app/{README.md,scripts,tests}`、`03_co-signer/{README.md,scripts,tests}`、`README.md`、`04_monitor/README.md`、`docs/monitoring/SharedMonitoringOperations.md`、`docs/co-signer/{MonitoringOperations,NewMerchantCosigner}.md`。

**介面：** 正式運維唯一入口為 `04_monitor/scripts/`。`01_share-resources/scripts/02_enable-apis.sh` 仍負責其原有的共用 API；不藉由刪舊版停用 API。

- [x] 先檢查舊入口及 helper 的全 repo 呼叫者：`rg -n '24_setup-main-app-monitoring|05_setup-telegram-monitoring|06_setup-slack-monitoring|07_test-slack-monitoring|11_setup-monitoring-shared|12_setup-merchant-monitoring|MAIN_APP_MONITORING_HOST' README.md 01_share-resources 02_main-app 03_co-signer 04_monitor beta docs -g '!docs/superpowers/**'`。目前預期仍有舊 README、測試和 `24`。
- [x] 保留使用者已刪的入口和舊 notifier 刪除狀態。移除 `02_main-app/scripts/24_setup-main-app-monitoring.sh` 及其 `lib/main-app-monitoring.sh`、`tests/main-app-monitoring.sh`；確認無其他呼叫者後移除共用模組舊 `lib/{monitoring-api,monitoring-prerequisites,telegram-deploy}.sh`、對應舊測試與 `telegram-notifier.test.cjs`，以及 Co-Signer 舊 `lib/monitoring-payloads.sh` 與其專用舊測試、fixture。保留 `01_share-resources/tests/monitoring-apis.sh` 對共用 API 腳本的有效檢查。把正式共用 env 的 `MONITORING_*`、`TELEGRAM_*` 及 Main App env 的 `MAIN_APP_MONITORING_HOST` 移除；正式共用 `01_setup-exec-iam-account-role.sh` 去除舊 `monitoring.*` 權限，`serviceusage.services.use` 只在確認無其他用途時移除。新監控 IAM 由 `04_monitor/01` 與 `99` 負責。
- [x] 正式模組 README 刪除舊命令，連到 `04_monitor/README.md`。根 README 加入監控建立順序及 `04_monitor` 撤權入口。正式監控 README 把 `beta/04_monitor`、`beta/global-env`、`beta/03_co-signer` 改成正式路徑，修正 Markdown 相對連結，並交代首次 Slack/Telegram、逐商戶、更新與撤權。Beta 手冊若拿來參考第三方 App 設定，明寫不可執行其中 Beta 指令。`SharedMonitoringOperations.md` 保留共用基礎設施的有效說明，把舊監控段落換成正式 `04_monitor` 引導和人工退場說明；兩份 Co-Signer 文件的配對後監控改用正式 `12`、`13` 與選用 `14`／`15`，不保留 `--migrate-telegram`。退場說明須寫明按資源 ID 判定可沿用或需退役，且 setup/attach 不移除舊管道。
- [x] 重跑舊入口搜尋，預期有效腳本、測試與手冊無舊引用。跑正式及 Beta 的 `04_monitor/tests/*.sh` 和 `telegram-push.test.cjs`；用 `find 04_monitor/scripts -name '*.sh' -exec bash -n {} \;` 檢查語法。跑 `git diff --check`、`git diff --name-status -- beta/`，並另外審查未追蹤 `04_monitor/` 的變更。報告本機驗證與未執行的正式切換事項。
