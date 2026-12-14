# Beta 監控更新腳本 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 讓維運人員用 `16` 取得 Beta 告警政策 ID、用 `17` 更新 Slack 告警說明，或單獨用 `18` 更新 Telegram notifier。

**Architecture:** `16` 使用現有分頁查詢函式，只有唯一符合時輸出 ID。`17` 不代為查找目標，只讀取指定政策並用固定欄位遮罩更新說明。`18` 沿用現有部署與切流量流程；README 分別說明兩條路徑。

**Tech Stack:** Bash、`jq`、Node.js 22、`gcloud`、`curl`、Cloud Monitoring v3、Cloud Run。

## 全域限制

- 規格：[2026-12-14-beta-monitoring-update-scripts-design.md](../specs/2026-12-14-beta-monitoring-update-scripts-design.md)。只改 Beta；使用 Beta 設定與既有權限，不接受專案覆寫。
- 不改條件、門檻、收件人、通知管道、只通知開啟事件的行為或 IAM；不建立轉送服務，不稽核、不自動擴權或回滾。
- 保留工作區與暫存區既有變更。任務前後按範圍比較快照（含未追蹤的 `16` 與測試），不可只看提交差異。未明確授權不建立 worktree、不暫存、不提交。
- 僅執行離線測試，不操作 GCP，不宣稱實際收件成功。腳本及測試沿用 Bash 3.2 可用語法。

---

## 檔案分工

| 路徑 | 職責 |
| --- | --- |
| `beta/04_monitor/scripts/16_get-alert-policy-id.sh` | 唯讀查詢、精確名稱比對、輸出單一 ID |
| `beta/04_monitor/scripts/17_update-slack-alert-documentation.sh` | 讀取及局部更新一筆政策的說明 |
| `beta/04_monitor/tests/alert-documentation.sh` | 以模擬 `curl`／`gcloud` 測試 `16`、`17` 與 API 請求 |
| `beta/04_monitor/scripts/18_update-telegram-notifier.sh` | 現有 Telegram 更新腳本改名 |
| `beta/04_monitor/tests/telegram-notifier-update.sh` | 更新入口引用，保留現有行為測試 |
| `beta/04_monitor/README.md` | 更新腳本一覽及 Beta 日常操作說明 |

### 任務 1：查政策 ID 與更新 Slack 政策說明

**介面：** `16_get-alert-policy-id.sh main-app` 或 `co-signer <商戶代號>`；標準輸出只包含唯一政策 ID。`17_update-slack-alert-documentation.sh <政策 ID> main-app` 或 `<政策 ID> co-signer <商戶代號>`。沿用 `monitoring_api_list <project> alertPolicies`、`monitoring_api_policy GET <project> <id>` 與 `_monitoring_api_send PATCH <url> <payload> '' private`；不改既有程式庫介面。

- [ ] **建立離線測試。** 如 `tests/attach-alert.sh`，將實際 `00_env.sh`、`lib/monitoring-api.sh`、新版入口與 `functions/telegram-notifier/notifier.js` 複製到暫存的目錄結構（入口存在才複製，測試明確檢查缺少入口）。環境檔只放固定假值 `GOOGLE_PROJECT_ID=test-project`、`PROJECT_NAME=sample`、`MONITORING_MAIN_APP_POLICY_NAME=main-policy`。假 `gcloud` 只接受 `auth print-access-token` 並回傳 `dummy-token`；假 `curl` 讀掉標頭，不印權杖，以 URL 和動詞分派測試檔。在 PATCH 時用 `cat <&3 >"$PAYLOAD"` 擷取內容；記錄方法與 URL，未設置的請求以非零結束。每個案例前清空記錄與結果。用下列具體斷言建立案例：

  ```bash
  [[ "$(bash "$lookup" main-app)" == 101 ]]
  [[ "$(bash "$lookup" co-signer echox)" == 202 ]]
  if bash "$lookup" main-app >"$out" 2>"$err"; then exit 1; fi
  [[ ! -s "$out" && -s "$err" ]]
  ! grep -q 'PATCH' "$log"
  bash "$update" 101 main-app
  grep -Fq 'PATCH https://monitoring.googleapis.com/v3/projects/test-project/alertPolicies/101?updateMask=documentation.content' "$log"
  jq -e --arg summary "$main_summary" --arg old "$old_content" '
    keys == ["documentation","name"] and .name == "projects/test-project/alertPolicies/101"
    and (.documentation | keys == ["content"] and .content == ($summary + "\n\n" + $old))
  ' "$PAYLOAD"
  ```

  查詢用 `main-policy` 對應 `101`、`sample-echox-cosigner-health-failure` 對應 `202`，另放 `main-policy-copy`。第一頁有近似名稱與 `nextPageToken="second"`；第二頁放正確名稱。失敗案例分別使用空結果、跨頁重複、第二頁 HTTP 403；都不得輸出 ID 或送 PATCH。更新案例：GET 回傳含 `subject`、`links`、`mimeType`、條件與管道的政策，原文用 `$'既有排查\n\n'`，以精確 JSON 等式檢查保留尾端換行。Main App 摘要含 `Frozen Runner｜主應用程式健康檢查未通過`；使用 `co-signer other-merchant` 的缺少說明案例，檢查摘要含 `商戶 other-merchant｜交易簽署服務健康檢查未通過`，URL 遮罩為 `documentation.content,documentation.mime_type`、JSON `mimeType` 為 `text/markdown`。把第一次 PATCH 的內容做成下一次 GET 的說明，確認相同摘要下沒有 PATCH。GET 404 或 403 應失敗且無 PATCH；PATCH 403 應失敗，紀錄中只有一次 GET 和一次 PATCH。

