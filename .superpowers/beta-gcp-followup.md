# Beta GCP 規範調整

- [x] 盤點現況、新版 `gcp-infra`、Python 相依與健康檢查落點。
- [x] 評估視覺輔助：本次為腳本及資源範圍決策，不需要。
- [x] 確認標記值唯一來源為 `beta/global-env/env.sh` 的 `PROJECT_NAME`；腳本與 Cloud Build 不得另寫死或設預設值。
- [x] 確認 Main App 與 Co-Signer 都要有 Cloud Monitoring 持續檢查及告警，不能只做部署驗收。
- [x] Main App 的負載平衡與入口由另一位負責人接手；本次不建立或修改負載平衡、網域、DNS、憑證或 `run.app` 設定。
- [x] Main App 監控入口設於 `beta/global-env/env.sh`，由操作人員填入交接後核准、Cloud Monitoring 可達的 HTTPS 基底網址；腳本固定檢查 `/api/health`。空值時不建立 Main App 監控或告警，保留 Cloud Run 啟動探測並標示待交接。Co-Signer 私網檢查與告警不依賴此交接。
- [x] Beta 專用 Slack 與 Telegram 管道由 Main App、Co-Signer 共用，不使用正式站通知目的地。
- [x] 支援正式 Resource Manager Tag 的 Beta 新資源強制綁定；只對官方不支援且流程必要的資源逐項列出例外。Cloud Router 本體支援正式 Tag，Cloud NAT 設定不在支援清單。
- [x] `PROJECT_NAME` 必須在任何建立流程開始前由 `beta/global-env/env.sh` 載入並驗證；不得靠寫死的資源名稱繞過。Tag 的 GCP 查驗也要在寫入前完成，查不到或不能驗證即停，不等資源建完才處理。
- [x] 提出設計並取得確認：「按照正式站流程做減法」是最高優先要求。
- [x] 撰寫 `docs/superpowers/specs/2026-12-03-beta-production-first-design.md`，不暫存或提交。
- [x] 自審設計規格：比對核准差異、驗收及授權邊界，檢查相對連結與空白。
- [x] 取得使用者對設計規格的確認。
- [x] 載入 `writing-plans`，擬定 `docs/superpowers/plans/2026-12-03-beta-production-first.md`。
