# Beta Main App 監測實作計畫

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

> 本計畫中設定 `BETA_MONITORING`／`betaMonitoring` 的步驟已被 [正式站監測計畫](2026-12-17-production-main-app-monitoring.md) 取代。不要再依那些步驟把旗標加回去。

**目標：** beta Main App 首次建置須輸入 Uptime Token；Slack 與 Telegram 收到事件開啟、每 30 分鐘提醒和事件關閉通知；beta Telegram hook 的每筆請求可從 Cloud Logging 追查。

**架構：** `09` 管理 Uptime Check 與告警提示；`10`/`11` 管理各自管道與該管道的提醒間隔。GCP 原生發送 Slack；現有 Pub/Sub → Cloud Run 轉送 Telegram，不新增排程或 Slack Webhook。

**技術：** Bash、`gcloud`、`jq`、`curl`、Cloud Monitoring v3 API、Node.js 22 `node:test`、Cloud Logging。

## 全域限制

- 依[設計規格](../specs/2026-12-17-beta-monitoring-incident-notifications-design.md)；不改正式站、Global LB、告警門檻、商戶的通知行為、現有 IAM/Secret/Pub/Sub 接線。Beta hook 日誌應涵蓋所有到達處理器的請求。
- 工作區內的變更先做前後快照，審查每項任務的規格與程式品質；未經明確授權不建立 worktree、不提交、不部署、不執行線上測試。不要讀取或輸出真實 Token；本地測試用假值及替身。
- 執行前讀 gcp-infra 的腳本職責與相關主題；變更程式前以 codegraph 查相關測試，再閱讀實際程式。

## 檔案分工

| 路徑 | 職責 |
| --- | --- |
| `beta/04_monitor/scripts/09_setup-main-app-monitoring.sh` | 查找和建立檢查、設定告警提示 |
| `beta/04_monitor/scripts/lib/monitoring-api.sh` | 固定 API 端點的私密請求傳輸 |
| `beta/04_monitor/scripts/lib/attach-alert.sh` | 對 Main App 所選管道設定提醒，保留原有接線 |
| `cloud-run-functions/telegram-notifier/{index,notifier}.js` | Beta 開關、發送結果、關閉/提醒文案與連結診斷 |
| `beta/04_monitor/scripts/{lib/telegram-push-deploy,18_update-telegram-notifier}.sh` | 初次部署和更新時啟用 beta 行為 |
| `beta/04_monitor/tests/`、`04_monitor/tests/telegram-push.test.cjs` | 模擬 API、請求和正式站相容性測試 |
| `beta/04_monitor/README.md`、`docs/monitoring/TelegramMonitoring.md` | 操作步驟、日誌查詢與驗收 |

### 任務 1：首次建立時加密儲存 Uptime Token

**檔案：** `09_setup-main-app-monitoring.sh`、`scripts/lib/monitoring-api.sh`、`tests/main-app-monitoring.sh`（均在 `beta/04_monitor/`）、`beta/04_monitor/README.md`。

**介面：** `monitoring_post_uptime_check_private(project)` 從標準輸入接收 JSON，成功只輸出新檢查的資源名稱，失敗以非零結束。`09` 無參數，既有檢查的更新分支不讀取 Token。

- [ ] 在既有 shell 測試擴充 curl 替身：讀取私密 body 時立即驗證而不寫原始 body，回傳 `{"name":"projects/test-project/uptimeCheckConfigs/check-1"}`。以 Python `pty` 或系統 `expect` 讓子程序取得控制終端；等待固定提示後才送入測試值，並覆蓋空白及 Ctrl-C。直接執行測試涵蓋無終端的失敗路徑。加入下列檢查：

  ```bash
  jq -e '.monitoredResource.type == "uptime_url" and .period == "300s" and
    .timeout == "10s" and .httpCheck.path == "/api/health" and
    .httpCheck.useSsl and .httpCheck.validateSsl and .httpCheck.maskHeaders and
    .httpCheck.headers["X-UPTIME-TOKEN"] == "fixture-uptime-value"' >/dev/null
  ! grep -F 'fixture-uptime-value' "$LOG"
  ```

