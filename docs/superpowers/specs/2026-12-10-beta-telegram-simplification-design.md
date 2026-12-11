# Beta Telegram 監控腳本簡化設計

## 大前提：腳本的職責

腳本是把環境設定組合成 `gcloud` 指令的資源建置工具，不是完整的資源稽核或政策驗證系統。
操作人員負責決定設定是否完整、是否建立通知管道及確認告警是否符合自身需求；腳本不要代替操作人員判斷或強制執行這些決策。

- 讀取目標環境設定，推導所需資源名稱，並明確指定目標專案及適用區域。
- 查詢本流程需要的資源是否存在：不存在就建立；已存在且可更新就更新；無法更新則輸出資源已存在並繼續，不自動刪除重建。
- 依專案 Label 規範建立或補上適用的資源 Label，保留其他既有 Label。
- `02` 為指定 Telegram 來源 bucket 補上 `${PROJECT_NAME}=gcs`，不修改共用 Artifact Registry 儲存庫或其標籤。`12` 只為共用命名空間加上 `${PROJECT_NAME}=service-directory-namespace`，更新保留其他 Label。
- 設定本流程正常運作所需的身分、權限與資源連接，不額外擴大權限。
- 不做多餘的設定格式、資源狀態或設定漂移檢查；由 GCP 指令回報設定或操作錯誤。
- 區分資源不存在與查詢失敗；權限、網路或其他操作錯誤應顯示並停止，不得當成不存在。失敗後不自動刪除已建立資源。
- 不讀取、列印或建立秘密值；Secret 版本由操作人員另以安全方式提供。

## 目錄

Beta 監控整段在 `beta/04_monitor`。`beta/01_share-resources` 不執行，只留說明。`02` 不留 Main App 監控轉接。`03` 不留逐商戶監控轉接。編號即往下執行順序：`01` 角色、`02`–`06` Telegram、`07`–`08` Slack、`09` Main App 檢查、`10`/`11` 只接 Main App、`12` Co-Signer 共用 namespace、`13` 逐商戶檢查、`14`/`15` 只接該商戶、`99` 只收這個目錄自己的角色。不需要的通知跳過，不往回跑。正式站不動。

## 範圍

調整 beta 共用通知、Main App 監控及 Co-Signer 商戶監控所需腳本與測試，並更新 `beta/README.md`；其他無關基礎設施腳本與正式站均不更動。正式站僅供功能及已確認監控條件參考，不是實作或相容性規格，不照搬多餘檢查、稽核、限制及流程。使用 beta 設定及資源名稱，改以 Pub/Sub push 取代 Eventarc。

## 監控對象與操作

- Main App 的 Uptime Check 與告警政策建立腳本放在 `beta/04_monitor/scripts`。不存在就建立，已存在且可更新就更新檢查條件。不查詢、不接上、不修改通知管道。
- Main App 沿用正式站檢查條件：HTTPS `GET /api/health`，預期 HTTP `200`，每 5 分鐘檢查，逾時 10 秒，異常持續 5 分鐘告警，只通知開啟事件。
- 每個商戶各有一個 Co-Signer Uptime Check 和告警政策。新增商戶時由操作人員指定商戶執行，不自動掃描或批次建立。建立告警的腳本不查詢、不接上通知管道。
- Slack 與 Telegram 是各自的外送流程，不互相依賴，也不由健康檢查腳本決定。操作人員要哪一種，就執行哪一種外送入口。管道尚未建立時，仍可建立健康檢查與告警。
- Main App 與 Co-Signer 只通知異常開啟，不通知恢復；Telegram 傳送失敗交由 Pub/Sub 重送，接受可能重複通知的取捨。
- beta 監控只監控 beta 對象；正式站與 beta 的資源及通知互不共用。
- 調整 Main App 與 Co-Signer 直接依賴舊 Telegram 架構的部分，使其配合 Pub/Sub push；不只建立通知管道而遺漏監控對象。
- `beta/README.md` 說明共用通知、Main App 及逐商戶 Co-Signer 監控的建立順序、指令與必要設定。

## 通知名稱與管道 ID

名稱覆寫放在 `beta/04_monitor/scripts/env/env.sh`。該檔只放留空的人工欄位和註解，不做參數展開；由共用 `scripts/00_env.sh` 載入後組合有效名稱。**未設定或留空白就採用下列以 `-` 分隔的預設資源名稱；填入非空值才覆寫。** 執行時套用預設，不改寫設定檔。

