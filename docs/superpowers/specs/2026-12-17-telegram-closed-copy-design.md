# Telegram 關閉文案設計

## 範圍

只改共用 `cloud-run-functions/telegram-notifier/` 在 Main App 告警關閉時送出的 Telegram 摘要。正式站與 beta 共用這支程式，部署後兩邊都用同一句。本次只寫規格；不部署、不提交。

這份決定取代 [正式站監測設計](2026-12-17-production-main-app-monitoring-design.md) 與 [beta 事件通知設計](2026-12-17-beta-monitoring-incident-notifications-design.md) 中「關閉通知顯示事件已關閉、不宣稱服務已恢復」的句子。其餘行為不變。

## 文案

Main App 且事件狀態為 `closed` 時，Telegram 摘要的第一行必須是：

```text
✅ Frozen Runner｜主應用程式恢復正常存取（health check 成功）
```

開頭使用綠色勾勾 `✅`，不用 `ℹ️`。先判斷關閉，再判斷提醒。即使同一則事件帶有 `renotify`，關閉仍用這句。

## 不變

- Slack 繼續由 Cloud Monitoring 原生發送，不新增依狀態切換的 Slack 文案。
- Main App 首次告警仍用「無法正常存取（health check 失敗）」。每 30 分鐘提醒仍顯示「事件仍開啟」。
- 商戶關閉仍略過，商戶提醒仍用原摘要。
- 不改連結驗證、備援原因、回應狀態、診斷日誌或告警政策。
- 不在 notifier 內查健康指標。這句只描述 Cloud Monitoring 送來的關閉事件，不另做恢復證明。
