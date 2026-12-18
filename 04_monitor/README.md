# 監控

從 repo 根目錄執行，放在 Main App 與 Co-Signer 之後。確認 `global-env/env.sh` 已指向正式專案，並填 `scripts/env/env.sh` 裡這一步需要的非機密欄位。不要把 token 或 Secret 值寫進檔案。

首次佈建依編號順序執行。不需要 Telegram 就跳過 `02`–`06`；不需要 Slack 就跳過 `07`–`08`。Main App 有網址才跑 `09`，再視需要跑 `10` 或 `11`。商戶 VM 配對後才跑 `12` 與 `13`，再視需要跑 `14` 或 `15`。不要為了另一種通知往回重跑已完成的檢查。`16`–`18` 不屬於首次佈建，僅依日常更新需要選用。

首次設定 Telegram 與 Slack 的第三方 App 可參考 [Telegram 手冊](../docs/monitoring/TelegramMonitoring.md) 與 [Slack 手冊](../docs/monitoring/SlackMonitoring.md)；這兩份手冊含 Beta 指令，不可在正式環境執行其中 Beta 指令。正式流程以本頁為準。`02` 建立 Telegram 來源 bucket，並非 API 啟用入口；API 須由管理員另行啟用。

## 腳本一覽

| 腳本（位於 `scripts/`） | 作用 |
| --- | --- |
| `00_env.sh` | 載入正式設定供其他腳本使用，不單獨執行。 |
| `01_setup-exec-iam-account-role.sh` | 建立或更新本目錄的部署角色並授權執行者。 |
| `02_create-telegram-source-bucket.sh` | 建立或更新 Telegram 來源 bucket，可能產生費用。 |
| `03_setup-telegram-service-accounts.sh` | 建立共用監控服務帳戶、Pub/Sub 服務代理及 Telegram Secret 容器，不建立金鑰或 Secret 版本。 |
| `04_setup-telegram-iam.sh` | 在 `02`、`03` 及共用 Docker 儲存庫備妥後設定資源與專案 IAM。 |
| `05_get-telegram-chat-id.sh` | 在互動終端輸入 Bot Token，查詢群組 Chat ID 供 `06` 使用。 |
| `06_deploy-telegram-notifier.sh` | 首次建立或補齊 Telegram 接線並部署。接線已存在且只改程式時，改走「更新監控」。 |
| `07_setup-slack-monitoring.sh` | 首次建立共用 Slack 通知管道。 |
| `08_test-slack-monitoring.sh` | 互動驗證既有 Slack 管道，建立並清理臨時測試政策。 |
| `09_setup-main-app-monitoring.sh` | 建立或更新 Main App 的 Uptime Check 與告警政策，不接管道。 |
| `10_attach-slack-to-main-app.sh` | 只把 Slack 管道附加到 Main App 告警。 |
| `11_attach-telegram-to-main-app.sh` | 只把 Telegram 管道附加到 Main App 告警。 |
| `12_setup-cosigner-monitoring-shared.sh` | 啟用 Service Directory API，並設定所有商戶共用的 namespace 與 Monitoring 服務代理權限，不帶商戶名稱。 |
| `13_setup-merchant-monitoring.sh` | 設定指定商戶的防火牆、私人健康檢查與告警，不接管道。 |
| `14_attach-slack-to-merchant.sh` | 只把 Slack 管道附加到該商戶告警。 |
| `15_attach-telegram-to-merchant.sh` | 只把 Telegram 管道附加到該商戶告警。 |
| `16_get-alert-policy-id.sh` | 只查詢既有告警政策 ID。 |
| `17_update-slack-alert-documentation.sh` | 只更新指定既有告警政策的說明。 |
| `18_update-telegram-notifier.sh` | 建置並部署既有 Telegram notifier 映像，把流量切到新 revision，不改接線。 |
| `99_remove-exec-iam-account-role.sh` | 只撤銷本目錄授予執行者的部署角色、網路附加角色、指定 bucket 條件、指定儲存庫下載授權與監控帳戶使用權。 |

## 首次設定