| 選填欄位 | 留空時的預設名稱 |
| --- | --- |
| `MONITORING_TELEGRAM_TOPIC` | `${PROJECT_NAME}-alert-topic-telegram` |
| `MONITORING_TELEGRAM_CHANNEL_DISPLAY_NAME` | `${PROJECT_NAME}-alert-channel-telegram` |
| `MONITORING_SLACK_CHANNEL_DISPLAY_NAME` | `${PROJECT_NAME}-alert-channel-slack` |
| `MONITORING_MAIN_APP_POLICY_NAME` | `${PROJECT_NAME}-main-app-health-failure` |

`env.sh` 必須在每個欄位旁直接寫出留空時的預設值或行為，而不是只標「選填」或要求另查手冊。四個名稱欄位逐一寫出上表的完整命名式。移除 `MONITORING_TELEGRAM_ENABLED` 與 `MONITORING_SLACK_ENABLED`，不新增替代開關或參數。`TELEGRAM_CHAT_ID` 與 `MONITORING_SLACK_CHANNEL_NAME` 註明沒有預設收件處，使用該通知時須填入實際目的地。

- `06` 與 `07` 只建立或辨識自己的管道，不查詢、不修改告警政策。`08` 仍只用同一個 Slack 名稱做臨時收件測試。`06` 與 `09` 使用相同的 Main App 告警名稱，供 Telegram 轉送辨識。不要以不同腳本各自套用不同預設。
- `09`、`13` 只建立或更新健康檢查與告警條件。建立內容不包含 `notificationChannels`。更新遮罩只含 `conditions,alertStrategy.notificationPrompts`，不讀取也不寫入管道清單與 `notificationChannelStrategy`。Slack 或 Telegram 不存在不是失敗。`12` 只建立共用 namespace，不碰管道。
- 操作者仍需決定實際收件處：Telegram 的 `TELEGRAM_CHAT_ID`、Slack 的 `MONITORING_SLACK_CHANNEL_NAME`。這兩項不是資源顯示名稱，不能以命名規則推導；Token 處理方式不變。現有 `MAIN_APP_MONITORING_URL` 與商戶部署設定亦不變。
- Beta 尚未部署，不安排舊名稱遷移。日後若變更名稱，須先確認既有資源的連接；不自動刪除重建，也不嘗試改綁不可更換 topic 的訂閱。

## 外送接上

把本流程的管道加到已經存在的告警，是外送流程自己的入口，不是健康檢查的後續補救。`10`、`11` 不接受參數，只對應 Main App 告警顯示名稱。`14`、`15` 只接受一個商戶代號，必須符合既有商戶代號規則且不是 `main-app`，只對應 `${PROJECT_NAME}-<merchant>-cosigner-health-failure`。不符合就停止，不查詢資源。不接受其他參數，不掃描全部政策。

| 入口 | 只做的事 | 前置條件 |
| --- | --- | --- |
| `10_attach-slack-to-main-app.sh`、`14_attach-slack-to-merchant.sh` | 以 Slack 顯示名稱找出唯一 `slack` 管道，加入自己目標告警既有的管道清單。 | `07` 已建立該管道，目標告警已由 `09` 或 `13` 建立。 |
| `11_attach-telegram-to-main-app.sh`、`15_attach-telegram-to-merchant.sh` | 以 Telegram 顯示名稱找出唯一 `pubsub` 管道，加入自己目標告警既有的管道清單。 | `06` 已建立該管道，目標告警已由 `09` 或 `13` 建立。 |

四支都用同一筆政策清單取得指定政策與現有 `notificationChannels`，不另送 get，也不預先擴大 `01` 的權限。`gcloud monitoring policies list` 的欄位投影會省略空的 `notificationChannels`，因此沒有該欄位視為空陣列，代表尚未接上。欄位存在但不是陣列則停止。管道已在清單中則不寫入。尚未接上時，只 PATCH `notificationChannels`，保留原有順序並附加自己的管道。管道或告警不存在、同名多筆、查詢或寫入失敗，都停止；不存在與查詢失敗要分開。不建立管道、健康檢查、告警或其他流程的資源，也不呼叫 `06`、`07`、`09`、`13`。

不得為了接上而新增格式、啟用狀態、標籤、主題、收件設定或漂移檢查，不修改 `conditions`、`alertStrategy`、`userLabels`，不移除另一條管道，也不提供停用或拆卸入口。不順手重寫這些入口未使用的政策驗證函式。`12` 維持不碰管道。

