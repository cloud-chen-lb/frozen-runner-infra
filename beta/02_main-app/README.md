# Beta Main App

Beta Main App 的部署設計只有一條路徑：推送 `develop`，由 Cloud Build 建置並推送 app 和 migration 映像，等 migration 成功後才部署 Cloud Run Main App。映像 tag 使用該次 commit SHA，不需要 `v*` release tag，也不另設 PR CI、release 或手動部署 trigger。

從基礎設施 repo 根目錄操作。只使用 `beta/global-env/env.sh` 和本模組的 `scripts/env/env.sh`；應用程式的建置設定在 `frozen-runner` repo 的 `cicd/beta/`。不要執行正式站的基礎設施腳本。

## 部署前置條件

完成 [Beta 前置設定](../README.md#前置設定)，備妥 Bash、`gcloud`、`jq` 與所需的 Cloud Build、Artifact Registry、Cloud Run、Compute、Cloud SQL Admin、Secret Manager、IAM 和 Logging API。確認下列資源已備妥；`20` 不會代為佈建：

| 資源 | 需備妥的設定 |
| --- | --- |
| Cloud Build | Beta 區域既有的第二代 GitHub 連線與 repository。`CLOUD_BUILD_CONNECTION_NAME`、`CLOUD_BUILD_REPOSITORY_NAME` 要對應該連線和 repository；`develop` 必須包含 `cicd/beta/cloudbuild-auto-deploy.yaml`。 |
| Artifact Registry | `${PROJECT_NAME}-container-repository`，供 Beta 建置帳戶推送 app、migration 映像。 |
| 網路 | Main App 專用 VPC、`10.20.0.0/24` subnet、Router、Cloud NAT 和固定出口 IP。app 與 migration 均使用該網路；此目錄沒有建立 VPC 的入口。 |
| Cloud SQL | 沿用 Beta 既有 PostgreSQL instance，不建立新 instance 或 PSC。先備妥 database、app 使用者與 migration 使用者；兩個 Cloud Run 工作負載使用 Cloud SQL Auth Proxy 的 Unix socket。 |
| IAM 與 Secret | 專用的 Beta 建置／部署帳戶需能推送映像、寫入 Cloud Logging、部署 Cloud Run，並可使用兩個執行帳戶。app 與 migration 各自需要 Cloud SQL 連線權限及對應 Secret 有效版本的讀取權限。`03` 授權的是 `cb-share-build`，不是 `20` 使用的建置／部署帳戶；`18` 不建立 Secret 版本。 |

在 `scripts/env/env.sh` 填寫 Beta 的非機密設定及 Secret 參照，不要寫入密碼、token 或完整資料庫連線字串。可用 `16` 產生不含密碼的範本，再循既有 Secret 管理流程建立版本：

```bash
bash beta/02_main-app/scripts/16_print-connection-strings.sh
```

## 目前的部署停止點

- **不能依現有腳本從零佈建。** `16`、`20` 不經過 `00`。`12`、`13` 缺少部分網路設定，嚴格模式引用的 `lib/strict.sh` 也不存在。`04`、`15` 的 repository 建立／既有 DB 使用者判斷仍有問題，不列為標準步驟。
- **先核對 IAM，再建立 trigger。** `17`、`19` 不會替實際建置／部署帳戶補齊映像推送權限。`17` 會授予兩個執行帳戶 `roles/cloudsql.client`；若專案上還沒有這項授權，可重跑 `17`，它只補既有 binding，不會重建服務帳戶。映像推送權限仍須由資源負責人確認，不要靠重跑腳本補上。
- **先與入口負責人確認部署設定，不要直接啟用自動部署。** 目前 `20` 沒有傳 `_APP_LOAD_BALANCER_URL`；Beta YAML 預設啟用 Cloud Run 預設網址、允許所有來源進入，且設定允許未驗證存取，不符合「部署不接管入口」的要求。YAML 也仍使用 Beta Dockerfile，未明確設定啟動探測；資源的 Label 不能取代設計要求的正式 Resource Manager Tag。

## 自動部署 trigger

前置資源備妥、上述部署停止點解除後，才使用核准的 Beta 執行帳戶建立 trigger。`20` 只在確認 `${PROJECT_NAME}-auto-deploy` 不存在時建立；若已存在就保留，不更新設定，也不驗證既有設定是否相符。查詢失敗便停止。建立 trigger 本身不會執行部署，後續推送 `develop` 才會啟動。

```bash
bash beta/02_main-app/scripts/20_create-auto-deploy-trigger.sh
```

**不論 trigger 是新建或已存在，入口設定未修正並經核准、上述部署停止點未解除前，不要為部署而推送 `develop`。** 條件都滿足後，確認 trigger 指向 Beta repository、`^develop$` 與 `cicd/beta/cloudbuild-auto-deploy.yaml`，再推送。

部署後確認兩個映像均已推送、migration 成功、app 能連既有 PostgreSQL、Cloud Run 新修訂版本就緒、Beta 入口 `GET /api/health` 回 HTTP 200，以及實際出口 IP 符合白名單。預留 IP 存在不代表流量已經從該 IP 對外連線。

## 健康監控

持續監控獨立於部署。入口交接後，設定 `MAIN_APP_MONITORING_URL`；由管理員準備 Monitoring API 與操作人員 IAM，並視需要設定 [Beta 監控](../04_monitor/README.md)。執行 `beta/04_monitor/scripts/09_setup-main-app-monitoring.sh` 建立或更新監控。入口未交接或告警未驗收時，不視為監控完成。

## 清理

若佈建時曾新增暫時 IAM 授權，完成後只撤銷本次新增的專案角色與服務帳戶授權。`99` 無法判斷專案角色授權是否由本次新增，也不會撤銷 `03` 或 `19` 授予執行帳戶的 Service Account User 權限。先核對變更紀錄，不要直接執行 `99` 或移除既有授權。
