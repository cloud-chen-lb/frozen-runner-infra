'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const Module = require('node:module');
const { createNotifier } = require('../../../cloud-run-functions/telegram-notifier/notifier');

const options = { projectId: 'beta-project', topic: 'projects/beta-project/topics/alerts', projectName: 'beta', mainAppPolicyName: 'beta-main-app-health-failure', chatId: '123', token: 'test-token' };
const push = (incident) => ({ message: { data: Buffer.from(JSON.stringify({ incident })).toString('base64') } });
const incident = (policy_name) => ({ state: 'open', policy_name, incident_id: 'incident-1', scoping_project_id: options.projectId });
function response() {
  return { statusCode: null, status(code) { this.statusCode = code; return this; }, send() { return this; } };
}

const mainTitle = '⚠️ Frozen Runner｜主應用程式無法正常存取（health check 失敗）';
const linkLabel = '查看 GCP 事件（工程排查）';
const consoleUrl = 'https://console.cloud.google.com/monitoring/alerting/incidents/0.og6tx4av51yf?project=beta-project';

test('beta 診斷紀錄區分結果並保護敏感內容', async () => {
  const records = [];
  let calls = 0;
  const handler = createNotifier({ ...options, chatId: 'private-chat-id', log: row => records.push(row), fetchImpl: async () => {
    calls++; return { status: 200, ok: true, json: async () => ({ ok: true, description: 'private-response' }) };
  } });
  const res = response();
  await handler({ method: 'POST', body: push({ ...incident(options.mainAppPolicyName), summary: 'private-chat-content' }) }, res);
  assert.equal(res.statusCode, 204);
  assert.deepEqual(records.map(row => row.event), ['telegram_request_received', 'telegram_api_result', 'telegram_request_completed']);
  assert.equal(new Set(records.map(row => row.trace_id)).size, 1);
  assert.match(records[0].trace_id, /^[0-9a-f-]{36}$/);
  assert.equal(records[2].outcome, 'sent');
  assert.equal(records[2].link_fallback_reason, 'missing_url');
  for (const secret of [options.token, 'private-chat-id', 'private-response', 'private-chat-content']) assert.ok(!JSON.stringify(records).includes(secret));
  records.length = 0;
  await handler({ body: {} }, response());
  assert.equal(records.at(-1).outcome, 'invalid_request');
  records.length = 0;
  await handler({ body: push(incident('other-policy')) }, response());
  assert.equal(records.at(-1).outcome, 'ignored');
  assert.equal(calls, 1);
});

test('beta 連結備援原因不包含原始網址', async () => {
  for (const [url, id, reason] of [
    [undefined, 'incident-1', 'missing_url'], ['private-invalid-url', 'incident-1', 'invalid_url'],
    [consoleUrl, '<unsafe>', 'invalid_incident_id'], [consoleUrl.replace('https:', 'http:'), '0.og6tx4av51yf', 'unexpected_origin'],
    [consoleUrl.replace('/incidents/', '/policies/'), '0.og6tx4av51yf', 'unexpected_path'],
    [consoleUrl.replace('beta-project', 'other-project'), '0.og6tx4av51yf', 'unexpected_project'],
    [consoleUrl.replace('https://', 'https://user@'), '0.og6tx4av51yf', 'url_has_credentials'],
  ]) {
    const records = [];
    const handler = createNotifier({ ...options, log: row => records.push(row), fetchImpl: async () => ({ status: 200, ok: true, json: async () => ({ ok: true }) }) });
    await handler({ body: push({ ...incident(options.mainAppPolicyName), incident_id: id, url }) }, response());
    assert.equal(records.at(-1).link_fallback_reason, reason);
    if (url) assert.ok(!JSON.stringify(records).includes(url));
  }
});

test('beta 略過事件的各出口有固定原因且不傳送敏感資料', async () => {
  const cases = [
    [{ ...incident('private-policy'), scoping_project_id: 'other-project' }, 'invalid_incident'],
    [{ ...incident('private-policy'), state: 'closed' }, 'unsupported_state'],
    [incident('private-policy'), 'unmatched_policy'],
  ];
  for (const [item, reason] of cases) {
    const records = [];
    let calls = 0;
    const handler = createNotifier({ ...options, chatId: 'private-chat-id', log: row => records.push(row), fetchImpl: async () => { calls++; } });
    const res = response();
    await handler({ body: push({ ...item, url: 'https://private-url.example/path', summary: 'private-incident-content' }) }, res);
    assert.equal(res.statusCode, 204);
    assert.equal(records.at(-1).outcome, 'ignored');
    assert.equal(records.at(-1).reason, reason);
    assert.equal(calls, 0);
    for (const secret of ['private-policy', 'private-chat-id', 'private-url.example', 'private-incident-content', options.token]) assert.ok(!JSON.stringify(records).includes(secret));
  }
});

