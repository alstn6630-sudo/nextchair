// NextChair Worker: (1) GET / = download page with the latest version, GET /download = straight to the latest zip,
// (2) POST = error report receiver (accepts ONLY the fixed small JSON the app sends; no free text, so nothing patient-related can arrive).
const REPO = 'alstn6630-sudo/nextchair';
const KINDS = ['emr-fail', 'file-error', 'parse-error', 'case-view-fail', 'startup-fail', 'update-fail', 'settings-broken', 'app-error'];
const RE = {
  v: /^[0-9][0-9A-Za-z.\-]{0,15}$/,
  os: /^[A-Za-z0-9 ._()\-]{1,60}$/,
  t: /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d$/,
  stage: /^[A-Za-z0-9_-]{0,30}$/,
  type: /^([A-Za-z]{3,40}(Exception|Error))?$/,
};
function valid(b) {
  if (!b || typeof b !== 'object' || Array.isArray(b)) return false;
  if (Object.keys(b).sort().join() !== 'items,os,t,v') return false;
  if (typeof b.v !== 'string' || !RE.v.test(b.v) || typeof b.os !== 'string' || !RE.os.test(b.os) || typeof b.t !== 'string' || !RE.t.test(b.t)) return false;
  if (!Array.isArray(b.items) || b.items.length > 5) return false;
  return b.items.every(i => i && typeof i === 'object' && Object.keys(i).sort().join() === 'kind,stage,time,type' &&
    KINDS.includes(i.kind) && typeof i.time === 'string' && RE.t.test(i.time) && typeof i.stage === 'string' && RE.stage.test(i.stage) && typeof i.type === 'string' && RE.type.test(i.type));
}
async function sha(s) {
  const d = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s));
  return [...new Uint8Array(d)].slice(0, 8).map(x => x.toString(16).padStart(2, '0')).join('');
}
async function report(req, env) {
  if (parseInt(req.headers.get('content-length') || '0', 10) > 2048) return new Response('too large', { status: 413 });
  const text = await req.text();
  if (text.length > 2048) return new Response('too large', { status: 413 });
  let body; try { body = JSON.parse(text); } catch { return new Response('bad json', { status: 400 }); }
  if (!valid(body)) return new Response('bad format', { status: 400 });
  if (env.REPORTS) {
    const who = await sha(req.headers.get('CF-Connecting-IP') || 'unknown');
    const key = 'rate:' + who + ':' + new Date().toISOString().slice(0, 13);
    const n = parseInt((await env.REPORTS.get(key)) || '0', 10);
    if (n >= 20) return new Response('too many', { status: 429 });
    await env.REPORTS.put(key, String(n + 1), { expirationTtl: 7200 });
    await env.REPORTS.put('report:' + new Date().toISOString() + ':' + (await sha(text + Math.random())), JSON.stringify(body), { expirationTtl: 60 * 60 * 24 * 90 });
  }
  console.log('report', JSON.stringify(body));
  return new Response(null, { status: 204 });
}
// Latest release from GitHub, kept in memory for 10 minutes (a failed call is remembered for 90 seconds so GitHub's anonymous limit is not hammered).
// The Cache API is not used: it does not work on *.workers.dev addresses.
let MEM = { data: null, exp: 0 };
async function latest() {
  const now = Date.now();
  if (now < MEM.exp) return MEM.data;
  const old = MEM.data;
  try {
    const g = await fetch('https://api.github.com/repos/' + REPO + '/releases/latest', { headers: { 'User-Agent': 'nextchair-worker', 'Accept': 'application/vnd.github+json' } });
    if (!g.ok) throw new Error('github ' + g.status);
    const j = await g.json();
    const a = (j.assets || []).find(x => /^nextchair-[0-9.]+-full\.zip$/.test(x.name));
    const out = { tag: j.tag_name, date: (j.published_at || '').slice(0, 10), notes: String(j.body || '').slice(0, 1500), url: a ? a.browser_download_url : '', size: a ? a.size : 0, page: j.html_url };
    MEM = { data: out, exp: now + 600000 };
    return out;
  } catch (e) {
    MEM = { data: old, exp: now + 90000 };
    return old;
  }
}
const esc = s => String(s).replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
function page(L) {
  const mb = L.size ? (L.size / 1048576).toFixed(1) + ' MB' : '';
  const body = L.url
    ? '<a class="btn" href="/download">다운로드 (' + esc(L.tag) + (mb ? ', ' + mb : '') + ')</a><p class="meta">배포일 ' + esc(L.date) + '</p>' + (L.notes ? '<h2>바뀐 점</h2><pre>' + esc(L.notes) + '</pre>' : '')
    : L.tag
      ? '<p>설치 파일을 찾지 못했습니다. <a href="' + esc(L.page || 'https://github.com/' + REPO + '/releases/latest') + '">릴리스 페이지</a>에서 받아 주세요.</p>'
      : '<p>버전 정보를 불러오지 못했습니다. 잠시 후 다시 열어 보시거나 <a href="https://github.com/' + REPO + '/releases/latest">릴리스 페이지</a>에서 받아 주세요.</p>';
  return '<!doctype html><html lang="ko"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>넥스트체어 다운로드</title>' +
    '<style>body{font-family:system-ui,"Malgun Gothic",sans-serif;max-width:640px;margin:32px auto;padding:0 16px;color:#222}h1{font-size:22px}.btn{display:inline-block;background:#2563eb;color:#fff;padding:14px 22px;border-radius:8px;text-decoration:none;font-weight:600}.meta{color:#666;font-size:14px}pre{white-space:pre-wrap;background:#f4f4f5;padding:12px;border-radius:8px;font-size:13px}</style></head><body>' +
    '<h1>넥스트체어 NextChair</h1><p>최신 버전 <b>' + esc(L.tag || '?') + '</b></p>' + body +
    '<p class="meta">받은 zip을 풀고 NextChair.cmd를 실행하세요. 이미 쓰고 있다면 프로그램의 [설정 ▾] → 업데이트 확인으로 갱신됩니다.</p></body></html>';
}
export default {
  async fetch(req, env) {
    const path = new URL(req.url).pathname;
    if (req.method === 'POST') return path === '/report' ? report(req, env) : new Response('not found', { status: 404 });
    if (req.method !== 'GET') return new Response('method not allowed', { status: 405 });
    if (path !== '/' && path !== '/download') return new Response('not found', { status: 404 });
    const L = await latest();
    if (path === '/download') return Response.redirect('https://github.com/' + REPO + '/releases/latest/download/nextchair-full.zip', 302);   // fixed asset name: no API call needed
    return new Response(page(L || { tag: '', date: '', notes: '', url: '', size: 0, page: '' }), { headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'max-age=60' } });
  },
};
