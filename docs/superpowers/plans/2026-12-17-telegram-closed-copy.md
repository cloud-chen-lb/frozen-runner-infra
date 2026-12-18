# Telegram 關閉文案實作計畫

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Main App 告警關閉時，Telegram 第一行改成綠色勾勾與恢復正常存取。

**Architecture：** 只改共用 `cloud-run-functions/telegram-notifier/notifier.js` 的關閉摘要。兩個環境的測試都鎖定同一句。不改訊息組裝、Slack 或部署流程。

**Tech Stack：** Node.js、`node:test`。

## 全域限制

- 依 [已確認規格](../specs/2026-12-17-telegram-closed-copy-design.md)。
- Main App 且 `closed` 時，摘要必須逐字是 `✅ Frozen Runner｜主應用程式恢復正常存取（health check 成功）`。不用 `ℹ️`。
- 先判斷關閉，再判斷提醒。`closed` 且 `renotify === true` 仍用關閉文案。
- Main App 首次告警仍是「無法正常存取（health check 失敗）」。提醒仍是「事件仍開啟」。商戶關閉仍略過，商戶提醒仍用原摘要。
- 不改 Slack、連結驗證、備援原因、回應狀態、診斷日誌、告警政策或部署腳本。不在 notifier 內查健康指標。
- 不提交、不部署、不建立 worktree、不執行雲端指令。

---

### Task 1: 更換 Main App 關閉摘要

**Files:**
- Modify: `cloud-run-functions/telegram-notifier/notifier.js:83`
- Modify: `04_monitor/tests/telegram-push.test.cjs:32-38`
- Modify: `beta/04_monitor/tests/telegram-push.test.cjs:115-121`
- Modify: `docs/superpowers/plans/2026-12-17-production-main-app-monitoring.md`（只加取代註記）
- Test: `04_monitor/tests/telegram-push.test.cjs`、`beta/04_monitor/tests/telegram-push.test.cjs`

**Interfaces:**
- Consumes: `createNotifier({ projectId, projectName, mainAppPolicyName, chatId, token, fetchImpl, log })`。不要讀 `betaMonitoring`。
- Produces: Main App `closed` 的 `text` 第一行是下面的 `closedTitle`。後續沒有其他任務。

- [x] **Step 1: 先改會失敗的斷言**

兩份測試都把關閉斷言改成比對完整第一行。提醒、首次告警與商戶斷言不要改。

```javascript
const closedTitle = '✅ Frozen Runner｜主應用程式恢復正常存取（health check 成功）';
assert.equal((await deliver(options.mainAppPolicyName, { state: 'closed', renotify: true, url: consoleUrl })).text.split('\n')[0], closedTitle);
assert.equal((await deliver(options.mainAppPolicyName, { state: 'closed' }, { betaMonitoring: false })).text.split('\n')[0], closedTitle);
```

`04_monitor/tests/telegram-push.test.cjs` 的測試名稱維持 `主應用事件關閉與提醒文案`。`beta/04_monitor/tests/telegram-push.test.cjs` 維持 `beta 主應用事件關閉與提醒文案`。各自檔案裡的 `事件仍開啟` 與 `無法正常存取` 斷言留在同一個測試函式。

- [x] **Step 2: 確認舊文案會失敗**

Run: `node --test 04_monitor/tests/telegram-push.test.cjs beta/04_monitor/tests/telegram-push.test.cjs`

Expected: 關閉文案斷言失敗，因為第一行仍是 `ℹ️ Frozen Runner｜主應用程式事件已關閉`。

- [x] **Step 3: 只換關閉摘要**

在 `cloud-run-functions/telegram-notifier/notifier.js` 把這一行：

```javascript
if (incident.state === 'closed') summary = 'ℹ️ Frozen Runner｜主應用程式事件已關閉';
```

改成：

```javascript
if (incident.state === 'closed') summary = '✅ Frozen Runner｜主應用程式恢復正常存取（health check 成功）';
```

不要改下一行的提醒文案，也不要改 `buildTelegramMessage`。

- [x] **Step 4: 確認測試通過**

Run: `node --test 04_monitor/tests/telegram-push.test.cjs beta/04_monitor/tests/telegram-push.test.cjs`

Expected: 全部通過，0 fail。

- [x] **Step 5: 標記舊計畫已被取代**

在 `docs/superpowers/plans/2026-12-17-production-main-app-monitoring.md` 開頭的取代註記後加一句：Main App 關閉文案改以 [Telegram 關閉文案計畫](2026-12-17-telegram-closed-copy.md) 為準，不要再把摘要改回「事件已關閉」。

不提交。
