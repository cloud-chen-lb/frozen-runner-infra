# Telegram 業務告警操作手冊

本手冊只涵蓋 **beta 的 Telegram 告警設定與驗收**。以下步驟不要套用到正式站；等 beta 驗收通過後，再以此流程為基準另行安排正式站更新與驗收。

告警路徑：Cloud Monitoring → Pub/Sub topic → 帶有 OIDC 身分驗證的 push subscription → Cloud Run → Telegram。不使用 Eventarc。Telegram 和 Slack 可獨立設定；Main App 和逐商戶 Co-Signer 都可先建立監控，再補上通知。

**首次設定從第 0 節開始，依序做到第 6 節。** 所有指令從 repo 根目錄執行，腳本都在 `beta/04_monitor`。操作順序是管理員執行 `01`、`02`、`03`、`04` → `05` 查 Chat ID → 填收件設定並保存 Token → `06` 佈建 → `09` 建立 Main App 檢查後以 `11` 接上；Co-Signer 先 `12` 再逐商戶 `13`，再以 `15` 接上。不需要 Slack 就不要跑 `07`、`08`、`10`、`14`，也不要為了另一種通知往回重跑。

## 0. 準備 beta 專案與操作權限

1. 在操作端準備 Bash、`curl`、`jq` 與 Google Cloud CLI。用 `gcloud auth login` 登入管理員授權的操作帳戶，並以 `gcloud auth list` 核對目前使用的帳戶；這兩個指令只處理本機登入與帳戶查詢，不部署資源。
2. 開啟 `beta/global-env/env.sh`：`GOOGLE_PROJECT_ID` 是 GCP Console 的 beta 專案 ID，`GOOGLE_PROJECT_REGION` 為 `asia-east1`，`PROJECT_NAME` 是現有 beta 資源命名前綴，`EXEC_IAM_ACCOUNT` 填核准的操作帳戶（Co-Signer 共用載入流程會用到）。若已設定就核對後沿用。`MAIN_APP_MONITORING_URL` 等第 5 節接 Main App 再確認。
3. 同一 `EXEC_IAM_ACCOUNT` 使用既有權限，在同一 beta 專案依序執行 `01` 授予部署角色、`02` 建立來源 bucket、`03` 建立身分、`04` 設定 IAM；不需要第二位操作人員或 Slack 腳本。此帳戶須已有自訂角色與專案 IAM 管理、`03` 的服務帳戶建立、監控帳戶 IAM 及指定 GAR 儲存庫 IAM 管理權。Beta 沒有 API 啟用入口，API 須預先啟用。

   `01` 授予來源 bucket 的列出與建立，並用獨立條件角色補指定 bucket 的 IAM 讀寫與中繼資料更新（`storage.buckets.update`）；`04` 使用既有 GAR IAM 管理權，僅在指定儲存庫授予部署者下載映像。若之前在 `02` 或 `04` 因 bucket 權限失敗，先重跑 `01` 更新角色，再重跑失敗的腳本。`99` 撤銷本流程暫時綁定，不撤原有管理權或常駐服務帳戶權限。

   `01` 需要既存 `iam.roles.list`。`99` 需要撤銷部署角色後仍可用的 `serviceusage.services.list`；GAR API 啟用時需 `artifactregistry.repositories.list`，目標儲存庫存在時需其 `artifactregistry.repositories.getIamPolicy`，僅在精確綁定存在時需要 `artifactregistry.repositories.setIamPolicy`。Telegram 使用者應保持 GAR API 啟用至 `99` 完成；若先前停用，重新啟用後重跑 `99` 以檢查可能保留的儲存庫綁定。Slack-only 不需新增 GAR IAM 寫入或管理權。

   ```bash
   bash beta/04_monitor/scripts/01_setup-exec-iam-account-role.sh
   bash beta/04_monitor/scripts/02_create-telegram-source-bucket.sh
   bash beta/04_monitor/scripts/03_setup-telegram-service-accounts.sh
   bash beta/04_monitor/scripts/04_setup-telegram-iam.sh
   ```

