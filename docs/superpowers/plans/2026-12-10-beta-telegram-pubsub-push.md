# Beta Telegram Pub/Sub Push 實作計畫

> 執行時依專案規則使用 subagent-driven-development，逐項測試及審查；未經明確授權不建立 worktree 或 commit。

**目標：** 建立 beta 通知與監控，並統一 Slack／Telegram 資源命名與管道 ID 查詢，取消人工回填。

**架構：** Monitoring → Pub/Sub topic → push subscription → Cloud Run HTTP function → Telegram。使用 `${PROJECT_NAME}-monitor` 共用身分及既有 Secret 參照。

**技術：** Bash、gcloud、Node.js、Functions Framework、node:test。

## 全域限制

- 僅修改 beta 共用通知、Main App 與 Co-Signer 監控所需腳本、通知程式、測試與相關操作文件；不修改正式站或無關功能。
- 遵守 `docs/gcp-resource-label-rules.md`；保留其他既有 Label。
- 資源不存在則建立，已存在時更新可更新項目；不能更新的項目提示並沿用，不刪除重建。
- 不做額外稽核；明確區分查詢失敗及不存在，失敗停止；不讀取秘密值、不建立秘密版本。
- 從監控程式與部署流程移除 Eventarc；不建立 Eventarc trigger，也不刪除任何既有雲端資源。使用者確認尚未部署。
- 不對真實 GCP 資源執行部署測試。
- 正式站只是功能與已明確確認的監控條件之參考，不是實作範本或相容性規格；不要複製其多餘的檢查、稽核、限制或流程。需新增功能或改變已確認條件時先詢問。
- beta 僅監控 beta 對象。Slack 與 Telegram 是各自的外送流程，不由健康檢查腳本決定，也不使用啟用開關。僅通知異常開啟；Telegram 失敗由 Pub/Sub 重送。
- 能加 Label 的資源依 `docs/gcp-resource-label-rules.md` 補上 `${PROJECT_NAME}=${資源類型}`，保留其他 Label。Uptime Check、告警政策與通知管道不能加這組 Label；不得用 `userLabels` 或管道 `labels` 代替，也不得為了標記新增流程。

**本輪接續點：** 任務一至十四是既有紀錄，不要重做。任務八至十用開關讓 `09`、`12` 接管道的做法不正確，由任務十五至十七取代。不重做 Pub/Sub push、Chat ID 工具、腳本順編或建置資源 IAM。

## 任務一：HTTP push 通知入口

**檔案：** 修改 `beta/01_share-resources/functions/telegram-notifier/index.js`、`notifier.js`；新增 `beta/01_share-resources/tests/telegram-push.test.cjs`。

- [ ] 先寫 `node:test`：以 Pub/Sub push 的 `{message:{data: BASE64}}` 輸入，確認 Main App 與 Co-Signer 告警呼叫注入的 `fetchImpl` 並能辨識監控對象；不因參考正式站而照搬不必要的限制。
- [ ] 執行 `node --test beta/01_share-resources/tests/telegram-push.test.cjs`，確認目前 CloudEvent 入口無法通過新測試。
- [ ] 將入口改為 Functions Framework HTTP handler；解析 push body 並呼叫通知處理器，成功及忽略事件回 HTTP 204，Telegram 傳送失敗回 HTTP 500 以允許 Pub/Sub 重送；不得輸出 token 或請求內容。
- [ ] 加入 malformed body、非目標事件、Telegram 失敗回應測試；重跑測試。只保留辨識監控對象及安全傳送所需的處理。
- [ ] 任務完成後執行規格與品質審查。

## 任務二：Telegram 資源建立及更新

**檔案：** 修改 `beta/01_share-resources/scripts/05_setup-telegram-monitoring.sh`；新增 `beta/01_share-resources/scripts/lib/telegram-push-deploy.sh` 及 `beta/01_share-resources/tests/telegram-deploy.sh`。保留舊共用 helper 供現有入口載入；只在後續任務修改與新架構直接相關的引用。

- [ ] 先建立假的 `gcloud` 測試，分別模擬資源不存在、資源已存在、查詢權限失敗與部署失敗；記錄指令參數，確認 beta project、region、Label 與共用服務帳戶正確，且 Secret 建立後仍繼續部署。
- [ ] 執行 `bash beta/01_share-resources/tests/telegram-deploy.sh`，確認現有腳本因缺少 `validate.sh` 或尚無 push 流程而失敗。
- [ ] Telegram 入口直接載入必要 beta 非敏感設定，避開缺失的共用驗證檔；不更動其他腳本的環境載入流程。
- [ ] 根據設定依序建立或沿用 topic、`${PROJECT_NAME}-monitor` 服務帳戶、automatic replication Secret、Monitoring Pub/Sub 通知管道、Cloud Run HTTP function 和 push subscription；建立或更新適用 Label；Cloud Run 引用 `${PROJECT_NAME}-telegram-bot-token:latest`，不預查版本。
- [ ] 設定 Monitoring 對 topic 的 publisher、共用帳戶對 Secret 的 accessor 及對 Cloud Run 的 invoker；依 GCP 文件確認 Pub/Sub 服務代理產生 push token 所需條件及執行者的服務帳戶使用權限，僅設定實際需要的權限。
- [ ] 先部署 Cloud Run，取得服務 URL，再建立或更新具 OIDC 認證的 push subscription；不建立 Eventarc trigger。遇到既有不可變欄位時提示沿用，不刪除資源。
- [ ] 查詢採用能區分 NOT_FOUND 與其他錯誤的方式；禁止將任意 `describe` 失敗直接當成不存在。失敗時保留錯誤並停止，不洩漏 Secret 或權杖。
- [ ] 重跑模擬測試及 `bash -n` 檢查。新增測試涵蓋重跑更新、Label 保留、subscription 認證、錯誤停止，以及不觸碰 Eventarc。
- [ ] 任務完成後執行規格與品質審查。

