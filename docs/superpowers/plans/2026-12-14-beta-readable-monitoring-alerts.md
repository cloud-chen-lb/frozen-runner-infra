# Beta 健康告警白話摘要與事件連結 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 讓客服及工程從 Beta 的 Telegram 與 Slack 告警一眼辨識異常，並在任一管道點開同一筆 GCP 事件。

**Architecture:** 保留 Beta Pub/Sub → Cloud Run → Telegram 及 Cloud Monitoring → Slack。Telegram 驗證 `incident.url` 後才提供連結；Slack 只在既有政策說明加上同一份摘要，使用原生事件入口。

**Tech Stack:** Node.js 22、`node:test`、Cloud Monitoring、Cloud Run、Cloud Build、Telegram Bot API、原生 Slack 通知。

## Global Constraints

- 本次只處理 Beta 的 Main App 與商戶 Co-Signer 健康檢查通知。
- 正式站的程式、設定及 GCP 資源不在本次範圍，留待另案處理。
- 只改通知文案與連結；不改檢查條件、門檻、收件群組、權限或現行僅通知開啟事件的行為，不新增轉送服務。
- Beta 一律用 `【測試環境】`，只處理既有 Beta 專案設定所接受的事件，不從可變的告警內容猜測環境。
- 未設定時兩邊都用「商戶 {代號}」。Main App 使用固定顯示名稱，不帶商戶。
- 下一行固定為「這是測試環境告警，不代表正式服務異常。」
- Telegram 不附客戶通報指引。主要連結標示「查看 GCP 事件（工程排查）」。通知不轉貼原始事件資料、內部錯誤或客戶資訊。
- 不以政策連結代替事件連結；變更通知路徑需另案核准。
- 依 [已確認設計](../specs/2026-12-14-readable-monitoring-alerts-design.md) 驗收。未經開發者明確要求，不建立 worktree、不提交；實作時先記錄分支與檔案前後快照，包含未追蹤檔案。這份計畫不構成 live GCP 操作授權。

## 檔案分工

| 檔案 | 責任 |
| --- | --- |
| `beta/04_monitor/functions/telegram-notifier/notifier.js` | 共用摘要、Telegram 事件連結驗證與呈現。摘要可由操作端離線重用，無新增相依套件。 |
| `beta/04_monitor/tests/telegram-push.test.cjs` | 兩種服務、商戶名稱備援、事件網址、回應與過濾回歸測試。 |
| `beta/04_monitor/README.md` | Slack 政策說明產生、僅更新映像的 Beta 部署，以及實際雙管道驗收與復原。 |

---

### Task 1: 讓 Beta Telegram 摘要可讀並附事件連結

**Files:**
- Modify: `beta/04_monitor/functions/telegram-notifier/notifier.js:1-35`
- Test: `beta/04_monitor/tests/telegram-push.test.cjs:6-36,69-99`

**Interfaces:**
- Consumes: 既有 `createNotifier({ projectId, projectName, mainAppPolicyName, chatId, token, fetchImpl })` 與 Cloud Monitoring `incident` 欄位。
- Produces: `formatAlertSummary({ isMainApp: boolean, merchant?: string }): string`；保留 `createNotifier` 介面和 HTTP 回應。Task 2 直接使用同一個 formatter 產生政策文案。

- [ ] **步驟 1：寫失敗測試。** 以以下區塊替換現有前兩個 HTTP push 測試；後續測試保留。部署進入點測試第 89 行的斷言改為 `assert.ok(sent[0].text.startsWith('⚠️ 【測試環境】Frozen Runner｜主應用程式健康檢查未通過\n'));`。既有「格式錯誤」測試的關閉事件改成 `push({ ...incident(options.mainAppPolicyName), state: 'closed' })`，確保除了狀態之外其餘欄位都有效。

