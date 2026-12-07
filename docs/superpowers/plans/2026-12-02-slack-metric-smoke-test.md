# `07` Slack 指標告警實作計畫

> **代理執行方式：** 使用 `subagent-driven-development`，依核准的規格實作及審查。

**目標：** 讓 `07` 使用已驗證的內建指標告警，不再寫入測試日誌。

**架構：** `07` 保留互動與清理；時間序列唯讀查詢使用現有 Monitoring API 輔助程式。同步更新執行者角色及操作手冊。

**技術：** Bash、`jq`、Python 3 標準函式庫、`gcloud`、Monitoring REST API。

## 共通限制

- 在 `main` 原地工作，保留所有既有變更與索引；不暫存、提交或建立 worktree。
- 不新增、修改或執行測試程式；只做語法及差異檢查、唯讀程式碼審查。不操作正式環境或讀取真實憑證。
- 只建立並清理本輪的單一臨時政策；不得補建其他資源、修改既有政策或覆寫設定。

### Task 1: 移植成功的流程

**檔案：** `01_share-resources/scripts/{07_test-slack-monitoring.sh,01_setup-exec-iam-account-role.sh,lib/monitoring-api.sh}`、`docs/monitoring/SlackMonitoring.md`；入口說明如有矛盾同步 `01_share-resources/README.md`。

- [ ] 在輔助程式加入 `monitoring_api_slack_metric_preflight PROJECT`；回傳 `0` 表示有正值，`45` 表示查成功但無正值，`43` 表示無權限，其餘非零表示失敗。只打固定 Monitoring REST 入口，使用與政策相同的指標與資源條件，額外指定 `project` 篩選器鎖定資料專案。以 UTC 組最近 20 分鐘區間，安全編碼參數、處理 `nextPageToken`、檢查 `int64Value`，回傳狀態但不輸出序列資料。將 `x-goog-user-project` 的目標專案支援設為請求的選用參數，避免改變其他呼叫行為。

  ```text
  metric.type="logging.googleapis.com/log_entry_count" AND resource.type="cloudsql_database" AND resource.label.project_id="PROJECT"
  GET /v3/projects/PROJECT/timeSeries?filter=…&interval.startTime=…&interval.endTime=…&view=FULL
  ```

- [ ] 在 `07` 核對管道後先查指標，再向操作者確認建立。保留唯一名稱、政策完整 ID 檢查和 EXIT 清理；移除 `send` 與 `gcloud logging write`。為 `gcloud` 查詢、建立與刪除指定 `--project`、`--billing-project`。政策使用下列條件，通知註明不代表服務故障；只接受精確 `received` 才能在清理成功後回報通過。

  ```json
  {"aggregations":[{"alignmentPeriod":"300s","perSeriesAligner":"ALIGN_SUM"}],"comparison":"COMPARISON_GT","thresholdValue":0,"duration":"60s","evaluationMissingData":"EVALUATION_MISSING_DATA_NO_OP","trigger":{"count":1}}
  ```

  `notificationChannels` 只放核對過的管道；`alertStrategy` 為 `{"notificationPrompts":["OPENED"],"autoClose":"1800s"}`。

- [ ] 共用角色加入 `monitoring.timeSeries.list`；比對所有共用入口後移除只供舊流程使用的 `logging.notificationRules.create`、`logging.notificationRules.delete`、`logging.logEntries.create`。手冊改寫成指標預檢、建立、等收件、清理，說明無資料不建立與必需權限；不變更 IAM。
- [ ] 執行 `bash -n`（逐一針對本輪編輯的 Shell）、`git diff --check`。以任務前後快照審查上述檔案、確認索引不變；子代理審查規格、品質與整體影響。
