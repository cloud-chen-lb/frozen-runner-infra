> 取代註記：既有 Main App 檢查不得再使用 `gcloud monitoring uptime update`，因為它會整份寫回並清掉加密標頭。
> Main App 關閉文案改以 [Telegram 關閉文案計畫](2026-12-17-telegram-closed-copy.md) 為準，不要再把摘要改回「事件已關閉」。

# 正式站 Main App 監測實作計畫

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**目標：** 正式站同步 beta 的 Main App 加密健康檢查標頭、告警生命週期及 Telegram 診斷，且兩個環境共用同一份 notifier 行為。

**架構：** `09` 管健康檢查與告警提示；`10`／`11` 透過既有共用函式設定各管道的提醒。共用 `cloud-run-functions/telegram-notifier/` 移除 `betaMonitoring` 與 `BETA_MONITORING`，不再用旗標切換功能。兩邊的 `06`／`18` 只部署各自環境的資源，不再寫入該旗標。

**技術：** Bash、jq、curl、gcloud、Cloud Monitoring v3、Node.js、Python PTY 測試。

## 全域限制

- 依[已確認規格](../specs/2026-12-17-production-main-app-monitoring-design.md)。Slack 保留原生管道及摘要；不新增 Webhook，不改負載平衡器、告警門檻或商戶通知行為。
- 移除 `betaMonitoring` 和 `BETA_MONITORING`，不新增替代旗標。共用程式不讀取環境變數或函式參數中可能殘留的舊值。GCP 專案、告警政策名稱、聊天室和憑證仍由各自部署流程注入。
- 腳本只建立或更新自己負責的資源，然後停止。不新增格式稽核、漂移比對、身分核對、部署後驗證或自動修復。不為了清除殘留旗標而新增 `--remove-env-vars`、線上環境變數查詢或比對。
- 不讀、不印、不建立秘密值。首次建檢查的 Token 提示是唯一新增互動；空白、取消或沒有終端機就停止，不寫入資源。
- 查詢失敗、權限失敗或結果不明不得當成不存在，也不得刪除重建。已符合本次要寫入的設定時不重複寫入。
- 修改過的 `gcloud` 保留緊鄰註解，說明用途與影響。註解不得再寫啟用監控旗標。
- 僅用測試替身及假值；不執行正式站或 beta 的雲端操作，不讀實際 Token。不建立 worktree、不提交、不部署。每項任務用前後快照分辨既有變更。
- `docs/superpowers/plans/2026-12-17-beta-main-app-monitoring.md` 裡設定旗標的步驟已被本計畫取代，不得再套用。

---

### Task 1: 正式站 `09` 的 Token 與通知提示

**檔案：**

- 修改：`04_monitor/scripts/09_setup-main-app-monitoring.sh`
- 修改：`04_monitor/scripts/lib/monitoring-api.sh`
- 修改：`04_monitor/tests/main-app-monitoring.sh`
- 修改：`04_monitor/README.md`
- 測試：`04_monitor/tests/main-app-monitoring.sh`、`04_monitor/tests/merchant-monitoring.sh`

**介面：** `monitoring_post_uptime_check_private "$project"` 從 stdin 讀 JSON，成功只回傳資源名稱；`09` 仍不收參數。

**腳本職責：** `09` 只建立或更新 Main App 的 Uptime Check 與告警政策。已有檢查不詢問 Token、不覆蓋標頭、不刪除重建。不查通知管道，不改 Slack 文案、負載平衡器或商戶政策。私密 POST 不得把 Token、網址或標頭寫進命令列、檔案或日誌。

- [ ] **Step 1：先寫會失敗的測試**

先移植 `beta/04_monitor/tests/main-app-monitoring.sh` 的私密 POST 替身與 `terminal_driver.py` heredoc 至正式站原測試，保留正式站測試目錄及 `MAIN_APP_MONITORING_URL` 的設定位置。PTY 案例覆蓋有效值、空白及 Ctrl-C，保留 beta 的 `setsid` 無終端案例與 403 回應不洩漏案例。用以下斷言補現有測試資料：