test('beta Telegram 失敗原因及無旗標診斷紀錄', async () => {
  for (const [fetchImpl, reason] of [
    [async () => ({ status: 403, ok: false }), 'http_error'],
    [async () => ({ status: 200, ok: true, json: async () => ({ ok: false }) }), 'bot_rejected'],
    [async () => ({ status: 200, ok: true, json: async () => { throw new Error('private-response'); } }), 'invalid_response'],
    [async () => { throw Object.assign(new Error('private-response'), { name: 'TimeoutError' }); }, 'timeout'],
    [async () => { throw new Error('private-response'); }, 'connection_failed'],
  ]) {
    const records = [];
    const handler = createNotifier({ ...options, log: row => records.push(row), fetchImpl });
    const res = response();
    await handler({ body: push(incident(options.mainAppPolicyName)) }, res);
    assert.equal(res.statusCode, 500);
    assert.equal(records.at(-1).outcome, 'send_failed');
    assert.equal(records.at(-1).reason, reason);
    assert.ok(!JSON.stringify(records).includes('private-response'));
  }
  const records = [];
  const handler = createNotifier({ ...options, log: row => records.push(row), fetchImpl: async () => ({ ok: true, json: async () => ({ ok: true }) }) });
  await handler({ body: push(incident(options.mainAppPolicyName)) }, response());
  assert.deepEqual(records.map(row => row.event), ['telegram_request_received', 'telegram_api_result', 'telegram_request_completed']);
});

async function deliver(policy, fields, overrides = {}) {
  const sent = [];
  const handler = createNotifier({ ...options, ...overrides, fetchImpl: async (_url, init) => {
    sent.push(JSON.parse(init.body));
    return { ok: true, json: async () => ({ ok: true }) };
  } });
  const res = response();
  await handler({ body: push({ ...incident(policy), incident_id: '0.og6tx4av51yf', ...fields }) }, res);
  assert.equal(res.statusCode, 204);
  assert.equal(sent.length, 1);
  return sent[0];
}

test('beta 主應用事件關閉與提醒文案', async () => {
  const closedTitle = '✅ Frozen Runner｜主應用程式恢復正常存取（health check 成功）';
  assert.equal((await deliver(options.mainAppPolicyName, { state: 'closed', renotify: true, url: consoleUrl })).text.split('\n')[0], closedTitle);
  assert.match((await deliver(options.mainAppPolicyName, { renotify: true, url: consoleUrl })).text, /事件仍開啟/);
  assert.match((await deliver(options.mainAppPolicyName, { url: consoleUrl })).text, /無法正常存取/);
  assert.match((await deliver('beta-echox-cosigner-health-failure', { renotify: true })).text, /無法正常存取/);
  assert.equal((await deliver(options.mainAppPolicyName, { state: 'closed' }, { betaMonitoring: false })).text.split('\n')[0], closedTitle);
});

for (const [policy, title] of [
  [options.mainAppPolicyName, mainTitle],
  ['beta-echox-cosigner-health-failure', '⚠️ 商戶 echox｜Co-Signer 無法正常存取（health check 失敗）'],
  ['beta-other-merchant-cosigner-health-failure', '⚠️ 商戶 other-merchant｜Co-Signer 無法正常存取（health check 失敗）'],
]) {
  test(`HTTP push：${title}`, async () => {
    const prefix = `${title}\n\n`;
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
    assert.equal(sent.text, `${mainTitle}\n\nGCP 事件連結未提供，請轉交工程：事件編號 0.og6tx4av51yf`);
    assert.equal(sent.entities, undefined);
  }
});

test('不轉貼不安全的事件編號或商戶欄位', async () => {
  const sent = await deliver('beta-https://external.example-cosigner-health-failure', {
    incident_id: '<unsafe>\nhttps://external.example', url: consoleUrl,
  });
  assert.equal(sent.text, '⚠️ 商戶｜Co-Signer 無法正常存取（health check 失敗）\n\nGCP 事件連結未提供，請轉交工程');
  assert.equal(sent.entities, undefined);
});