```js
const notice = '這是測試環境告警，不代表正式服務異常。';
const mainTitle = '⚠️ 【測試環境】Frozen Runner｜主應用程式健康檢查未通過';
const linkLabel = '查看 GCP 事件（工程排查）';
const consoleUrl = 'https://console.cloud.google.com/monitoring/alerting/incidents/0.og6tx4av51yf?project=beta-project';

async function deliver(policy, fields) {
  const sent = [];
  const handler = createNotifier({ ...options, fetchImpl: async (_url, init) => {
    sent.push(JSON.parse(init.body));
    return { ok: true, json: async () => ({ ok: true }) };
  } });
  const res = response();
  await handler({ body: push({ ...incident(policy), incident_id: '0.og6tx4av51yf', ...fields }) }, res);
  assert.equal(res.statusCode, 204);
  assert.equal(sent.length, 1);
  return sent[0];
}

for (const [policy, title] of [
  [options.mainAppPolicyName, mainTitle],
  ['beta-echox-cosigner-health-failure', '⚠️ 【測試環境】Echox｜交易簽署服務健康檢查未通過'],
  ['beta-other-merchant-cosigner-health-failure', '⚠️ 【測試環境】商戶 other-merchant｜交易簽署服務健康檢查未通過'],
]) {
  test(`HTTP push：${title}`, async () => {
    const prefix = `${title}\n${notice}\n\n`;
    assert.deepEqual(await deliver(policy, { url: consoleUrl, summary: 'private detail' }), {
      chat_id: options.chatId,
      text: `${prefix}${linkLabel}`,
      entities: [{ type: 'text_link', offset: prefix.length, length: linkLabel.length, url: consoleUrl }],
      link_preview_options: { is_disabled: true },
    });
  });
}

test('缺少或不符的網址只顯示安全事件編號', async () => {
  for (const url of [undefined, null, 'not-a-url',
    consoleUrl.replace('https:', 'http:'), consoleUrl.replace('.google.com', '.example.com'),
    consoleUrl.replace('.google.com', '.google.com:444'), consoleUrl.replace('https://', 'https://user@'),
    consoleUrl.replace('beta-project', 'other-project'), consoleUrl.replace('?project=beta-project', ''),
    `${consoleUrl}&project=other-project`, consoleUrl.replace('0.og6tx4av51yf', 'another-id'),
    consoleUrl.replace('/incidents/', '/policies/'),
  ]) {
    const sent = await deliver(options.mainAppPolicyName, { url });
    assert.equal(sent.text, `${mainTitle}\n${notice}\n\nGCP 事件連結未提供，請轉交工程：事件編號 0.og6tx4av51yf`);
    assert.equal(sent.entities, undefined);
  }
});

test('不轉貼不安全的事件編號或商戶欄位', async () => {
  const sent = await deliver('beta-https://external.example-cosigner-health-failure', {
    incident_id: '<unsafe>\nhttps://external.example', url: consoleUrl,
  });
  assert.equal(sent.text, `⚠️ 【測試環境】商戶｜交易簽署服務健康檢查未通過\n${notice}\n\nGCP 事件連結未提供，請轉交工程`);
  assert.equal(sent.entities, undefined);
});

test('備援不顯示看似網域的事件編號', async () => {
  for (const incident_id of ['external.example', '0.com']) {
    const sent = await deliver(options.mainAppPolicyName, { incident_id, url: undefined });
    assert.equal(sent.text, `${mainTitle}\n${notice}\n\nGCP 事件連結未提供，請轉交工程`);
    assert.equal(sent.entities, undefined);
  }
});
```

- [ ] **步驟 2：確認測試先紅。** 執行 `node --test beta/04_monitor/tests/telegram-push.test.cjs`。預期新案例因舊訊息仍是 `Main App`／`Co-Signer` 和事件編號而失敗；非目標事件及通知錯誤測試不應失敗。

- [ ] **步驟 3：實作最小變更。** 在 `createNotifier` 前加以下純函式。既有 Pub/Sub 解碼、專案、狀態、政策、必要 ID 過濾、HTTP 回應及 Telegram 重試行為不變。

