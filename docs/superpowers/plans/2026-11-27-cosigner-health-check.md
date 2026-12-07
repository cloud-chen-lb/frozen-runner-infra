# Co-Signer 健康檢查實作計畫

> **執行者：**使用 `subagent-driven-development` 依任務實作，每個任務先撰寫失敗測試，再實作及審查；未經明確授權不得建立 worktree、commit 或修改線上 GCP 資源。

**目標：**以可重複執行的 shell script 設定每商戶獨立的 Google Cloud 私人健康檢查及共用 Slack 告警。

**架構：**共用 API 由 `01_share-resources/scripts/02_enable-apis.sh` 管理；監控共用 script 管理 Service Directory 私人網路前置資源，商戶 script 查詢 VM 私人 IP，建立最小防火牆、獨立 Service Directory endpoint、Private Uptime Check 和 Alerting Policy。Slack notification channel 由使用者透過 Console 授權，script 僅引用資源名稱。

**技術：**Bash、gcloud、curl、Google Cloud Monitoring API、Service Directory、VPC、mock gcloud 與 curl 測試；不新增 Python。

## 2026-11-30 離線驗收結果

- Slack 手冊改為依序說明建立或申請頻道、Google Cloud 授權及填入資源名稱。初審發現 Slack 桌面版入口描述不符官方文件，第 1／3 輪已修正並複核通過，無未解阻擋；未操作 Slack 或 GCP。
- 輔助腳本移至 `scripts/lib/`，內容不變。初審無阻擋，未進入修正迴圈。後續待辦：README 的通用 Bash 語法檢查範例可補上 `scripts/lib/*.sh`；本次實際驗證已涵蓋該目錄。
- 共用設定及 API 傳輸：第 2／3 輪複核通過；私人檢查：第 2／3 輪複核通過；告警政策：第 3／3 輪複核通過；文件及防火牆的無 Python 相依調整：第 1／3 輪複核通過。整體審查的單次修正及限定複核通過。
- 監控六組離線測試、Bash 語法檢查與工作區 `git diff --check` 通過。既有 `03_co-signer/tests/scripts.sh` 未執行：依賴本機設定，無法確認完全隔離。
- 未提交、未讀取真實憑證、未變更 GCP 或 Slack。私人 `/check` 連通性、實際 API 回應、兩來源告警和 Slack 送達須另獲授權後實測。舊的未完工紀錄與原始任務清單保留如下，不代表目前仍未接線。

## 執行進度與阻擋（2026-11-27）

- 2026-11-30：使用者確認先完成離線腳本；部署時允許短效 token 透過管線交給 curl，不新增 Python；自動授權失敗時由管理員補權限，不由腳本修改 IAM。以下任務已更新；舊進度中的 IAM／驗證阻擋保留作為歷史紀錄。
- 共用 Slack 設定、管道類型、必要 API 與 namespace 建立／重跑的初步 mock 測試已新增；共用 script 尚未完成，可能建立 namespace 後停止，不能用於部署。
- 任務尚未完成整體審查；防火牆局部初審未通過，第 1/3 輪複核指出測試輔助函式的退出狀態與日誌錯誤處理問題，已進行第 2/3 輪修正及限定範圍複核。
- 已依開發者指示在共用 API script 加入 Monitoring 和 Service Directory API，並以隔離 mock 驗證新增與重跑行為；不由監控 script 重複管理 API。
- 商戶 script 已加入參數、商戶設定、VM 私人 IP／網路／服務帳號、Service Directory service／endpoint 建立及 endpoint 漂移的初步檢查；執行時可能建立這些資源後停止。後續資源尚未實作，不可部署。
- 告警政策待驗證：官方 `check_passed` 指標文件將 `checker_location` 描述為外部檢查來源；私人檢查的實際時序標籤及兩來源政策的行為尚待有實際檢查資料後驗證，不能假設參考政策可直接套用。官方政策範例以 `REDUCE_COUNT_FALSE` 計數並使用大於 1 的閾值，私人檢查文件則說明預設至少兩個地區失敗時告警；實際端到端驗證仍須另行授權。
- 此阻擋影響告警政策；已先撰寫獨立的 Slack 設定手冊 `03_co-signer/SlackMonitoring.md`，其內容依 Google 官方文件與本機 gcloud 說明核對，尚未實際操作 Slack。其他實作目前仍未完成。未變更線上 GCP 資源。
- 任務 2 局部完成商戶專屬防火牆與隔離 mock：初審不通過後第 1/3 輪修正已加入 priority 1000、區分 grep 錯誤、各欄位漂移及查詢錯誤測試，限定範圍複核未發現原阻擋問題仍存在；Uptime Check 建立／查詢／漂移比對尚未實作。本機 gcloud 正式及 beta 建立指令未提供 checker type 參數，官方私人檢查 REST 範例需要處理 access token；目前禁止讀取或列印憑證，須先確認符合限制的 API 驗證方案，不能假設預設為私人檢查。任務 2 仍阻擋且 script 不可部署；未執行任何線上 GCP 操作。
- 第 2/3 輪：測試明確驗證未完成的商戶 script 退出狀態為 1，日誌不可讀、grep 執行錯誤與意外建立均須令測試失敗；以隔離故障注入驗證這些斷言，語法檢查改逐檔執行。限定範圍複核未發現原阻擋問題仍存在。
- 任務 1 暫停：尚未找到可可靠區分 Google 管理服務代理不存在與未出現在 IAM 政策中的查詢方式，未實作 IAM；尚無修正迴圈。任務 2 防火牆第 2/3 輪獨立限定複核通過，Uptime Check 仍阻擋。轉而處理獨立的任務 4 文件：三份操作文件已標明設計中及禁止執行，規格與品質局部審查通過；整體功能及端到端驗證未完成。