| 執行項目 | 管理員需先準備 |
| --- | --- |
| `06` Telegram 通知 | 啟用 Cloud Monitoring、Pub/Sub、Secret Manager、Cloud Run、IAM、Cloud Build、Artifact Registry API。沿用 Main App 準備的同專案與區域標準 Docker 儲存庫 `${PROJECT_NAME}-container-repository`；`02` 建立來源 bucket，`03` 建立共用監控帳戶、Pub/Sub 代理及 Telegram Secret 容器，`04` 設定 IAM，不建立或修改儲存庫。帳戶在該 bucket 授予物件讀取、在整個共用儲存庫授予映像寫入，日誌寫入則是專案層級例外。Secret 的有效版本由獲授權人員另行準備。 |
| `09` Main App | 已啟用 Monitoring API；操作帳戶具 Uptime Check 與告警政策的列出、建立及更新權限。 |
| `12`、`13` Co-Signer（只在需要時） | 啟用 Monitoring、Service Directory、Service Networking、Compute Engine API。`12` 需要專案與 IAM policy 讀取／設定、namespace 列出／建立；`13` 需要專案及 VM 讀取、Compute 防火牆讀寫與網路 policy 更新、Service Directory service／endpoint 讀寫、網路專案的 `servicedirectory.networks.attach`，以及 Monitoring Uptime Check／告警政策讀寫。 |

`06` 使用共用監控帳戶進行建置，因此該帳戶也具有其他監控用途所授權的權限。白名單來源上傳至 `${GOOGLE_PROJECT_ID}-${PROJECT_NAME}-telegram-mon-source`，建置日誌寫入 Cloud Logging，部署使用建置結果的映像 digest。每次部署的來源物件及映像會保留，請由管理員安排保留期限與清理。資源範圍授權能否滿足實際 beta 建置後端尚待驗收，既有或繼承的有效權限亦未稽核；失敗時不要自動擴權。

`02` 對新建及既有來源 bucket 啟用統一 bucket 層級存取（UBLA）並更新 Label；既有 bucket 的物件 ACL 將不再控制存取，執行前須確認影響。`04` 在監控服務帳戶授予 `EXEC_IAM_ACCOUNT` 的 `roles/iam.serviceAccountUser`（含 actAs），並授予 Pub/Sub 服務代理 `roles/iam.serviceAccountTokenCreator`，供推播身分權杖使用。

執行 `06` 的部署操作帳戶須事先在該共用儲存庫具備 `artifactregistry.repositories.downloadArtifacts` 權限；此為既有資源層級前置授權，腳本不會自動授予。

Telegram 和 Co-Signer 使用的 Google Monitoring 通知服務代理是 `service-PROJECT_NUMBER@gcp-sa-monitoring-notification.iam.gserviceaccount.com`；`PROJECT_NUMBER` 可在 Console 的 beta 專案資訊查到，不需填入設定檔。若代理尚不存在，請管理員在 Monitoring → Alerting → Edit notification channels 開始新增 Pub/Sub 管道以觸發建立（觸發後可取消），再執行 `06` 或 `12`。遇到 API 或權限錯誤，請管理員補齊後重跑該步驟，不假設腳本已回滾。

## 1. 確認群組與建立 Bot