```js
const merchantNames = { echox: 'Echox' };
const linkLabel = '查看 GCP 事件（工程排查）';

function formatAlertSummary({ isMainApp, merchant }) {
  const safeSlug = typeof merchant === 'string' && /^[a-z][a-z0-9-]*$/.test(merchant);
  const merchantLabel = safeSlug
    ? (Object.hasOwn(merchantNames, merchant) ? merchantNames[merchant] : `商戶 ${merchant}`)
    : '商戶';
  const title = isMainApp ? 'Frozen Runner｜主應用程式健康檢查未通過'
    : `${merchantLabel}｜交易簽署服務健康檢查未通過`;
  return `⚠️ 【測試環境】${title}\n這是測試環境告警，不代表正式服務異常。`;
}

function buildTelegramMessage({ chatId, summary, incident, projectId }) {
  const prefix = `${summary}\n\n`;
  const id = incident.incident_id;
  const safeId = typeof id === 'string' && /^(?:[A-Za-z0-9][A-Za-z0-9_-]{0,127}|0\.[a-z0-9]{1,126})$/.test(id);
  const pathname = `/monitoring/alerting/incidents/${id}`;
  if (safeId && typeof incident.url === 'string') {
    let candidate;
    try { candidate = new URL(incident.url); } catch { /* 無有效網址，使用備援文案。 */ }
    const projects = candidate?.searchParams.getAll('project');
    if (candidate?.origin === 'https://console.cloud.google.com' && candidate.pathname === pathname &&
        !candidate.username && !candidate.password && projects.length === 1 && projects[0] === projectId) {
      const url = `${candidate.origin}${candidate.pathname}?project=${encodeURIComponent(projectId)}`;
      return {
        chat_id: chatId,
        text: `${prefix}${linkLabel}`,
        entities: [{ type: 'text_link', offset: prefix.length, length: linkLabel.length, url }],
        link_preview_options: { is_disabled: true },
      };
    }
  }
  const fallback = safeId && (!id.includes('.') || /[0-9]/.test(id.slice(2)))
    ? `GCP 事件連結未提供，請轉交工程：事件編號 ${id}`
    : 'GCP 事件連結未提供，請轉交工程';
  return { chat_id: chatId, text: `${prefix}${fallback}` };
}
```

移除 `const label = ...`，改為 `const summary = formatAlertSummary({ isMainApp, merchant });`；將 POST 的 `body` 改為 `JSON.stringify(buildTelegramMessage({ chatId, summary, incident, projectId }))`。最後改成 `module.exports = { createNotifier, formatAlertSummary };`。不轉寄 URL 中其他查詢參數或片段；含點號的純文字備援中，`0.` 後必須含數字，以避免把 `0.com` 之類的字串送給 Telegram 自動轉成連結。該限制不影響已驗證的 GCP 連結。沿用 Telegram 的 UTF-16 文字位置，無須啟用 Markdown 或 HTML 轉譯。

- [ ] **步驟 4：確認測試轉綠。** 執行 `node --test 01_share-resources/tests/telegram-notifier.test.cjs beta/04_monitor/tests/telegram-push.test.cjs`。預期所有案例通過。以 `bash beta/04_monitor/tests/telegram-deploy.sh` 驗證既有白名單建置測試；沒有新增檔案到映像，不變更白名單。
- [ ] **步驟 5：檢查變更範圍。** 確認只有上述兩支 Beta 檔案，既有 `index.js`、共用及正式站路徑未變動。記錄測試輸出並進行規格與品質審查；僅在收到明確提交指示時才提交本任務檔案。

### Task 2: 定義 Slack 政策說明與離線驗收方式

**Files:**
- Modify: `beta/04_monitor/README.md`，新增「既有 Beta 健康告警：更新文案與驗收」，保留首次佈建步驟。

**Interfaces:**
- Consumes: Task 1 的 `formatAlertSummary({ isMainApp, merchant })`；既有政策 `documentation.content`、`mimeType`、`subject`、`links` 與原生 Slack 通知。
- Produces: 可貼到既有政策說明的 Markdown 前綴，及 Task 3 的操作手冊。沒有新的 Slack 轉送或政策佈建腳本。

- [ ] **步驟 1：在 README 寫入以下操作範例。** 操作人員從儲存庫根目錄用 Node.js 22 離線產生各政策前綴；第二個指令的 `echox` 是該 Co-Signer 政策的商戶代號，其他政策填自己的代號。