## 全域限制

- 規格：`docs/superpowers/specs/2026-11-27-cosigner-health-check-design.md`。
- 檢查週期 `300s`、timeout `10s`、持續時間 `300s`；至少兩個失敗來源時序；僅 `OPENED` 通知。
- 每商戶獨立 Service Directory service，HTTP `GET /check`、port `9999`、HTTP `200` 且 JSON `$.status` 字串為 `UP`。
- 不新增常駐監測服務、不改 main-app、不暴露 TCP 9999 到公網、不記錄秘密值。
- 已存在但設定不符時指出漂移並停止；區分不存在與權限／網路等查詢錯誤，禁止將任意查詢失敗當作不存在。
- 不改寫或刪除既有未提交變更；特別注意既有 main-app 修改與未追蹤 `x/`。
- 不用 IAM 政策缺少服務代理綁定推論代理不存在，不從腳本改 IAM。若自動授權失敗，提示管理員補 `roles/servicedirectory.viewer`、`roles/servicedirectory.pscAuthorizedService` 後重跑；其他錯誤正常回報。
- 只用假 token 測試。正式部署時 token 只能透過管線傳給 curl 的標頭輸入，不進入參數、檔案、日誌及 shell 追蹤；固定 `https://monitoring.googleapis.com` 且不跟隨重新導向。
- 遵循現有專案命名、最小權限、台灣繁體中文文件和註解；每個任務完成後進行規格及品質審查，整體再審查。

## 檔案分工

- 修改 `03_co-signer/scripts/env/env.sh`：加入共用 Slack notification channel 資源名稱與監控資源設定。
- 修改 `01_share-resources/scripts/02_enable-apis.sh`：管理必要 API。
- 新增 `03_co-signer/scripts/11_setup-monitoring-shared.sh`：Service Directory namespace、必要 IAM 合約。
- 新增 `03_co-signer/scripts/12_setup-merchant-monitoring.sh`：商戶 VM、Service Directory、Uptime Check、Alerting Policy。
- 新增 `03_co-signer/scripts/lib/monitoring-api.sh`、`03_co-signer/scripts/lib/monitoring-payloads.sh` 及 `03_co-signer/tests/monitoring-api.sh`：授權傳輸、HTTP 狀態處理、分頁、payload 產生及隔離測試。
- 新增 `03_co-signer/tests/monitoring-tests.sh`：隔離的 mock 測試、資源 payload 驗證及漂移測試。
- 修改 `03_co-signer/README.md`、`03_co-signer/NewMerchantCosigner.md`：操作順序與商戶新增流程。
- 新增 `03_co-signer/SlackMonitoring.md`：Slack 授權、取得資源名稱及測試手冊。

## 任務 1：確認 API 契約及共用前置資源

**介面：**`bash 03_co-signer/scripts/11_setup-monitoring-shared.sh`；使用既有 `00_env.sh` 與 `MONITORING_SLACK_CHANNEL`。後續商戶 script 使用共用 namespace 和防火牆。