```bash
jq -e '.httpCheck.maskHeaders and .httpCheck.headers["X-UPTIME-TOKEN"] == "fixture-uptime-value" and .monitoredResource.labels.host == "app.example.com"' >/dev/null
jq -e '.alertStrategy.notificationPrompts == ["OPENED","CLOSED"]' "$PAYLOAD" >/dev/null
! grep -Eq -- '--headers|--mask-headers|https://monitoring.googleapis.com/v3/projects/.*/uptimeCheckConfigs' "$LOG"
```

第一條在 POST 替身既有欄位檢查中合併，第二條分別驗證新建及更新政策，第三條只在既有檢查案例使用。執行 `bash 04_monitor/tests/main-app-monitoring.sh`，確認未實作時因缺少安全提示而失敗。

- [ ] **Step 2：移植最小實作**

將 `beta/04_monitor/scripts/lib/monitoring-api.sh` 的 `monitoring_post_uptime_check_private` 完整移植，插入正式站既有 `monitoring_api_create_private_uptime` 前，不覆蓋其他 API 函式。將 beta `09` 的 `check="$(…)"` 私密建立分支移植到正式站 `09`，取代 `gcloud monitoring uptime create`；保留正式站既有 `host` 來源、更新分支及既有 policy PATCH。政策 JSON 只把 `notificationPrompts:["OPENED"]` 改成 `notificationPrompts:["OPENED","CLOSED"]`。

在 `04_monitor/README.md` 的 Main App 指令前加入與 beta 相同的操作說明，但對象是正式站：首次建立時須在可信任的互動終端輸入 `X-UPTIME-TOKEN`，輸入不回顯；空白、取消或沒有終端時停止。既有檢查不詢問、不更新標頭；補設或輪替用 Cloud Monitoring Console，不要把 Token 貼到對話、指令或檔案。

- [ ] **Step 3：驗證**

執行 `bash 04_monitor/tests/main-app-monitoring.sh`、`bash 04_monitor/tests/merchant-monitoring.sh`。確認既有檢查不要求 Token，更新不寫標頭、通知管道或文案。不執行雲端指令，不提交。

### Task 2: `10`／`11` 為 Main App 管道設定提醒

**檔案：**

- 修改：`04_monitor/scripts/lib/attach-alert.sh`
- 修改：`04_monitor/tests/attach-alert.sh`
- 修改：`04_monitor/README.md`
- 測試：`04_monitor/tests/attach-alert.sh`、`04_monitor/tests/merchant-monitoring.sh`

**介面：** `attach_alert_channel target type display` 不變；只有 `target=main-app` 時管理該管道的提醒策略。既有 `10`／`11` 入口腳本本身不用改。

**腳本職責：** 只更新這次要接上的管道，以及該管道在 Main App 政策上的 `renotifyInterval`。保留其他管道及其既有策略。已接上且只對應一個 `1800s` 策略時不送 PATCH。商戶分支保持原樣。不查管道是否「夠不夠」，不新增漂移比對或部署後驗證。

- [ ] **Step 1：先寫會失敗的測試**

把 beta `tests/attach-alert.sh` 的 `run_scenarios` 相關斷言與迴圈結尾的共享既有策略／重新執行案例移植到正式站測試；保留原測試路徑及 Slack、Pub/Sub fixtures。斷言 Main App 使用 `updateMask=notificationChannels,alertStrategy.notificationChannelStrategy`，目標間隔為 `1800s`、其他管道原 `900s` 不變、重跑沒有 PATCH。商戶依原斷言只更新管道。執行 `bash 04_monitor/tests/attach-alert.sh`，預期 Main App 案例在舊程式失敗。

- [ ] **Step 2：移植最小實作**

正式站 `scripts/lib/attach-alert.sh` 採用 beta 已有的同名函式。Main App 比對目標管道是否已接上且只對應一個 `1800s` 策略；否則保留其他策略，再合併目標策略，走既有私密 PATCH。商戶分支保持原樣。

在正式站 README 的 `10`／`11` 說明補一句：這兩支只為 Main App 的對應管道設定每 30 分鐘提醒，不改其他管道、商戶政策或 Slack 文案。

- [ ] **Step 3：驗證**

重跑 `bash 04_monitor/tests/attach-alert.sh` 及 `bash 04_monitor/tests/merchant-monitoring.sh`。不執行雲端指令，不提交。

