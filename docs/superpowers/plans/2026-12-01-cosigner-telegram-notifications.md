# Co-Signer Telegram 告警實作計畫

> **執行者：**依 `subagent-driven-development` 分段實作與審查，以核取方塊追蹤。未經明確授權，不建立 worktree、不提交、不操作 GCP 或 Telegram。

**目標：**讓每個商戶的 Co-Signer 告警在事件開啟時同時通知維運 Slack 與業務 Telegram。

**架構：**既有 Cloud Monitoring 政策新增一條必備的 Pub/Sub 通知路徑，透過 Eventarc 觸發單區域 Cloud Run 函式。所有商戶共用同一套轉送資源；既有 Slack-only 政策透過明確的遷移操作更新。

**技術：**Bash、`gcloud`、`curl`、`jq`、Node.js 22、Functions Framework、Cloud Monitoring、Pub/Sub、Eventarc、Cloud Run、Secret Manager。

## 全域限制

- 規格：[Co-Signer Telegram 告警通知設計](../specs/2026-12-01-cosigner-telegram-notifications-design.md)。Slack 與 Telegram 必須同時設定；不改私人健康檢查、告警門檻或 `OPENED` 通知條件。
- 單一專案、單區域、`internal` 入口、IAM 驗證；不加入跨區備援、死信主題、自行重試、補送或公開 webhook。不更動平台原有重試行為。
- 只用離線替身、假識別碼與假憑證；保留既有已暫存、未暫存及未追蹤檔案。每個任務記錄 RED/GREEN、前後快照與審查輪次，最多三輪修正，最後做整體審查。

## 檔案與分工

| 位置 | 責任 |
| --- | --- |
| `03_co-signer/functions/telegram-notifier/{index.js,notifier.js,package.json,package-lock.json}` | CloudEvents 入口、驗證、訊息轉送、鎖定執行相依套件 |
| `03_co-signer/tests/telegram-notifier.test.cjs` | 以 Node.js 內建測試工具驗證轉送，不載入雲端憑證 |
| `01_share-resources/scripts/02_enable-apis.sh`、`01_share-resources/tests/monitoring-apis.sh` | 共用 API 清單及隔離驗證 |
| `03_co-signer/scripts/13_setup-telegram-monitoring.sh`、`03_co-signer/tests/telegram-deploy.sh` | 共用轉送資源的建立、驗證及命令替身測試 |
| `03_co-signer/scripts/env/env.sh`、`scripts/lib/{monitoring-api,monitoring-payloads}.sh`、`scripts/{11_setup-monitoring-shared,12_setup-merchant-monitoring}.sh`（皆在 `03_co-signer/`） | 兩條通知管道的驗證、政策建立及既有政策遷移 |
| `03_co-signer/tests/monitoring-*.sh`、`03_co-signer/TelegramMonitoring.md`、`03_co-signer/{README,NewMerchantCosigner}.md` | 整合測試、操作順序及驗收手冊 |

## 任務 1：函式與離線測試

**介面：**`index.js` 註冊 `notifyTelegram`，呼叫 `notifier.js` 匯出的 `createNotifier({ projectId, topic, projectName, chatId, token, fetchImpl })`，取得非同步 CloudEvent handler。部署注入 `GOOGLE_PROJECT_ID`、`MONITORING_TELEGRAM_TOPIC`、`PROJECT_NAME`、`TELEGRAM_CHAT_ID`、`TELEGRAM_BOT_TOKEN`；`topic` 使用完整 `projects/PROJECT/topics/TOPIC`。

- [ ] 先用 `node:test` 建立假 Pub/Sub CloudEvent。涵蓋成功、其他主題／專案／政策、`closed`、缺少事件識別碼、無效 Base64 或 JSON、事件企圖指定收件人、網路錯誤、HTTP 429、API JSON `ok: false`。`fetchImpl` 只記錄假請求、不出網。

  ```js
  const event = {
    type: 'google.cloud.pubsub.topic.v1.messagePublished',
    source: '//pubsub.googleapis.com/projects/example-project/topics/cosigner-alerts',
    data: { message: { data: Buffer.from(JSON.stringify({ incident: {
      incident_id: 'example-incident', scoping_project_id: 'example-project',
      policy_name: 'runner-example-cosigner-health-failure', state: 'open',
    } })).toString('base64') } },
  };
  ```
