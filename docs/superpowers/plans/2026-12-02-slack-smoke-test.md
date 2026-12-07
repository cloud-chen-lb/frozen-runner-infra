# Slack 告警驗證與 env 註解實作計畫

> 使用 `subagent-driven-development`，新增入口先做離線紅燈／綠燈驗證。

**目標：** 不用 Console 就能驗證 Cloud Monitoring 到 Slack；所有這次新增的 env 設定值都有用途及影響說明。

**架構：** `07_test-slack-monitoring.sh` 讀共用設定及既有 Slack 管道，經人工授權後建立只匹配本次測試日誌的暫時政策，寫入一筆測試日誌，等待操作者確認收件並清理該政策。Env 賦值保持不變。

**技術：** Bash、`jq`、`gcloud monitoring policies`、`gcloud logging write`、離線替身。

## 全域限制

- 保留現有 main 工作區、索引、未追蹤檔案；不提交、部署、讀取真實 env 機密或操作 GCP／Slack。
- 不改動既有管道、正式政策、Telegram 或服務健康檢查；不取用 Bot Token。測試不算兩種服務的端到端驗收。

### Task 1: CLI 驗證入口、操作文件與設定註解

- [ ] 新增 `01_share-resources/tests/slack-smoke-test.sh`，合成設定＋假 gcloud；先驗證缺少入口時紅燈。測試唯一可用管道、找不到／歧義／查詢失敗、拒絕授權、建立失敗或回傳非本專案的 ID、日誌寫入失敗及查核清理失敗。成功須證明同一測試 ID 用於政策與日誌、只綁 Slack，刪除只用已核對的政策 ID。
- [ ] 新增無參數的 `01_share-resources/scripts/07_test-slack-monitoring.sh`；用 `00_env.sh` 取得目標，用清單欄位投影依 `MONITORING_SLACK_CHANNEL_NAME` 與 `${PROJECT_NAME}-slack` 唯一找出已啟用管道。若已填 `MONITORING_SLACK_CHANNEL` 則一致性檢查；同專案編號必須唯讀核對。確認之前不得寫入，使用 `gcloud monitoring policies create --policy-from-file`、`gcloud logging write`、`gcloud monitoring policies delete`。每次用唯一不敏感識別碼、專用 log 與精確 `textPayload`，`OR`、單一 `conditionMatchedLog`、300 秒頻率限制、`OPENED`、1800 秒自動關閉。只建立一次；失敗或中斷時盡力清理可信 ID，未知 ID 不猜測刪除，提供唯一政策名稱供核查。只有操作者明確確認收件且清理成功才輸出通過。
- [ ] `01_share-resources/README.md` 列出並引用 `07`，`docs/monitoring/SlackMonitoring.md` 改以 CLI 為主，說明需有讀管道與專案、建立與刪除告警政策（含 LogMatch 相關權限）、寫入日誌、日誌 sink 須路由到 bucket，收件後手動回填，政策清理及測試日誌保留。`06` 不重跑。
- [ ] 盤點 `git diff HEAD` 中 env 新增賦值，逐一加繁中註解：填寫格式與時機、哪些入口消費、留空／改值影響、非機密界線。保留所有原值；新變數之外不改舊設定行為。產生遮蔽快照、驗證並做規格／品質與整體審查。