- [ ] **確認紅燈。** 執行 `bash beta/04_monitor/tests/alert-documentation.sh`；預期因缺少 `16_get-alert-policy-id.sh` 或 `17_update-slack-alert-documentation.sh` 失敗，不得接觸雲端。

- [ ] **實作 `16`。** 在與現有入口相同的 Bash 開頭停用追蹤、設 `set -euo pipefail`、以 `BASH_SOURCE` 定位 `SCRIPT_DIR`，載入 `00_env.sh`、`lib/monitoring-api.sh`。以 `case` 接受一個 `main-app` 或兩個引數 `co-signer <商戶代號>`，商戶可用 `^[a-z][a-z0-9-]*$`；其他用法對 stderr 印出並以 2 結束。查詢核心如下：

  ```bash
  case "$1" in
    main-app) display="$MONITORING_MAIN_APP_POLICY_NAME" ;;
    co-signer) display="${PROJECT_NAME}-${2}-cosigner-health-failure" ;;
  esac
  if ! policies="$(monitoring_api_list "$GOOGLE_PROJECT_ID" alertPolicies)"; then
    printf 'Beta 政策查詢失敗。\n' >&2
    exit 1
  fi
  matches="$(jq -c --arg display "$display" '[.[] | select(.displayName == $display)]' <<<"$policies")"
  case "$(jq 'length' <<<"$matches")" in
    0) printf '找不到政策：%s\n' "$display" >&2; exit 1 ;;
    1) ;;
    *) printf '有多筆同名政策：%s\n' "$display" >&2; exit 1 ;;
  esac
  jq -er '.[0].name | capture("^projects/[^/]+/alertPolicies/(?<id>[0-9]+)$").id' <<<"$matches"
  ```

  使用既有 API 分頁，不在查詢結果印出任何其他政策欄位。若取得的資源名稱無法解析，報錯且不產生 ID。