### 任務二補充修正紀錄

- 範圍：在首次 `gcloud` 操作前，拒絕不屬於 beta 專案的完整 topic 路徑；短名稱轉換為 beta 完整路徑。模擬測試亦明確斷言 Monitoring 服務代理取得 topic publisher。
- 紅燈：新增跨專案測試後執行 `bash beta/01_share-resources/tests/telegram-deploy.sh`，以 `expected non-beta topic rejection` 失敗。
- 綠燈：修正後相同命令通過；`bash -n` 檢查入口、部署 helper 與測試通過。皆為本機模擬，未操作 GCP。

## 任務三：Main App 監控對象

**檔案：** 新增 `beta/01_share-resources/scripts/09_setup-main-app-monitoring.sh`、`beta/01_share-resources/tests/main-app-monitoring.sh`；調整 `beta/02_main-app/scripts/24_setup-main-app-monitoring.sh` 為呼叫新入口的相容入口，不保留兩套資源建立實作。

- [ ] 先寫模擬 `gcloud` 的測試，確認不存在時建立 Uptime Check 與告警政策，既有時更新可更新欄位；測試 Slack 和 Telegram 各可獨立設定、重跑補上另一管道，資源查詢失敗不建立資源，且不查詢通知管道是否存在。
- [ ] 執行 `bash beta/01_share-resources/tests/main-app-monitoring.sh`，確認新入口尚不存在而失敗。
- [ ] 新入口使用 beta 設定中的主機與所提供的 beta 通知管道；建立 HTTPS `GET /api/health`、HTTP `200`、每 5 分鐘、逾時 10 秒的 Uptime Check；建立對應告警政策，異常持續 5 分鐘告警，僅通知 `OPENED`。
- [ ] 使用 `gcloud monitoring uptime create` 建立檢查，查詢及更新以實際可用的 gcloud 命令或必要時 Monitoring API 實作；明確指定 project，查詢成功但無結果才視為不存在。
- [ ] 新入口不依賴缺失的 `main-app-monitoring.sh` 或舊 Eventarc 驗證；相容入口轉交新腳本，不保留原本不存在的 helper 依賴。
- [ ] 測試建立、更新、兩個通知管道均不存在時仍建立、後續補上管道及查詢錯誤，執行 `bash -n` 與新測試；執行規格與品質審查。

## 任務四：逐商戶 Co-Signer 監控

**檔案：** 共用監控入口移至 `beta/01_share-resources/scripts/10_setup-cosigner-monitoring-shared.sh`；逐商戶入口仍為 `beta/03_co-signer/scripts/12_setup-merchant-monitoring.sh`，使用 `scripts/lib/monitoring-payloads.sh`；測試為 `beta/03_co-signer/tests/merchant-monitoring.sh`。

- [ ] 先以假的 `gcloud` 與 Monitoring API 撰寫測試：手動指定單一商戶時，建立該商戶獨立 Uptime Check 與告警政策，告警使用設定中提供的 beta 通知管道；Slack 和 Telegram 可分開設定，重跑可補上另一管道；不掃描其他商戶或查詢管道是否存在。
- [ ] 執行 `bash beta/03_co-signer/tests/merchant-monitoring.sh`，確認舊 Eventarc／嚴格稽核流程無法符合新 push 設計。
- [ ] 以既有每商戶私有 Uptime Check 的 `/check`、HTTP 200、JSON `status=UP`、5 分鐘週期及 10 秒逾時為功能參考，確保能辨識異常商戶；不照搬多餘檢查，也不變更 VM 等非監控功能。
- [ ] 移除直接依賴舊 Eventarc 架構及非必要漂移稽核；依設定建立或更新必要監控資源，保留共用通知管道，失敗停止，不刪除重建。
- [ ] 測試兩個不同商戶分次執行時建立互不相同的檢查、共用通知管道、管道皆不存在時仍建立及查詢失敗情況；執行 shell 語法檢查與規格、品質審查。

## 任務五：操作文件與整體確認

**檔案：** 修改 `beta/README.md`。

