# 01～03 模組文件整理實作計畫

> 使用 `subagent-driven-development` 實作與審查；不暫存、不提交、不建立 worktree。

**目標：** 每個模組只留操作 README；設定細節與補充文件集中在 `docs/`。

**架構：** 各 README 列出本模組所有頂層腳本的用途，並依情境提供執行順序。共用通知、既有函式人工發布、商戶配對及 Console 操作等詳細手冊集中在 `docs/`，不改現有部署契約。

**技術：** Markdown、Bash 語法檢查與本機連結檢查。

## 全域限制

- 只改 Infra 文件；不改腳本、測試、設定、歷史紀錄的原始作業敘述或同級專案。當前有效連結若引用移動文件須修正；歷史文件保留原作業內容，若有實際可點擊的連結則修正連結目的地。
- 保留現有工作區內容、索引和 `x/`；不執行文件中的佈建命令、不查正式雲端、不讀機密。

### Task 1: 集中詳細手冊並整理三份 README

- [ ] 保存目前文件快照（含未追蹤檔案）；搬移 Slack／Telegram 手冊到 `docs/monitoring/`（沿用原檔名），商戶／Safeheron Console 手冊到 `docs/co-signer/`（沿用原檔名），保留所有有用既有內容。更新相對連結，含根 README 如有引用。
- [ ] 重整 `01_share-resources/README.md`、`02_main-app/README.md`、`03_co-signer/README.md`：對照各自 `scripts/*.sh` 逐一列出精確檔名與作用；`00_env.sh` 標明載入用、不單獨執行。共用模組區分網路資源、首次通知與既有轉送更新；主服務依現有依賴分建置、部署、驗證、監控；商戶依共用資源、個別商戶、配對後監控；清理、SSH、替代部署與遷移指令只出現在適用情境，不混成一鍵命令。README 保留設定檔路徑、必要變數及執行關卡，詳細 Console／IAM／Bot／人工發布步驟連至集中手冊。若既有 README 有獨有重要說明不適合留在操作指南，搬至 `docs/` 對應主題並連回。
- [ ] 逐一驗證 `find <module> -name '*.md'` 只回傳 README；每支 `scripts/*.sh` 出現在自己的 README；檢查本地 Markdown 路徑與錨點、新舊引用、Bash 片段語法及 `git diff --check`。保存任務前後快照差異與驗證報告，交規格及品質審查。