Slack 與 Telegram 可各自選用。僅使用 Slack 時不執行 `02`–`06`，也不需準備 Telegram 來源 bucket 或 Artifact Registry 儲存庫。Telegram 沿用 Main App 準備的同專案及區域標準 Docker 儲存庫 `${PROJECT_NAME}-container-repository`；依序執行 `01`、`02`、`03`、`04`。`02` 建立專用來源 bucket `${GOOGLE_PROJECT_ID}-${PROJECT_NAME}-telegram-mon-source`，`04` 授權共用監控帳戶讀取該 bucket、寫入整個共用儲存庫及在專案寫入日誌，不建立或修改儲存庫。此帳戶也供其他監控用途共用，會累積其所有授權。Secret 的有效版本由受權人員另行準備。

上述管理員即同一 `EXEC_IAM_ACCOUNT`，不需切換帳號。此帳戶必須已有自訂角色及專案 IAM 管理，以及 `03` 的服務帳戶建立。`01` 在部署角色加入服務帳戶 IAM 讀寫與儲存庫 IAM 讀寫。這兩項都無法限單一資源，會分別套用到專案內所有服務帳戶與所有 Artifact Registry 儲存庫，`99` 撤銷該角色時一併移除。專案 IAM 管理權不代表已具備 bucket 中繼資料更新權。`01` 在共用角色授予來源 bucket 的列出與建立（只能授在專案），並以條件角色限縮該 bucket 的 IAM 讀寫與 `storage.buckets.update`；`04` 只在指定儲存庫授予監控帳戶寫入及部署者映像下載。先前 `02` 或 `04` 因 bucket 權限失敗時，先重跑 `01` 更新角色，再重跑失敗的腳本；腳本不自動回滾。

`02` 對新建及既有來源 bucket 啟用統一 bucket 層級存取（UBLA）並更新 Label；既有 bucket 的物件 ACL 將不再控制存取，執行前須確認影響。`04` 在監控服務帳戶授予 `EXEC_IAM_ACCOUNT` 的 `roles/iam.serviceAccountUser`（含 actAs），並授予 Pub/Sub 服務代理 `roles/iam.serviceAccountTokenCreator`，供推播身分權杖使用。

`03` 建立或沿用 Telegram Secret 容器並補上 Label，不建立版本或讀取 Secret 值。`06` 不建立 Secret 容器；容器不存在就停止。容器已存在時只補 Label，並在 topic 授予 Monitoring 通知服務代理 `roles/pubsub.publisher`、在 Secret 授予監控服務帳戶 `roles/secretmanager.secretAccessor`，以及在 Cloud Run 服務授予該帳戶 `roles/run.invoker`。

`06` 以固定 bucket 提交白名單來源建置映像，並以回傳 digest 部署；建置日誌寫入 Cloud Logging。每次部署的來源物件及映像會保留，需由管理員安排保留期限及清理。若權限不足，停止並確認需求，不自動擴權。

首次使用 Telegram，完成必要 API、儲存庫與執行者權限後依序執行；`05` 在可信任的互動終端輸入 Token，取得 Chat ID 後填入監控設定，Secret 版本由授權人員另行準備。`06` 首次建置、部署並接線：

```bash
bash 04_monitor/scripts/01_setup-exec-iam-account-role.sh
bash 04_monitor/scripts/02_create-telegram-source-bucket.sh
bash 04_monitor/scripts/03_setup-telegram-service-accounts.sh
bash 04_monitor/scripts/04_setup-telegram-iam.sh
bash 04_monitor/scripts/05_get-telegram-chat-id.sh
bash 04_monitor/scripts/06_deploy-telegram-notifier.sh
```

Slack 前置作業由管理員依實際專案授權，不由腳本新增操作人員角色：

- `07` 需要 Bash、`gcloud`、`jq`、`curl` 與互動式終端；目前啟用的 gcloud 帳戶必須等於 `EXEC_IAM_ACCOUNT`，並具目標專案讀取及 Monitoring 通知管道列出、讀取與建立權限。首次建立時依提示在可信任的終端輸入 Slack Bot User OAuth Token，輸入不回顯；不要寫入設定檔、指令或聊天。符合的既有管道不要求重新輸入 Token。
- 選用 `08` 需要專案讀取、Monitoring 通知管道列出、時間序列查詢，以及臨時告警政策建立和刪除權限；近期 20 分鐘 Cloud SQL 日誌計數須有正值。它會建立並清理臨時政策，不修改既有管道或正式政策。
- `09`、`12`、`13` 不查詢通知管道。`10`、`11`、`14`、`15` 接上管道時才會列出管道。
- `09`、`13` 建立新政策時需要本機 Node.js 22，不需執行 `npm install`。新政策預設帶有告警摘要，無論是否接上 Slack；更新既有政策時保留既有說明。