- [ ] 說明 Slack／Telegram 通知資源可獨立設定；Main App 與商戶監控使用設定中提供的管道，未提供管道時仍建立監控，由操作人員負責設定並可重跑補上。列出實際入口及必要設定名稱，不放秘密值。
- [ ] 說明首次執行 `bash beta/01_share-resources/scripts/10_setup-cosigner-monitoring-shared.sh`（不帶商戶名稱）；之後每新增商戶只需以 `bash beta/03_co-signer/scripts/12_setup-merchant-monitoring.sh <merchant>` 指定商戶；每商戶一組 Uptime Check、共用通知管道。
- [ ] 先新增 `beta/01_share-resources/tests/telegram-chat-id.sh` 的假 `curl` 測試，再實作 `06_get-telegram-chat-id.sh`；以 `07` 到 `10` 順延舊 `06` 到 `09`，更新 Beta 文件、手冊第 2 節與監控測試和 `24` 轉交。以 `bash beta/01_share-resources/tests/telegram-chat-id.sh` 和既有監控模擬套件驗證。
- [ ] 說明 Telegram Secret 僅建立容器，需另行安全加入 Bot Token 版本；腳本使用 `latest`，不等待版本而直接嘗試部署。

- [ ] 執行所有新增測試及正式站既有 `node --test 01_share-resources/tests/telegram-notifier.test.cjs`，確認正式站行為未變。
- [ ] 審查任務前後差異與未追蹤檔案，不更動原有 `echox/`、`x/`。
- [ ] 確認 Main App 與 Co-Signer 的新監控流程不依賴 Eventarc、缺失的驗證檔或缺失的 Main App helper。
- [ ] 執行整體規格與品質審查，記錄未解問題與測試結果。

### 任務五補充修正紀錄

- 更新 `beta/README.md`、共用通知及 Main App README 的直接相關段落：操作人員 IAM 由管理員配置；標示依賴缺失驗證檔的舊腳本不可執行。Beta Main App 從零建立即使用 GET，假設存在舊 POST 檢查不構成首次部署阻擋；不新增前置檢查或遷移邏輯。
- 文件已對照目前腳本入口及 `00_env.sh`；`git diff --check` 通過。未修改舊 bootstrap、Slack 腳本或任務三程式及測試。

## 任務六：集中命名與設定註解

**檔案：** 修改 `beta/01_share-resources/scripts/lib/monitoring-settings.sh`、`beta/01_share-resources/scripts/env/env.sh`；新增 `beta/01_share-resources/tests/monitoring-settings.sh`。

**介面：** 入口先載入 beta 全域與共用通知設定，再載入 `monitoring-settings.sh`。讀取有效名稱，不輸出或寫回設定檔。舊 ID 欄位與讀取端於任務九一併移除。

- [ ] **紅燈：** 在測試以獨立 Bash 子程序帶入 `PROJECT_NAME=sample`，依序測試未設定、四值皆為 `''`、四值皆為非空覆寫。載入 helper 後用 `printf '%s\n'` 比對有效名稱；前兩組必須等於 `sample-alert-topic-telegram`、`sample-alert-channel-telegram`、`sample-alert-channel-slack`、`sample-main-app-health-failure`；覆寫組分別等於 `custom-topic`、`custom-telegram`、`custom-slack`、`custom-policy`。執行 `bash beta/01_share-resources/tests/monitoring-settings.sh`，確認目前前三個名稱未套用預設。
- [ ] **最小實作：** 集中展開如下，不在各入口重複定義：

```bash
MONITORING_TELEGRAM_TOPIC="${MONITORING_TELEGRAM_TOPIC:-${PROJECT_NAME}-alert-topic-telegram}"
MONITORING_TELEGRAM_CHANNEL_DISPLAY_NAME="${MONITORING_TELEGRAM_CHANNEL_DISPLAY_NAME:-${PROJECT_NAME}-alert-channel-telegram}"
MONITORING_SLACK_CHANNEL_DISPLAY_NAME="${MONITORING_SLACK_CHANNEL_DISPLAY_NAME:-${PROJECT_NAME}-alert-channel-slack}"
MONITORING_MAIN_APP_POLICY_NAME="${MONITORING_MAIN_APP_POLICY_NAME:-${PROJECT_NAME}-main-app-health-failure}"
```

- [ ] **逐欄位註解：** 四個名稱欄位預設留空，各自在旁邊註明上方完整預設命名式；`MONITORING_TELEGRAM_ENABLED`／`MONITORING_SLACK_ENABLED` 各自註明「未設定或留空不查詢、不接上；`true` 才接上」。`TELEGRAM_CHAT_ID`／`MONITORING_SLACK_CHANNEL_NAME` 各自註明「沒有預設收件處；部署該通知時填實際目的地」。不覆蓋操作者已有的非空設定，也不寫 Token。
- [ ] **綠燈與審查：** 重跑名稱測試；逐欄核對註解與預設式，執行 `bash -n` 與規格、品質審查。

## 任務七：實際建立端共用命名

**檔案：** 修改 `beta/01_share-resources/scripts/05_setup-telegram-monitoring.sh`、`lib/telegram-push-deploy.sh`、`07_setup-slack-monitoring.sh`、`08_test-slack-monitoring.sh`、`beta/01_share-resources/tests/telegram-deploy.sh`；新增 `beta/01_share-resources/tests/slack-monitoring.sh`。