- [ ] 執行 `node --test 03_co-signer/tests/telegram-notifier.test.cjs`，確認測試因 handler 尚未存在或未處理該情境而失敗。
- [ ] 註冊 `functions.cloudEvent('notifyTelegram', handler)`。handler 比對預期事件類型、主題、專案及 `${PROJECT_NAME}-<合法商戶 slug>-cosigner-health-failure`，只接受 `open`。不符合的事件不送 Telegram；合法事件僅用商戶和事件識別碼組成純文字。向固定 Telegram API 網域送出 `POST`，指定 `redirect: 'error'` 與 10 秒逾時；使用部署的 Chat ID。只有 HTTP 成功且 JSON `ok === true` 才算成功；失敗拋出不含請求網址、憑證、原始內容的錯誤。不在程式內重試。
- [ ] 重跑上述測試及 `node --check`，確認正式入口與業務邏輯不依賴測試替身以外的額外網路呼叫。

## 任務 2：用 gcloud 建立共用 Telegram 路徑

**介面：**`bash 03_co-signer/scripts/13_setup-telegram-monitoring.sh`。共用設定記錄 `MONITORING_TELEGRAM_TOPIC`（完整主題名稱）、`TELEGRAM_CHAT_ID`、`TELEGRAM_TOKEN_SECRET`（同專案 Secret 名稱）與 `TELEGRAM_TOKEN_SECRET_VERSION`（數字版本）。Cloud Run 與 Eventarc 使用現有的 `GOOGLE_PROJECT_REGION`。

- [ ] 擴充共用 API 測試與 `telegram-deploy.sh`，讓未知 `gcloud` 呼叫直接失敗。用指令日誌斷言首次建立、相同設定重跑不重建、已存在但設定漂移時停止、權限錯誤不視為不存在；沒有任何讀取 Secret payload 的指令，健康的 Run 服務有 IAM 驗證及內部入口，並且不存在匿名授權。
- [ ] 執行 `bash 01_share-resources/tests/monitoring-apis.sh` 與 `bash 03_co-signer/tests/telegram-deploy.sh` 確認 RED。
- [ ] 在共用 API 清單補 `pubsub.googleapis.com`、`eventarc.googleapis.com` 及 `eventarcpublishing.googleapis.com`；沿用已管理的 Run、Cloud Build、Artifact Registry、Monitoring、Secret Manager。部署入口從現有設定載入專案與區域，只查 Secret 和指定版本的中繼資料，要求版本已啟用。入口與商戶設定分開：先建立 TG 路徑，才執行 `11` 和 `12`。
- [ ] 實作查詢後才建立的共用流程：查驗或建立專用主題與兩個服務帳戶，分別在指定資源上授予 Monitoring 代理 Publisher、函式執行身分 Secret Accessor、觸發身分 Cloud Run Invoker。不授予專案層級替代角色。查驗現有 Run/Trigger 的身分、網路、主題與目標；不以重建蓋過漂移。不將任何身分授予 `allUsers` 或 `allAuthenticatedUsers`。

  ```bash
  gcloud run deploy monitoring-telegram-notifier --project="$project" --region="$region" \
    --source="$source_dir" --function=notifyTelegram --base-image=nodejs22 \
    --ingress=internal --invoker-iam-check --no-allow-unauthenticated \
    --service-account="$runtime_sa" --set-env-vars="$nonsecret_env" \
    --set-secrets="TELEGRAM_BOT_TOKEN=${secret}:${version}"
  gcloud eventarc triggers create monitoring-telegram-notifier --project="$project" \
    --location="$region" --destination-run-service=monitoring-telegram-notifier \
    --destination-run-region="$region" --service-account="$trigger_sa" \
    --event-filters=type=google.cloud.pubsub.topic.v1.messagePublished \
    --transport-topic="$topic"
  ```

- [ ] 使用 `gcloud beta monitoring channels list/create` 查驗或建立 `pubsub` 通知管道；若 CLI 無法安全處理回應，沿用固定網域及欄位篩選的 Monitoring API。對應標籤為 `topic`，值是完整主題名稱。僅在無同名項目時建立，查詢歧義、類型不符、停用或主題漂移時停止。由使用者把回傳的完整管道名稱填入共用設定，不自動改寫本機設定檔。建立管道與設定 Publisher 的順序須依 Monitoring 服務代理的官方建立行為驗證；代理尚不存在時不自行建立另一個帳戶。
- [ ] 重跑兩組離線測試。特別驗證在 IAM、函式部署或觸發器建立失敗時，不宣告通知路徑就緒。