### Task 3: 移除共用 notifier 旗標

**檔案：**

- 修改：`cloud-run-functions/telegram-notifier/index.js`
- 修改：`cloud-run-functions/telegram-notifier/notifier.js`
- 修改：`04_monitor/tests/telegram-push.test.cjs`
- 修改：`beta/04_monitor/tests/telegram-push.test.cjs`
- 測試：上述兩份 Node 測試

**介面：** `createNotifier({ projectId, projectName, mainAppPolicyName, chatId, token, fetchImpl = fetch, log = record => console.log(JSON.stringify(record)) })`。不得再接受或讀取 `betaMonitoring`。`index.js` 不得讀取 `BETA_MONITORING`。

**行為：** 兩個環境一律產生 `trace_id` 與 `telegram_request_received`、`telegram_api_result`、`telegram_request_completed`。Main App 的 `closed` 顯示 `ℹ️ Frozen Runner｜主應用程式事件已關閉`；`open` 且 `renotify === true` 顯示 `⚠️ Frozen Runner｜主應用程式事件仍開啟`；其餘 `open` 沿用原摘要。先判關閉再判提醒。商戶關閉仍略過，商戶提醒仍用原摘要。不改連結驗證、備援原因代碼或回應狀態對應。

- [ ] **Step 1：先改測試，確認舊程式失敗**

兩份測試刪除所有 `betaMonitoring: true`。`格式錯誤及非目標事件` 的不傳送清單移除 Main App `state: 'closed'`；其他政策與格式錯誤仍不傳送。新增不帶旗標的斷言：

```javascript
assert.match((await deliver(options.mainAppPolicyName, { state: 'closed', renotify: true, url: consoleUrl })).text, /事件已關閉/);
assert.match((await deliver(options.mainAppPolicyName, { renotify: true, url: consoleUrl })).text, /事件仍開啟/);
assert.match((await deliver(options.mainAppPolicyName, { url: consoleUrl })).text, /無法正常存取/);
assert.match((await deliver('beta-echox-cosigner-health-failure', { renotify: true })).text, /無法正常存取/);
```

兩份測試既有 fixture 的商戶政策名稱都是 `beta-echox-cosigner-health-failure`。另測傳入多餘的 `betaMonitoring: false` 仍送出 Main App 關閉通知，證明函式不讀取該選項。beta 既有診斷日誌案例移除旗標後仍要求同一 `trace_id` 與三個事件名稱。執行：

```bash
node --test 04_monitor/tests/telegram-push.test.cjs beta/04_monitor/tests/telegram-push.test.cjs
```

預期在移除程式旗標前失敗。

- [ ] **Step 2：移除旗標並固定行為**

`index.js` 刪除 `betaMonitoring: process.env.BETA_MONITORING === 'true'`。`notifier.js` 從參數解構移除 `betaMonitoring`；`traceId` 一律 `randomUUID()`，`emit` 一律寫日誌。狀態判斷改成：

```javascript
if (incident.state !== 'open' && !(isMainApp && incident.state === 'closed')) return finish(204, 'ignored', { reason: 'unsupported_state' });
```

Main App 文案改成不看旗標：

```javascript
if (isMainApp) {
  if (incident.state === 'closed') summary = 'ℹ️ Frozen Runner｜主應用程式事件已關閉';
  else if (incident.renotify === true) summary = '⚠️ Frozen Runner｜主應用程式事件仍開啟';
}
```

不改 `buildTelegramMessage` 的驗證順序與原因代碼。

- [ ] **Step 3：驗證**

重跑 Step 1 的 `node --test` 指令，兩份測試都須通過。不改部署腳本，不提交。

### Task 4: 兩邊部署腳本不再設定旗標

**檔案：**

- 修改：`beta/04_monitor/scripts/lib/telegram-push-deploy.sh`
- 修改：`beta/04_monitor/scripts/18_update-telegram-notifier.sh`
- 修改：`beta/04_monitor/tests/telegram-deploy.sh`
- 修改：`beta/04_monitor/tests/telegram-notifier-update.sh`
- 修改：`04_monitor/tests/telegram-deploy.sh`
- 修改：`04_monitor/tests/telegram-notifier-update.sh`
- 修改：`04_monitor/README.md`
- 修改：`beta/04_monitor/README.md`
- 修改：`docs/monitoring/TelegramMonitoring.md`
- 測試：兩邊的 `telegram-deploy.sh`、`telegram-notifier-update.sh`