能加 Label 的資源仍依 `docs/gcp-resource-label-rules.md` 補上 `${PROJECT_NAME}=${資源類型}`，並保留其他 Label。這次的 Uptime Check、告警政策與通知管道都不能加這組 Label：告警政策的 `userLabels`、管道的 `labels` 是別的欄位，不得拿來代替，也不得為了標記而新增資源或標記流程。`11`、`13` 不寫入 `userLabels`。

## 通知流程

Cloud Monitoring 通知管道發布至 Pub/Sub topic；經過已驗證的 push subscription 呼叫 Cloud Run HTTP 通知服務，再由服務傳送至 Telegram。調整 beta 通知程式接收 Pub/Sub push 的 HTTP 格式，保留既有通知處理功能，並設定呼叫服務所需的身分與權限。從程式與部署流程移除 Eventarc，不建立 Eventarc trigger；使用者確認尚未部署，不需刪除雲端資源。

## 監控服務帳戶

採用 `${PROJECT_NAME}-monitor` 作為監控功能共用的自建服務帳戶。本次只調整 beta Telegram 相關流程：Cloud Build 建置、Cloud Run 執行及 Pub/Sub push 驗證都使用此帳戶，針對指定 Secret 授予讀取權限，針對指定 Cloud Run 服務授予呼叫權限。帳戶已存在則沿用，不建立金鑰。GCP 管理的服務代理維持獨立，並依需要設定權限。

合併身分後，建置與執行共用 `monitor` 的指定資源權限，包括指定 Telegram Secret。建置用 `${GOOGLE_PROJECT_ID}-${PROJECT_NAME}-telegram-mon-source` 的讀取權及既有 `${PROJECT_NAME}-container-repository` 的映像讀寫權分別授予個別資源，不授予專案的 `roles/run.builder`。已接受共用儲存庫為 GAR 的 IAM 邊界，映像名稱不是 IAM 邊界。允許專案層級的建置日誌寫入，但不授予日誌讀取或建置提交權。不建立另一個帳戶，不查詢、授權、使用或啟用預設建置帳戶，也不變更專案的預設建置設定或自動清理既有授權。

## Telegram Secret

Secret 名稱推導為 `${PROJECT_NAME}-telegram-bot-token`，不由操作人員設定名稱或版本。`03` 在部署前建立或沿用 automatic replication Secret 容器並補上規範 Label，不變更複寫設定或刪除重建。`06` 不建立容器；容器不存在就停止。已存在則只補 Label。授予共用監控服務帳戶此 Secret 的讀取權限；Cloud Run 在執行個體啟動時讀取 `latest`。腳本不讀取 token、不建立或檢查秘密版本。操作人員須另以安全方式建立 token 版本；版本不存在由 Cloud Run 回報部署錯誤。

## 群組 Chat ID 查詢

使用 `beta/04_monitor/scripts/05_get-telegram-chat-id.sh`，作為獨立於 `06` 部署入口的人工查詢工具。操作者在目標群組送出 `/start@實際Bot帳號`，不必等回覆；以不回顯的方式輸入 Bot Token，透過標準輸入傳給 `curl`，不放入指令參數、不寫檔、不輸出原始回應。以 `jq` 篩選群組與超級群組更新，去重並保留 ID 負號，由操作人員核對後手動填入 `TELEGRAM_CHAT_ID`。

查不到或查詢失敗時輸出不含 Token 的提示。已有 webhook 時不修改它；工具不發訊息、不呼叫 GCP。手冊第 2 節改列腳本指令，並以假 Telegram 回應驗證功能。

同目錄的 Slack 建立、Slack 測試、Main App 監控、Co-Signer 共用監控依序改為 `07`、`08`、`09`、`10`；同步更新文件、測試與 Main App `24 --apply` 的轉交路徑。不修改正式站或清理入口 `99`。

## 行為

- `06`、`07`、`08` 不依賴不存在的 `beta/global-env/validate.sh`。Slack 入口改用 beta 全域與共用通知設定，保留建立入口對核准操作身分的檢查；不為此修改無關腳本使用的共用載入流程。

### Telegram 首次佈建、授權與部署順序

