# Beta：按照正式站流程做減法

## 最高優先要求

**以正式站為範本，不共用執行程式碼。** 將正式站同用途腳本搬到 Beta 並保留編號與依賴順序，再移除不適用步驟。Beta Bash 入口與輔助程式不得讀取或執行正式站的腳本、函式或設定；正式站也不需要 Beta profile。正式站 Dockerfile 建置目標仍依既有核准規格使用。只有下列已確認的差異可改變操作流程。

正式站基準：[Main App](../../../02_main-app/README.md)、[Co-Signer](../../../03_co-signer/README.md)、[共用通知](../../../01_share-resources/README.md)。Beta 的環境層入口放在 `beta/01_share-resources`，只管理 Beta 內確實共用的資源；應用程式專用資源留在 `02_main-app`、`03_co-signer`。

## 資源範圍先於目錄結構

依 [gcp-infra](../../../.opencode/skills/gcp-infra/SKILL.md)，以下是已知資源的擁有者與依賴。實作前再逐項展開每支腳本所讀、寫的資源、位置與變更影響；不得只用目錄名稱推定 GCP 資源由誰共用。

| 範圍 | 資源與擁有者 | 使用者與依賴／影響 |
| --- | --- | --- |
| Beta 專案／環境 | 一組 Slack／Telegram 通知管道，以及 Telegram 轉送服務、專用執行與觸發身分、Pub/Sub topic、Eventarc trigger 與受管訂閱，由 Beta 環境擁有 | Main App、Co-Signer 共用一組，由環境層步驟建立一次；依賴核准的 Beta 收件目的地和既有 Secret 版本。變更管道或轉送會同時影響兩模組，不得連到正式站。 |
| Beta 專案／環境 | 既有 Cloud Run 來源建置儲存空間及 Artifact Registry repository；若部署自動建立，先確認擁有者、位置與正式 Tag 處理 | 來源部署工具可能供同一環境多個部署使用；不得當成轉送服務可任意改動或刪除的專屬資源，不引入替代建置流程。 |
| Main App 應用程式 | 專用 VPC、subnet、Router、NAT、固定出口 IP，由 Beta Main App 擁有 | 只供 app 與 migration 使用，依賴核准拓撲；出口異動影響白名單，不供 Co-Signer 使用。 |
| Main App 應用程式／個別工作負載 | 開發分支 trigger、建置部署身分、Cloud Run app 與 migration 各自的執行身分及 Secret 參照 | Trigger 及建置身分只負責 Main App；app 與 migration 不共用執行身分或 Secret。依賴既有 repository、Cloud Run 入口與 Cloud SQL，不佈建或接管這些既有相依資源。 |
| Co-Signer 應用程式／個別 VM | Co-Signer 流程的 KMS key ring；各 VM 的服務帳號、CryptoKey、預留 IP 和開機磁碟 | Key ring 由 Co-Signer 模組管理；個別 key、帳號、IP、磁碟對應單一 VM。依賴既有 `default` 網路及套件內本機 MySQL；既有 VM 不重建、不重新配對，不接管共用網路。 |
| 個別監控目標 | Main App 的 HTTPS Uptime Check 與告警；Co-Signer 的 Service Directory 項目、私網防火牆規則、Uptime Check 與告警 | 各自引用同一套 Beta 通知。Main App 依賴入口交接；Co-Signer 只依賴目標 VM、核准私網路徑與 `/check`，不依賴 Main App。 |
| 個別佈建流程 | 給核准執行身分的暫時專案角色及模擬身分 binding | `01` 與 `99` 須核對同一成員、角色、範圍及本次新增證據；只撤銷本次新增的 binding，撤後讀回，不撤既有權限。 |

Beta 的全域 `env` 放環境層非機密人工輸入；各模組 `env` 只放自己需要的非機密人工輸入。逐欄比照正式站說明用途、範圍、適用條件與必填時機；可推導的資源名稱、email、URI 及映像參照由腳本組成。只在 Beta 環境內共用環境層設定與輔助程式。

## 核准的 Beta 差異