```bash
node -e 'const { formatAlertSummary } = require("./beta/04_monitor/functions/telegram-notifier/notifier"); console.log(formatAlertSummary({ isMainApp: true }).replace("\n", "\n\n"));'
node -e 'const { formatAlertSummary } = require("./beta/04_monitor/functions/telegram-notifier/notifier"); console.log(formatAlertSummary({ isMainApp: false, merchant: process.argv[1] }).replace("\n", "\n\n"));' echox
```

README 說明：在既有 `documentation.content` 開頭加前綴，與原有內容隔一空行；若已是同一前綴，不再加一次。既有內容、主旨、連結及其他政策欄位不變；原無說明時新增 `text/markdown`。不插入事件網址變數或日誌首頁連結。若既有日誌連結可直達對應 Beta 資源，保留為次要入口。若 Console 不允許只修改說明而保全其餘欄位，停止，不跑 `09` 或 `13` 代替，因這兩支會更新條件及通知時機。若前綴與既有內容的使用語意衝突或超出限制，先與政策負責人確認，不刪減舊內容硬上。

- [ ] **步驟 2：離線核對三種輸出。** 執行 README 的兩條指令，再將第二條的 `echox` 換成 `other-merchant` 重跑。第一行應依序為：

```text
⚠️ 【測試環境】Frozen Runner｜主應用程式健康檢查未通過
⚠️ 【測試環境】Echox｜交易簽署服務健康檢查未通過
⚠️ 【測試環境】商戶 other-merchant｜交易簽署服務健康檢查未通過
```

每個輸出空一行後均是 `這是測試環境告警，不代表正式服務異常。`。以含排查文字與日誌連結的測試說明手動演練「先前綴，再原文」及重跑，核對沒有重複前綴，也沒有覆寫原文。這只證明文案與合併方式，不證明 Slack 已能呈現或連到 GCP 事件。

- [ ] **步驟 3：將 Task 3 的 live 步驟併入同一 README 小節並核對說明。** 清楚區分首次佈建和本次日常更新；列出執行角色、既有權限、發布副作用與復原入口。這一步寫文件，不執行 Task 3。跑 `git diff --check -- beta/04_monitor` 後審查，僅在取得明確提交指示時才提交 README。

### Task 3: 取得授權後，部署及驗收實際 Beta 告警

**Files:**
- Read: `docs/gcp/beta/README.md:98-110`（Beta 資源與政策歷史盤點，不代表現況）
- Use: `beta/04_monitor/README.md` 的 Task 2 小節、`beta/04_monitor/functions/telegram-notifier/cloudbuild.yaml`。

**Interfaces:**
- Consumes: Task 1 測試通過的版本、Task 2 的文案與 README、既有 Beta 工程操作帳戶、兩個既有收件管道，以及另行授權的部署與測試時段。
- Produces: 每條適用政策的雙管道收件及事件對照紀錄，或具體的未通過原因；不變更正式站。