Beta 的 `01`–`06` 與 `99` 由同一個 `EXEC_IAM_ACCOUNT` 執行，不切換帳號。下表的資源與授權分工不變，但「管理員」是同一帳戶使用原有的權限，不是另一個人。原有權限須涵蓋自訂角色與專案 IAM、服務身分佈建與該監控帳戶 IAM，以及指定共用 GAR 的 IAM；專案 IAM 管理權本身不等於上述資源 IAM 管理權，也不包含來源 bucket 的中繼資料更新。

`01` 保留監控部署角色的無條件專案綁定。來源 bucket 的 `storage.buckets.list` 與 `storage.buckets.create` 只能授在專案，無法用單一 bucket 名稱限制，因此放在此角色；影響是撤權前可列出並建立專案中的 bucket。另建立角色 ID 為 `${PROJECT_NAME}` 的大寫駝峰加上 `TelegramDeploymentResourceOperator`，例如 `frozen-runner` 成為 `FrozenRunnerTelegramDeploymentResourceOperator`。顯示名稱為 `${PROJECT_NAME} Telegram 來源資源部署操作員`。以專案的條件綁定將該角色的 Cloud Storage IAM 讀寫及 `storage.buckets.update` 限於指定來源 bucket（比對 `storage.googleapis.com/Bucket` 及完整相對資源名稱）；這讓 `01` 可以在 `02` 建立 bucket 之前授權。`02` 的 Label／UBLA 更新，以及 `04` 的 bucket IAM 綁定，都需要這項更新權限。`04` 在該 repo 將同一自訂角色綁給部署者，提供 `artifactregistry.repositories.downloadArtifacts`，不授予其他 repo。`artifactregistry.repositories.getIamPolicy` 與 `artifactregistry.repositories.setIamPolicy` 不在 IAM 條件支援的資源清單，無法限單一儲存庫，因此放在此專案角色，供 `04` 修改儲存庫授權；影響是撤權前可讀寫專案內所有 Artifact Registry 儲存庫的 IAM。`99` 撤銷本角色時一併移除。`99` 只撤銷這些本流程的綁定、監控部署角色與 `monitor` 的 actAs，不撤銷原有管理權或工作負載常駐權限。`iam.serviceAccounts.getIamPolicy` 與 `iam.serviceAccounts.setIamPolicy` 無法限單一服務帳戶，因此放在此專案角色，供 `04` 修改監控帳戶授權；影響是撤權前可讀寫專案內所有服務帳戶的 IAM。`99` 撤銷本角色時一併移除。專案 IAM 寫入仍不新增到部署角色。`13` 建立帶網路的 endpoint 時，Service Directory 在 `projects/NUMBER/locations/global/networks/NETWORK` 檢查 `servicedirectory.networks.attach`。該資源不能設定 IAM，專案自訂角色內的同一權限不會被採用。`01` 因此另授 `roles/servicedirectory.networkAttacher`；此角色無法限單一網路，會套用到專案內所有 VPC，`99` 只撤銷本流程的無條件綁定。

`01` 依賴既有 `iam.roles.list`；`99` 不依賴專案綁定存在與否，須有撤權後仍可用的 `serviceusage.services.list`。GAR 啟用時以 `artifactregistry.repositories.list` 查詢指定區域，目標存在時以其 `artifactregistry.repositories.getIamPolicy` 查詢政策，僅在精確綁定存在時需要該儲存庫的 `artifactregistry.repositories.setIamPolicy`。Slack-only 不因此需要 GAR IAM 寫入或管理權。Telegram 流程應保持 GAR API 啟用至 `99`；若提前停用，重新啟用並重跑 `99` 檢查可能殘留的儲存庫綁定。

檔名應反映主要操作，編號按相依順序；文件明列每步的執行者、前置條件與副作用。可獨立重跑或需要不同權限的前置作業分開，部署直接需要的接線可留在同一步，但須明列。以下是修正後的目標入口：

