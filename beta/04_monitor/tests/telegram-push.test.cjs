'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const Module = require('node:module');
const { createNotifier } = require('../functions/telegram-notifier/notifier');

const options = { projectId: 'beta-project', topic: 'projects/beta-project/topics/alerts', projectName: 'beta', mainAppPolicyName: 'beta-main-app-health-failure', chatId: '123', token: 'test-token' };
const push = (incident) => ({ message: { data: Buffer.from(JSON.stringify({ incident })).toString('base64') } });
const incident = (policy_name) => ({ state: 'open', policy_name, incident_id: 'incident-1', scoping_project_id: options.projectId });
function response() {
  return { statusCode: null, status(code) { this.statusCode = code; return this; }, send() { return this; } };
}

for (const [policy, label] of [['beta-main-app-health-failure', 'Main App'], ['beta-merchant-cosigner-health-failure', 'Co-Signer: merchant']]) {
  test(`HTTP push 通知 ${label}`, async () => {
    const sent = [];
    const handler = createNotifier({ ...options, fetchImpl: async (url, init) => { sent.push(JSON.parse(init.body)); return { ok: true, json: async () => ({ ok: true }) }; } });
    const res = response();
    await handler({ body: push(incident(policy)) }, res);
    assert.equal(res.statusCode, 204);
    assert.equal(sent.length, 1);
    assert.match(sent[0].text, new RegExp(label));
  });
}

test('格式錯誤及非目標事件回應 204 且不傳送', async () => {
  const sent = [];
  const handler = createNotifier({ ...options, fetchImpl: async () => { sent.push(true); } });
  for (const body of [null, {}, { message: { data: 'not base64!' } }, push({ state: 'closed', policy_name: options.mainAppPolicyName }), push(incident('other-policy'))]) {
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
    require('../functions/telegram-notifier/index');
    assert.equal(registered?.name, 'notifyTelegram');
    const res = response();
    await registered.handler({ body: push(incident(options.mainAppPolicyName)) }, res);
    assert.equal(res.statusCode, 204);
    assert.equal(sent.length, 1);
    assert.match(sent[0].text, /Main App/);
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
