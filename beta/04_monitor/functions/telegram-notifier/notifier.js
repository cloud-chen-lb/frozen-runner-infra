'use strict';

function createNotifier({ projectId, projectName, mainAppPolicyName, chatId, token, fetchImpl = fetch }) {
  return async function notify(req, res) {
    const data = req.body?.message?.data;
    let incident;
    try {
      if (typeof data !== 'string' || !/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(data)) return res.status(204).send();
      incident = JSON.parse(Buffer.from(data, 'base64').toString('utf8')).incident;
    } catch {
      return res.status(204).send();
    }
    if (!projectId || incident?.scoping_project_id !== projectId || incident.state !== 'open' ||
        typeof incident.policy_name !== 'string' || typeof incident.incident_id !== 'string' || !incident.incident_id) return res.status(204).send();
    const prefix = `${projectName}-`;
    const suffix = '-cosigner-health-failure';
    const isMainApp = Boolean(mainAppPolicyName) && incident.policy_name === mainAppPolicyName;
    const merchant = incident.policy_name.slice(prefix.length, -suffix.length);
    if (!isMainApp && (!incident.policy_name.startsWith(prefix) || !incident.policy_name.endsWith(suffix) || !merchant)) return res.status(204).send();
    const label = isMainApp ? 'Main App' : `Co-Signer: ${merchant}`;
    try {
      const response = await fetchImpl(`https://api.telegram.org/bot${token}/sendMessage`, {
        method: 'POST', headers: { 'content-type': 'application/json' },
        body: JSON.stringify({ chat_id: chatId, text: `${label}\nIncident: ${incident.incident_id}` }),
        redirect: 'error', signal: AbortSignal.timeout(10000),
      });
      if (!response.ok || (await response.json())?.ok !== true) return res.status(500).send();
    } catch {
      return res.status(500).send();
    }
    return res.status(204).send();
  };
}

module.exports = { createNotifier };
