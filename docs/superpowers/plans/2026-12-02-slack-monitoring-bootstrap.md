# Slack 通知管道腳本實作計畫

> 使用 `subagent-driven-development`；以 `test-driven-development` 先驗證失敗再實作。

**目標：** 比照 Telegram `05`，首次建立原生 Slack 告警管道時使用 `06`，不重填 GCP 專案 ID。

**架構：** 由 `00_env.sh` 載入共用設定，透過 `gcloud` 查詢並建立原生 `slack` 管道。只首次建立，不修改既有管道、設定或政策。

**技術：** Bash、`gcloud beta`、`jq`、離線替身測試。

## 全域限制

- 在既有 `main` 原地工作；不暫存、提交、推送或部署，不讀取實際憑證。保留既有變更及 `x/`。
- Telegram、Main App 及 Co-Signer 的腳本和政策不變。只有資格確認及收件驗證通過後，由操作者回填 `MONITORING_SLACK_CHANNEL`。

### Task 1: 新增首次 Slack 佈建入口及手冊

- [ ] 先新增 `01_share-resources/tests/slack-setup.sh`，使用合成 env、假 `gcloud` 與控制終端執行 `06`。確認缺少腳本時測試會失敗。涵蓋成功、非互動、拒絕、已有配置、同名或同頻道、查詢失敗／無效、錯誤建立結果；確認只有成功情境外實際要求建立的案例才有人確認及輸入合成 Token，Token 不進參數、環境或輸出。
- [ ] 新增 `01_share-resources/scripts/06_setup-slack-monitoring.sh`，無參數。`00_env.sh` 載入 `GOOGLE_PROJECT_ID`、`PROJECT_NAME`、新增的 `MONITORING_SLACK_CHANNEL_NAME`；顯示名稱用 `${PROJECT_NAME}-slack`。唯讀檢查後才提示確認、隱藏讀入 `xoxb-` Token。將 `type: slack`、`labels.auth_token` 與 `labels.channel_name` 經 stdin 傳入 `gcloud beta monitoring channels create --channel-content-from-file=-`。禁止記錄敏感回應；只接受屬於固定目標專案的完整數字 ID 資源名稱（若使用專案編號，須查證該編號屬於同一專案）。失敗不重試或改寫。
- [ ] 在 `01_share-resources/scripts/env/env.sh` 新增空白的非機密頻道名稱設定。更新 `01_share-resources/README.md` 和 `docs/monitoring/SlackMonitoring.md`，以 `06` 取代手動 `gcloud` 建立；保留測試後回填及首次部署不遷移。若手冊備用日誌測試仍用手動指令，標明只在無 Console 測試按鈕時由授權人員執行，不混入腳本佈建。
- [ ] 重跑替身與既有共用監控測試、Bash 語法及本地連結檢查，保存含新檔的任務前後差異，完成規格與品質及整體審查。