- [ ] 執行 `bash beta/04_monitor/tests/main-app-monitoring.sh`，確認舊程式沒有安全提示且未送私密 POST，新增案例失敗。
- [ ] 保留查詢與條件辨識；只在首次建立分支讀終端。在子程序清除同名繼承變數並關閉自動匯出及 shell 跟蹤；使用內建 `printf` 遞送，JSON 經 `jq` 以 stdin 讀入，不用 `--arg token`。核心呼叫如下：

  ```bash
  check="$(
    set +x +v
    set +a
    unset uptime_token
    if ! IFS= read -r -s -p '請輸入 X-UPTIME-TOKEN：' uptime_token </dev/tty; then
      printf '\n未取得 Uptime Token，未建立檢查。\n' >&2
      exit 1
    fi
    printf '\n' >&2
    [[ "$uptime_token" == *[![:space:]]* ]] || { printf 'Uptime Token 不可空白。\n' >&2; exit 1; }
    printf '%s' "$uptime_token" |
      jq -Rs --arg name "$check_name" --arg host "$host" --arg project "$project" '
        {displayName:$name, monitoredResource:{type:"uptime_url",labels:{host:$host, project_id:$project}},
         period:"300s", timeout:"10s", httpCheck:{path:"/api/health", requestMethod:"GET", useSsl:true,
         validateSsl:true, maskHeaders:true, headers:{"X-UPTIME-TOKEN":.}, acceptedResponseStatusCodes:[{statusValue:200}]}}' |
      monitoring_post_uptime_check_private "$project"
  )"
  ```

- [ ] 新增固定 URL `https://monitoring.googleapis.com/v3/projects/${project}/uptimeCheckConfigs` 的 POST 私密傳輸：沿用現有 `gcloud auth` 取 OAuth 存取權杖的方式，保留 stdin 作 body、以另一個檔案描述符傳 `Authorization`（`curl -q --header @/dev/fd/3 --data-binary @-`）；描述符透過匿名管線供應，拒印原始錯誤及整份回應。只接受 HTTP 200/201，並從回應讀取有效的 uptime 資源名稱。非 2xx 不建立政策。既有更新不加入 `--headers` 或 `--mask-headers`。
- [ ] 在 README 說明 `09` 的終端輸入、既有檢查用 Console 補設及與 LB 管理員協調輪替。重跑測試；確認測試涵蓋「Token 不在 argv、環境或日誌」及既有檢查不詢問。

### 任務 2：Main App 告警策略與 Telegram 文案

**檔案：** beta `09`、`scripts/lib/attach-alert.sh`、`tests/{main-app-monitoring,attach-alert}.sh`、`cloud-run-functions/telegram-notifier/{index,notifier}.js`、beta `tests/telegram-push.test.cjs`、beta `scripts/lib/telegram-push-deploy.sh`、beta `scripts/18_update-telegram-notifier.sh` 與各自部署測試。

**介面：** `createNotifier({ ..., betaMonitoring = false })`；`index.js` 將 `BETA_MONITORING === 'true'` 傳入。只有 beta 部署腳本設定該非機密開關。

- [ ] 擴充 shell 替身案例：`09` 新建與更新都送 `notificationPrompts == ["OPENED","CLOSED"]`，且不改 `notificationChannels`；`10`/`11` 套到已附加或新附加的目標都應留下 1800 秒策略，其他管道保留原樣；商戶附加不應修改通知策略。Node 測試將 `deliver` 增加 `overrides` 參數傳給 `createNotifier`，斷言：

  ```js
  assert.match((await deliver(options.mainAppPolicyName,
    { state: 'closed', url: consoleUrl }, { betaMonitoring: true })).text, /事件已關閉/);
  assert.match((await deliver(options.mainAppPolicyName,
    { renotify: true, url: consoleUrl }, { betaMonitoring: true })).text, /事件仍開啟/);
  ```

- [ ] 先執行上列新增案例，確認舊版策略或文案造成測試失敗。
- [ ] 將 `09` 的提示改為 `notificationPrompts:["OPENED","CLOSED"]`。只替 beta Main App 的附加分支擴充政策投影與 PATCH：取 `alertStrategy.notificationChannelStrategy` 既有陣列，從每個項目的 `notificationChannelNames` 移除目前管道，刪除空項，再附加 `{notificationChannelNames:[$channel],renotifyInterval:"1800s"}`。保留其他管道既有間隔；匹配時不寫入。新增管道或變更提醒以同一 PATCH 送 `notificationChannels,alertStrategy.notificationChannelStrategy`，不覆蓋整個 `alertStrategy`。商戶維持原分支。即使附加是在首次建立政策之後才執行，也要套用間隔。
- [ ] 在 beta 開關生效且政策名稱匹配 Main App 時，接受 `closed` 並顯示「事件已關閉」；`open` 且 `renotify === true` 顯示「事件仍開啟」，其餘 `open` 使用原摘要。先判 `closed` 再判提醒；商戶與未啟用開關時保留舊行為。`06` 的部署參數加 `BETA_MONITORING=true`，`18` 更新 image 同時用 `--update-env-vars=BETA_MONITORING=true`，保留其他環境變數和秘密設定；補更新步驟註解及部署參數測試。
- [ ] 執行測試：

  ```bash
  bash beta/04_monitor/tests/main-app-monitoring.sh
  bash beta/04_monitor/tests/attach-alert.sh
  bash beta/04_monitor/tests/telegram-deploy.sh
  bash beta/04_monitor/tests/telegram-notifier-update.sh
  node --test beta/04_monitor/tests/telegram-push.test.cjs 04_monitor/tests/telegram-push.test.cjs
  ```