**介面：** 正式站 `06`／`18` 維持目前不寫旗標。beta 的 `env_items` 移除 `"BETA_MONITORING=true"`；beta `18` 移除 `--update-env-vars=BETA_MONITORING=true`。不新增 `--remove-env-vars`，不查線上服務是否仍有舊值。

**腳本職責：** `06` 仍只建立或更新自己的 topic、管道、Secret 接線、Cloud Run 與 push 訂閱。`18` 仍只建置映像、建立 revision 並切流量；移除旗標後不再修改環境變數。不要順便清 Secret、IAM、Pub/Sub 或通知管道，也不要新增部署後狀態檢查。

- [ ] **Step 1：先改替身斷言**

beta `telegram-deploy.sh` 把 `grep -q 'run deploy .*BETA_MONITORING=true'` 改成 `absent 'BETA_MONITORING'`。beta `telegram-notifier-update.sh` 的成功指令斷言移除 `--update-env-vars=BETA_MONITORING=true`，並加 `absent 'BETA_MONITORING|update-env-vars'`。正式站兩份測試在成功路徑加 `absent 'BETA_MONITORING'`，保留既有 `--no-traffic` 與切流量斷言。先跑四支測試，確認 beta 舊腳本仍寫入旗標而失敗；正式站此時期望已通過。

- [ ] **Step 2：只移除旗標寫入**

beta `telegram-push-deploy.sh` 的 `env_items` 改成與正式站相同的四項，不含旗標：

```bash
env_items=("GOOGLE_PROJECT_ID=$project" "PROJECT_NAME=$PROJECT_NAME" "MONITORING_MAIN_APP_POLICY_NAME=$MONITORING_MAIN_APP_POLICY_NAME" "TELEGRAM_CHAT_ID=$chat")
```

beta `18` 的更新指令移除 `--update-env-vars=BETA_MONITORING=true`，緊鄰註解改為：

```bash
# 建立指定映像的 revision，不改 IAM、環境變數、Secret 或 Pub/Sub。--no-traffic 暫時固定舊流量。
revision="$(gcloud run services update "$service" --project="$project" --region="$region" --image="${build_image}@${image_digest}" --no-traffic --format='value(status.latestCreatedRevisionName)')" || {
```

正式站 `06`／`18` 腳本不改指令。

- [ ] **Step 3：更新操作說明**

正式站 README 的更新章節說明：既有檢查若缺 Token，先在該環境 Console 加密補設，再依序執行 `18`、`09`、`10`、`11`；`17` 不用跑，Slack 摘要不變。這些步驟本次只寫進文件，不執行。

beta README 的 `18` 說明改為：它不設定、也不清除 `BETA_MONITORING`；新程式不讀取殘留值。不要指示操作人員為了切換功能去改環境變數。

`docs/monitoring/TelegramMonitoring.md` 的診斷小節刪除「啟用 beta 監控後」。改寫成兩個環境的 notifier 都會寫這些日誌；同一組 Logs Explorer 查詢可用，但必須切到目標專案，服務名稱依該環境實際部署調整。設定步驟仍只適用 beta，不得把 beta 腳本寫成可直接對正式站執行。

- [ ] **Step 4：驗證**

重跑四支替身測試。確認命令日誌沒有 `BETA_MONITORING`，也沒有新增 `remove-env-vars`、Secret 讀取或部署後查詢。不執行雲端指令，不提交。

## 整體驗收

- [ ] 重跑上述正式站與 beta 的 `main-app-monitoring.sh`、`attach-alert.sh`、`merchant-monitoring.sh`、`telegram-deploy.sh`、`telegram-notifier-update.sh`，以及兩份 `telegram-push.test.cjs`。全部使用替身。
- [ ] 用任務前後快照確認變更只在核准檔案；既有未追蹤目錄 `echox/`、`x/` 不動。執行 `git diff --check`。不部署、不提交。
