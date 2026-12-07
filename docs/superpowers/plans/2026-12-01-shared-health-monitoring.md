# Main App 與 Co-Signer 共用告警實作計畫

> **執行者：** 使用 `subagent-driven-development`，逐項執行、保存工作區前後快照，並做規格及品質審查。

**目標：** Slack 與 Telegram 通知由 `01` 共用；Main App 與各商戶 Co-Signer 各自管理健康檢查與告警政策。

**架構：** 先移轉共用程式與設定，再擴充既有 Telegram 函式與唯讀驗證，最後接上 Main App 的既有監控更新。版本發布由管理員依手冊從原始碼操作，不把發布或監控更新放入應用部署。

**技術：** Bash、`gcloud`、Monitoring REST API v3、`curl`、`jq`、Node.js 22、Cloud Run、Eventarc、Pub/Sub。

## 全域限制

- 依[已確認規格](../specs/2026-12-01-shared-health-monitoring-design.md)。只做本機替身測試；未另獲授權不查詢或操作正式 GCP／Slack／Telegram，不接觸真實憑證。不提交、不暫存、不建立 worktree；保留工作區既有變更。
- `02`、`03` 不建立共用通知資源。不變更 Co-Signer 的 `/check`、HTTP `200` 加 `status=UP`、私人網路、雙來源門檻及 `OPENED`。共用資源名稱、ID、身分、IAM、Secret 參照、區域及重試設定不因搬移而改變。
- Main App 只更新既有 Uptime Check 與政策。缺失、歧義、查詢或驗證失敗在首次寫入前停止；沒有 `--create`。HTTP `200`、HTTPS、`/api/health`、`300s` 週期、`10s` 逾時、告警持續 `300s`、精確兩個共用管道及 `OPENED`。
- 用假 `gcloud`／`curl` 驗證命令和寫入順序。未預期呼叫直接失敗；記錄 RED／GREEN、快照及審查輪次，每項最多三輪修正。

### Task 1: 搬移共用通知資源與前置驗證

**檔案：** 將 `03_co-signer/scripts/13_setup-telegram-monitoring.sh` 搬到 `01_share-resources/scripts/05_setup-telegram-monitoring.sh`；將 `03_co-signer/scripts/lib/{telegram-deploy,monitoring-api}.sh`、`03_co-signer/functions/telegram-notifier/` 及 `03_co-signer/tests/{telegram-deploy.sh,telegram-notifier.test.cjs,monitoring-api.sh}` 搬到 `01_share-resources` 下相同子目錄。新增 `01_share-resources/scripts/lib/monitoring-prerequisites.sh`、`01_share-resources/tests/monitoring-prerequisites.sh`。更新兩支 `03` 監控入口及其隔離測試；`monitoring-payloads.sh` 留在 `03`。共用通知設定移入 `01_share-resources/scripts/env/env.sh`；`03` 的商戶設定保留原位。

**介面：** `monitoring_require_shared PROJECT [PROJECT_NUMBER]` 使用單一來源的 `MONITORING_SLACK_CHANNEL`、`MONITORING_TELEGRAM_CHANNEL`、`MONITORING_TELEGRAM_TOPIC`；只做唯讀檢查，不把一個入口的 Shell 全域設定覆蓋另一個入口。

- [ ] 檢查設定載入關係、相關測試和文件引用，擷取待搬移檔案的前置快照。先更新搬移後的測試路徑，加入 `monitoring_require_shared` 負面測試：缺變數、成功查詢但不存在、403、傳輸失敗、停用、跨專案、類型／主題錯誤。測試 stderr 含專案及資源／設定名稱；403 不得含「尚未執行」，且 03 入口日誌不得有寫入。
- [ ] 執行 `bash 01_share-resources/tests/monitoring-prerequisites.sh`，確認因共用驗證尚未存在而失敗。搬移程式後更新 script 相對路徑、測試暫存目錄配置、README 指令與現行手冊引用，不新增 `03` 的舊入口副本。
- [ ] 實作共用驗證：先驗證變數格式與專案，再唯讀確認 Slack、Pub/Sub 管道及主題；只有成功得到明確缺失回應（例如結構有效的 404，或已完整取得的清單沒有目標）才歸類為缺失。其餘依權限、查詢、欄位不符分類；不印原始錯誤本文、管道秘密標籤或認證資料。基本流程為：

  ```bash
  monitoring_require_shared "$GOOGLE_PROJECT_ID" "$PROJECT_NUMBER" || exit 1
  # 之後才可進入服務專屬寫入流程
  ```

