# Beta Main App 實作計畫

> 本計畫僅保留為歷史紀錄。凡與[正式站優先實作計畫](2026-12-03-beta-production-first.md)衝突的流程、腳本及驗證方式，以後者為準；不要依本頁執行佈建。

> 下方步驟僅供查閱歷史，不得照此實作或執行。

**目標：** `develop` push 觸發唯一的 Beta Cloud Build，建置映像、驗證連線、執行 migration 並部署健康的 Cloud Run revision。

**架構：** 基礎設施 repo 提供 Beta 設定、原腳本入口、trigger 與手冊；應用程式 repo 的 `cicd/beta/` 提供單一流水線。保留正式站 Dockerfile 和 migration 內容，不改正式站 trigger 或部署行為。

**技術：** Bash、gcloud、Cloud Build、Artifact Registry、Cloud Run、Cloud NAT、Cloud SQL Auth Proxy、Secret Manager。

## 全域限制

- 規格：[`beta/README.md`](../../../beta/README.md)。目標固定 `echox-beta`、`asia-east1`、`frozen-runner-beta-vpc`、`10.20.0.0/24`、`echox-beta:asia-east1:echox-beta-postgresql`；不使用預設專案、共用出口或正式站設定。
- 不建立 `beta/01_share-resources`。不更新 Cloud SQL instance、不啟用 PSC、不另建資料庫網路；不操作 GLB、DNS、憑證、外部 callback 或監控。
- 只有一個 `^develop$` push trigger。分開 app、migration、建置部署身分及權限。Secret 不出現在輸出、Git、argv 或 Cloud Build substitutions。
- 本計畫執行限本機檔案與 mock；GCP 寫入、push 到 `develop`、正式觸發、Git commit 或 worktree 需要獨立授權。保護既有工作區變更。

## 檔案分工

| 檔案 | 職責 |
| --- | --- |
| `beta/env/global.sh`、`beta/02_main-app/env/{shared,main-app}.sh` | 獨立非機密設定；供原模組 loader 使用。 |
| `beta/02_main-app/{run.sh,create-auto-deploy-trigger.sh,README.md}` | 核准步驟入口、建立／核對唯一 trigger、從 repo 根目錄可操作的手冊。 |
| `beta/02_main-app/tests/scripts.sh` | mock gcloud、部署契約及錯誤停止測試。 |
| `../frozen-runner/cicd/beta/{cloudbuild-auto-deploy.yaml,release.sh,check-db.mjs}` | 建置、沿用原部署順序、唯讀資料庫探測。 |
| `02_main-app/scripts/13_create-router-nat.sh` | 確保原 NAT 腳本可重跑，不把已綁定的自有 IP 認成漂移。 |

### 任務 1：Beta 設定與專用網路

**介面：** `bash beta/02_main-app/run.sh {preflight|vpc|subnet|nat|egress-ip}`；每一種操作只能使用內建 allowlist 路徑，不接受任意腳本或專案參數。

- [ ] 先寫 `tests/scripts.sh`：以 `PATH` 注入假 `gcloud`，輸出每個 argv 作為 fixture。斷言 `vpc`、`subnet`、`nat` 命令包含 `--project=echox-beta`；subnet create 含 `--range=10.20.0.0/24`；NAT create 含 `--nat-custom-subnet-ip-ranges=frozen-runner-beta-main-app-subnet:ALL`。令 describe 回傳 `PERMISSION_DENIED` 並斷言退出非零且沒有 create；另以 `IN_USE` 且 NAT 指向預期固定 IP 及 subnet 的 fixture 斷言重跑成功。
- [ ] 跑 `bash beta/02_main-app/tests/scripts.sh network`，確認缺少入口而失敗。
- [ ] 新增設定與入口。原共用 VPC 腳本使用 `shared.sh`，Main App `12`、`13`、`23` 使用 `main-app.sh`；兩者都明確固定 Beta global env。主要設定：

  ```bash
  GOOGLE_PROJECT_ID=echox-beta
  GOOGLE_PROJECT_REGION=asia-east1
  NETWORK_NAME=frozen-runner-beta-vpc
  MAIN_APP_SUBNET_NAME=frozen-runner-beta-main-app-subnet
  MAIN_APP_SUBNET_CIDR=10.20.0.0/24
  POSTGRES_INSTANCE_NAME=echox-beta-postgresql
  ```

- [ ] 寫入前使用成功的結構化 `list` 判斷存在與否；任何查詢失敗即退出。檢查 subnet CIDR／VPC、Router／NAT／區域 IP 的歸屬與接用範圍，杜絕不符時回落到 create。原 NAT 腳本的 IP 檢查接受 `RESERVED`，或接受 `IN_USE` 且讀回 NAT 的 manual IP pool 與預期吻合；不要只放寬狀態判斷。既有相連網路或重疊檢查未通過不得寫入。
- [ ] 跑 `bash beta/02_main-app/tests/scripts.sh network` 和 `bash 02_main-app/tests/scripts.sh`；檢查其退出碼為 0。

### 任務 2：單一 trigger 與 Beta 映像

**介面：** `bash beta/02_main-app/create-auto-deploy-trigger.sh`，讀 Beta Cloud Build repository 的完整資源名稱和建置部署 SA；輸出唯一 trigger 名稱 `frozen-runner-beta-auto-deploy`。