## 任務 3：政策綁定與明確遷移

**介面：**既有 `MONITORING_SLACK_CHANNEL` 之外新增必填 `MONITORING_TELEGRAM_CHANNEL`。`monitoring_validate_pubsub_channel PROJECT CHANNEL EXPECTED_TOPIC [PROJECT_NUMBER]` 與現有 Slack 驗證並列。既有 `12_setup-merchant-monitoring.sh <merchant>` 保持正常用法；額外提供 `12_setup-merchant-monitoring.sh <merchant> --migrate-telegram` 作為明確遷移操作。

- [ ] 擴充隔離測試：缺 TG 或任一管道類型／專案／主題錯誤時，`11`、`12` 都不得寫入；讀取測試日誌應能區分讀取與 POST/PATCH。新政策檢查 `notificationChannels` 恰有兩筆；重跑接受同一對管道的不同排列及同專案 ID／編號表示。一般重跑遇到 Slack-only 應停止並提示遷移，不執行 PATCH。
- [ ] 為明確遷移新增測試：只接受已存在、其餘設定完全相符且只綁指定 Slack 的政策。只修改 `notificationChannels`；兩條都已設定則為成功且不寫入。查不到政策、重複同名、任一非管道欄位漂移、意外第三管道、錯誤回應皆停止。遷移模式不得建立其他資源。
- [ ] 執行 `bash 03_co-signer/tests/monitoring-tests.sh` 與 `bash 03_co-signer/tests/monitoring-policy-mock.sh`，確認新增的行為斷言進入 RED。
- [ ] 驗證通知管道只取 `name,type,enabled` 及 Pub/Sub 的 `labels.topic`；不讀 Slack 憑證標籤。在商戶流程的現有唯讀預檢區段完成兩者驗證。擴充 alert payload 介面，在既有最後一個參數後附加 Telegram 管道，輸出 `notificationChannels: [$slack, $telegram]`；使用相同的等價化範圍比較管道集合，不掩蓋重複或額外值。
- [ ] 使用現有安全傳輸函式封裝針對 `projects/{project}/alertPolicies/{policyId}` 的 PATCH，限定 `updateMask=notificationChannels` 且 body 只有政策名稱與兩筆管道。先驗證政策完整語意，再 PATCH 並讀回比對；查詢／更新失敗不自動重試。遷移手冊要求同一政策只由一位操作者在核准時段修改，避免與 Console 並行覆寫。
- [ ] 重跑全部監控 mock，包括 `monitoring-api.sh`、`monitoring-tests.sh`、`monitoring-firewall.sh`、`monitoring-payloads.sh`、`monitoring-policy-mock.sh`，檢查既有雙來源門檻測試仍通過。

## 任務 4：操作手冊、整體確認

- [ ] 撰寫 `03_co-signer/TelegramMonitoring.md`：從向業務確認群組、向 BotFather 建立 Bot、把 Bot 加入群組、取得 Chat ID、將 Bot Token 存入 Secret Manager，到填寫共用設定。不要將權杖放在指令參數或日誌。列出核准後的順序：共用 API → Telegram 共用資源 → `11` → 新商戶 `12` 或既有商戶明確遷移。更新兩份 Co-Signer 操作文件指向手冊。
- [ ] 執行完整離線驗證：

  ```bash
  for f in 03_co-signer/scripts/*.sh 03_co-signer/scripts/lib/*.sh 03_co-signer/tests/*.sh; do
    bash -n "$f" || exit 1
  done
  node --test 03_co-signer/tests/telegram-notifier.test.cjs
  bash 01_share-resources/tests/monitoring-apis.sh
  for f in 03_co-signer/tests/telegram-deploy.sh 03_co-signer/tests/monitoring-*.sh; do
    bash "$f" || exit 1
  done
  git diff --check
  ```

- [ ] 完成規格及品質整體審查。記錄未經授權不得執行的正式驗收：公網及未授權身分無法呼叫 Cloud Run；Eventarc 正常觸發且僅傳送業務必要內容；由受控的 Monitoring 告警確認 Slack、Telegram 均收到開啟通知。Pub/Sub 測試訊息只驗證轉送，不當成端到端驗收。