- [ ] **紅燈：** Telegram 部署測試新增獨立的空 topic fixture，斷言 `projects/test-project/topics/sample-alert-topic-telegram` 及 `sample-alert-channel-telegram`；另一組 fixture 設 `custom-topic`、`custom-telegram`、`Health, Beta`，斷言 topic、管道顯示名稱採覆寫，並按 gcloud 自訂分隔符解析環境參數，確認 `MONITORING_MAIN_APP_POLICY_NAME` 的值完整等於 `Health, Beta`。保留短名稱、同專案完整路徑和跨專案拒絕的既有案例，各自提供 topic 值，不共用空值 fixture。Slack 透過假 `gcloud`／`curl` 和假 Token 用互動式終端測 `07` 的建立請求 `displayName`；`08` 的管道 fixture 放 `sample-alert-channel-slack` 及 `custom-slack` 兩筆（ID `71`、`72`），斷言預設／覆寫分別選中 `71`／`72`。測試環境不放 `validate.sh`，並測 `07` 在執行者不符 `EXEC_IAM_ACCOUNT` 時不呼叫建立 API。
- [ ] **Telegram：** `05` 在取 `topic` 之前載入共用名稱。保留同專案完整 topic 路徑與短名稱的處理。管道查詢與建立改用 `$MONITORING_TELEGRAM_CHANNEL_DISPLAY_NAME`，不用 Cloud Run 服務名；以確切顯示名稱和 `pubsub` 類型辨識唯一既有管道，避免更新同名的其他類型；重複或查詢錯誤時停止。Secret、OIDC、Cloud Run 服務名、訂閱名與輸出格式維持既有介面。
- [ ] **Cloud Run 傳值：** `--update-env-vars` 使用 gcloud 的 `^分隔符^` 語法。依序選擇 `|0!`、`|1!`、`|2!`，直到候選字串不出現在四個完整 `KEY=value` 項目中的任何一個。候選開頭的 `|` 不會出現在其餘位置，因此不會與值尾端重疊誤切。以該分隔符串接四個項目並當成單一引數傳遞；不要修改政策名稱，Secret 仍走 `--update-secrets`。另以 `Health, Beta |0!|` 測試，斷言跳過 `|0!`、完整保留政策名稱與最後的 `|`，且後續 `TELEGRAM_CHAT_ID` 的鍵和值均正確。
- [ ] **Slack：** `07`、`08` 改為直接載入 beta 全域與共用通知設定及名稱 helper；兩支都使用 `display="$MONITORING_SLACK_CHANNEL_DISPLAY_NAME"`。`07` 以 `gcloud auth list --filter=status:ACTIVE --format='value(account)'` 取得目前帳戶，查詢失敗、空值或與 `EXEC_IAM_ACCOUNT` 不符都停止，維持原有權限邊界。保留隱藏讀取 Slack Token、透過 stdin 傳送及既有管道不刪除重建；同一條符合目的地的管道輸出其 ID 後結束，不要求重新輸入 Token，衝突則提示，不自動遷移。`08` 保留測試政策的確認與清理流程。
- [ ] **綠燈與審查：** 執行 `bash beta/01_share-resources/tests/telegram-deploy.sh`、`bash beta/01_share-resources/tests/slack-monitoring.sh`；核對正確帳戶、名稱預設／覆寫及查詢錯誤；執行 `bash -n` 與規格、品質審查。

## 任務八：只查已啟用管道的共同介面

> 已被任務十五至十七取代。不要再實作或保留這組開關介面。

**檔案：** 新增 `beta/01_share-resources/scripts/lib/monitoring-channels.sh`、`beta/01_share-resources/tests/monitoring-channels.sh`。

**介面：** `monitoring_resolve_channel PROJECT TYPE DISPLAY_NAME` 成功只輸出唯一的完整資源名稱；失敗無 stdout，stderr 區分查詢失敗／找不到／同名多筆。`monitoring_load_notification_channels PROJECT` 讀取共用命名與開關，把結果放在非匯出的 `resolved_slack_channel`、`resolved_telegram_channel`；未啟用者保持空值。呼叫端先載入名稱 helper。

- [ ] **紅燈：** 假 `gcloud` 記錄查詢並回 JSON。用 `[{"name":"projects/test-project/notificationChannels/71","displayName":"sample-alert-channel-slack","type":"slack"},{"name":"projects/test-project/notificationChannels/72","displayName":"sample-alert-channel-slack","type":"pubsub"}]` 驗證 Slack 只選 `71`。分別回 `[]`、兩筆同類型同名、失敗退出、無效 JSON，斷言失敗且輸出不混入資源名；測雙關閉、只開 Slack、只開 Telegram、兩者開啟的查詢次數為 `0/1/1/2`。執行新測試，確認 helper 尚不存在。
- [ ] **最小實作：** 用 `gcloud beta monitoring channels list --project="$project" --format='json(name,displayName,type)'` 查詢；用 `jq` 確切比對 `.type == $type and .displayName == $display`，從唯一匹配讀取 `.name`。辨識非陣列或解析錯誤為查詢失敗，不作為不存在；成功名稱須符合 Monitoring 完整資源名稱，接受 GCP 回傳的專案 ID 或專案編號，不增加專案編號查詢。載入介面可依下列順序調用（兩項均成功後才進入監控變更）：