- [ ] **實作 `17`。** 使用相同 Bash 開頭、設定與函式庫。要求數字 ID 並驗證參數為 `<ID> main-app` 或 `<ID> co-signer <商戶代號>`；不接受 URL 或專案參數。以下核心使用 `id="$1"`、`target="$2"`、`merchant="${3:-}"`、`project="$GOOGLE_PROJECT_ID"`：

  ```bash
  if policy="$(monitoring_api_policy GET "$project" "$id")"; then :; else
    case "$?" in
      44) printf '找不到指定的 Beta 政策：%s\n' "$id" >&2 ;;
      43) printf '缺少讀取 Beta 政策的權限：%s\n' "$id" >&2 ;;
      *) printf '無法讀取 Beta 政策：%s\n' "$id" >&2 ;;
    esac
    exit 1
  fi
  summary="$(node -e '
    const { formatAlertSummary } = require(process.argv[1]);
    console.log(formatAlertSummary({isMainApp: process.argv[2] === "main-app", merchant: process.argv[3]}).replace("\n", "\n\n"));
  ' "$SCRIPT_DIR/../functions/telegram-notifier/notifier.js" "$target" "$merchant")"
  name="projects/${project}/alertPolicies/${id}"
  change="$(jq -ce --arg name "$name" --arg summary "$summary" '
    (.documentation.content // "") as $old
    | if $old == $summary or ($old | startswith($summary + "\n\n")) then {}
      else {
        mask: (if .documentation == null then "documentation.content,documentation.mime_type" else "documentation.content" end),
        body: {name: $name, documentation:
          ({content: ($summary + (if $old == "" then "" else "\n\n" + $old end))}
          + (if .documentation == null then {mimeType: "text/markdown"} else {} end))}
      } end
  ' <<<"$policy")"
  if [[ "$change" == '{}' ]]; then
    printf '政策 %s 已有相同摘要，未更新。\n' "$id"
    exit 0
  fi
  mask="$(jq -r '.mask' <<<"$change")"
  payload="$(jq -c '.body' <<<"$change")"
  if _monitoring_api_send PATCH "https://monitoring.googleapis.com/v3/${name}?updateMask=${mask}" "$payload" '' private >/dev/null; then
    printf '已更新 Beta 政策 %s 的告警說明。\n' "$id"
  else
    case "$?" in
      43) printf '缺少更新 Beta 政策的權限：%s\n' "$id" >&2 ;;
      *) printf '未能確認政策 %s 的更新結果；先查政策說明，不要直接重跑。\n' "$id" >&2 ;;
    esac
    exit 1
  fi
  ```

  `jq` 直接合併 JSON 中的原文，不先轉成 Bash 變數，以保留尾端換行。依[官方 API](https://cloud.google.com/monitoring/api/ref_v3/rest/v3/projects.alertPolicies/patch)的子欄位遮罩寫入，不做後續查詢或政策比對。

- [ ] **驗證與審查。** 設定兩個入口的執行權限，以 `bash -n` 分別檢查入口及測試，再執行 `bash beta/04_monitor/tests/alert-documentation.sh` 和 `node --test beta/04_monitor/tests/telegram-push.test.cjs`。檢查任務前後快照、請求遮罩與錯誤範圍，不提交。

### 任務 2：Telegram 入口改名與操作文件

**介面：** 原入口搬到 `beta/04_monitor/scripts/18_update-telegram-notifier.sh`，仍不接收參數。README 使用三支腳本的完整路徑，不宣稱三支都必須執行。

- [ ] **先改測試引用並確認紅燈。** 把 `tests/telegram-notifier-update.sh` 複製與執行入口的兩處檔名換成 `18_update-telegram-notifier.sh`，執行 `bash beta/04_monitor/tests/telegram-notifier-update.sh`，預期只因新入口不存在失敗。
- [ ] **移動原腳本。** 用 `mv beta/04_monitor/scripts/16_update-telegram-notifier.sh beta/04_monitor/scripts/18_update-telegram-notifier.sh` 保留檔案權限。只替換用法訊息 `Usage: 18_update-telegram-notifier.sh`；其餘內容以任務前快照比對，建置、`--no-traffic`、指定 revision 的 100% 切換均不得變動。
- [ ] **更新 README。** 在腳本一覽加入 `16_get-alert-policy-id.sh`（只查詢）、`17_update-slack-alert-documentation.sh`（只更新政策說明）、`18_update-telegram-notifier.sh`（建置、部署、切流量）；開頭說明 `16`–`18` 不屬於首次佈建。將「更新監控」依[規格的操作步驟](../specs/2026-12-14-beta-monitoring-update-scripts-design.md#readme-要提供的操作步驟)改成 Slack 與 Telegram 兩節：保留五條完整範例、`POLICY_ID` 如何替換、商戶用同一代號、既有權限、成功與失敗時的下一步、可略過哪些腳本。移除原本 `node -e` 與 Console 貼文的日常流程。保留現有 Telegram 回復命令，將指向原 Telegram 腳本的舊 `16` 引用改為 `18`；不可更動 `01`–`15` 或 `99` 的佈建、撤權職責。
- [ ] **驗證與審查。** 執行 `bash -n beta/04_monitor/scripts/18_update-telegram-notifier.sh`、`bash beta/04_monitor/tests/telegram-notifier-update.sh`、`bash beta/04_monitor/tests/alert-documentation.sh` 與 `git diff --check -- beta/04_monitor`。以 `rg -n '16_update-telegram-notifier|17_update-telegram-notifier|16_update-slack-alert-documentation' beta/04_monitor` 查舊路徑，預期無符合（歷史計畫及規格不改）。檢查新增腳本與測試的異動、依規格比對 README，進行整體審查，不提交。