- [ ] 閱讀 [Private uptime checks 官方文件](https://docs.cloud.google.com/monitoring/uptime-checks/private-checks)、[Service Directory 私人網路存取](https://docs.cloud.google.com/service-directory/docs/configuring-private-network-access) 和現有角色／網路 script。確認啟用 `monitoring.googleapis.com`、`servicedirectory.googleapis.com`、`servicenetworking.googleapis.com`、`compute.googleapis.com` 的權限與 service agent 授權時機。不得假設建立 service agent 時會自動成功授權。
- [ ] 先在 `monitoring-tests.sh` 建立隔離 mock，測試 Slack channel 空值、非法資源名稱、跨專案資源名稱、必要 API 已存在／不存在、namespace 已存在且設定一致／不一致、查詢權限拒絕。每種錯誤須斷言沒有後續建立或 IAM 修改；新 script 尚不存在時測試須失敗。
- [ ] 實作共用設定與 script。`MONITORING_SLACK_CHANNEL` 預設空字串，只由監控 script 驗證，避免阻擋既有 Co-Signer 建置流程；驗證格式為 `projects/${GOOGLE_PROJECT_ID}/notificationChannels/<數字 ID>`。查詢 notification channel 時只讀取名稱、類型與啟用狀態，不讀取敏感標籤；要求類型為 `slack` 且已啟用。
- [ ] 共用腳本完成 namespace 確認後成功退出，不預先建立服務代理，也不修改 IAM。測試建立與重跑都成功，且未呼叫任何 IAM 變更；商戶建立檢查失敗時才針對明確的服務代理自動授權錯誤提示人工補權限。
- [ ] 執行 `for f in 03_co-signer/scripts/11_setup-monitoring-shared.sh 03_co-signer/tests/monitoring-tests.sh; do bash -n "$f" || exit 1; done` 與 `bash 03_co-signer/tests/monitoring-tests.sh`；確認測試在未呼叫真實 gcloud 的情況下通過。審查資源漂移、IAM 權限及失敗時不誤建立。

## 任務 2：建立商戶 endpoint 與健康檢查

**介面：**`bash 03_co-signer/scripts/12_setup-merchant-monitoring.sh <merchant>`；使用 `env-merchant-<merchant>.sh` 的 `VM_ZONE`、共用 namespace 與 Slack channel。依既有規則限制 slug：`^[a-z][a-z0-9-]{0,30}$`。

- [ ] 先新增獨立傳輸測試與 `monitoring-api.sh`：`monitoring_api_request METHOD PROJECT COLLECTION [PAYLOAD_OR_PAGE_TOKEN]`，集合只接受 `uptimeCheckConfigs`、`alertPolicies`。以 `set +x` 的子 shell 先檢查 `gcloud auth print-access-token` 成功及 token 格式，再由 Bash `printf` 內建命令以管線交給 `curl -q --header @-`。JSON 請求內容由 curl 的資料參數傳遞，不與憑證共用輸入。跳過本機 curl 設定、不加重新導向、不盲目重試 POST；用 `--write-out` 區分 HTTP 狀態與內容，失敗不傾印原始回應或 curl 診斷。以 mock 驗證 token 不在參數或追蹤輸出、授權失敗不呼叫 curl、固定網域與拒絕資料錯誤；再加入分頁及頁面錯誤測試。

- [ ] 先擴充 mock 測試：無參數、非法 slug、缺少商戶設定、VM 不存在、私人 IP 空值、VM service account 不符預期、Service Directory endpoint 的 IP／port／network 不一致、查詢權限拒絕。每種情況都須檢查不會覆寫既有資源；相同設定重跑不重複建立；兩個商戶產生不同 service／endpoint。
- [ ] 實作查詢 VM、擷取內部 IP 與實際 service account，建立或驗證商戶專屬最小防火牆及 Service Directory service／endpoint。endpoint 使用 VM 所屬 VPC、該私人 IP、port `9999`；漂移停止並提示人工更新，禁止刪除重建。
- [ ] 先增加 Uptime Check payload 測試：監控資源為 `servicedirectory_service`、`checkerType` 為 `VPC_CHECKERS`、週期與 timeout 正確、HTTP 精確接受 200、路徑 `/check`，只接受根欄位 `$.status` 的 JSON 字串 `UP`。其他 2xx、500、錯誤 JSON、逾時與錯誤狀態均不得被視為通過。驗證既有 check 不一致時停止。
- [ ] 按 [Google 回應驗證文件](https://docs.cloud.google.com/monitoring/uptime-checks/response-validation) 建立 API payload；精確 JSONPath matcher 為：

```json
{"content":"\"UP\"","matcher":"MATCHES_JSON_PATH","jsonPathMatcher":{"jsonPath":"$.status","jsonMatcher":"EXACT_MATCH"}}
```

  HTTP 的 `acceptedResponseStatusCodes` 必須指定 `{"statusValue":200}`，不得使用預設的整個 2xx 範圍。使用 `GET /v3/projects/{project}/uptimeCheckConfigs` 讀完所有分頁，按商戶標準顯示名稱找唯一資源；零筆才 POST，同名多筆、查詢錯誤、回應不合法或設定漂移皆停止。建立成功要驗證回傳資源名稱，再提取 `CHECK_ID`。
- [ ] 執行 `for f in 03_co-signer/scripts/12_setup-merchant-monitoring.sh 03_co-signer/tests/monitoring-tests.sh 03_co-signer/tests/monitoring-firewall.sh; do bash -n "$f" || exit 1; done`、`bash 03_co-signer/tests/monitoring-tests.sh` 與 `bash 03_co-signer/tests/monitoring-firewall.sh`；審查防火牆來源、目標及重跑安全性。

## 任務 3：告警政策與 Slack 通知

**介面：**商戶 script 在取得該商戶 uptime check 的 GCP ID 後建立一個 Alerting Policy，引用 `MONITORING_SLACK_CHANNEL`；display name 為 `${PROJECT_NAME}-${merchant}-cosigner-health-failure`。

- [ ] 閱讀 [Uptime alerting policies](https://docs.cloud.google.com/monitoring/uptime-checks/uptime-alerting-policies) 及 [private uptime checks](https://docs.cloud.google.com/monitoring/uptime-checks/private-checks)。先確認私人檢查的 `check_passed` 時序使用的 monitored resource 與 `checker_location` 標籤；不得套用參考專案的 `uptime_url` filter。至少兩個來源時序判定若不能在受管理服務中可靠表達，停止並回報，不得偷偷改成單來源條件。
- [ ] 撰寫 mock 測試：policy 僅綁定該商戶 check ID、週期與持續時間為 `300s`、至少兩條失敗來源時序觸發、缺失資料處理與參考政策一致為 `EVALUATION_MISSING_DATA_NO_OP`、僅 `OPENED`、Slack resource 名稱正確、不同商戶不互相匹配；驗證既有 policy 的條件、通知或啟用狀態漂移時停止。
- [ ] 依 Google 私人檢查與 Uptime 告警文件，以每來源對齊後做 `REDUCE_COUNT_FALSE`，再用 `COMPARISON_GT`／`thresholdValue: 1` 判斷單一彙總時序；不要先按 `checker_location` 分出單一來源，也不要對聚合後單一時序再設定 `trigger.count=2`。過濾 `servicedirectory_service` 與唯一 `check_id`，使用 `GET /v3/projects/{project}/alertPolicies` 讀完分頁並精確找唯一顯示名稱後比對或建立。以 mock 驗證 0、1、2 個失敗來源預期和 JSON；真實時序及 Slack 行為仍未實測。
- [ ] 執行 `bash 03_co-signer/tests/monitoring-tests.sh`，確認重跑不建立重複 policy；審查兩來源告警判斷與 Slack 引用。

## 任務 4：操作文件與完整驗證

**介面：**使用者先閱讀 `03_co-signer/SlackMonitoring.md` 取得 `projects/PROJECT_ID/notificationChannels/CHANNEL_ID`，將值填入 `03_co-signer/scripts/env/env.sh`，再執行共用 script；商戶啟用後執行商戶 script。

- [ ] 撰寫 Slack 手冊：GCP 專案及 Slack workspace 權限、Console 中 Monitoring → Alerting → Edit notification channels → Slack → Add New、授權與頻道選擇、私人頻道邀請 `@Google Cloud Monitoring`、測試通知、只讀取得 channel 完整資源名稱，以及填入共用設定。顯示名稱使用 `frozen-runner-slack`；描述為「Frozen Runner 服務告警共用的 Slack 通知管道。」；說明 API 支援 description，但 Console 欄位是否存在須先確認，不提供不存在的操作步驟。取得名稱的指令必須先驗證 CLI 可用，且只顯示 `name,displayName,type`，不得輸出敏感 labels。
- [ ] 更新兩份既有 README：共用設定一次、Co-Signer 安裝配對啟用後執行每商戶 script；說明私人 IP 重建漂移、最小防火牆、調整 endpoint 的人工流程、五分鐘檢查和五分鐘持續條件不保證五分鐘內通知、Slack 授權與錯誤排查。描述停用或故障測試應經明確核准，不能擅自停止正式 Co-Signer。
- [ ] 執行：

```bash
for f in 03_co-signer/scripts/*.sh 03_co-signer/scripts/lib/*.sh 03_co-signer/tests/*.sh; do bash -n "$f" || exit 1; done
bash 03_co-signer/tests/monitoring-tests.sh
bash 03_co-signer/tests/monitoring-firewall.sh
bash 03_co-signer/tests/monitoring-api.sh
bash 03_co-signer/tests/monitoring-payloads.sh
bash 01_share-resources/tests/monitoring-apis.sh
bash 03_co-signer/tests/scripts.sh
git diff --check
git status --short
```

- [ ] 如既有測試依賴不存在的商戶設定或本機授權，記錄實際輸出及原因，不得宣稱全數通過；分別審查任務前後含未追蹤檔案的狀態，不碰觸既有 `x/` 或 main-app 變更。
- [ ] 完成整體規格與品質審查。正式資源驗證須另獲授權：先確認 `/check` 可由私人檢查連通，再以安全且已核准方式模擬故障，觀察兩個來源持續失敗、Slack 開啟通知及恢復後檢查正常。不假設測試通知等同完整告警驗證。
