const { test } = require('node:test');
const assert = require('node:assert/strict');
const { createNotifier } = require('../functions/telegram-notifier/notifier');

const config = { projectId: 'example-project', topic: 'projects/example-project/topics/cosigner-alerts', projectName: 'runner', chatId: '-12345', token: 'fake-token' };
const incident = { incident_id: '0.opqiw61fsv7p', scoping_project_id: 'example-project', policy_name: 'runner-example-cosigner-health-failure', state: 'open' };
test('Main App 僅轉送完全符合名稱及既有來源條件的開啟事件', async () => {
  const requests = [];
  const handler = createNotifier({ ...config, mainAppPolicyName: 'Main health', fetchImpl: async (...args) => { requests.push(args); return { ok: true, json: async () => ({ ok: true }) }; } });
  const main = { ...incident, policy_name: 'Main health', incident_id: 'example-incident' };
  await handler(event(main));
  await handler(event({ ...main, policy_name: 'Main health extra' }));
  await handler(event({ ...main, state: 'closed' }));
  await handler(event({ ...main, scoping_project_id: 'other' }));
  await handler({ ...event(main), source: '//pubsub.googleapis.com/projects/example-project/topics/other' });
  await handler(event(incident));
  assert.equal(requests.length, 2);
  assert.equal(JSON.parse(requests[0][1].body).text, 'Main App\nIncident: example-incident');
  assert.equal(JSON.parse(requests[1][1].body).text, 'Co-Signer: example\nIncident: 0.opqiw61fsv7p');
});
function event(value = incident) {
  return { type: 'google.cloud.pubsub.topic.v1.messagePublished', source: '//pubsub.googleapis.com/projects/example-project/topics/cosigner-alerts', data: { message: { data: Buffer.from(JSON.stringify({ version: '1.2', incident: value })).toString('base64') } } };
}
function setup(response = { ok: true, json: async () => ({ ok: true, result: {} }) }) {
  const requests = [];
  const handler = createNotifier({ ...config, fetchImpl: async (...args) => { requests.push(args); if (response instanceof Error) throw response; return response; } });
  return { handler, requests };
}

test('有效事件只傳送必要資訊到固定 Telegram 群組', async () => {
  const { handler, requests } = setup();
  await handler(event({ ...incident, chat_id: 'attacker', summary: 'private data' }));
  assert.equal(requests.length, 1);
  const [url, options] = requests[0];
  assert.equal(url, 'https://api.telegram.org/botfake-token/sendMessage');
  assert.equal(options.method, 'POST');
  assert.equal(options.redirect, 'error');
  assert.ok(options.signal instanceof AbortSignal);
  const body = JSON.parse(options.body);
  assert.equal(body.chat_id, '-12345');
  assert.match(body.text, /example/);
  assert.match(body.text, /0\.opqiw61fsv7p/);
  assert.doesNotMatch(body.text, /private data|attacker/);
  assert.deepEqual(Object.keys(body).sort(), ['chat_id', 'text']);
});

test('不符合條件或格式無效的事件不傳送', async () => {
  const { handler, requests } = setup();
  const otherType = { ...event(), type: 'other' };
  const otherTopic = { ...event(), source: '//pubsub.googleapis.com/projects/example-project/topics/other' };
  const invalidBase64 = event(); invalidBase64.data.message.data = '%%%';
  const noncanonicalBase64 = event(); noncanonicalBase64.data.message.data += '!';
  const invalidJson = event(); invalidJson.data.message.data = Buffer.from('{').toString('base64');
  const cases = [otherType, otherTopic, invalidBase64, noncanonicalBase64, invalidJson, {},
    event({ ...incident, scoping_project_id: 'other' }),
    event({ ...incident, policy_name: 'runner-example-other' }),
    event({ ...incident, policy_name: 'runner-INVALID-cosigner-health-failure' }),
    event({ ...incident, state: 'closed' }),
    event({ ...incident, incident_id: '' }),
    event({ ...incident, incident_id: 'bad\nprivate' }),
    event({ ...incident, incident_id: 'x'.repeat(257) })];
  for (const item of cases) await handler(item);
  assert.equal(requests.length, 0);
});

for (const [name, response] of [
  ['網路錯誤', new Error('https://api.telegram.org/botfake-token/sendMessage private data')],
  ['HTTP 429', { ok: false, status: 429, json: async () => ({ ok: false, description: 'private data' }) }],
  ['API 拒絕', { ok: true, json: async () => ({ ok: false, description: 'private data' }) }],
  ['回應不是 JSON', { ok: true, json: async () => { throw new Error('fake-token private data'); } }],
]) {
  test(`${name}會安全回報失敗且不重試`, async () => {
    const { handler, requests } = setup(response);
    await assert.rejects(handler(event()), error => {
      assert.doesNotMatch(String(error.stack), /fake-token|private data|https:\/\//);
      return true;
    });
    assert.equal(requests.length, 1);
  });
}