- [ ] 重跑共用 API、通知部署與 `03` 的所有監控替身。斷言 `05` 初次設定流程仍可建立原命名的資源、同設定重跑不重建；`03` 的 namespace、商戶政策與 `--migrate-telegram` 行為不變。

### Task 2: 明確放行 Main App 與驗證已發布的轉送函式

**檔案：** 修改 `01_share-resources/functions/telegram-notifier/{index.js,notifier.js}`、`01_share-resources/scripts/{05_setup-telegram-monitoring.sh,lib/telegram-deploy.sh,env/env.sh}` 及 `01_share-resources/tests/{telegram-deploy.sh,telegram-notifier.test.cjs}`。

**介面：** 不提供 `--update-notifier`；初次設定原本的行為不變。管理員依 `01` 手冊發布時注入 `MONITORING_MAIN_APP_POLICY_NAME`；空值仍只處理 Co-Signer。`lib/telegram-deploy.sh` 提供唯讀 `telegram_require_active_main_app_notifier PROJECT REGION POLICY_DISPLAY_NAME` 給 `02`；用完整政策清單檢查同專案唯一名稱且不符合 Co-Signer 命名規則，確認既有目的地、IAM 與實際接收流量的修訂版本含指定名稱才成功。

- [ ] 保留精確名稱、相似名稱、`closed`、不同主題或專案的事件測試；只有精確且合法的開啟事件輸出 `Main App\nIncident: example-incident`。先新增獨立回歸測試：帶 `--update-notifier` 時在任何 GCP 呼叫前失敗；活動修訂驗證的成功、缺失、歧義、身分／入口／Secret／觸發器漂移、舊版仍收流量等案例一律零寫入。執行 `bash 01_share-resources/tests/telegram-deploy.sh` 確認舊更新入口仍存在而 RED。
- [ ] 保留現有檢核後，再由精確比對決定訊息前綴；事件只可提供已驗證的識別碼，不能指定目的地。函式不查 Monitoring，沿用固定端點、逾時與既有錯誤處理。

  ```js
  const isMainApp = Boolean(mainAppPolicyName) && incident.policy_name === mainAppPolicyName;
  // 其他事件仍須通過既有 Co-Signer 前綴、後綴與商戶名稱檢核。
  const label = isMainApp ? 'Main App' : `Co-Signer: ${merchant}`;
  ```

- [ ] 移除腳本的更新分支及前後相等比較，任何參數均在載入設定或呼叫雲端前拒絕（`[[ $# -eq 0 ]] || { echo 'Usage: 05_setup-telegram-monitoring.sh' >&2; exit 2; }`）。保留唯讀檢查服務、流量、實際修訂版本、事件觸發器及直接 IAM；以現有預期設定與指定名稱驗證，不要求平台產生的部署註記固定。不自行建置映像，不新增發布途徑。
- [ ] 執行 `node --test 01_share-resources/tests/telegram-notifier.test.cjs` 和 `bash 01_share-resources/tests/telegram-deploy.sh`，確認 GREEN。

### Task 3: 更新既有 Main App 持續監控

**檔案：** 新增 `02_main-app/scripts/24_setup-main-app-monitoring.sh`、`02_main-app/scripts/lib/main-app-monitoring.sh`、`02_main-app/tests/main-app-monitoring.sh`；更新 `02_main-app/scripts/env/env.sh` 與共用 `monitoring-api.sh` 的固定路徑方法。

**介面：** `bash 02_main-app/scripts/24_setup-main-app-monitoring.sh` 預設唯讀，`--apply` 才寫入。`MAIN_APP_MONITORING_HOST` 為 Load Balancer DNS 主機名（非 URL）；政策名稱讀共用的 `MONITORING_MAIN_APP_POLICY_NAME`。

