'use strict';

const linkLabel = '查看 GCP 事件（工程排查）';

function formatAlertSummary({ isMainApp, merchant }) {
  const safeSlug = typeof merchant === 'string' && /^[a-z][a-z0-9-]*$/.test(merchant);
  const merchantLabel = safeSlug ? `商戶 ${merchant}` : '商戶';
  const service = isMainApp ? 'Frozen Runner｜主應用程式' : `${merchantLabel}｜Co-Signer `;
  return `⚠️ ${service}無法正常存取（health check 失敗）`;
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
    const summary = formatAlertSummary({ isMainApp, merchant });
    try {
      const response = await fetchImpl(`https://api.telegram.org/bot${token}/sendMessage`, {
        method: 'POST', headers: { 'content-type': 'application/json' },
        body: JSON.stringify(buildTelegramMessage({ chatId, summary, incident, projectId })),
        redirect: 'error', signal: AbortSignal.timeout(10000),
      });
      if (!response.ok || (await response.json())?.ok !== true) return res.status(500).send();
    } catch {
      return res.status(500).send();
    }
    return res.status(204).send();
  };
}

module.exports = { createNotifier, formatAlertSummary };
