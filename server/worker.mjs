// SPDX-License-Identifier: GPL-3.0-or-later
// Problem report inbox (Cloudflare Worker + D1). Same problem = one row with a count, plus up to three full samples.
// Keeps no IP addresses and no user identifiers. Nothing can be read through it: only the owner's own Cloudflare
// login can (see weekly.mjs). Old samples are deleted after 90 days.
const FIELDS = { format: 4, kind: 16, neoproton: 16, build: 16, appid: 12, exe: 80, exit: 12, seconds: 8, runner: 40, graphics: 24,
  macos: 16, mac: 24, chip: 40, ram_gb: 4, signature: 16, log: 24000 };

// Per day, for everybody together. Above it reports are dropped (the sender is told "ok" and does not try again).
const PER_DAY = { reports: 20000, problems: 400, samples: 300 };
const SHAPE = { kind: /^[a-z0-9-]{1,16}$/, appid: /^\d{1,12}$/, build: /^\d{1,16}$/, exit: /^-?\d{1,11}$/, seconds: /^\d{1,8}$/,
  ram_gb: /^\d{1,4}$/, signature: /^[0-9a-f]{1,16}$/, neoproton: /^[\w.-]{1,16}$/, macos: /^[\d.]{1,16}$/,
  exe: /^[\w .()+\-\[\]&']{1,80}$/, runner: /^[\w .-]{0,40}$/, graphics: /^[\w .+-]{0,24}$/, mac: /^[\w .-]{0,24}$/, chip: /^[\w ().@-]{0,40}$/ };

export function clean(input) {
  if (!input || typeof input !== 'object' || Array.isArray(input)) return null;
  const r = {};
  for (const [k, max] of Object.entries(FIELDS)) {
    if (typeof input[k] !== 'string') return null;
    // no control characters (also the 8-bit ones) and nothing that changes the direction of text
    r[k] = input[k].slice(-max).replace(/[\u0000-\u0008\u000b-\u001f\u007f-\u009f\u200e\u200f\u202a-\u202e\u2066-\u2069]/g, '');
  }
  if (r.format !== '1') return null;
  for (const [k, shape] of Object.entries(SHAPE)) if (!shape.test(r[k])) return null;
  // second pass, in case an old app missed something
  r.log = r.log.replace(/[\w.%+-]+@[\w-]+\.[\w.]+/g, '<mail>').replace(/\b7656119\d{10}\b/g, '<steamid>')
    .replace(/\/Users\/[^/\s"']+/g, '~').replace(/\b(?:\d{1,3}\.){3}\d{1,3}\b/g, '<ip>');
  return r;
}
// One sender = one IPv4 address or one IPv6 /64 (a home line has a whole /64).
const sender = ip => ip.includes(':') ? ip.split(':').slice(0, 4).join(':') : ip;

export default {
  async fetch(req, env) {
    if (req.method !== 'POST') return new Response('NeoProton problem reports', { status: 405 });
    if (!(req.headers.get('content-type') || '').startsWith('application/json')) return new Response('bad report', { status: 400 });
    if (Number(req.headers.get('content-length') || 0) > 64000) return new Response('too large', { status: 413 });
    if (env.LIMIT && !(await env.LIMIT.limit({ key: sender(req.headers.get('cf-connecting-ip') || '-') })).success)
      return new Response('slow down', { status: 429 });
    const text = await req.text();
    if (text.length > 64000) return new Response('too large', { status: 413 });
    let r; try { r = clean(JSON.parse(text)); } catch { r = null; }
    if (!r) return new Response('bad report', { status: 400 });
    const day = new Date().toISOString().slice(0, 10);
    try {
      const [today, known, kept] = await env.DB.batch([
        env.DB.prepare('SELECT reports, samples, problems FROM days WHERE day = ?').bind(day),
        env.DB.prepare('SELECT 1 FROM problems WHERE signature = ?').bind(r.signature),
        env.DB.prepare('SELECT count(*) AS n FROM samples WHERE signature = ?').bind(r.signature),
      ]);
      const t = today.results[0] || { reports: 0, samples: 0, problems: 0 }, isNew = known.results.length === 0;
      if (t.reports >= PER_DAY.reports || (isNew && t.problems >= PER_DAY.problems)) return new Response('ok');
      const sample = kept.results[0].n < 3 && t.samples < PER_DAY.samples;
      const work = [
        env.DB.prepare(`INSERT INTO days (day, reports, samples, problems) VALUES (?1, 1, ?2, ?3)
          ON CONFLICT (day) DO UPDATE SET reports = reports + 1, samples = samples + ?2, problems = problems + ?3`).bind(day, sample ? 1 : 0, isNew ? 1 : 0),
        env.DB.prepare(`INSERT INTO problems (signature, kind, appid, exe, exit, count, first_day, last_day, first_build, last_build)
          VALUES (?1, ?2, ?3, ?4, ?5, 1, ?6, ?6, ?7, ?7) ON CONFLICT (signature) DO UPDATE SET count = count + 1, last_day = ?6,
          last_build = CASE WHEN CAST(?7 AS INTEGER) > CAST(last_build AS INTEGER) THEN ?7 ELSE last_build END`)
          .bind(r.signature, r.kind, r.appid, r.exe, r.exit, day, r.build),
      ];
      if (sample) work.push(env.DB.prepare('INSERT INTO samples (signature, day, report) VALUES (?, ?, ?)').bind(r.signature, day, JSON.stringify(r)));
      await env.DB.batch(work);
    } catch { return new Response('try later', { status: 503 }); }
    return new Response('ok');
  },
  async scheduled(_, env) {
    const old = new Date(Date.now() - 90 * 864e5).toISOString().slice(0, 10);
    await env.DB.batch(['samples WHERE day', 'problems WHERE last_day', 'days WHERE day'].map(w => env.DB.prepare(`DELETE FROM ${w} < ?`).bind(old)));
  },
};