### 任務 3：Beta Telegram hook 結構化診斷日誌

**檔案：** `cloud-run-functions/telegram-notifier/notifier.js`、`beta/04_monitor/tests/telegram-push.test.cjs`、`docs/monitoring/TelegramMonitoring.md`、`beta/04_monitor/README.md`。

**介面：** `createNotifier({ ..., betaMonitoring = false, log = record => console.log(JSON.stringify(record)) })`。事件名稱 `telegram_request_received`、`telegram_api_result`、`telegram_request_completed`；欄位 `trace_id` 為本機生成 UUID，所有同請求紀錄一致。`buildTelegramMessage` 改回傳 `{ payload, fallbackReason }`，`payload` 才送 Bot API。

- [ ] 先加記錄器測試（重用現有 `response()`），覆蓋所有返回分支。最小案例：

  ```js
  const records = [];
  const handler = createNotifier({ ...options, betaMonitoring: true, log: row => records.push(row),
    fetchImpl: async () => ({ status: 200, ok: true, json: async () => ({ ok: true }) }) });
  const res = response();
  await handler({ method: 'POST', body: push(incident(options.mainAppPolicyName)) }, res);
  assert.equal(res.statusCode, 204);
  assert.deepEqual(records.map(row => row.event),
    ['telegram_request_received', 'telegram_api_result', 'telegram_request_completed']);
  assert.equal(new Set(records.map(row => row.trace_id)).size, 1);
  assert.equal(records[2].outcome, 'sent');
  assert.equal(records[2].link_fallback_reason, 'missing_url');
  assert.ok(!JSON.stringify(records).includes(options.token));
  ```

- [ ] 再測同樣回 `204` 的格式錯誤和略過，斷言不呼叫 Telegram；HTTP 失敗、Bot `ok: false`、無效 JSON、逾時和連線例外仍回 `500`，但各有固定原因。用現有網址 fixtures 分別斷言缺少、解析失敗、ID、origin、path、project、credentials 的代碼；使用可辨識假原始網址、聊天資訊及回應內容，斷言不在序列化日誌。未啟用開關不寫日誌。先跑 Node 測試確認失敗。
- [ ] 在 handler 建立 `randomUUID()` 與 `performance.now()` 起點。白名單欄位、明確記錄進入及每個出口：`finish(status, outcome, details)` 寫完成紀錄再呼叫 `res.status(status).send()`，`outcome` 為 `sent`、`ignored`、`invalid_request`、`send_failed`。入口只記標準 HTTP 方法（非標準記 `OTHER`）和符合 `/^[0-9]{1,32}$/` 的訊息 ID。完成時可加安全事件 ID、只接受 `open`/`closed` 的狀態、`has_url` 與 `link_fallback_reason`。不得把 `req`、`incident`、回應物件或 `Error` 直接交給記錄器。
- [ ] Bot API 結果紀錄 `operation: 'sendMessage'`、HTTP `status`、布林 `ok` 或未知時 `null`、耗時。例外只以 `AbortError`/`TimeoutError` 類型或目前處理階段分類：`timeout`、`connection_failed`；有 HTTP 回應則可區別 `http_error`、`invalid_response`、`bot_rejected`。日誌只在 `betaMonitoring` 生效時寫入，不改既有回應映射。
- [ ] 拆開連結驗證，依序回報缺值、無法解析/不是字串、事件 ID 不符、來源、路徑、專案、憑證；沿用原檢查與訊息，不因日誌接受額外 URL。重跑 beta 與正式站 Node 測試。更新操作文件，提供下列 Logs Explorer 查詢（不執行線上操作）：

  ```text
  resource.type="cloud_run_revision"
  resource.labels.service_name="frozen-runner-telegram-notifier"
  jsonPayload.event="telegram_request_completed"
  jsonPayload.link_fallback_reason:*
  ```

## 整體驗收（須另行取得線上操作核准）

- [ ] 本地重跑任務 2 的五組測試及 `bash beta/04_monitor/tests/merchant-monitoring.sh`，並用任務前後快照審查所有已追蹤及未追蹤變更。
- [ ] 維運文件：先記錄 beta 政策策略及 Cloud Run 既有 revision；經核准，使用 `18` 更新既有轉送，再跑 `09` 與已使用的 `10`、`11`。已存在的 Uptime Check 不重建；若缺 Header，由管理員先用 Console 補設。沒有核准就停在本地測試。
- [ ] 於核准的期間讓 beta Main App 跨過原門檻並維持至少一個 30 分鐘提醒週期，核對同一事件的 Slack 與 Telegram 首次通知及提醒；對照連結或查 `link_fallback_reason`。恢復檢查後確認收到「事件關閉」且下一週期沒有新提醒。連結不符只記根因，不放寬驗證；未收齊三種通知則停止，由維運人員以變更前紀錄還原 beta 政策及需要時將流量指回原 revision。
