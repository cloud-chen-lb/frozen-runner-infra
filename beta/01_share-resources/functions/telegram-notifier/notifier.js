'use strict';

function createNotifier({ projectId, topic, projectName, mainAppPolicyName, chatId, token, fetchImpl = fetch }) {
  if (typeof projectId !== 'string' || !/^[a-z0-9-]+$/.test(projectId) ||
      typeof topic !== 'string' || !topic.startsWith(`projects/${projectId}/topics/`) ||
      !/^projects\/[a-z0-9-]+\/topics\/[A-Za-z0-9._~+%-]+$/.test(topic) ||
      typeof projectName !== 'string' || !/^[a-z][a-z0-9-]*$/.test(projectName) ||
      typeof chatId !== 'string' || !/^-?[0-9]+$/.test(chatId) ||
      typeof token !== 'string' || !/^[A-Za-z0-9_:-]+$/.test(token) || typeof fetchImpl !== 'function') {
    throw new Error('Invalid notifier configuration');
  }

  return async function notify(event) {
    if (event?.type !== 'google.cloud.pubsub.topic.v1.messagePublished' ||
        event.source !== `//pubsub.googleapis.com/${topic}`) return;
    const data = event?.data?.message?.data;
    if (typeof data !== 'string' || data.length === 0 || data.length > 131072 ||
        !/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(data)) return;
    let incident;
    try {
      const decoded = Buffer.from(data, 'base64');
      if (decoded.toString('base64') !== data) return;
      incident = JSON.parse(decoded.toString('utf8')).incident;
    } catch { return; }
    if (!incident || incident.scoping_project_id !== projectId || incident.state !== 'open' ||
        typeof incident.policy_name !== 'string' || typeof incident.incident_id !== 'string' ||
        !/^[A-Za-z0-9._-]{1,256}$/.test(incident.incident_id)) return;
    const prefix = `${projectName}-`;
    const suffix = '-cosigner-health-failure';
    const isMainApp = Boolean(mainAppPolicyName) && incident.policy_name === mainAppPolicyName;
    if (!isMainApp && (!incident.policy_name.startsWith(prefix) || !incident.policy_name.endsWith(suffix))) return;
    const merchant = incident.policy_name.slice(prefix.length, -suffix.length);
    if (!isMainApp && !/^[a-z][a-z0-9-]{0,30}$/.test(merchant)) return;
    const label = isMainApp ? 'Main App' : `Co-Signer: ${merchant}`;

    try {
      const response = await fetchImpl(`https://api.telegram.org/bot${token}/sendMessage`, {
        method: 'POST', headers: { 'content-type': 'application/json' },
        body: JSON.stringify({ chat_id: chatId, text: `${label}\nIncident: ${incident.incident_id}` }),
        redirect: 'error', signal: AbortSignal.timeout(10000),
      });
      if (!response.ok || (await response.json())?.ok !== true) throw new Error();
    } catch {
      throw new Error('Telegram notification failed');
    }
  };
}

module.exports = { createNotifier };