- [ ] 先寫隔離替身：驗證所有讀取先於兩次 PATCH。涵蓋缺共用資源、任一 Main App 資源缺失／重複、政策不引用該 check ID、條件不唯一或不支援、唯讀、部分寫入、讀回失敗及相同設定重跑。第一個 PATCH 前的錯誤不允許寫入；所有情境都不允許 POST、DELETE 或部署 Cloud Run。執行 `bash 02_main-app/tests/main-app-monitoring.sh` 確認 RED。
- [ ] 以完整分頁盤點選取同專案、HTTPS、精確 host 的既有 Uptime Check，以及唯一精確名稱、其 uptime threshold filter 確實引用該 check ID 的既有政策。要求能唯一識別要更新的 threshold 條件，拒絕無法安全判讀的 filter、條件或衝突的策略設定。先執行 `monitoring_require_shared`；明確更新前加跑 `telegram_require_active_main_app_notifier "$GOOGLE_PROJECT_ID" "$GOOGLE_PROJECT_REGION" "$MONITORING_MAIN_APP_POLICY_NAME"`，通過才允許寫入。唯讀模式輸出待變更欄位，不輸出原始設定或憑證。
- [ ] 從讀回物件衍生修改，保留既有 ID、名稱與未授權欄位。將 Uptime Check 的 `httpCheck` 中 `path`、`requestMethod`、`acceptedResponseStatusCodes` 改成 `/api/health`、`GET`、`[{"statusValue":200}]`，設定 `period="300s"`、`timeout="10s"`；其餘合法的 check 設定保留，若與 HTTP 狀態判定契約衝突且無法安全更新就停止。政策只改已確認條件的 `conditionThreshold.duration`、兩個共用管道與 `alertStrategy.notificationPrompts`，保留條件資源名稱及其他策略欄位；若其他策略欄位和兩個管道衝突就停止，請維運確認，不擅自刪除。已有 Logs Explorer 連結就保留；缺少則在手冊指引如何依主服務健康手冊補上。

  ```text
  PATCH .../uptimeCheckConfigs/CHECK_ID?updateMask=httpCheck,period,timeout
  PATCH .../alertPolicies/POLICY_ID?updateMask=conditions,notificationChannels,alertStrategy.notificationPrompts
  ```

  實作前以公開 REST 文件確認欄位遮罩和條件更新規則；必要時用相同範圍的完整 `alertStrategy` 物件和遮罩保留其他子欄位。沿用固定網域和以管線傳認證的安全傳輸，不做任意 URL 或通用寫入入口。差異為空則不寫；每次 PATCH 後獨立 GET 核對語意。第一個 PATCH 已生效而第二個失敗時，明確指出已驗證成功的更新與待確認項目，不自動回滾或自動重試。
- [ ] 執行 `bash 02_main-app/tests/main-app-monitoring.sh` 確認 GREEN；雙向比對測試保留政策其餘條件，且不導入 Co-Signer 雙來源規則。

### Task 4: 同步手冊與整體驗收

**檔案：** 將 `03_co-signer/{SlackMonitoring,TelegramMonitoring}.md` 移至 `01_share-resources/`，更新 `01_share-resources/README.md`、`02_main-app/README.md`、`03_co-signer/{README,NewMerchantCosigner}.md`；在同級 `frozen-runner` 專案同步 `docs/cicd/prod/{health-check,cicd-howto}.md` 的監控步驟，不改應用程式。保留舊規格與計畫的歷史紀錄。

- [ ] 手冊寫明缺共用設定／資源、權限不足及 Main App 專屬資源缺失的不同處理方式。操作順序：取得授權 → 唯讀盤點既有資源 → 管理員依 `01` 手冊在維護時段手動重建同名 Cloud Run 函式並從 Node.js 22 原始碼發布 → 確認新版流量、驗證設定及 Eventarc 目的地 → `02` 預檢及明確 `--apply`。保留 Slack、Pub/Sub、Eventarc、Secret、身分與重試；手冊註明 Telegram 轉送短暫中斷、Slack 不受影響、不可重跑初次設定代替手動發布。Co-Signer 維持自身既有設定順序。更新主服務手冊「保留既有通知管道」為「依 Infra 流程設定共用雙管道且只通知開啟」。
- [ ] 執行整套離線驗證；不執行可能讀本機配置或接觸雲端的舊測試。

  ```bash
  set -e
  for f in 01_share-resources/scripts/*.sh 01_share-resources/scripts/lib/*.sh \
           02_main-app/scripts/24_setup-main-app-monitoring.sh 02_main-app/scripts/lib/main-app-monitoring.sh \
           03_co-signer/scripts/*.sh 03_co-signer/scripts/lib/*.sh; do bash -n "$f"; done
  for f in 01_share-resources/functions/telegram-notifier/*.js; do node --check "$f"; done
  node --test 01_share-resources/tests/telegram-notifier.test.cjs
  for f in 01_share-resources/tests/monitoring-{apis,api,prerequisites}.sh \
           01_share-resources/tests/telegram-deploy.sh 02_main-app/tests/main-app-monitoring.sh \
           03_co-signer/tests/monitoring-*.sh; do bash "$f"; done
  git diff --check
  ```

- [ ] 做跨目錄整體審查。記錄正式驗收尚未執行：須另獲授權，用受控 Cloud Monitoring 開啟事件確認 Main App 與 Co-Signer 各自送到 Slack 和 Telegram，訊息可區分來源；直接發 Pub/Sub 不算，也不製造正式服務或資料庫故障。