| 入口 | 執行者與主要副作用 | 前置條件 |
| --- | --- | --- |
| `01_setup-exec-iam-account-role.sh` | 管理員授予操作人員既有的暫時部署角色。 | 目標 beta 專案與適用 API 已備妥。 |
| `02_create-telegram-source-bucket.sh` | 管理員建立或沿用指定來源 bucket，啟用統一 bucket 層級存取。以 `update --update-labels` 補 `${PROJECT_NAME}=gcs` 並保留其他標籤，不修改 IAM。 | 同一 beta 專案與區域。 |
| `03_setup-telegram-service-accounts.sh` | 管理員建立或沿用 `monitor` 與 Pub/Sub 服務代理，不建立 bucket、不新增 IAM 綁定。 | 同一 beta 專案及 Pub/Sub API。 |
| `04_setup-telegram-iam.sh` | 同一執行者設定 IAM：部署者對 `monitor` 的使用權及指定 GAR 的映像下載、Pub/Sub 代理的權杖建立權、`monitor` 的指定 bucket 讀取、共用 GAR 寫入及專案日誌寫入。 | `02`、`03` 已完成，同專案同區域的標準 Docker GAR 已存在，執行者已有該 GAR 的 IAM 管理權。前置資源缺少或查詢失敗就停止，不補建。 |
| `05_get-telegram-chat-id.sh` | 操作者查群組 ID 並填寫收件設定。 | Telegram 機器人已加入群組。 |
| `06_deploy-telegram-notifier.sh` | 操作者建置映像、以 digest 部署 Cloud Run，並建立或更新 Topic、Secret 容器、Monitoring 通知管道、推播訂閱及接線權限。不建立來源 bucket、GAR 或服務帳戶，不讀寫 Secret 值。 | `01` 至 `04` 已完成，收件設定及部署者的共用 GAR 映像讀取權已備妥；要成功部署須由受權人員先準備同名 Secret 的有效 `latest` 版本。 |

`06` 將本機白名單封裝檔提交 Cloud Build，使用指定 bucket 的暫存前綴、共用 GAR 的 `${PROJECT_NAME}-telegram-notifier` 映像及 `monitor` 建置身分。Cloud Run 只部署建置回傳的映像 digest，保留 `notifyTelegram` HTTP 入口及 `monitor` 執行身分；不用 `gcloud run deploy --source` 觸發第二輪建置。失敗即停止，不回退、不刪除重建；無 trigger、有效期、狀態檔或新人工欄位。

首次依序執行 `01 → 02 → 03 → 04 → 05 → 06`；只更新程式且前置資源、設定與授權仍可用時，只跑 `06`。若已撤權，同一執行者使用原有管理權恢復必要授權；先前 `04` 失敗則先重跑 `01` 更新角色再重跑 `04`。Slack-only 不需要 Telegram 的 `02` 至 `06`、來源 bucket 或 GAR。`99` 也撤除本流程的 bucket 條件及指定 GAR 綁定，不撤其他綁定。

同步 Beta README 與 Telegram 手冊，驗證 `02`、`03`、`04` 的獨立副作用，`04` 不另建 GAR、不查詢預設帳戶、不授予專案 `roles/run.builder`，且前置查詢失敗不寫入 IAM；驗證重新編號後的 Chat ID 查詢與部署行為，以及 `99` 不撤銷常駐權限。有效 IAM 與實際收件須在真實 beta 驗收，本次不操作 GCP。

Beta 共用通知可用 `01` 對核准操作帳戶授予專用的專案自訂佈建角色，完工後以 `99` 移除該帳戶的同一筆無條件授權。不自動到期、不保留本機狀態、不刪除角色或移除其他授權；兩支入口使用既有管理權限執行，不改正式站或服務執行身分。
- 對通知流程所需資源查詢是否存在：不存在則建立；存在且可更新則更新；不可更新則輸出資源已存在並繼續。
- 遵循 `docs/gcp-resource-label-rules.md`，替適用資源設定或補上 `${PROJECT_NAME}=${資源類型}`，保留其他既有 Label；不支援一般資源 Label 的資源不強加 Label。
- 移除非必要的設定漂移和資源狀態驗證，不額外新增規則。
- 查詢或操作失敗時回報並停止；不可將權限、網路等錯誤當作資源不存在。
- 不讀取或輸出 Telegram token；保留必要的秘密參照與通知權限設定。
- 不執行實際雲端資源變更作為測試。

## 驗證

使用模擬 `gcloud` 等外部指令的測試，涵蓋資源不存在、已存在可更新、已存在不可更新、Label 設定、查詢及操作失敗；確認使用 beta 設定並保持正式站與其他腳本不變。

加入名稱未設定／留空／覆寫、Slack 建立與測試共用名稱，以及 Main App 告警名稱在部署與轉送端一致的測試。健康檢查測試確認建立內容不含管道清單、更新遮罩不含管道，且不查詢通知管道。接上測試只覆蓋目標缺少、管道缺少、同名多筆、查詢失敗、已接上不寫入，以及附加時保留另一條管道。Beta 操作文件與 `env.sh` 註解列出預設值與覆寫方式，移除兩個啟用開關及人工回填 ID 的步驟。