```bash
monitoring_load_notification_channels() {
  resolved_slack_channel='' resolved_telegram_channel=''
  if [[ ${MONITORING_SLACK_ENABLED:-} == true ]]; then
    resolved_slack_channel="$(monitoring_resolve_channel "$1" slack "$MONITORING_SLACK_CHANNEL_DISPLAY_NAME")" || return 1
  fi
  if [[ ${MONITORING_TELEGRAM_ENABLED:-} == true ]]; then
    resolved_telegram_channel="$(monitoring_resolve_channel "$1" pubsub "$MONITORING_TELEGRAM_CHANNEL_DISPLAY_NAME")" || return 1
  fi
}
```

- [ ] **綠燈與審查：** 執行 `bash beta/01_share-resources/tests/monitoring-channels.sh`、`bash -n`，再進行規格、品質審查。找不到時提示對應部署入口 `07`／`05`，不要建立缺少的管道。

## 任務九：Main App／Co-Signer 接線並移除舊 ID 欄位

> 由 `09`、`12` 接上管道的部分已被任務十五取代。移除舊手填 ID 的結果保留。

**檔案：** 修改 `beta/01_share-resources/scripts/09_setup-main-app-monitoring.sh`、`beta/03_co-signer/scripts/12_setup-merchant-monitoring.sh`、`beta/01_share-resources/scripts/07_setup-slack-monitoring.sh`、`08_test-slack-monitoring.sh`、`env/env.sh`、`beta/01_share-resources/tests/main-app-monitoring.sh`、`beta/03_co-signer/tests/merchant-monitoring.sh`；檢查 `beta/01_share-resources/scripts/lib/monitoring-api.sh` 舊 ID helper 的引用。

- [ ] **紅燈：** 兩套入口測試的暫存共用 `scripts/lib/` 複製 `monitoring-channels.sh` 與 `monitoring-settings.sh`，避免缺檔造成假紅燈。以開關取代舊 ID fixture，假查詢回 `projects/test-project/notificationChannels/71`（Slack）及 `/72`（Telegram，同專案完整路徑）。比對政策 `notificationChannels` 依序為 `[]`、只含 `/71`、只含 `/72`、包含兩個完整名稱；查詢被拒、找不到或重複時，確認 log 沒有 Uptime Check、政策、防火牆或 Service Directory 寫入。確認 `09` 的自訂政策顯示名稱為 `Health, Beta`，與任務七傳入 Cloud Run 的值一致。
- [ ] **接線：** `09` 與 `12` 載入共同 helper，完成 `project` 設定後、第一個資源寫入前呼叫 `monitoring_load_notification_channels "$project" || exit 1`。政策 payload 改傳 `$resolved_slack_channel`、`$resolved_telegram_channel`；保留健康檢查、告警條件、既有政策更新及 VM 設定。`10` 不建立或查通知管道，保持不變。
- [ ] **移除回填入口：** 從共用 env、`07`／`08` 及有效呼叫路徑移除舊 `MONITORING_SLACK_CHANNEL`、`MONITORING_TELEGRAM_CHANNEL` 讀取。`rg -n '\bMONITORING_(SLACK|TELEGRAM)_CHANNEL\b' beta -g '*.sh'` 應無現役引用；若舊 `monitoring-api.sh` 的 ID helper 已無呼叫端，連同舊設定錯誤提示移除，保留共用 API 呼叫。
- [ ] **綠燈與審查：** 執行 `bash beta/01_share-resources/tests/main-app-monitoring.sh`、`bash beta/03_co-signer/tests/merchant-monitoring.sh`、`bash beta/01_share-resources/tests/slack-monitoring.sh`；執行 `bash -n` 與規格、品質審查。

## 任務十：操作文件與全套離線驗證

**檔案：** 修改 `docs/monitoring/TelegramMonitoring.md`、`beta/README.md`、`beta/01_share-resources/README.md`、`beta/02_main-app/README.md`、`beta/03_co-signer/README.md` 的直接相關段落。正式站文件維持不變。

- [ ] Telegram 手冊保留單一流程：`06` 查 Chat ID → 填收件設定並保存 Token → 名稱欄位可留空 → `05` 佈建 → 視需要設定 `MONITORING_TELEGRAM_ENABLED=true` → `09`／`10`／`12` → 驗收。列出四個確切預設名與覆寫方式，刪除人工複製管道 ID 的步驟與需要回填後才能繼續的描述。
- [ ] Slack 在 beta 共用通知指引列出：填實際 Slack `#頻道` → 用 `07` 建立、`08` 選擇性驗收 → `MONITORING_SLACK_ENABLED=true` → 重跑監控。說明 `07`、`08` 不再依賴缺失的驗證器；`01`、`99` 相依未修，不標成可執行。補上監控操作帳戶僅在啟用通知時需具列出 Monitoring 管道權限。註明更名不會自動遷移既有不可換 topic 的訂閱。
- [ ] 從 repo 根目錄執行下列指令，全部只用本機 fixture，不呼叫實際 GCP、Slack 或 Telegram：