- [ ] **步驟 1：部署前先查實際 Beta 接線。** 由既有權限的維運人員在 `echox-beta` 開啟 [Main App 政策](https://console.cloud.google.com/monitoring/alerting/policies/7841519586547144931?project=echox-beta) 和 [Echox Co-Signer 政策](https://console.cloud.google.com/monitoring/alerting/policies/18350258806710406241?project=echox-beta)。以 ID 和名稱雙重核對，另列出本次適用的其他 Beta 商戶政策。核對已啟用、開啟才通知、原有 Pub/Sub 以及 Slack 的收件對象；保存條件、門檻、`alertStrategy`、管道及整份既有 documentation 的前態，不保存秘密值。盤點文件曾記載兩條政策**僅接 Telegram**；若實查仍缺 Slack，不部署或觸發驗收，先請使用者確認是否授權把**既有** Slack 管道加到指定 Beta 政策，不移除 Pub/Sub、不得自行建立管道、改收件人或擴權。若無同一既有收件對象可用、權限不足或查詢有誤，停在這一步。

- [ ] **步驟 2：取得本次上線及測試授權。** 以步驟 1 核對的政策 ID 清單為唯一驗收範圍。由 Beta 服務擁有者批准時段、清單中每條政策各自的檢查失敗測試方式、恢復方式及中止條件。使用現有 Beta 測試能力，能只讓健康檢查回應未通過、又不影響正式服務才做；不可改政策條件、門檻或檢查目標來湊事件。若沒有安全且經授權的方式，實測維持待驗收，可等真實 Beta 事件，不跑 `08` 或其他管道測試充當結果。

- [ ] **步驟 3：截取既有 Cloud Run 流量並建置映像。** 僅由已具現有來源 bucket、Cloud Build、映像寫入與 Cloud Run 更新權限的操作人員執行。建置會產生來源物件、日誌、映像與可能的費用；只用既有監控服務帳戶，不查讀秘密值。從已審核的儲存庫根目錄在 Bash 執行，沿用同一 shell 的變數進下一步。若有分流或流量不是單一既有 revision 的 100%，先停止，請服務擁有者另訂保留分流與回復方式。

```bash
set -euo pipefail
project=echox-beta
region=asia-east1
service=frozen-runner-telegram-notifier
sa="frozen-runner-monitor@${project}.iam.gserviceaccount.com"
src=beta/04_monitor/functions/telegram-notifier
artifact="${region}-docker.pkg.dev/${project}/frozen-runner-container-repository/${service}"
archive="$(mktemp -d)"
trap 'rm -f "$archive/source.tgz"; rmdir "$archive"' EXIT
# 只讀取現有流量分配與 revision 名稱，供確認部署前狀態與人工復原；不讀取環境或秘密值。
traffic_json="$(gcloud run services describe "$service" --project="$project" --region="$region" --format='json(spec.traffic,status.traffic,status.latestCreatedRevisionName,status.latestReadyRevisionName)')"
old_revision="$(jq -er '.status.traffic | select(length == 1 and .[0].percent == 100 and (.[0].tag | not)) | .[0].revisionName | select(type == "string" and length > 0)' <<<"$traffic_json")"
traffic_mode="$(jq -er --arg old "$old_revision" '
  select(.status.latestCreatedRevisionName == $old and .status.latestReadyRevisionName == $old) |
  .spec.traffic | select(length == 1 and .[0].percent == 100 and (.[0].tag | not)) | .[0] |
  if .latestRevision == true then "latest" elif .revisionName == $old then "pinned" else empty end
' <<<"$traffic_json")"
# 只讀取舊 revision 的映像 digest，供復原原本自動跟隨最新版本的行為。
old_image="$(gcloud run revisions describe "$old_revision" --project="$project" --region="$region" --format='value(status.imageDigest)')"
[[ "$old_image" == "${artifact}@sha256:"* && "${old_image##*@}" =~ ^sha256:[0-9a-f]{64}$ ]]
printf '部署前 revision：%s；流量模式：%s；映像：%s\n' "$old_revision" "$traffic_mode" "$old_image"
tar -czf "$archive/source.tgz" -C "$src" package.json package-lock.json index.js notifier.js Dockerfile
image_tag="${artifact}:readable-alerts-$(basename "$archive" | tr '[:upper:]' '[:lower:]')"
# 將白名單封存檔上傳至既有 Beta staging bucket，建置並寫入映像及日誌，可能收費。
result="$(gcloud builds submit "$archive/source.tgz" --project="$project" --region="$region" --gcs-source-staging-dir="gs://${project}-frozen-runner-telegram-mon-source/telegram-source" --config="$src/cloudbuild.yaml" --service-account="projects/$project/serviceAccounts/$sa" --substitutions="_IMAGE=$image_tag" --suppress-logs --format=json)"
digest="$(jq -er --arg tag "$image_tag" '[.results.images[]? | select(.name == $tag) | .digest | select(type == "string" and test("^sha256:[0-9a-f]{64}$"))] | if length == 1 then .[0] else error("invalid image digest") end' <<<"$result")"
```

- [ ] **步驟 4：只更新既有通知服務的映像。** 維運時段內暫停其他部署或設定變更；操作人員在 Cloud Run Console 核對先前記下的 revision 仍是現行 100% 流量，也是最新建立且已就緒的 revision。若不符合，因服務範本可能不同，停止本流程。不要跑 `06` 作為例行更新，因它也會寫 IAM、管道及推播接線。執行下列指令建立 revision；切流前確認它已就緒、digest 正確，且對照舊 revision 的非機敏設定（容器名稱、服務帳戶、資源、擴縮、探針、網路）沒有差異；不擷取環境變數或秘密值。再於 Console「管理流量」依 `$traffic_mode` 切到 100%：`latest` 則選最新 revision（未來部署繼續自動切流），`pinned` 則指定本次新 revision（未來部署仍固定）。儲存後確認實際落到本次新 revision、模式與部署前相同。如結果不明，先查服務 revision 及流量再決定，不直接重跑。

```bash
# 僅替既有 Beta notifier 建立指定映像的 revision，不接流量、不改 IAM 或 Pub/Sub 接線。
gcloud run services update "$service" --project="$project" --region="$region" --image="${artifact}@${digest}" --no-traffic --format='value(status.latestCreatedRevisionName)'
```

- [ ] **步驟 5：更新清單中每條政策的 Slack 說明。** 在步驟 1 核對的 `echox-beta` 政策編輯頁，只更新通知的 Documentation 內容，按照 Task 2 加入相符的摘要。存檔並重新開啟核對：既有說明、排查連結、主旨、政策名稱、已啟用狀態、條件、門檻、開啟時通知及兩個既有管道均保留。需要調整 Slack 接線時，只能依獨立授權處理，並以核准的接線結果作為文案更新前態。

- [ ] **步驟 6：由清單中每條原政策各收到一筆真實開啟事件。** 依授權逐一讓 Main App 及清單中各商戶 Co-Signer 的健康檢查觸發，各自確認 Cloud Monitoring 確實從原政策開啟了事件，且 Telegram、Slack 都收到同一事件。演練結束即恢復健康回應，確認服務復原。以有既有 GCP 權限的工程帳號分別點開兩管道連結，確認落地是同一 `echox-beta` 專案的同一 incident ID。核對環境、服務、已知症狀、商戶名稱或代號；有次要日誌入口時確認對應資源。用無 GCP 權限但可收件的客服身分確認能閱讀並轉傳通知，不新增權限。

- [ ] **步驟 7：留下驗收結果或回報阻擋。** 每條政策記錄名稱與 ID、觸發時間、雙管道是否收件、文案是否相符、各自點開的專案與 incident ID、客服閱讀／轉傳及健康回應復原結果。任一規則的 Slack 缺摘要、缺直達連結、只連到政策、連錯事件，或 Telegram 只給編號，均不得標示通過。Telegram 備援可將安全事件編號交工程核對網址格式，但不放寬網域或專案限制。若變更導致通知回歸且維運人員決定復原，在 Cloud Run 恢復舊 revision 的 100% 流量，並核對同時期變更後只還原本次修改的政策說明。原本是 `pinned` 就維持固定；原本是 `latest`，則用下列指令把已記錄的舊 digest 部署到新的復原 revision，核對它已就緒且只恢復映像，再把 100% 流量設回「最新 revision」。若有其他部署或設定變更，先停止並交由維運人員核對，不以舊設定覆蓋。無法通過原生 Slack 驗收時，記錄實際結果、停止發布後續變更，不自行改路由。清單中**每一條政策**都通過才算完成，不延伸到正式站。

```bash
# 手動復原 latest 模式：以原本的 immutable digest 建立復原 revision，暫不切流，不改接線或 IAM。
gcloud run services update "$service" --project="$project" --region="$region" --image="$old_image" --no-traffic --format='value(status.latestCreatedRevisionName)'
```

## 計畫審查紀錄

- 初審 1 次：備援事件編號可能被自動轉成連結、發布與復原應保留流量模式、每一條適用政策均需驗收。
- 修正第 1 輪：限制備援事件編號並補測試；記錄 revision、digest、流量模式與復原步驟；統一以部署前的政策 ID 清單驗收。
- 修正第 2 輪：為純文字備援加入 `0.` 後含數字的限制，補上 `0.com` 反例，不改變已驗證 GCP 事件連結的規則。
- 兩輪限定複核完成，計畫無待修正的阻擋問題；實際 Slack 接線與告警收件仍須在 Task 3 查證。
