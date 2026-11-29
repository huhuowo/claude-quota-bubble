// quota-bubble mod：把套餐额度（5 小时 / 7 天等窗口）写到 %LOCALAPPDATA%\QuotaBubble\state.json
// 只读 $.session.usage().rateLimits 与 session.measure 的 rateLimits；不读凭据、不读对话内容、不联网。
const toEpochSeconds = (v) => {
  if (v == null || v === '') return null;
  if (typeof v === 'number') return v > 1e12 ? Math.floor(v / 1000) : Math.floor(v);
  const t = Date.parse(String(v));
  return Number.isFinite(t) ? Math.floor(t / 1000) : null;
};

async function save($, limits) {
  if (!Array.isArray(limits) || limits.length === 0) return;
  const local = await $.env.get('LOCALAPPDATA');
  if (!local) return;
  const rate_limits = {};
  for (const l of limits) {
    if (!l || typeof l.kind !== 'string') continue;
    const used = Number(l.percentUsed);
    if (!Number.isFinite(used)) continue;
    rate_limits[l.kind] = { used_percentage: Math.round(used * 10) / 10, resets_at: toEpochSeconds(l.resetsAt) };
  }
  if (Object.keys(rate_limits).length === 0) return;
  const now = await $.clock.now();
  const out = { version: 1, source: 'quota-bubble-mod', captured_at: toEpochSeconds(now) ?? Math.floor(Date.now() / 1000), rate_limits };
  await $.fs.write(`${local}\\QuotaBubble\\state.json`, JSON.stringify(out, null, 2));
}

export function register(on) {
  on('session.start', async ($, e, next) => {
    const result = await next(e);
    try { const u = await $.session.usage(); await save($, u && u.rateLimits); } catch { /* 写不了就算了，不影响会话 */ }
    return result;
  });
  on('session.measure', async ($, e, next) => {
    try { await save($, e.rateLimits); } catch { /* ignore */ }
    return next(e);
  });
}