```bash
set -e
for name in monitoring-settings monitoring-channels telegram-deploy telegram-chat-id slack-monitoring main-app-monitoring; do
  bash "beta/01_share-resources/tests/$name.sh"
done
bash beta/03_co-signer/tests/merchant-monitoring.sh
node --test beta/01_share-resources/tests/telegram-push.test.cjs
git diff --check
```

- [ ] 比對任務前後快照（含新增檔案），重看 `env.sh` 逐欄留空說明與實際行為，驗證文件引用的 beta 腳本存在；執行整體規格與品質審查。記錄結果及未驗收項目；不部署、不建立 worktree、不提交。

## 任務十一：分開人工設定與執行時命名

此項取代任務六的命名 helper 配置。`beta/01_share-resources/scripts/env/env.sh` 的八個通知欄位全部以 `=""` 留空，保留各欄註解，不做參數展開。既有 Chat ID 不移到程式或測試資料。

- [ ] 先改 `beta/01_share-resources/tests/monitoring-settings.sh`：驗證所有人工欄位留空、以設定檔中的非空值覆寫、只對四個名稱套用原定預設，以及 Co-Signer 已載入的專案與商戶設定不被覆蓋。確認現況紅燈。
- [ ] `beta/01_share-resources/scripts/00_env.sh` 載入輸入後直接套用任務六的四個 `:-` 命名式，移除 `lib/monitoring-settings.sh`。`05`、`07`、`08`、`09` 改載入 `00_env.sh`；`12` 以 `--project-loaded` 載入共用設定，不重讀全域設定，保留 `SHARED_MONITORING_ENV_FILE`。載入器不覆蓋呼叫端的 `SCRIPT_DIR`。
- [ ] `01`、`99` 明確指定 `--exec-role` 沿用原驗證流程；一般監控載入不依賴缺失的 `validate.sh`。不修改 IAM 授權或監控條件。
- [ ] 更新測試暫存檔案相依及直接相關操作文件；執行任務十的離線測試、Bash 語法與審查。不提交、不建立 worktree、不部署。

## 任務十二：補齊 beta 共用通知 `01`／`99`

> 此任務的原設計由使用者帶入的 `ShareResourcesProvisioningOperator` 腳本取代；服務帳戶分工見任務十三，不再執行舊任務十二。

使用獨立專案自訂角色 `BetaSharedMonitoringOperator`。`01` 建立或更新角色並授予設定中的 `EXEC_IAM_ACCOUNT`；`99` 只移除該帳戶對該角色的無條件授權，不刪角色。不加有效期、狀態檔或參數。維持核准帳戶檢查；管理員既有的 IAM 管理權限不由腳本授予。

- [ ] 先以替身測試兩個入口，重現缺檔；測角色不存在、存在、查詢失敗、帳戶不符，以及 `99` 選中指定無條件授權／已無該授權。所有測試都使用合成設定與假 `gcloud`。
- [ ] `00_env.sh` 移除兩個入口不再需要的舊驗證模式，保留人工欄位載入與執行時命名；`01`／`99` 共用專用角色與核准帳戶檢查，不依賴缺少的全域 helper。`01` 只納入 `05`／`07`／`08` 所需且可用於角色的權限；不加入 Eventarc、專案 IAM 寫入或專案層級 `actAs`。Telegram 服務帳戶所需的 `actAs` 仍由管理員在目標服務帳戶上事先配置；不更動服務執行所需授權。
- [ ] 更新 beta 共用指引及直接相關手冊，區分 `01`／`99` 與常駐服務授權。不改正式站、不執行真實 IAM、不提交。

## 任務十三：分離 Telegram 身分設定與部署

- [ ] 測試先行：新增 `beta/01_share-resources/tests/service-accounts.sh`，用假 `gcloud` 判斷 `04` 只建立缺少的 `${PROJECT_NAME}-monitor`、以專案及區域解析 Cloud Build 預設建置身分、授予指定角色，且查詢失敗不進入建立。測 `99` 只撤銷指定無條件授權，涵蓋沒跑 `04`、安全重跑及查詢錯誤。更新 `telegram-deploy.sh` 測試，確認 `05` 不建立監控帳戶、不改其 IAM、不建立 Pub/Sub 代理。
- [ ] 新增 `04_setup-service-accounts.sh`：具既有 IAM 管理權限者先建立監控帳戶及 Pub/Sub 代理，對該帳戶授予執行者 `roles/iam.serviceAccountUser` 與代理 `roles/iam.serviceAccountTokenCreator`，對實際建置身分授予 `roles/run.builder`。不部署、不改通知資源、不碰秘密。使用 `gcloud builds get-default-service-account --project=… --region=…` 解析現有部署採用的建置身分，不猜電子郵件。
- [ ] 從 `lib/telegram-push-deploy.sh` 移除上述身分建立與帳戶 IAM 操作，保留 Topic、Secret、Cloud Run 與訂閱接線；`01` 維持只替執行者授予自訂角色，移除不再用於部署的服務帳戶建立／列出權限。`99` 只清理該執行者的部署角色與目標帳戶的無條件 `roles/iam.serviceAccountUser`。不刪除、不加參數、狀態檔或有效期。
- [ ] 同步共用 README、beta README 及 Telegram 手冊；保留 Slack-only 可略過 `04`。測試、審查及操作皆限本機替身，不提交、不改正式站、不執行真實 IAM。