- [ ] 在 `tests/scripts.sh trigger` 新增 mock 情境：無 trigger 時只呼叫一次 create；同名且配置符合時唯讀返回；branch、檔名、來源或 SA 漂移時失敗且不更新、不刪除。斷言只接受 `^develop$`，沒有 tag/PR/manual trigger。
- [ ] 跑 `bash beta/02_main-app/tests/scripts.sh trigger` 確認失敗，再依正式站現有 GitHub 連線與 GAR 流程建立 Beta 設定。沿用已核准的 connection/repository；不存在才由授權者連接。啟用正確 API；建置部署 SA 只需 Beta GAR 寫入、Run 部署／執行及兩個 runtime SA 的 `actAs`，不可讀 runtime secret 值。每個 runtime SA 加上 `roles/cloudsql.client`，只授予各自的 secret 存取。不要透過建立 JSON key 授權。
- [ ] 依 `gcloud builds triggers create github --help` 核對第二代 repository 旗標，再以 `--repository`、`--branch-pattern='^develop$'`、`--build-config=cicd/beta/cloudbuild-auto-deploy.yaml`、`--service-account`，及明確 `--project=echox-beta --region=asia-east1` 建立。等應用程式 repo 具備部署設定與權限，再另行核准建立。
- [ ] 新增應用程式 repo `cicd/beta/cloudbuild-auto-deploy.yaml`：沿用 `cicd/prod/cloudbuild-release.yaml` 的兩個 Docker build target 與 build-time 參數；使用 Beta 設定、Beta GAR、兩個映像都以 `$COMMIT_SHA` 標記。推送後解析兩者 digest；交給 `release.sh` 的參數是已推送的 `IMAGE@sha256:...`，不得用 `latest`。
- [ ] 跑 `bash beta/02_main-app/tests/scripts.sh trigger`；以 `ruby -ryaml -e 'YAML.load_file(ARGV.fetch(0))' ../frozen-runner/cicd/beta/cloudbuild-auto-deploy.yaml` 驗證 YAML。設計／實作階段不跑實際 trigger。

### 任務 3：資料庫預檢、migration、部署與健康驗收

**介面：** `release.sh <app-image-digest-ref> <migration-image-digest-ref>`；讀取 Cloud Build 提供的 commit／build ID 與 Beta 專用部署參數；任一檢查失敗回傳非零。

- [ ] 在 `tests/scripts.sh release` 以 mock 還原 gcloud 呼叫順序：唯讀預檢 → migration 成功 → deploy → 核對新 revision `Ready`。模擬連線失敗、migration 失敗、deploy 不健康；失敗不得觸發後續步驟。通過的 fixture 同時斷言 service 用 `--add-cloudsql-instances`、job 用 `--set-cloudsql-instances`、兩者 `--vpc-egress=all-traffic` 且使用不同 SA/secret。
- [ ] 跑 `bash beta/02_main-app/tests/scripts.sh release`，確認流程未實作而失敗。
- [ ] 比照原流程，不引入排他鎖、額外儲存資源、分支最新 SHA 查詢或新的 GitHub 憑證權限。
- [ ] `check-db.mjs` 在 Beta 容器內使用 `pg`：`const pool = new pg.Pool({connectionString: process.env.APP_DATABASE_URL, connectionTimeoutMillis: 10000});`；執行 `await pool.query('SELECT 1')`，`finally` 關閉 pool，錯誤只輸出固定訊息。透過 migration image 內的唯讀進入方式，使用與目標 workload 一樣的 subnet、Cloud SQL socket、身分和 secret 驗證 app／migration 各自可連；不得讓預檢觸發 migration。另用核准的外部來源檢查服務驗證 NAT IP，不符合就停止。
- [ ] 完成 migration job `--wait` → app 部署。App 使用 `--ingress=internal-and-cloud-load-balancing --no-default-url --startup-probe='httpGet.path=/api/health,httpGet.port=8080,periodSeconds=5,timeoutSeconds=3,failureThreshold=24'`（連接埠以映像實際設定為準）；從 `gcloud run services describe` 讀回此次新 revision 與已就緒 revision，比對兩者相同再完成。正式站既有部署檔不改。
- [ ] 跑 `bash beta/02_main-app/tests/scripts.sh release`、`node --check ../frozen-runner/cicd/beta/check-db.mjs`，及 `bash -n ../frozen-runner/cicd/beta/release.sh`。

### 任務 4：正式站同等操作手冊與整體驗證

- [ ] `beta/02_main-app/README.md` 逐步列出 repo 根目錄操作：唯讀盤點 → API／IAM／GitHub／GAR → `run.sh vpc`、`subnet`、`nat`、`egress-ip` → 確認 Beta database 與兩組 secret 參照 → `create-auto-deploy-trigger.sh` → 核准後用 `develop` push 驗收。區分既有資源可略過、權限錯誤必須停下、何時能把 IP 給第三方、何時同一 trigger 可重跑；不寫任何真實秘密值。
- [ ] 本機跑 `bash beta/02_main-app/tests/scripts.sh`、`bash 02_main-app/tests/deploy-tests.sh`、兩個 repo 的 `git diff --check`，並審查 untracked 新檔。實際 GCP 驗收需另行核准，成功條件是兩個 digest 正確、出口 IP 正確、唯讀 SQL 與 migration 成功、此次 revision `Ready` 且 HTTP probe 健康，不依賴網域。