| 項目 | 保留正式站做法／必要差異 |
| --- | --- |
| 部署入口 | 沿用正式站 Dockerfile 和 app／migration 建置目標。只保留單一 `develop` push trigger，使用 commit SHA 當映像 tag；依序建置並推送兩個映像、執行 migration 並等待成功，再部署 Main App。省略另設的 PR CI、release 與人工部署 trigger。 |
| Main App 網路與資料庫 | 沿用 VPC、subnet、Router、NAT、固定 IP 的建立步驟與順序。Beta 使用 `10.20.0.0/24` 和獨享固定公用出口；不修改共用網路。略過新建 PostgreSQL 與 PSC，沿用 `echox-beta:asia-east1:echox-beta-postgresql`，以 Cloud SQL Auth Proxy 透過既有公用 IP 加密連線。App 和 migration 各自使用自己的執行階段服務帳號與資料庫 Secret。 |
| Co-Signer 基礎設施 | 沿用正式站 IAM、KMS、VM 步驟，略過專用 subnet、外部 MySQL 及其使用者與連線設定。既有 VM 正常就不重建或重新配對；需要新建時使用 `default` 網路與套件內的本機 MySQL，實際啟動方式依套件版本文件確認。 |
| 持續監控與告警 | 沿用正式站的監控、通知及驗收做法和腳本編號。兩模組共用 Beta 專用 Slack＋Telegram，不發送到正式站。Co-Signer 沿用私網 `GET /check`，要求 HTTP 200 且 JSON `status` 為 `UP`。Main App 保留 Cloud Run 啟動探測，使用 `beta/global-env/env.sh` 的 `MAIN_APP_MONITORING_URL` 作為已交接、Cloud Monitoring 可達的 HTTPS 基底網址，持續檢查 `GET /api/health` 回 HTTP 200。Main App 的 `24` 步驟沿用既有監控設定流程，只在成功查明缺少 Uptime Check 或告警政策時進行該資源的首次建立。網址未填時標示待交接，不建立或修改 Main App 持續監控及告警；不影響 Co-Signer。入口由另一位負責人交接，不改動入口設定。 |

## 減法與實作約束

- 拿掉每次部署額外建立的兩個預檢 Job 和專用 digest 解析流程，不另做替代部署流程。固定出口、資料庫連通、新修訂版本就緒及 HTTP 200 仍列為實際驗收；只有修訂版本就緒，不等於已獨立驗證 HTTP 200。
- 移除 Beta 腳本與測試的 Python，沿用 Bash、`gcloud`、`jq`。不原樣翻寫整套專屬預檢；保留必要的範圍驗證、唯讀盤點、失敗停止與建立後讀回。依新版 `gcp-infra` 規範保留正式站的暫時執行權限清理方式，不新增排他鎖、Storage bucket、分支最新 SHA 核對或 GitHub 權限。
- 所有建立入口先驗證 `PROJECT_NAME`，唯一來源為 `beta/global-env/env.sh`；缺少或無效時在資源寫入前停止。名稱與正式 Tag 值由同一個值推導，Cloud Build 使用 trigger 傳入的值，不寫死或設定備用值。
- 支援正式 Resource Manager Tag 的新資源必須綁定。建立前先確認對應 Tag 可以使用，建立後讀回確認；無法查驗不得先建再說。只有官方不支援且流程必需的資源才逐項列出例外，例如 Cloud NAT 設定、Cloud Build trigger、Uptime Check 和通知管道；Cloud Router 本體支援正式 Tag，不列為例外。不以替代標記冒充正式 Tag、不標記整個共用 GCP 專案，也不因此重建既有資源。

## 驗收與授權

- 審查時逐項比對正式站入口、順序及行為；找不到正式站對應步驟的 Beta 步驟，必須屬於上表的核准差異，否則不新增。
- 本機只做靜態檢查，不新增、改寫或執行任何自動測試或 mock。清除已確認為本次新增的測試與 mock（含已獲准清理的暫存項目），保留既有或歸屬未確認的變更。手冊明列各步驟的前置條件、命令、略過與停止條件，實際驗收由使用者執行。
- 雲端驗收須另取得授權：查驗固定出口與既有 PostgreSQL、Cloud Run 新修訂版本及 `/api/health` HTTP 200、Co-Signer 私網 `/check`，並以受控的 Beta Monitoring 告警驗證 Slack 與 Telegram 收件，不製造正式站故障。入口未交接時，Main App 持續監控不得宣告驗收完成。
- 除清理已確認為本次新增的測試與 mock 外，本規格不授權變更暫存區、提交、推送、實際部署或修改 GCP 資源。
