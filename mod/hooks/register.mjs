// quota-bubble mod：把套餐额度（5 小时 / 7 天等窗口）写到 %LOCALAPPDATA%\QuotaBubble\state.json
// 只读 $.session.usage().rateLimits 与 session.measure 的 rateLimits；不读凭据、不读对话内容、不联网。
const toEpochSeconds = (v) => {
  if (v == null || v === '') return null;
  if (v instanceof Date) v = v.getTime();
  if (typeof v === 'number') { if (!Number.isFinite(v) || v <= 0) return null; return v > 1e12 ? Math.floor(v / 1000) : Math.floor(v); }
  const t = Date.parse(String(v));
  return Number.isFinite(t) ? Math.floor(t / 1000) : null;
};

// 同样的数字短时间内不重复写：每次请求都会触发 measure，没必要每次都改文件、让挂件重读
let lastKey = '';
let lastWriteSec = 0;

async function save($, limits) {
  if (!Array.isArray(limits) || limits.length === 0) return;
  const local = await $.env.get('LOCALAPPDATA');
  if (!local) return;
  const rate_limits = {};
  for (const l of limits) {
    if (!l || typeof l.kind !== 'string') continue;
    if (l.percentUsed == null || l.percentUsed === '') continue;   // Number(null) 是 0，会被误当成「一点没用」
    const used = Number(l.percentUsed);
    if (!Number.isFinite(used)) continue;
    rate_limits[l.kind] = { used_percentage: Math.round(Math.min(100, Math.max(0, used)) * 10) / 10, resets_at: toEpochSeconds(l.resetsAt) };
  }
  if (Object.keys(rate_limits).length === 0) return;
  const key = JSON.stringify(rate_limits);
  const nowSec = toEpochSeconds(await $.clock.now()) ?? Math.floor(Date.now() / 1000);
  if (key === lastKey && nowSec >= lastWriteSec && nowSec - lastWriteSec < 30) return;
  const out = { version: 1, source: 'quota-bubble-mod', captured_at: nowSec, rate_limits };
  await $.fs.write(`${local}\\QuotaBubble\\state.json`, JSON.stringify(out, null, 2));
  lastKey = key; lastWriteSec = nowSec;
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
