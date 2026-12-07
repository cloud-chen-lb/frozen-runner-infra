# Telegram 業務告警操作手冊

> Beta 的 Bot、Chat ID 與 Secret 版本做法跟本頁相同。指令改走 [Beta 共用通知](../../beta/01_share-resources/README.md)，不要執行本頁沒有 `beta/` 的正式站路徑。Beta 沒有 `02_enable-apis.sh`，也不使用 `MONITORING_MAIN_APP_POLICY_NAME`。

Main App 與所有商戶共用同一個業務群組和 Telegram Bot。Monitoring 的 Pub/Sub 管道經 Eventarc 觸發 Cloud Run 轉送；Slack 原生通知獨立運作。此流程僅經離線測試，**操作 Telegram 或 GCP 前均須取得明確授權**；涉及共用 API 的授權須涵蓋該腳本管理的全部專案層級變更。以下指令從專案根目錄執行，不得在正式環境自行試跑。

## 1. 確認群組與建立 Bot

1. 向業務確認核准的群組、成員、告警內容及管理人；不要將測試訊息送到未核准群組。
2. 由獲授權的人員在 Telegram 與官方 [@BotFather](https://t.me/BotFather) 建立專用 Bot，安全保存 Bot Token；不要貼到工單、聊天、版本控制或終端機指令中。
3. 將 Bot 加入核准群組，確認有發言權限；在群組送出一則不含敏感資料的訊息或對 Bot 發送 `/start`，讓 Bot 可取得更新。若其他程式正使用 webhook 或消費更新，先協調，不要擅自停用或變更。

## 2. 取得群組 Chat ID

在可信任的互動式 Bash 終端機執行，不使用錄影、終端機紀錄或日誌；執行前先停用 shell 追蹤、verbose 模式及 DEBUG trap，確認沒有其他 trap 或外部監控會記錄輸入。下列流程用 shell builtin 讀入 Token，透過 curl 設定的 stdin 傳遞 URL，僅輸出群組 Chat ID，不輸出原始更新或錯誤內容。Token 不出現在指令參數；請勿自行加上 `set -x`、`curl -v`、request trace 或輸出變數。若環境不可信，勿執行。

```bash
(
  set +x +v
  trap - DEBUG
  unset SSLKEYLOGFILE
  read -r -s -p 'Bot Token: ' token
  printf '\n' >&2
  [[ "$token" =~ ^[0-9]+:[A-Za-z0-9_-]+$ ]] || { printf 'Token 格式不符\n' >&2; exit 1; }
  printf 'url = "https://api.telegram.org/bot%s/getUpdates"\nsilent\n' "$token" |
    command curl --disable --noproxy '*' --config - 2>/dev/null |
    jq -er '[.result[]?.message.chat | select(.type == "group" or .type == "supergroup") | .id] | unique | .[]'
  unset token
)
```

核對業務群組實際 ID（可能為負數）；有多個 ID 時不要任選，請在安全環境與管理人確認。沒有結果或查詢失敗時確認訊息、Bot 權限與 webhook 狀態；不要印出 API 回應排錯。群組升級或遷移可能改變 Chat ID，須經授權重新核對並處理部署設定。

## 3. 保存 Token 並固定版本

在 Secret Manager Console 以受控方式建立專用 Secret 並新增 Token 版本，或由授權人員使用公司核准的安全輸入流程；不要將明文放在指令參數、檔案、日誌或 Git。記下 Secret **名稱**及已啟用的正整數版本號，不記錄明文。`latest` 不受腳本接受；輪替時先新增並啟用版本，經核准處理 Cloud Run 設定漂移及重新部署，再驗證後才依政策停用舊版本。腳本遇到既有服務版本、Chat ID 等設定不符會停止，不會自動更新。

在 `01_share-resources/scripts/env/env.sh` 填入非機密設定（值僅為範例）。`MONITORING_MAIN_APP_POLICY_NAME` 必須是同專案唯一的既有 Main App 政策顯示名稱，且不得符合 Co-Signer 政策命名規則；名稱變更後須同步重新發布轉送函式：

```bash
MONITORING_SLACK_CHANNEL="projects/example-project/notificationChannels/1234567890"
MONITORING_TELEGRAM_TOPIC="projects/example-project/topics/cosigner-telegram"
MONITORING_TELEGRAM_CHANNEL="" # 執行 05 後填入其輸出的完整名稱
TELEGRAM_CHAT_ID="-1001234567890"
TELEGRAM_TOKEN_SECRET="cosigner-telegram-token"
TELEGRAM_TOKEN_SECRET_VERSION="1"
MONITORING_MAIN_APP_POLICY_NAME="example-main-app-health"
```

Slack 管道先依 [Slack 手冊](SlackMonitoring.md) 建立；topic 必須屬於目前專案，Secret 名稱不含完整資源路徑。Chat ID 雖不是 Token，也應按公司規範限制散布。

## 4. 部署前 IAM 預檢

請具備權限的管理員先核對目標專案、區域、現有資源及有效 IAM，包含資源直接政策與專案、資料夾、組織繼承的 allow／deny、條件、群組成員與自訂角色權限。使用 Google Cloud Console 的 IAM Policy Analyzer、Policy Troubleshooter 等工具逐一分析以下資源和相關主體；查詢不到、無權檢視或結果不確定都須停止，不能視為無授權。新建資源尚不存在時，先查其預期父層的繼承權限；建立後再核對實際有效權限。僅查資源的 `get-iam-policy` 不代表有效權限完整。

| 資源 | 預期最小授權及人工核查 |
| --- | --- |
| 專用 Pub/Sub topic | Monitoring 通知服務代理 `service-PROJECT_NUMBER@gcp-sa-monitoring-notification.iam.gserviceaccount.com` 的 `roles/pubsub.publisher`；確認無非預期發布者。 |
| 指定 Secret | `telegram-notifier-runtime@PROJECT_ID.iam.gserviceaccount.com` 的 `roles/secretmanager.secretAccessor`；確認無非預期讀取者。 |
| Cloud Run `monitoring-telegram-notifier` | `telegram-notifier-trigger@PROJECT_ID.iam.gserviceaccount.com` 的 `roles/run.invoker`；確認無非預期呼叫者、`allUsers` 或 `allAuthenticatedUsers`，並核對 internal ingress 及 IAM 驗證。 |

腳本只檢查直接綁定，遇到不符即停止；不自動刪除任何授權。其他必要平台服務代理與部署權限由管理員依實際平台需求及最小權限核對，不要自行移除。發現非預期授權時停止，依核准流程處理後重新預檢。

## 5. 首次建立的核准後部署順序

確認 `global-env/env.sh` 的專案與區域、必要 API 和權限，以及 `bash`、`gcloud`、`curl`、`jq` 可用。先完成上述 Bot、Secret、Slack 與 IAM 預檢，然後依序執行：

```bash
bash 01_share-resources/scripts/02_enable-apis.sh
bash 01_share-resources/scripts/05_setup-telegram-monitoring.sh
```

將 `05` 輸出的 `Telegram notification channel: projects/.../notificationChannels/...` 完整資源名稱填入 `MONITORING_TELEGRAM_CHANNEL`，核對其類型為 Pub/Sub、啟用且指向指定 topic，再複核新資源的有效 IAM。共用通知就緒後，設定一次共用監控：

```bash
bash 03_co-signer/scripts/11_setup-monitoring-shared.sh
```

新商戶已安裝、配對、啟用且私人 `/check` 可連線後，設定該商戶監控：

```bash
bash 03_co-signer/scripts/12_setup-merchant-monitoring.sh MERCHANT_SLUG
```

既有僅 Slack 政策則在取得明確遷移授權後，由單一操作者改執行：

```bash
bash 03_co-signer/scripts/12_setup-merchant-monitoring.sh MERCHANT_SLUG --migrate-telegram
```

將 `MERCHANT_SLUG` 換成實際商戶 slug；既有政策遷移的單人操作、漂移及讀回失敗處置見 [Slack 手冊](SlackMonitoring.md#既有告警政策遷移至雙管道)。腳本失敗可能已建立或更新部分資源，不假設回滾；先人工核對現況再依授權處理。

## 6. 已部署轉送函式的人工原始碼發布

此節適用既有函式版本變更，不可重跑 `05` 或其他初次設定取代發布。先取得涵蓋唯讀盤點及刪除重建的明確授權與維護時段；確認同專案、同區域、同名 `monitoring-telegram-notifier`，並唯讀盤點服務與接收流量的 revision、現有直接及有效 IAM、runtime／trigger 身分、環境設定與 Secret 名稱及固定版本（不讀取秘密值）、Pub/Sub topic、Eventarc 目的地／路徑及其 subscription 重試設定、Slack 與兩個通知管道。確認 Main App 政策名稱同專案唯一且不符合 Co-Signer 命名，記錄可安全比對的非機密設定。查詢失敗、權限不足或盤點不符時停止，請管理員處理；預期已存在的資源缺失時先修復原資源，不執行初次建立。

目前 `gcloud run deploy --function` 可建立服務，不能保證僅更新；因此在核准維護時段由管理員**只刪除 Cloud Run 函式服務，並以相同專案、區域及名稱從原始碼重新建立**。資源 ID 可能變更，Telegram 轉送短暫中斷；原生 Slack 不受影響。不刪除或重建 Slack、Pub/Sub、Eventarc、Secret、服務帳戶，不更動重試設定，也不承諾補送。腳本不會自動刪除或重建既有函式。執行前確認目前 gcloud 支援以下選項、盤點值及刪除範圍，若無法保留契約則停止並重新評估；以下佔位符由管理員依盤點填入，禁止填入 Token 明文。

**人工步驟 1：刪除。** 核對目標後只執行下列刪除，不與部署串接：

```bash
gcloud run services delete monitoring-telegram-notifier --project="PROJECT_ID" --region="REGION"
```

**人工關卡：確認刪除完成。** 由有權限的管理員針對同專案及區域，成功列出 Cloud Run 服務並確認清單中沒有該名稱，或使用能辨識結構化 `NOT_FOUND` 的授權查詢確認該服務不存在。刪除命令成功本身不足以證明不存在；權限不足、認證失敗、查詢失敗、逾時或結果不確定都不是不存在，須停止，查明後重新確認。未取得肯定的不存在證據不得部署。

**人工步驟 2：從原始碼部署。** 只有通過上述關卡後才單獨執行：

```bash
gcloud run deploy monitoring-telegram-notifier --project="PROJECT_ID" --region="REGION" \
  --source=01_share-resources/functions/telegram-notifier --function=notifyTelegram --base-image=nodejs22 \
  --ingress=internal --invoker-iam-check --no-allow-unauthenticated \
  --service-account="telegram-notifier-runtime@PROJECT_ID.iam.gserviceaccount.com" \
  --set-env-vars="GOOGLE_PROJECT_ID=PROJECT_ID,MONITORING_TELEGRAM_TOPIC=projects/PROJECT_ID/topics/TOPIC,TELEGRAM_CHAT_ID=CHAT_ID,PROJECT_NAME=PROJECT_NAME,MONITORING_MAIN_APP_POLICY_NAME=POLICY_NAME" \
  --set-secrets="TELEGRAM_BOT_TOKEN=SECRET_NAME:VERSION"
```

以 Google 代管建置，不自行建置或管理映像；政策名稱等值若包含逗號或特殊字元，先使用 gcloud 支援的安全字典分隔方式，勿直接套用範例。

**人工步驟 3：恢復授權及讀回。** 原始碼部署後，先檢查新服務的直接及有效 IAM，對照事前盤點及第 4 節；由授權管理員將 `roles/run.invoker` 恢復給事前確認的**既有 Eventarc trigger 服務帳戶**，身分及授權須與盤點完全一致，不得授予公開存取。若發現非預期 IAM 或其他漂移，停止並交由授權人員審查；不得自動移除非預期授權，也不得逕自擴大授權。讀回確認直接與有效授權及 `internal`、IAM 驗證、runtime 身分、Secret 參照、環境設定、唯一政策名稱均符合盤點，且新版 revision 接收 100% 流量。

再讀回既有 Eventarc trigger，確認它未被重建或變更，仍指向同區同名服務及原路徑，trigger 身分、topic、subscription 及重試設定均與盤點一致。任何查詢或讀回失敗、不符或無法確認皆停止，標示結果待確認，不假設成功或已復原；全部通過後才依 [Main App 流程](../../02_main-app/README.md#健康監控) 預檢及明確 `--apply`。Co-Signer 維持原有設定順序。

## 7. 驗收邊界

正式驗收尚未執行，須另獲明確授權：確認公網及未授權身分無法呼叫 Cloud Run；確認 Eventarc 能觸發且 Telegram 僅收到業務必要內容；以受控的 Cloud Monitoring 開啟事件，分別確認 Main App 和 Co-Signer 都送到 Slack 與 Telegram 且訊息可區分來源。直接發 Pub/Sub 只驗證轉送，不是端到端驗收；Slack 測試通知也不能證明服務告警正常。不製造正式服務或資料庫故障。此設計不提供跨區備援、死信或額外送達保證。

參考：[Telegram Bot API](https://core.telegram.org/bots/api)、[IAM Policy Analyzer](https://cloud.google.com/policy-intelligence/docs/analyze-iam-policies)、[Cloud Run ingress](https://cloud.google.com/run/docs/securing/ingress)。