## 任務十四：補齊 beta 共用資源 Label

- [ ] 先擴充 `beta/01_share-resources/tests/telegram-deploy.sh` 與 `beta/03_co-signer/tests/merchant-monitoring.sh`，用替身覆蓋目標資源、權限／查詢失敗、首次建立、重跑與其他 Label 保留，確認因缺少 Label 操作而紅燈。
- [ ] `05` 從 `gcloud run deploy` 回傳的服務中取得原始碼 URI 與建置映像 URI；只對實際同專案、同部署區域的 Artifact Registry 儲存庫和同專案的原始碼 bucket 設定 `--update-labels`。用 bucket metadata 的 projectNumber 確認全域 bucket 範圍；取不到身分時停止並明示，不猜名稱、不掃描、不更換部署方式。
- [ ] `10` 建立命名空間時傳入 `--labels`；既有項目以讀回的 labels 合併專案 Label 再更新，若已正確則略過寫入。不改代理 IAM 流程。`01` 只補官方文件已確認且新指令所需的權限；不改 `04`／`99`。
- [ ] 更新 `docs/gcp-resource-label-rules.md` 的 `gcs` 與 `service-directory-namespace`，保留 `storage` 僅供 Persistent Disk；執行離線測試與差異審查，不暫存、不提交、不執行雲端操作。

## 任務十五：健康檢查不再管理外送

**檔案：** 修改 `beta/01_share-resources/scripts/09_setup-main-app-monitoring.sh`、`beta/01_share-resources/scripts/lib/alert-policy-patch.sh`、`beta/03_co-signer/scripts/12_setup-merchant-monitoring.sh`、`beta/03_co-signer/scripts/lib/monitoring-payloads.sh`、`beta/01_share-resources/scripts/env/env.sh`、`beta/01_share-resources/tests/main-app-monitoring.sh`、`beta/01_share-resources/tests/monitoring-settings.sh`、`beta/03_co-signer/tests/merchant-monitoring.sh`。刪除 `beta/01_share-resources/scripts/lib/monitoring-channels.sh` 與 `beta/01_share-resources/tests/monitoring-channels.sh`。不修改 `01`、`06`、`07`、`08`、`10`、正式站，也不清空操作者已填的 `TELEGRAM_CHAT_ID`。

**介面：** `monitoring-payloads.sh alert` 改為七個參數：`alert <project> <merchant-name> <check-id> <region> <namespace> <service>`。`monitoring_patch_alert_policy` 的更新遮罩固定為 `conditions,alertStrategy.notificationPrompts`，payload 不得含 `notificationChannels`。

- [ ] **紅燈：** 改 `main-app-monitoring.sh` 與 `merchant-monitoring.sh`。兩支入口的建立 payload 不得有 `notificationChannels` 鍵；更新 URL 的 `updateMask` 必須是 `conditions,alertStrategy.notificationPrompts`，且 log 不得出現 `monitoring channels`。政策 payload 不得含 `userLabels`。移除開關矩陣與「重跑後改寫管道清單」斷言。`monitoring-settings.sh` 不再要求兩個 `ENABLED` 欄位存在或可覆寫為 `true`；不要把真實 `env.sh` 的 `TELEGRAM_CHAT_ID` 改成空字串，也不要把該值寫進測試。執行：

```bash
bash beta/01_share-resources/tests/main-app-monitoring.sh
bash beta/03_co-signer/tests/merchant-monitoring.sh
bash beta/01_share-resources/tests/monitoring-settings.sh
```

預期因舊腳本仍查管道或寫入 `notificationChannels` 而失敗。

- [ ] **最小實作：** `09`、`12` 移除 `monitoring-channels.sh` 的載入與呼叫。`09` 的建立物件刪除 `notificationChannels`；更新時只沿用條件識別碼，不從舊政策複製管道清單。`12` 刪除依管道過濾 `notificationChannelStrategy` 的整段；用法錯誤只提示本腳本不更新通知管道，不新增遷移模式。`alert-policy-patch.sh` 改為：

```bash
local mask='conditions,alertStrategy.notificationPrompts'
jq -e '(.conditions | type == "array") and (.alertStrategy.notificationPrompts | type == "array") and (has("notificationChannels") | not) and (has("userLabels") | not)' >/dev/null <<<"$payload" || return 1
```

刪除會把 `notificationChannelStrategy` 加進遮罩的分支。`env.sh` 刪除兩個 `ENABLED` 欄位與其註解，並修正仍寫「啟用後查詢管道」的檔頭；其他非空人工值保持原樣。確認沒有其他 beta 腳本引用 `monitoring-channels.sh` 後才刪除該 helper 與測試。不查管道是否存在，不加 Label，不改 `01`。

