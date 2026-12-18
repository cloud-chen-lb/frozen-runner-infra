'use strict';

const { randomUUID } = require('node:crypto');
const { performance } = require('node:perf_hooks');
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
  let candidate;
  let fallbackReason;
  if (incident.url == null || incident.url === '') fallbackReason = 'missing_url';
  else if (typeof incident.url !== 'string') fallbackReason = 'invalid_url';
  else {
    try { candidate = new URL(incident.url); } catch { fallbackReason = 'invalid_url'; }
  }
  if (!fallbackReason && !safeId) fallbackReason = 'invalid_incident_id';
  if (!fallbackReason && candidate.origin !== 'https://console.cloud.google.com') fallbackReason = 'unexpected_origin';
  if (!fallbackReason && candidate.pathname !== pathname) fallbackReason = 'unexpected_path';
  const projects = candidate?.searchParams.getAll('project');
  if (!fallbackReason && (projects.length !== 1 || projects[0] !== projectId)) fallbackReason = 'unexpected_project';
  if (!fallbackReason && (candidate.username || candidate.password)) fallbackReason = 'url_has_credentials';
  if (!fallbackReason) {
      const url = `${candidate.origin}${candidate.pathname}?project=${encodeURIComponent(projectId)}`;
      return {
        payload: {
        chat_id: chatId,
        text: `${prefix}${linkLabel}`,
        entities: [{ type: 'text_link', offset: prefix.length, length: linkLabel.length, url }],
        link_preview_options: { is_disabled: true },
        }, fallbackReason: null,
      };
  }
  const fallback = safeId && (!id.includes('.') || /[0-9]/.test(id.slice(2)))
    ? `GCP 事件連結未提供，請轉交工程：事件編號 ${id}`
    : 'GCP 事件連結未提供，請轉交工程';
  return { payload: { chat_id: chatId, text: `${prefix}${fallback}` }, fallbackReason };
}

function createNotifier({ projectId, projectName, mainAppPolicyName, chatId, token, fetchImpl = fetch, log = record => console.log(JSON.stringify(record)) }) {
  return async function notify(req, res) {
    const traceId = randomUUID();
    const started = performance.now();
    const emit = (event, fields = {}) => { log({ event, trace_id: traceId, ...fields }); };
    const messageId = req.body?.message?.messageId ?? req.body?.message?.message_id;
    const method = ['GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'HEAD', 'OPTIONS', 'CONNECT', 'TRACE'].includes(req.method) ? req.method : 'OTHER';
    emit('telegram_request_received', { method, ...(typeof messageId === 'string' && /^[0-9]{1,32}$/.test(messageId) ? { message_id: messageId } : {}) });
    let details = {};
    const finish = (status, outcome, extra = {}) => {
      emit('telegram_request_completed', { status, outcome, duration_ms: performance.now() - started, ...details, ...extra });
      return res.status(status).send();
    };
    const data = req.body?.message?.data;
    let incident;
    try {
      if (typeof data !== 'string' || !/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(data)) return finish(204, 'invalid_request');
      incident = JSON.parse(Buffer.from(data, 'base64').toString('utf8')).incident;
    } catch {
      return finish(204, 'invalid_request');
    }
    if (!projectId || incident?.scoping_project_id !== projectId ||
        typeof incident.policy_name !== 'string' || typeof incident.incident_id !== 'string' || !incident.incident_id) return finish(204, 'ignored', { reason: 'invalid_incident' });
    if (/^(?:[A-Za-z0-9][A-Za-z0-9_-]{0,127}|0\.[a-z0-9]{1,126})$/.test(incident.incident_id) && (!incident.incident_id.includes('.') || /[0-9]/.test(incident.incident_id.slice(2)))) details.incident_id = incident.incident_id;
    if (incident.state === 'open' || incident.state === 'closed') details.state = incident.state;
    details.has_url = typeof incident.url === 'string' && incident.url.length > 0;
    const prefix = `${projectName}-`;
    const suffix = '-cosigner-health-failure';
    const isMainApp = Boolean(mainAppPolicyName) && incident.policy_name === mainAppPolicyName;
    if (incident.state !== 'open' && !(isMainApp && incident.state === 'closed')) return finish(204, 'ignored', { reason: 'unsupported_state' });
    const merchant = incident.policy_name.slice(prefix.length, -suffix.length);
    if (!isMainApp && (!incident.policy_name.startsWith(prefix) || !incident.policy_name.endsWith(suffix) || !merchant)) return finish(204, 'ignored', { reason: 'unmatched_policy' });
    let summary = formatAlertSummary({ isMainApp, merchant });
    if (isMainApp) {
      if (incident.state === 'closed') summary = '✅ Frozen Runner｜主應用程式恢復正常存取（health check 成功）';
      else if (incident.renotify === true) summary = '⚠️ Frozen Runner｜主應用程式事件仍開啟';
    }
    const { payload, fallbackReason } = buildTelegramMessage({ chatId, summary, incident, projectId });
    if (fallbackReason) details.link_fallback_reason = fallbackReason;
    const apiStarted = performance.now();
    let response;
    let stage = 'connection';
    let botOk = null;
    const apiResult = reason => emit('telegram_api_result', { operation: 'sendMessage', status: Number.isInteger(response?.status) ? response.status : null, ok: botOk, duration_ms: performance.now() - apiStarted, ...(reason ? { reason } : {}) });
    try {
      response = await fetchImpl(`https://api.telegram.org/bot${token}/sendMessage`, {
        method: 'POST', headers: { 'content-type': 'application/json' },
        body: JSON.stringify(payload),
        redirect: 'error', signal: AbortSignal.timeout(10000),
      });
      if (!response.ok) { apiResult('http_error'); return finish(500, 'send_failed', { reason: 'http_error' }); }
      stage = 'response';
      const body = await response.json();
      botOk = typeof body?.ok === 'boolean' ? body.ok : null;
      if (botOk !== true) { const reason = botOk === false ? 'bot_rejected' : 'invalid_response'; apiResult(reason); return finish(500, 'send_failed', { reason }); }
    } catch (error) {
      const reason = error?.name === 'AbortError' || error?.name === 'TimeoutError' ? 'timeout' : stage === 'response' ? 'invalid_response' : 'connection_failed';
      apiResult(reason);
      return finish(500, 'send_failed', { reason });
    }
    apiResult();
    return finish(204, 'sent');
  };
}

module.exports = { createNotifier, formatAlertSummary };