- 如需 Slack，依 Slack 手冊準備 App 與授權；在 `scripts/env/env.sh` 填入含開頭 `#` 的實際頻道名稱，例如 `MONITORING_SLACK_CHANNEL_NAME='#ops-alerts'`。以互動終端執行 `bash 04_monitor/scripts/07_setup-slack-monitoring.sh` 建立或核對管道；可選擇執行 `bash 04_monitor/scripts/08_test-slack-monitoring.sh` 驗收。建立結果不明或清理失敗時先人工查核，不直接重跑。
- 如需 Telegram，依上述手冊完成 `05` 查詢與 `06` 部署。只需要一種通知就只執行對應接上指令。Uptime Check、告警政策及通知管道不能加 `${PROJECT_NAME}=${資源類型}` Label。

Main App 有網址後：

重跑 `09` 時，既有檢查只更新路徑、方法、狀態碼、週期與逾時，不會寫回標頭。已被清掉的標頭不會還原，須在該環境的 Cloud Monitoring Console 重新加密補設；不要把 Token 貼到對話、指令或檔案。

首次建立正式站檢查時，請在可信任的互動終端依提示輸入 `X-UPTIME-TOKEN`，輸入不回顯；空白、取消或沒有終端時會停止。既有檢查不詢問 Token，也不更新標頭；補設或輪替請使用 Cloud Monitoring Console。不要把 Token 貼到對話、指令或檔案。

```bash
bash 04_monitor/scripts/09_setup-main-app-monitoring.sh
bash 04_monitor/scripts/10_attach-slack-to-main-app.sh
bash 04_monitor/scripts/11_attach-telegram-to-main-app.sh
```

`10` 與 `11` 不接受商戶代號。只需要一種就只跑一種。
這兩支只為 Main App 的對應管道設定每 30 分鐘提醒，不改其他管道、商戶政策或 Slack 文案。

商戶 VM 配對後，先跑一次不帶商戶名稱的 `12`，再為每個商戶跑 `13`：

```bash
bash 04_monitor/scripts/12_setup-cosigner-monitoring-shared.sh
bash 04_monitor/scripts/13_setup-merchant-monitoring.sh echox
bash 04_monitor/scripts/14_attach-slack-to-merchant.sh echox
bash 04_monitor/scripts/15_attach-telegram-to-merchant.sh echox
```

將 `echox` 換成實際商戶代號。`14` 與 `15` 不接受 `main-app`。`13` 只讀 `03_co-signer/scripts/env/env-merchant-<merchant>.sh` 的 `VM_ZONE`，不重建 VM，也不接管道。防火牆與 Service Directory 服務權限放在監控部署角色；防火牆名稱依商戶而定，授權時無法限單一規則，會套用到專案內所有防火牆，`99` 撤銷該角色時一併移除。建立帶網路的 endpoint 還需要 `roles/servicedirectory.networkAttacher`。自訂角色裡的同一權限不會被 `projects/NUMBER/locations/global/networks/NETWORK` 採用，且該資源不能設定 IAM，所以 `01` 把這個預設角色授在專案，會套用到專案內所有 VPC，`99` 撤銷該無條件綁定。

Telegram topic 更名不會自動遷移既有、無法更換 topic 的 push subscription；先由管理員確認處置方式。

失敗時先看腳本印出的缺項或已建立資源，不要假設回滾；建立結果不明或清理失敗時不要直接重跑。

## 更新監控

首次建立監控仍走上面的 `01` 到 `15`。這裡只寫已經有監控之後，要更新時怎麼做。不要為了改文案或換 notifier 程式去重跑 `09` 或 `13`，那兩支會改檢查條件。

由具備各步驟既有權限的維運人員，確認 `global-env/env.sh` 指向正式專案後，從儲存庫根目錄執行。Slack 與 Telegram 分開更新，不必執行全部三支腳本。

### 更新 Slack 告警文案

僅需更改既有政策的文案或補上舊政策缺少的摘要時使用 `17`；本機需有 Node.js 22，不需執行 `npm install`。