1. 確認經核准的 beta 告警群組，由授權人員透過官方 [@BotFather](https://t.me/BotFather) 建立專用 Bot，安全保存 Bot Token。
2. **加入群組：**請有新增成員權限的人員開啟目標群組，點群組名稱 →「新增成員」，搜尋 Bot 的 `@username` 並加入，再從成員清單核對帳號。若無法加入，先確認操作者有邀請權限，再請 Bot 擁有者到 `@BotFather` 用 `/setjoingroups` 確認允許該 Bot 加入群組。
3. **確認發言權限：**請群組管理員到「群組資訊 → 編輯／管理群組 → 權限」，確認一般成員可以傳送文字，並在成員清單或權限例外中確認 Bot 沒有被單獨禁言。選單名稱可能因裝置而異。一般成員能發言時，Bot 不必升為管理員；若群組刻意限制一般成員發言，請由管理員評估是否能只對 Bot 開放，不要為了告警放寬全群組權限。

**看到 `has no access to messages`？** 這表示 Bot 無法讀取一般群組對話，通常是因為 [Telegram 群組隱私模式](https://core.telegram.org/bots/features#privacy-mode) 已開啟，**不是禁言提示**。隱私模式下，Bot 仍可收到明確指定給它的指令。告警轉送不需要讀取一般對話，不必為此關閉隱私模式或提升權限。部署後依第 6 節確認群組真的收到 Bot 訊息。

## 2. 取得群組 Chat ID

1. 若 Bot 已由其他程式接收更新，先與維護人員協調。Webhook 與 `getUpdates` 不能同時使用，不要自行停用 webhook。
2. 用自己的 Telegram 帳號在目標群組送出 `/start@實際Bot帳號`（例如 `/start@frozenrunner_beta_bot`），不要只送 `/start` 或寫成 `@bot /start`。告警 Bot 不會回覆，不用等。
3. 在可信任、未錄影或記錄輸入的互動式終端機執行 `05`；提示 `Bot Token:` 時輸入第 1 節取得的 Token。輸入不回顯，腳本只列出群組 ID。不要開啟 shell 或 HTTP 追蹤，不要把 Token 貼進指令或聊天。

```bash
bash beta/04_monitor/scripts/05_get-telegram-chat-id.sh
```

Chat ID 可能是負數，請保留負號。即使只回傳一筆，也請與群組管理人確認；Telegram 可能回傳先前的群組更新。查不到時，確認指令是在目標群組而非私訊送出，以及 Bot 是否正在使用 webhook。群組遷移後可能需要重新取得 ID。

## 3. 填寫設定並保存 Token

完成第 2 節時，你手上只需要有 **Bot Token** 和 **群組 Chat ID**。在 `beta/04_monitor/scripts/env/env.sh` 修改以下既有欄位，不要整段覆蓋設定檔：

| 欄位 | 首次部署怎麼填 |
| --- | --- |
| `TELEGRAM_CHAT_ID` | 填入第 2 節查到並核對的實際群組 ID，保留負號。若已填正確就不用改。 |
| `MONITORING_TELEGRAM_TOPIC` | Pub/Sub topic 名稱，留空使用下列預設；既有部署須沿用原 topic，因為既有 push subscription 不能更換 topic。 |
| `MONITORING_TELEGRAM_CHANNEL_DISPLAY_NAME` | Monitoring 管道顯示名稱，留空使用下列預設；不需回填管道 ID。 |

以下名稱欄位未設定或留空時使用預設；要覆寫時在同一設定檔填入名稱，並在建立資源與接上監控時保持一致：

通知欄位預設均留空；只有下列四個名稱由共用載入器在執行時推導，其他欄位不會自動填入。

| 欄位 | 預設名稱 |
| --- | --- |
| `MONITORING_TELEGRAM_TOPIC` | `${PROJECT_NAME}-alert-topic-telegram` |
| `MONITORING_TELEGRAM_CHANNEL_DISPLAY_NAME` | `${PROJECT_NAME}-alert-channel-telegram` |
| `MONITORING_SLACK_CHANNEL_DISPLAY_NAME` | `${PROJECT_NAME}-alert-channel-slack` |
| `MONITORING_MAIN_APP_POLICY_NAME` | `${PROJECT_NAME}-main-app-health-failure` |

更改 topic 名稱不會自動遷移既有、無法更換 topic 的 push subscription；請先由管理員確認處置方式。

**Bot Token 不寫入 `env.sh`。** 先執行 `03_setup-telegram-service-accounts.sh`，由腳本建立或沿用名為 `${PROJECT_NAME}-telegram-bot-token` 的 Secret 容器。不要在 Console 另外建立同名 Secret。容器已存在時腳本只補 Label，不重建。

然後由獲授權的人員用 GCP Console 選取 beta 專案 → Secret Manager，開啟該 Secret，把第 1 節取得的 Token 存成啟用版本。若已有啟用且正確的最新版本，直接沿用；否則點「新增版本」。

`06` 不建立 Secret 容器，Cloud Run 執行個體啟動時取用 `latest`。容器不存在會停止，請先重跑 `03`。若因缺少版本而部署失敗，補上啟用版本後重跑 `06` 即可。

## 4. 部署 Telegram 通知

完成第 0 節的權限準備與第 3 節的設定、Secret 版本後，執行：

```bash
bash beta/04_monitor/scripts/06_deploy-telegram-notifier.sh
```

腳本建立或更新 topic、Monitoring 通知管道、Cloud Run 和 push subscription；共用服務帳戶 `${PROJECT_NAME}-monitor` 同時作為 Cloud Run 執行身分與 push 呼叫身分。不需複製或回填管道 ID，也不需要先設定 Slack。若腳本提示沿用既有訂閱的 topic，請確認訂閱與通知管道使用同一個 topic；不一致時交由管理員處理，不要直接刪除重建。

`06` 不建立 Secret 容器。容器已存在時只補 Label，不建立版本或讀取 Secret 值；它會在 topic 授予 Monitoring 通知服務代理 `roles/pubsub.publisher`、在 Secret 授予監控服務帳戶 `roles/secretmanager.secretAccessor`，以及在 Cloud Run 服務授予該帳戶 `roles/run.invoker`。

## 5. 將監控接到 Telegram

`09`、`12`、`13` 建立檢查或共用 namespace，不接通知管道。Uptime Check、告警政策及通知管道不能加 `${PROJECT_NAME}=${資源類型}` Label。

### Main App（`09`）

先確認 beta Main App 已部署，從部署成果取得它對外的 HTTPS 網址，例如 `https://beta.example.com`，填入 `beta/global-env/env.sh` 的 `MAIN_APP_MONITORING_URL`。腳本使用該主機檢查 `GET /api/health`，預期 HTTP `200`。`MONITORING_MAIN_APP_POLICY_NAME` 未另行配置時沿用預設，不必填。

若變更 `MONITORING_MAIN_APP_POLICY_NAME`，在共用設定檔設定新名稱，讓 `06` 與 `09` 使用同一名稱；須重跑 `06` 更新 Telegram 轉送服務，再執行 `09` 並依第 6 節實際驗證 Telegram 收件與 Main App 辨識。這不保證替既有政策更名或遷移；先核對既有政策及影響，不要假設舊政策會被移除。

```bash
bash beta/04_monitor/scripts/09_setup-main-app-monitoring.sh
bash beta/04_monitor/scripts/11_attach-telegram-to-main-app.sh
```

`11` 不帶參數，也不接受商戶代號。需要 Slack 才另外執行 `10_attach-slack-to-main-app.sh`。只需要一種就只跑一種。

### Co-Signer（首次 `12`，再逐商戶 `13`）

先確認要監控的 beta 商戶已完成部署與配對，且既有 VM 的私有 `GET /check` 預期回 HTTP `200`、JSON `status=UP`。在 `beta/03_co-signer/scripts/env/env-merchant-<merchant>.sh` 確認 `VM_ZONE` 為此 VM 的實際區域分區（zone），可在 Compute Engine 的 VM 執行個體清單查到。腳本預設 VM 名稱為 `${PROJECT_NAME}-<merchant>-cosigner`，不同才填 `VM_NAME_OVERRIDE`。`<merchant>` 用同一個商戶代號替換，與部署時的商戶設定檔一致。

首次在這個 beta 專案與區域設定 Co-Signer 監控時執行 `12`，**不帶商戶名稱**；再為每個已配對商戶各跑一次 `13`：

```bash
bash beta/04_monitor/scripts/12_setup-cosigner-monitoring-shared.sh
bash beta/04_monitor/scripts/13_setup-merchant-monitoring.sh MERCHANT_SLUG
```

將 `MERCHANT_SLUG` 換成上面的商戶代號。完成 `06` 並建立監控後再接上 Telegram。Main App 用 `11`，不帶參數；商戶用 `15` 並傳同一個商戶代號。若需要 Slack，先以 `07` 建立管道，Main App 再執行 `10`，商戶再執行 `14`。只需要一種通知就只執行對應指令，不要往回重跑；未接管道時不會送出通知。Main App 政策名稱變更另依上節處理。

```bash
bash beta/04_monitor/scripts/11_attach-telegram-to-main-app.sh
bash beta/04_monitor/scripts/15_attach-telegram-to-merchant.sh MERCHANT_SLUG
```

## 6. 驗收

1. 在 beta Console 的 Monitoring → Uptime checks 確認所選 Main App 與商戶檢查正常；到 Monitoring → Alerting 開啟相應的告警政策，核對已接上第 4 節取得的通知管道。
2. 取得核准後，在 beta 測試時段讓選定對象的健康檢查暫時失敗，等 Cloud Monitoring 開啟 incident，確認預期群組收到 Bot 訊息，且能分辨 Main App 或對應商戶。測試後恢復健康檢查，確認監控回到正常狀態。
3. Beta Main App 支援事件開啟、仍開啟提醒與關閉通知；Co-Signer 只通知異常開啟。實際通知仍取決於告警政策。Telegram 傳送失敗會由 Pub/Sub 重送，可能收到重複訊息。若只直接發布 Pub/Sub 訊息，僅驗證轉送鏈路，不能視為健康檢查與告警政策已完成端到端驗收。

## 後續維護：更新通知或輪替 Token

更新轉送程式或變更告警群組後，依第 4 節重跑 `06`；輪替 Token 時，先依第 3 節在同一個 Secret 新增啟用版本，再重跑 `06`，因為既有執行個體不會立即換值。完成後依第 6 節驗收。不必先刪除 Cloud Run 或其他通知資源。

### Beta 診斷日誌

兩個環境的 notifier 都會為到達的請求寫入入口及完成紀錄；嘗試傳送時另有 Telegram API 結果。以 `trace_id` 對照同一請求。完成紀錄的 `outcome` 中，`sent` 才表示 Telegram 接受；`ignored` 與 `invalid_request` 雖回應 204，並未傳送；`send_failed` 回應 500，Pub/Sub 可能重送。`reason` 為固定失敗分類，不含回應原文。

兩個環境可使用同一組 Logs Explorer 查詢；請先切到目標專案，並依該環境實際部署調整服務名稱。查詢使用備援文案的事件：

```text
resource.type="cloud_run_revision"
resource.labels.service_name="frozen-runner-telegram-notifier"
jsonPayload.event="telegram_request_completed"
jsonPayload.link_fallback_reason:*
```

`link_fallback_reason` 依序區分 `missing_url`、`invalid_url`、`invalid_incident_id`、`unexpected_origin`、`unexpected_path`、`unexpected_project`、`url_has_credentials`。略過原因 `invalid_incident` 表示專案或必要事件欄位不符，`unsupported_state` 表示事件狀態不處理，`unmatched_policy` 表示政策不符合。日誌不記錄原始網址、通知內容、聊天 ID 或 Token；查詢結果仍應依組織規範限制存取。

參考：[Telegram Bot API](https://core.telegram.org/bots/api#getupdates)、[Pub/Sub 驗證推送](https://cloud.google.com/pubsub/docs/authenticate-push-subscriptions)、[Cloud Run Secret](https://cloud.google.com/run/docs/configuring/services/secrets)。