test('備援不顯示看似網域的事件編號', async () => {
  for (const incident_id of ['external.example', '0.com']) {
    const sent = await deliver(options.mainAppPolicyName, { incident_id, url: undefined });
    assert.equal(sent.text, `${mainTitle}\n\nGCP 事件連結未提供，請轉交工程`);
    assert.equal(sent.entities, undefined);
  }
});

test('格式錯誤及非目標事件回應 204 且不傳送', async () => {
  const sent = [];
  const handler = createNotifier({ ...options, fetchImpl: async () => { sent.push(true); } });
  for (const body of [null, {}, { message: { data: 'not base64!' } }, push({ ...incident('beta-echox-cosigner-health-failure'), state: 'closed' }), push(incident('other-policy'))]) {
    const res = response();
    await handler({ body }, res);
    assert.equal(res.statusCode, 204);
  }
  assert.equal(sent.length, 0);
});

test('Telegram 回應失敗或連線失敗時回應 500', async () => {
  for (const fetchImpl of [async () => ({ ok: false }), async () => ({ ok: true, json: async () => ({ ok: false }) }), async () => { throw new Error('sensitive'); }]) {
    const handler = createNotifier({ ...options, fetchImpl });
    const res = response();
    await handler({ body: push(incident(options.mainAppPolicyName)) }, res);
    assert.equal(res.statusCode, 500);
  }
});

test('忽略其他專案及缺少專案的事件', async () => {
  const sent = [];
  const handler = createNotifier({ ...options, fetchImpl: async () => { sent.push(true); return { ok: true, json: async () => ({ ok: true }) }; } });
  for (const scoping_project_id of ['external-project', undefined]) {
    const res = response();
    await handler({ body: push({ ...incident(options.mainAppPolicyName), scoping_project_id }) }, res);
    assert.equal(res.statusCode, 204);
  }
  assert.equal(sent.length, 0);
});

test('忽略缺少或不是非空字串 incident_id 的事件', async () => {
  const sent = [];
  const handler = createNotifier({ ...options, fetchImpl: async () => { sent.push(true); return { ok: true, json: async () => ({ ok: true }) }; } });
  for (const incident_id of [undefined, '', 123]) {
    const res = response();
    await handler({ body: push({ ...incident(options.mainAppPolicyName), incident_id }) }, res);
    assert.equal(res.statusCode, 204);
  }
  assert.equal(sent.length, 0);
});

test('部署進入點以 HTTP 註冊 notifyTelegram 並處理 push', async () => {
  const originalLoad = Module._load;
  const oldFetch = global.fetch;
  const keys = ['GOOGLE_PROJECT_ID', 'MONITORING_TELEGRAM_TOPIC', 'PROJECT_NAME', 'MONITORING_MAIN_APP_POLICY_NAME', 'TELEGRAM_CHAT_ID', 'TELEGRAM_BOT_TOKEN'];
  const previous = keys.map((key) => process.env[key]);
  let registered;
  const sent = [];
  try {
    [process.env.GOOGLE_PROJECT_ID, process.env.MONITORING_TELEGRAM_TOPIC, process.env.PROJECT_NAME, process.env.MONITORING_MAIN_APP_POLICY_NAME, process.env.TELEGRAM_CHAT_ID, process.env.TELEGRAM_BOT_TOKEN] = [options.projectId, options.topic, options.projectName, options.mainAppPolicyName, options.chatId, options.token];
    global.fetch = async (url, init) => { sent.push(JSON.parse(init.body)); return { ok: true, json: async () => ({ ok: true }) }; };
    Module._load = function(request, ...args) {
      if (request === '@google-cloud/functions-framework') return { http(name, handler) { registered = { name, handler }; }, cloudEvent() {} };
      return originalLoad.call(this, request, ...args);
    };
    require('../../../cloud-run-functions/telegram-notifier/index');
    assert.equal(registered?.name, 'notifyTelegram');
    const res = response();
    await registered.handler({ body: push(incident(options.mainAppPolicyName)) }, res);
    assert.equal(res.statusCode, 204);
    assert.equal(sent.length, 1);
    assert.ok(sent[0].text.startsWith(`${mainTitle}\n\n`));
    const otherRes = response();
    await registered.handler({ body: push({ ...incident(options.mainAppPolicyName), scoping_project_id: 'external-project' }) }, otherRes);
    assert.equal(otherRes.statusCode, 204);
    assert.equal(sent.length, 1);
  } finally {
    Module._load = originalLoad;
    global.fetch = oldFetch;
    keys.forEach((key, i) => { if (previous[i] === undefined) delete process.env[key]; else process.env[key] = previous[i]; });
  }
});