按目標選一條指令，將 `echox` 換成目標商戶代號。`17` 自動精確查詢政策 ID，需要列出、讀取及更新告警政策的權限；多筆政策逐筆執行。查無、同名多筆或查詢失敗時會停止，不讀取或更新政策。

```bash
bash 04_monitor/scripts/17_update-slack-alert-documentation.sh main-app
bash 04_monitor/scripts/17_update-slack-alert-documentation.sh co-signer echox
```

`16` 可選擇單獨執行以唯讀查詢 ID：

```bash
bash 04_monitor/scripts/16_get-alert-policy-id.sh main-app
bash 04_monitor/scripts/16_get-alert-policy-id.sh co-signer echox
```

已確認目標正式政策 ID 時，也可使用原有手動格式：在 `17` 的服務類型前加入 `POLICY_ID`，例如 `bash 04_monitor/scripts/17_update-slack-alert-documentation.sh 'POLICY_ID' main-app`；此路徑不列出政策。

成功後不用貼文或改設定。如果政策原本就有送 Slack，下一筆符合原通知條件的告警才會帶上摘要；更新共用政策說明不會補接線或發測試訊息。不重跑 `09` 或 `13`，也不用為 Slack 更新執行 `18`。若寫入失敗就停止；結果不明時先查該政策說明再決定，不直接重跑。

### 更新 Telegram notifier

Telegram notifier 原始碼位於 `cloud-run-functions/telegram-notifier/`；修改程式後使用下列流程部署至正式環境。

如果正式告警原本就能送到 Telegram，由具備既有 Cloud Build、映像寫入、Cloud Run 更新及使用既有監控服務帳戶權限的維運人員直接執行 `18`，不用先查政策 ID 或跑 `17`：

```bash
bash 04_monitor/scripts/18_update-telegram-notifier.sh
```

`18` 會建置新映像、建立 revision，再把 100% 流量切到該 revision。**成功後不用手動切流量、不用重跑 `06`，也不用改任何通知設定。** 下一筆原本就會送往 Telegram 的正式告警，會用新版格式送到原本的群組。更新本身不會發測試訊息，也不會重送舊告警。

`18` 不會補齊缺少的接線，也不改 IAM、Secret、Pub/Sub、通知管道或告警政策。Slack 文案不會跟著更新。建置會留下來源物件、日誌和映像，可能收費；指定的 staging bucket 不存在時，Cloud Build 會建立它。

若要更新既有 Main App 監控，先確認既有檢查是否缺少 Token；若缺少，先在該環境的 Cloud Monitoring Console 加密補設。接著依序執行 `18`、`09`、`10`、`11`。此流程不需執行 `17`，Slack 摘要不變。

如果流量沒切成或結果不明，先查目前 revision 與流量再決定，不要直接重跑 `18`。流量切換失敗時終端機會印出新 revision 名稱。

## 撤銷執行者權限

同一帳戶確認授權紀錄後執行 `99`，只撤銷本目錄的條件角色、儲存庫下載授權、無條件部署角色、`roles/servicedirectory.networkAttacher` 及監控帳戶使用權；不撤銷 `02`、`03` 的角色，也不撤銷原有管理權、Reader、建置身分、服務代理或通知服務自身的權限。

`01` 列出自訂角色需既有 `iam.roles.list`。`99` 每次都需既有 `serviceusage.services.list`；GAR API 啟用時另需 `artifactregistry.repositories.list`，目標儲存庫存在時需該儲存庫的 `artifactregistry.repositories.getIamPolicy`，僅有須撤銷的精確綁定時才需 `artifactregistry.repositories.setIamPolicy`。這些讀取權須在撤銷部署角色後仍可用；Slack-only 不因此需要 GAR IAM 寫入或管理權。Telegram 使用者應保持 GAR API 啟用直到 `99` 完成；若撤權前已停用，須重新啟用 API 並重跑 `99`，檢查可能保留的儲存庫綁定。

```bash
bash 04_monitor/scripts/99_remove-exec-iam-account-role.sh
```

## 舊資源退場

由授權人員依資源 ID 核對既有資源，判定可沿用或需退役；確認接線與通知後另行人工退場。setup 與 attach 不移除舊管道，也不會自動刪除資源。