- [ ] **綠燈與審查：** 重跑上述三支測試與 `bash -n`。確認差異沒有清空 `TELEGRAM_CHAT_ID`、沒有新增檢查或補建流程。不提交、不操作 GCP。

## 任務十六：各自把管道加到指定告警

**檔案：** 新增 `beta/01_share-resources/scripts/11_attach-slack-to-alert.sh`、`beta/01_share-resources/scripts/13_attach-telegram-to-alert.sh`、`beta/01_share-resources/tests/attach-alert.sh`。不修改 `06`、`07`、`08`、`09`、`10`、`12`、`01`。

**介面：** 兩支都只接受一個參數。`main-app` 使用 `MONITORING_MAIN_APP_POLICY_NAME`；其他值必須符合 `^[a-z][a-z0-9-]{0,30}$`，政策名稱為 `${PROJECT_NAME}-<merchant>-cosigner-health-failure`。Slack 只查 `slack` 與 `MONITORING_SLACK_CHANNEL_DISPLAY_NAME`；Telegram 只查 `pubsub` 與 `MONITORING_TELEGRAM_CHANNEL_DISPLAY_NAME`。

- [ ] **紅燈：** 新增 `attach-alert.sh`，用假 `gcloud` 記錄完整指令。先覆蓋無效目標 `Main-App` 與缺少參數，斷言沒有任何 `gcloud`。再以 `main-app` 與商戶 `alpha` 覆蓋下列情況，且失敗時 log 不得有 `PATCH` 或 `channels create`：

```bash
# 政策清單沒有 notificationChannels 鍵：停止，不當成空清單。
# notificationChannels 為 []、管道唯一：PATCH 僅含 name 與附加後的清單。
# 清單已含自己的管道：不 PATCH。
# 清單已有另一條管道：保留原順序並附加，不刪除。
# 管道清單為 []、同名多筆、查詢退出碼非 0：停止且不 PATCH。
# 政策缺少、同名政策多筆、政策查詢失敗：停止且不 PATCH。
```

Slack 附加後預期為 `["projects/test-project/notificationChannels/72","projects/test-project/notificationChannels/71"]`，其中 `72` 是原本的 Telegram。執行 `bash beta/01_share-resources/tests/attach-alert.sh`，確認因入口不存在而失敗。

- [ ] **最小實作：** 兩支腳本都 `set -euo pipefail`，載入 `00_env.sh` 與 `lib/monitoring-api.sh`。目標不符先退出。管道用一次 `gcloud beta monitoring channels list --project="$project" --type="$type" --format='json(name,displayName,type)'`；查詢命令失敗與空結果要分開訊息。只接受唯一、類型正確、顯示名稱相符，且名稱符合 `projects/<專案 ID 或編號>/notificationChannels/<數字>` 的結果。政策用一次 `gcloud monitoring policies list --project="$project" --format='json(name,displayName,notificationChannels)'`。選定物件沒有 `notificationChannels` 鍵就停止。已包含該管道則不寫入。否則只送：

```bash
_monitoring_api_send PATCH \
  "https://monitoring.googleapis.com/v3/projects/${project}/alertPolicies/${id}?updateMask=notificationChannels" \
  "$payload" '' private
```

`payload` 只有 `name` 與附加後的 `notificationChannels`。不呼叫 `06`、`07`、`09`、`12`，不建立資源，不讀秘密，不檢查啟用狀態、標籤、主題或收件設定，不寫 `userLabels`，不修改 `01`。

- [ ] **綠燈與審查：** 重跑 `attach-alert.sh` 與 `bash -n`。確認兩支新腳本可執行，且沒有新增 Label 流程或第二支 get。不提交、不操作 GCP。

## 任務十七：更正操作順序

**檔案：** 修改 `beta/README.md`、`beta/01_share-resources/README.md`、`docs/monitoring/TelegramMonitoring.md` 中直接描述 Beta 接上方式的段落。不改正式站文件。

- [ ] 刪除「設定 `MONITORING_*_ENABLED=true` 後重跑 `09` 或 `12`」。改寫為：`09`、`10`、`12` 只建立健康檢查與告警；Slack 管道由 `07` 建立，再執行 `11_attach-slack-to-alert.sh main-app` 或商戶代號；Telegram 完成 `06` 後執行 `13_attach-telegram-to-alert.sh` 的同樣目標。只需要一種就只跑一種。說明這三類資源不能加 `${PROJECT_NAME}=${資源類型}`，不要求操作人員補 `userLabels`。
- [ ] 從 repo 根目錄執行任務十五、十六的測試，加上：

```bash
set -e
bash beta/01_share-resources/tests/slack-monitoring.sh
bash beta/01_share-resources/tests/telegram-deploy.sh
node --test beta/01_share-resources/tests/telegram-push.test.cjs
rg -n 'MONITORING_(SLACK|TELEGRAM)_ENABLED|monitoring-channels\.sh' beta docs/monitoring/TelegramMonitoring.md -g '!**/env/**'
```

最後一個指令不得再找到現行腳本或 Beta 操作文件的引用。比對任務前後快照，確認未改正式站、未清空收件設定、未提交、未操作 GCP。
