/**
 * Bot Telegram "DnTiktok Bot" (@DnTiktokbot) — Cloudflare Worker (ES Module).
 *
 * Bot downloader video TikTok — SEMUA lewat TOMBOL (reply keyboard + inline
 * keyboard), tanpa perintah slash (permintaan pengguna). Perintah lama tetap
 * jalan sebagai alias, tapi antarmukanya tombol.
 *
 * Fitur pengguna:
 * - 📥 Download Video : kirim link TikTok / Douyin / direct .mp4 → bot balas
 *   video HD tanpa watermark bila tersedia (+ tombol versi watermark & musik).
 * - 📁 Video Saya : setiap video tersimpan OTOMATIS ke database video di
 *   GitHub (telegram-bot/data/videos/<userId>.json, commit Contents API —
 *   butuh env GITHUB_TOKEN; tanpa itu fallback KV/memori). Daftar bisa
 *   dibuka & dikirim ulang kapan saja lewat file_id (tidak hilang).
 *
 * Fitur admin (semua lewat tombol):
 * - 🛠 Panel Admin : statistik, pengguna, broadcast, maintenance, webhook,
 *   daftar banned.
 *
 * ANTI-DIAM (tidak pernah tanpa respon):
 * - setiap callback DIJAWAB (answerCallbackQuery) sebelum diproses;
 * - setiap pesan (teks / bukan teks / tak dikenal) SELALU dibalas sesuatu;
 * - semua langkah beri umpan balik: "⏳ Video sedang didownload…" diedit
 *   berkala (rantai 4 sumber: tikwm GET/POST → API mobile TikTok → web
 *   TikTok) lalu jadi hasil / gagal dengan tombol 🔄 Coba Lagi;
 * - semua fetch diberi batas waktu, error di laporkan ke pengguna (bukan diam);
 * - crash tak terduga pun tetap dikirim pesan ke pengguna + dicatat statistik.
 *
 * Konfigurasi environment (variabel/secret worker, TIDAK di-hardcode):
 * - BOT_TOKEN  (WAJIB)  : token bot dari @BotFather — JANGAN di-commit.
 * - ADMIN_ID   (opsional): ID Telegram admin, pisah koma. Default: 7545471466.
 * - WORKER_URL (opsional): URL publik worker; otomatis dari request bila kosong.
 * - WEBHOOK_SECRET (opsional): secret_token webhook untuk verifikasi.
 * - KV         (opsional TAPI DISARANKAN): binding Cloudflare KV supaya data
 *   pengguna & statistik permanen. Tanpa KV data hilang saat worker restart.
 * - GITHUB_TOKEN (opsional): token GitHub (scope repo/contents) untuk DATABASE
 *   di repo — Video Saya: telegram-bot/data/videos/<userId>.json, Total User:
 *   telegram-bot/data/users.json, Diagnostik unduhan: telegram-bot/data/diag.json.
 *   Tanpa ini data hanya di KV/memori.
 * - GITHUB_REPO (opsional): repo database, default "Ris-Project/apkdrama".
 * - CORS_PROXY (opsional): URL proxy JSON pribadi (mis. Google Apps Script)
 *   untuk mengakses tikwm bila IP Cloudflare Workers diblokir. Format:
 *   "...exec?url=" (URL target di-append ter-encode) atau berisi "{url}".
 *
 * Endpoint:
 * - POST /          : webhook Telegram (dipanggil Telegram).
 * - GET /           : halaman status + AUTO SET WEBHOOK (buka sekali di browser).
 * - GET /setwebhook : paksa set ulang webhook.
 *
 * TANPA CLOUDFLARE_API_TOKEN / CLOUDFLARE_ACCOUNT_ID (permintaan pengguna):
 * deploy kodenya otomatis lewat Cloudflare Workers Builds (connect to Git),
 * sisanya (test respon, set webhook, notifikasi admin) otomatis oleh workflow
 * .github/workflows/bot-check.yml yang hanya butuh secret Telegram.
 */

const DEFAULT_ORIGIN = 'https://apkdrama.evoslemon832.workers.dev';
const DEFAULT_ADMIN_IDS = '7545471466';
const TIKWM_API = 'https://www.tikwm.com/api/';

/* API mobile TikTok (tanpa key, tanpa pihak ketiga) — dipakai sebagai
   fallback bila tikwm memblokir IP egress Cloudflare Workers (terjadi
   sejak ±28-29 Des 2026: semua request Worker ke tikwm gagal, padahal
   dari IP biasa tikwm normal). Beberapa host dicoba bergantian. */
const TIKTOK_MOBILE_HOSTS = [
  'https://api16-normal-c-useast1a.tiktokv.com',
  'https://api22-normal-c-useast2a.tiktokv.com',
  'https://api16-normal-c-useast2a.tiktokv.com',
];
const BROWSER_UA =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';
const TELEGRAM_FILE_LIMIT = 45 * 1024 * 1024;
const ADMIN_CONTACT = 'https://t.me/RiswanTSM';

const BOT_TITLE = 'DnTiktok Bot';
const BOT_USERNAME = '@DnTiktokbot';

/** Label tombol reply keyboard — dipakai juga sebagai pemicu aksi.
    Emoji kotak warna di depan label DIHAPUS (permintaan pengguna:
    bukan warna emot — tombol tampil standar tema Telegram, karena
    API Telegram memang tidak bisa mewarnai tombol). */
const BTN_DOWNLOAD = '📥 Download Video';
const BTN_VIDS = '📁 Video Saya';
const BTN_ADMIN = '🛠 Panel Admin';
const BTN_STATS = '📊 Statistik';

/** Prefix callback fitur LAMA yang sudah dihapus — diberi pesan jelas. */
const LEGACY_CALLBACKS = /^(drama:|ep:|apk:|vset:|vnew$|cat$|ad:manage|adm:drama:|del:)/;

/** Lapisan memori (fallback bila KV tidak dipasang). */
const mem = new Map();

let webhookCache = { origin: '', checkedAt: 0, info: null };

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/* Dedupe update Telegram (KV): true bila update ini SUDAH selesai diproses
   dalam 3 menit terakhir (redelivery Telegram). Penandaan dilakukan setelah
   proses selesai — bila proses gagal/terputus, Telegram boleh mengulang. */
async function isHandledRecently(env, updateId) {
  if (updateId == null) return false;
  const raw = await store.get(env, `handled:${updateId}`);
  if (!raw) return false;
  try {
    return Date.now() - (JSON.parse(raw).at || 0) < 3 * 60_000;
  } catch (_) {
    return true;
  }
}

/* ------------------------------------------------------------------ */
/* Penyimpanan: KV bila ada, memori bila tidak                         */
/* ------------------------------------------------------------------ */

const store = {
  async get(env, key) {
    if (env.KV) {
      try {
        const v = await env.KV.get(key);
        if (v !== null) return v;
      } catch (_) {
        /* KV bermasalah -> jatuh ke memori */
      }
    }
    return mem.has(key) ? mem.get(key) : null;
  },
  async put(env, key, value) {
    mem.set(key, value);
    if (env.KV) {
      try {
        await env.KV.put(key, value);
      } catch (_) {
        /* biarkan memori yang menyimpan */
      }
    }
  },
  async del(env, key) {
    mem.delete(key);
    if (env.KV) {
      try {
        await env.KV.delete(key);
      } catch (_) {}
    }
  },
};

async function getJson(env, key, fallback) {
  const raw = await store.get(env, key);
  if (raw === null || raw === undefined) return fallback;
  try {
    return JSON.parse(raw);
  } catch (_) {
    return fallback;
  }
}

async function putJson(env, key, value) {
  await store.put(env, key, JSON.stringify(value));
}

/* ------------------------------------------------------------------ */
/* API Telegram                                                        */
/* ------------------------------------------------------------------ */

async function tg(env, method, payload = {}) {
  let res;
  try {
    res = await fetch(`https://api.telegram.org/bot${env.BOT_TOKEN}/${method}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload),
      signal: AbortSignal.timeout(30_000),
    });
  } catch (err) {
    return { ok: false, description: `jaringan: ${err.message}` };
  }
  try {
    return await res.json();
  } catch (_) {
    return { ok: false, description: `HTTP ${res.status}` };
  }
}

function escapeHtml(s) {
  return String(s ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;');
}

function mainKeyboard(admin) {
  const rows = [[{ text: BTN_DOWNLOAD }, { text: BTN_VIDS }]];
  if (admin) rows.push([{ text: BTN_ADMIN }, { text: BTN_STATS }]);
  return {
    keyboard: rows,
    resize_keyboard: true,
    is_persistent: true,
    input_field_placeholder: 'Kirim link TikTok di sini…',
  };
}

/* Banner menu utama — kotak rapi dalam blok monospace. */
function banner() {
  return (
    '<pre>╔═════════════════════════════\n' +
    '║  ⚡ DWONLOD VIDIO TIKTOK ⚡\n' +
    '║        ' +
    BOT_USERNAME +
    '\n' +
    '╚═════════════════════════════</pre>'
  );
}

const DIVIDER = '━━━━━━━━━━━━━━━━━━━━━━━';

/* ------------------------------------------------------------------ */
/* Kredit developer — mengikuti ID admin OTOMATIS                      */
/* ------------------------------------------------------------------ */

/* Diambil dari ADMIN_ID lewat getChat (nama + @username), di-cache 10 menit.
   Ganti ADMIN_ID di dashboard → kredit Developer ikut berubah sendiri.
   Bila getChat gagal (admin belum pernah /start bot), pakai fallback. */
const DEV_FALLBACK = { username: 'RiswanTSM', name: 'RiswanTSM', link: 'https://t.me/RiswanTSM' };
const devCache = { id: '', info: null, at: 0 };

async function developerInfo(env) {
  const id = adminIds(env)[0] || DEFAULT_ADMIN_IDS;
  const now = Date.now();
  if (devCache.id === id && devCache.info && now - devCache.at < 10 * 60_000) {
    return devCache.info;
  }
  let info = DEV_FALLBACK;
  try {
    const r = await tg(env, 'getChat', { chat_id: id });
    if (r?.ok && r.result) {
      const res = r.result;
      if (res.username) {
        info = {
          username: res.username,
          name: res.first_name || res.title || res.username,
          link: `https://t.me/${res.username}`,
        };
      } else {
        info = { username: '', name: res.first_name || res.title || `ID ${id}`, link: '' };
      }
    }
  } catch (_) {
    /* tetap pakai fallback */
  }
  devCache.id = id;
  devCache.info = info;
  devCache.at = now;
  return info;
}

async function developerLine(env) {
  const d = await developerInfo(env);
  return d.link
    ? `🛠 Developer: <a href="${d.link}">@${escapeHtml(d.username)}</a>`
    : `🛠 Developer: ${escapeHtml(d.name)}`;
}

async function adminContactUrl(env) {
  const d = await developerInfo(env);
  return d.link || ADMIN_CONTACT;
}

/* Kirim menu sebagai FOTO banner (asset worker) — bila gagal, pemanggil
   otomatis jatuh ke banner teks. */
async function sendBannerPhoto(env, chatId, caption, keyboard) {
  try {
    if (!env.ASSETS) return false;
    const assetRes = await env.ASSETS.fetch(new URL('https://assets.local/banner.jpg'));
    if (!assetRes?.ok) return false;
    const buf = await assetRes.arrayBuffer();
    const form = new FormData();
    form.append('chat_id', String(chatId));
    form.append('photo', new Blob([buf], { type: 'image/jpeg' }), 'banner.jpg');
    form.append('caption', String(caption).slice(0, 1024));
    form.append('parse_mode', 'HTML');
    if (keyboard) form.append('reply_markup', JSON.stringify(keyboard));
    const up = await fetch(`https://api.telegram.org/bot${env.BOT_TOKEN}/sendPhoto`, {
      method: 'POST',
      body: form,
      signal: AbortSignal.timeout(30_000),
    });
    const res = await up.json();
    return res?.ok === true;
  } catch (_) {
    return false;
  }
}

/* ------------------------------------------------------------------ */
/* Identitas admin & status pengguna                                   */
/* ------------------------------------------------------------------ */

function adminIds(env) {
  return String(env.ADMIN_ID || DEFAULT_ADMIN_IDS)
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);
}

function isAdmin(env, userId) {
  return userId != null && adminIds(env).includes(String(userId));
}

async function registerUser(env, from) {
  if (!from || !from.id) return;
  const key = `user:${from.id}`;
  const existing = await getJson(env, key, null);
  if (existing) return;
  await putJson(env, key, {
    id: from.id,
    name: from.first_name || '',
    username: from.username || '',
    joined: new Date().toISOString(),
    downloads: 0,
  });
  const index = await getJson(env, 'users:index', []);
  if (!index.includes(from.id)) {
    index.push(from.id);
    await putJson(env, 'users:index', index.slice(-5000));
  }
  // Database pengguna di GitHub (total user permanen) — sekali per pengguna.
  await saveUserToGitHubDb(env, from);
}

async function isBanned(env, userId) {
  if (userId == null) return false;
  return (await store.get(env, `ban:${userId}`)) === '1';
}

async function maintenanceOn(env) {
  return (await store.get(env, 'config:maintenance')) === '1';
}

async function bumpStats(env, field) {
  const stats = await getJson(env, 'stats:global', {
    downloads: 0,
    tiktok: 0,
    direct: 0,
    errors: 0,
  });
  stats[field] = (stats[field] || 0) + 1;
  if (field !== 'errors') stats.downloads = (stats.downloads || 0) + 1;
  await putJson(env, 'stats:global', stats);
}

async function bumpUserDownloads(env, userId) {
  const key = `user:${userId}`;
  const user = await getJson(env, key, null);
  if (!user) return;
  user.downloads = (user.downloads || 0) + 1;
  await putJson(env, key, user);
}

/* ------------------------------------------------------------------ */
/* Webhook otomatis                                                    */
/* ------------------------------------------------------------------ */

async function ensureWebhook(env, origin, force = false) {
  const now = Date.now();
  const fresh =
    !force && webhookCache.origin === origin && now - webhookCache.checkedAt < 5 * 60_000;
  if (fresh) return webhookCache.info;

  const info = await tg(env, 'getWebhookInfo');
  const result = info?.result ?? {};
  const want = `${origin}/`;
  const healthy = result.url === want && !result.last_error_message;
  if (!healthy && !/localhost|127\.0\.0\.1/.test(origin)) {
    await tg(env, 'setWebhook', {
      url: want,
      allowed_updates: ['message', 'callback_query'],
      drop_pending_updates: false,
    });
    const after = await tg(env, 'getWebhookInfo');
    webhookCache = { origin, checkedAt: now, info: after?.result ?? result };
  } else {
    webhookCache = { origin, checkedAt: now, info: result };
  }
  return webhookCache.info;
}

function workerOrigin(env, requestUrl) {
  if (env.WORKER_URL) return String(env.WORKER_URL).replace(/\/+$/, '');
  return requestUrl.origin;
}

/* ------------------------------------------------------------------ */
/* Router HTTP                                                         */
/* ------------------------------------------------------------------ */

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    try {
      if (request.method === 'POST' && (url.pathname === '/' || url.pathname === '/webhook')) {
        if (env.WEBHOOK_SECRET) {
          const got = request.headers.get('x-telegram-bot-api-secret-token');
          if (got !== env.WEBHOOK_SECRET) {
            return new Response('forbidden', { status: 403 });
          }
        }
        if (!env.BOT_TOKEN) return new Response('BOT_TOKEN belum diset', { status: 200 });
        const update = await request.json();
        if (await isHandledRecently(env, update?.update_id)) {
          return new Response('OK');
        }
        await handleUpdate(update, env);
        if (update?.update_id != null) {
          await store.put(env, `handled:${update.update_id}`, JSON.stringify({ at: Date.now() }));
        }
        return new Response('OK');
      }

      if (request.method === 'GET') {
        if (url.pathname === '/probe') {
          return await probeFetch(url);
        }
        if (url.pathname === '/setwebhook') {
          const origin = workerOrigin(env, url);
          const info = await ensureWebhook(env, origin, true);
          return await statusPage(env, origin, info, true);
        }
        if (url.pathname === '/' || url.pathname === '/status') {
          const origin = workerOrigin(env, url);
          const info = await ensureWebhook(env, origin, false);
          return await statusPage(env, origin, info, false);
        }
      }
      return new Response('Not found', { status: 404 });
    } catch (err) {
      return new Response(`Error: ${escapeHtml(err.message)}`, { status: 500 });
    }
  },
};

/* ------------------------------------------------------------------ */
/* GET /probe?url=… — uji akses sumber unduhan DARI IP worker ini     */
/* (diagnostik blokir/kuota IP Cloudflare). Hanya host sumber bot     */
/* yang diizinkan — BUKAN proxy terbuka.                               */
/* ------------------------------------------------------------------ */

const PROBE_HOSTS =
  /^(www\.tikwm\.com|tikwm\.com|api16-normal-c-useast1a\.tiktokv\.com|api22-normal-c-useast2a\.tiktokv\.com|api16-normal-c-useast2a\.tiktokv\.com|api19-normal-c-useast1a\.tiktokv\.com|api-h2\.tiktokv\.com|www\.tiktok\.com|vt\.tiktok\.com|vm\.tiktok\.com|ssstik\.io|tikcdn\.io|api\.tiklydown\.eu\.org|api\.codetabs\.com|api\.douyin\.wtf|demo\.douyin\.wtf)$/;

async function probeFetch(url) {
  const json = (obj, status = 200) =>
    new Response(JSON.stringify(obj, null, 2), {
      status,
      headers: { 'Content-Type': 'application/json; charset=utf-8' },
    });
  const target = url.searchParams.get('url');
  if (!target) {
    return json({
      usage: '/probe?url=<URL sumber — hanya host yang diizinkan>',
      hosts: PROBE_HOSTS.source,
    });
  }
  let u;
  try {
    u = new URL(target);
  } catch (_) {
    return json({ error: 'URL tidak valid' }, 400);
  }
  if (!PROBE_HOSTS.test(u.hostname)) {
    return json({ error: 'host tidak diizinkan', host: u.hostname }, 403);
  }
  const t0 = Date.now();
  try {
    const res = await fetch(target, {
      headers: { 'User-Agent': BROWSER_UA, Accept: '*/*' },
      signal: AbortSignal.timeout(15_000),
    });
    const text = (await res.text()).slice(0, 400);
    return json({
      host: u.hostname,
      status: res.status,
      ms: Date.now() - t0,
      finalUrl: res.url,
      head: text,
    });
  } catch (e) {
    return json({
      host: u.hostname,
      error: e?.name === 'TimeoutError' ? 'timeout' : String(e?.message || e),
      ms: Date.now() - t0,
    });
  }
}

/* ------------------------------------------------------------------ */
/* Menu web + status (GET /) — tampilan tombol mengikuti menu web       */
/* milik pengguna (biru penuh atas, 2 kolom warna, hijau penuh bawah). */
/* ------------------------------------------------------------------ */

async function statusPage(env, origin, info, forced) {
  const configured = Boolean(env.BOT_TOKEN);
  const devInfo = await developerInfo(env);
  const ghOk = Boolean(ghConf(env));
  const tu = await totalUsers(env);
  const webhookUrl = info?.url || '-';
  const ok = webhookUrl === `${origin}/`;
  const lastError = info?.last_error_message
    ? `${escapeHtml(info.last_error_message)}`
    : 'tidak ada';
  const pending = info?.pending_update_count ?? 0;

  const html = `<!doctype html>
<html lang="id"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>${BOT_TITLE} — Menu Bot</title>
<style>
  :root{--g:#66c15d;--r:#e26b6b;--b:#4eaef3}
  *{box-sizing:border-box}
  body{background:#fff;color:#223;font-family:system-ui,'Segoe UI',Roboto,sans-serif;
       display:flex;justify-content:center;min-height:100vh;margin:0;padding:18px 14px}
  .wrap{max-width:540px;width:100%}
  .title{text-align:center;margin:6px 2px 16px}
  .title h1{margin:0;font-size:20px;color:#20263a}
  .title .sub{font-size:12.5px;color:#8b95a6;margin-top:4px}
  .menu{display:grid;grid-template-columns:1fr 1fr;gap:8px}
  .btn{display:flex;align-items:center;justify-content:center;gap:7px;min-height:64px;
       border-radius:22px;color:#fff;font-weight:700;font-size:15.5px;text-decoration:none;
       text-align:center;padding:12px 8px;line-height:1.25;transition:transform .06s}
  .btn:active{transform:scale(.98)}
  .full{grid-column:1/-1;min-height:72px;font-size:16.5px}
  .b-g{background:var(--g);box-shadow:0 4px 14px rgba(88,150,80,.3)}
  .b-r{background:var(--r);box-shadow:0 4px 14px rgba(178,84,84,.28)}
  .b-b{background:var(--b);box-shadow:0 4px 14px rgba(62,122,183,.3)}
  .foot{margin-top:16px;border:1px solid #e8ecf2;border-radius:18px;overflow:hidden;background:#fff}
  .foot .r{display:flex;justify-content:space-between;gap:10px;padding:10px 14px;font-size:12.5px;
           border-bottom:1px solid #eef1f5}
  .foot .r:last-child{border-bottom:none}
  .foot .r span{color:#8b95a6;white-space:nowrap}
  .foot b{color:#1f2740;text-align:right;word-break:break-word}
  code{background:#eef2f8;padding:1px 6px;border-radius:6px;word-break:break-all;font-size:11.5px;color:#33507a}
  @media(max-width:420px){.btn{font-size:14.5px;min-height:60px;border-radius:20px}
    .full{min-height:68px;font-size:15.5px}}
</style></head><body><div class="wrap">
<div class="title">
  <h1>${BOT_TITLE}</h1>
  <div class="sub">Bot Telegram downloader TikTok &mdash; ketuk tombol untuk mulai${forced ? ' &middot; webhook diset ulang' : ''}</div>
</div>
<div class="menu">
  <a class="btn b-b full" href="https://t.me/${BOT_USERNAME.slice(1)}" target="_blank" rel="noopener">&#128229; Download Video TikTok</a>
  <a class="btn b-g" href="https://t.me/${BOT_USERNAME.slice(1)}?start=vids" target="_blank" rel="noopener">&#128193; Video Saya</a>
  <a class="btn b-r" href="https://t.me/${BOT_USERNAME.slice(1)}?start=admin" target="_blank" rel="noopener">&#128295; Panel Admin</a>
  <a class="btn b-r" href="https://t.me/${BOT_USERNAME.slice(1)}?start=stats" target="_blank" rel="noopener">&#128202; Statistik</a>
  <a class="btn b-b" href="https://t.me/${BOT_USERNAME.slice(1)}?start=help" target="_blank" rel="noopener">&#10067; Bantuan</a>
  <a class="btn b-b" href="https://t.me/${BOT_USERNAME.slice(1)}?start=pakai" target="_blank" rel="noopener">&#128214; Cara Pakai</a>
  <a class="btn b-g" href="https://t.me/share/url?url=${encodeURIComponent('https://t.me/' + BOT_USERNAME.slice(1))}&amp;text=${encodeURIComponent('Coba ' + BOT_TITLE + ' — download video TikTok tanpa watermark, gratis!')}" target="_blank" rel="noopener">&#127873; Ajak Teman</a>
  <a class="btn b-g full" href="${ADMIN_CONTACT}" target="_blank" rel="noopener">&#128172; Live Chat Admin</a>
</div>
<div class="foot">
  <div class="r"><span>&#9989; Status Bot</span><b>${configured ? (ok ? 'AKTIF &amp; ONLINE' : 'webhook belum aktif') : 'BOT_TOKEN belum diset'}</b></div>
  <div class="r"><span>&#9888;&#65039; Error terakhir</span><b>${lastError}</b></div>
  <div class="r"><span>&#128228; Update tertunda</span><b>${pending} update</b></div>
  <div class="r"><span>&#128101; Total pengguna</span><b>${tu.total} pengguna${tu.via === 'github' ? '' : ' (lokal)'}</b></div>
  <div class="r"><span>&#128190; Database video</span><b>${ghOk ? 'GitHub (permanen)' : 'lokal &mdash; set GITHUB_TOKEN'}</b></div>
  <div class="r"><span>&#128295; Proxy unduhan</span><b>${env.CORS_PROXY ? 'terpasang' : 'opsional (ssstik aktif)'}</b></div>
  <div class="r"><span>URL webhook</span><code>${escapeHtml(webhookUrl)}</code></div>
  <div class="r"><span>Token bot</span><b>${configured ? 'terpasang' : 'BELUM diset'}</b></div>
  <div class="r"><span>Penyimpanan</span><b>${env.KV ? 'Cloudflare KV (permanen)' : 'memori &mdash; pasang KV'}</b></div>
  <div class="r"><span>Admin</span><b>${escapeHtml(adminIds(env).join(', '))}</b></div>
  <div class="r"><span>Developer</span><b>${escapeHtml(devInfo.username ? '@' + devInfo.username : devInfo.name)}</b></div>
  ${configured ? '' : `<div class="r"><span>Cara setup</span><b>set variabel <code>BOT_TOKEN</code></b></div>`}
</div>
</div></body></html>`;

  return new Response(html, {
    headers: { 'Content-Type': 'text/html; charset=utf-8' },
  });
}

/* ------------------------------------------------------------------ */
/* Penanganan update Telegram                                          */
/* ------------------------------------------------------------------ */

async function handleUpdate(update, env) {
  let chatId = null;
  try {
    if (update.callback_query) {
      await handleCallback(update.callback_query, env);
      return;
    }
    const msg = update.message;
    if (!msg) return;
    chatId = msg.chat.id;
    const from = msg.from;

    await registerUser(env, from);
    const admin = isAdmin(env, from?.id);

    if (await isBanned(env, from?.id)) {
      await tg(env, 'sendMessage', {
        chat_id: chatId,
        text: '⛔ Anda diblokir dari bot ini. Hubungi admin bila ini salah.',
      });
      return;
    }
    if (!admin && (await maintenanceOn(env))) {
      await tg(env, 'sendMessage', {
        chat_id: chatId,
        text: '🛠 Bot sedang maintenance sebentar. Coba lagi nanti ya.',
      });
      return;
    }

    const text = (msg.text || '').trim();

    // Pesan TANPA teks (stiker/foto/voice/video…) — SELALU dibalas (anti-diam).
    if (!text) {
      await tg(env, 'sendMessage', {
        chat_id: chatId,
        text:
          '💌 Saya hanya bisa memproses <b>link video</b>.\n\n' +
          'Kirim link TikTok / Douyin / direct .mp4, atau pakai tombol di bawah 👇',
        parse_mode: 'HTML',
        reply_markup: mainKeyboard(admin),
      });
      return;
    }

    // Lanjutan alur broadcast (jawaban ForceReply admin).
    if (admin) {
      const done = await continueAdminFlow(env, msg, text);
      if (done) return;
    }

    await routeText(env, msg, text, admin);
  } catch (err) {
    // Jangan pernah balas 500 ke Telegram — tapi jangan diam juga:
    // laporkan ke pengguna dan catat statistiknya.
    await bumpStats(env, 'errors');
    if (chatId != null) {
      await tg(env, 'sendMessage', {
        chat_id: chatId,
        text: '⚠️ Terjadi kesalahan di server bot. Coba ulangi ya — kalau tetap gagal, ketuk 🔄 Coba Lagi.',
      });
    }
  }
}

function isButtonLabel(text) {
  return [BTN_DOWNLOAD, BTN_VIDS, BTN_ADMIN, BTN_STATS].includes(text);
}

async function adminOnlyMsg(env, chatId) {
  return tg(env, 'sendMessage', {
    chat_id: chatId,
    text: '🔒 Menu ini khusus admin.',
    reply_markup: mainKeyboard(false),
  });
}

async function routeText(env, msg, text, admin) {
  const chatId = msg.chat.id;

  // Deep link dari menu web (t.me/<bot>?start=…): "/start <fitur>"
  // → langsung buka fiturnya, sama seperti menekan tombol di keyboard bot.
  if (text.startsWith('/start') && /\s/.test(text)) {
    const p = text.split(/\s+/)[1].toLowerCase();
    if (p === 'vids' || p === 'video') return sendLibrary(env, chatId, msg.from?.id);
    if (p === 'admin' || p === 'panel') return admin ? sendAdminPanel(env, chatId) : adminOnlyMsg(env, chatId);
    if (p === 'stats') return admin ? sendStats(env, chatId) : adminOnlyMsg(env, chatId);
    if (p === 'help') return sendHelp(env, chatId);
    if (p === 'pakai' || p === 'cara') return sendStart(env, chatId, admin);
    // param tak dikenal → lanjut ke menu /start biasa di bawah.
  }

  // Tombol reply keyboard (utama) & alias perintah lama.
  switch (text) {
    case BTN_DOWNLOAD:
    case '/download':
      await sendDownloadHelp(env, chatId);
      return;
    case BTN_VIDS:
      await sendLibrary(env, chatId, msg.from?.id);
      return;
    case '/help':
    case '/start':
      await sendStart(env, chatId, admin);
      return;
    case BTN_ADMIN:
    case '/admin':
      if (admin) await sendAdminPanel(env, chatId);
      else {
        await tg(env, 'sendMessage', {
          chat_id: chatId,
          text: '🔒 Menu ini khusus admin.',
          reply_markup: mainKeyboard(false),
        });
      }
      return;
    case BTN_STATS:
    case '/stats':
      if (admin) await sendStats(env, chatId);
      else {
        await tg(env, 'sendMessage', {
          chat_id: chatId,
          text: '🔒 Menu ini khusus admin.',
          reply_markup: mainKeyboard(false),
        });
      }
      return;
  }

  // Alias perintah (tetap didukung walau UI-nya tombol).
  if (text.startsWith('/')) {
    const [cmdRaw, ...rest] = text.split(/\s+/);
    const cmd = cmdRaw.split('@')[0].toLowerCase();
    const arg = rest.join(' ').trim();
    if (cmd === '/id') {
      await tg(env, 'sendMessage', {
        chat_id: chatId,
        text: `🆔 ID Telegram Anda: <code>${msg.from?.id}</code>`,
        parse_mode: 'HTML',
      });
      return;
    }
    if (admin) {
      if (cmd === '/users') return sendUsers(env, chatId, arg);
      if (cmd === '/broadcast') return doBroadcast(env, chatId, arg);
      if (cmd === '/ban') return doBan(env, chatId, arg, true);
      if (cmd === '/unban') return doBan(env, chatId, arg, false);
      if (cmd === '/maintenance') return doMaintenance(env, chatId, arg);
      if (cmd === '/webhook') return sendWebhookInfo(env, chatId);
    }
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text: '❓ Perintah tidak dikenal. Pakai tombol di bawah 👇 atau langsung kirim link TikTok.',
      reply_markup: mainKeyboard(admin),
    });
    return;
  }

  // Link video → unduh TikTok/direct.
  if (/^https?:\/\//i.test(text)) {
    await processLink(env, chatId, msg.from, text);
    return;
  }

  // Teks lain — SELALU dibalas (anti-diam).
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text:
      '👋 Untuk mengunduh video, <b>kirim linknya saja</b> langsung ke chat ini.\n\n' +
      'Contoh:\n<code>https://vt.tiktok.com/xxxxxxx/</code>',
    parse_mode: 'HTML',
    reply_markup: mainKeyboard(admin),
  });
}

/* ------------------------------------------------------------------ */
/* Menu utama & bantuan                                                */
/* ------------------------------------------------------------------ */

async function sendStart(env, chatId, admin) {
  const dev = await developerLine(env);
  const tu = await totalUsers(env);
  const caption =
    `📖 <b>Cara pakai — 3 langkah:</b>\n` +
    `1️⃣ Klik tombol <b>📥 Download Video</b>\n` +
    `2️⃣ Kirim link TikTok / Douyin / .mp4\n` +
    `3️⃣ Bot langsung balas videonya ✨\n\n` +
    `${DIVIDER}\n` +
    `✅ HD tanpa watermark (bila tersedia)\n` +
    `💧 Ada tombol versi watermark\n` +
    `🎵 Bisa ambil musik latarnya\n` +
    `📁 Video tersimpan otomatis di <b>Video Saya</b>\n` +
    `${DIVIDER}\n` +
    `👥 Total pengguna: <b>${tu.total}</b>\n` +
    `📌 ${dev}`;
  // Menu utama = FOTO banner; bila gagal, jatuh ke banner teks.
  if (await sendBannerPhoto(env, chatId, caption, mainKeyboard(admin))) return;
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text: banner() + '\n\n' + caption,
    parse_mode: 'HTML',
    reply_markup: mainKeyboard(admin),
  });
}

async function sendHelp(env, chatId) {
  const dev = await developerLine(env);
  const caption =
    `❓ <b>Bantuan</b>\n\n` +
    `📥 <b>Download Video</b>\n` +
    `Kirim link videonya langsung ke chat ini:\n` +
    `• TikTok / Douyin — contoh: <code>https://vt.tiktok.com/xxxx/</code> atau link lengkap\n` +
    `• Direct link .mp4\n\n` +
    `Hasilnya:\n` +
    `• 🎬 Video HD tanpa watermark (bila tersedia)\n` +
    `• 💧 Tombol <b>Versi Watermark</b> &amp; <b>🎵 Musik Latar</b> di bawah video\n` +
    `• 📁 Otomatis tersimpan di <b>Video Saya</b> — kirim ulang kapan saja\n\n` +
    `⚠️ Video harus <b>publik</b> — akun privat tidak bisa diambil.\n` +
    `🔄 Gagal? Ketuk tombol <b>🔄 Coba Lagi</b>.\n\n` +
    `📌 ${dev}`;
  if (await sendBannerPhoto(env, chatId, caption, mainKeyboard(false))) return;
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text: banner() + '\n\n' + caption,
    parse_mode: 'HTML',
    reply_markup: mainKeyboard(false),
  });
}

async function sendDownloadHelp(env, chatId) {
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text:
      '📥 <b>Download Video</b>\n\n' +
      'Sekarang <b>kirim link</b> videonya ke chat ini:\n' +
      '• TikTok / Douyin (contoh: <code>https://vt.tiktok.com/xxxx</code>)\n' +
      '• Direct link .mp4\n\n' +
      'Bot langsung balas videonya 🎬',
    parse_mode: 'HTML',
  });
}

/* ------------------------------------------------------------------ */
/* Unduhan TikTok / direct                                             */
/* ------------------------------------------------------------------ */

function detectPlatform(link) {
  if (/tiktok\.com|douyin\.com/i.test(link)) return 'tiktok';
  if (/\.(mp4|mov|m4v|mkv|webm)(\?|$)/i.test(link)) return 'direct';
  return null;
}

async function processLink(env, chatId, from, link) {
  const platform = detectPlatform(link);
  if (!platform) {
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text:
        '❌ Link belum didukung. Saat ini saya bisa:\n' +
        '• TikTok / Douyin\n• Direct link .mp4',
      reply_markup: mainKeyboard(isAdmin(env, from?.id)),
    });
    return;
  }

  // Ingat link terakhir untuk tombol 🔄 Coba Lagi.
  await putJson(env, `lastlink:${from?.id}`, { link, at: Date.now() });

  // Umpan balik INSTAN — pesan loading "Video sedang didownload" yang
  // diedit berkala selama proses berjalan (tidak pernah diam).
  const wait = await tg(env, 'sendMessage', {
    chat_id: chatId,
    text: '⏳ <b>Video sedang didownload…</b>\n🔎 Mengambil info dari TikTok…',
    parse_mode: 'HTML',
  });
  const waitId = wait.ok ? wait.result.message_id : null;
  const setLoad = async (note) => {
    if (!waitId) return;
    await tg(env, 'editMessageText', {
      chat_id: chatId,
      message_id: waitId,
      text: `⏳ <b>Video sedang didownload…</b>\n${note}`,
      parse_mode: 'HTML',
    });
  };
  const editWait = async (text, markup) => {
    if (!waitId) {
      await tg(env, 'sendMessage', { chat_id: chatId, text, parse_mode: 'HTML', reply_markup: markup || undefined });
      return;
    }
    const payload = { chat_id: chatId, message_id: waitId, text, parse_mode: 'HTML' };
    if (markup) payload.reply_markup = markup;
    const r = await tg(env, 'editMessageText', payload);
    if (!r.ok) {
      await tg(env, 'sendMessage', { chat_id: chatId, text, parse_mode: 'HTML', reply_markup: markup || undefined });
    }
  };

  let result;
  if (platform === 'direct') {
    result = await sendDirect(env, chatId, from, link, setLoad);
  } else {
    result = await sendTiktok(env, chatId, from, link, setLoad);
  }

  if (result.ok) {
    // Chat rapi: placeholder dihapus setelah video terkirim.
    if (waitId) await tg(env, 'deleteMessage', { chat_id: chatId, message_id: waitId });
    return;
  }

  const retryKeyboard = {
    inline_keyboard: [
      [
        { text: '🔄 Coba Lagi', callback_data: 'retry' },
        { text: '🛠 Hubungi Admin', url: await adminContactUrl(env) },
      ],
    ],
  };
  await editWait(
    `❌ <b>Gagal memproses link.</b>\n${escapeHtml(result.reason || 'Sumber video tidak merespon.')}\n\n` +
      `Cek: link valid & video publik, lalu ketuk <b>🔄 Coba Lagi</b>.`,
    retryKeyboard,
  );
  await bumpStats(env, 'errors');
}

async function sendDirect(env, chatId, from, link, setLoad) {
  if (setLoad) await setLoad('📥 Mengambil video dari server sumber…');
  await tg(env, 'sendChatAction', { chat_id: chatId, action: 'upload_video' });
  const sent = await sendVideoByUrl(env, chatId, link, `📥 <b>Video</b>\n📌 ${await developerLine(env)}`, null);
  if (sent.ok) {
    await bumpStats(env, 'direct');
    await bumpUserDownloads(env, from?.id);
    await saveVideoEntry(env, from?.id, {
      id: newVideoId(),
      title: 'Video langsung (.mp4)',
      author: '-',
      dur: '-',
      fileId: sent.fileId || '',
      url: link,
      added: new Date().toISOString(),
    });
    return { ok: true };
  }
  return { ok: false, reason: 'Video langsung tidak bisa diambil (server sumber menolak / terlalu besar).' };
}

async function sendTiktok(env, chatId, from, link, setLoad) {
  // RANTAI MULTI-SUMBER: tikwm kadang memblokir IP Cloudflare Workers
  // (tempat bot ini berjalan) — jadi jangan bergantung pada satu layanan.
  // Urutan: tikwm GET (HD) → tikwm POST → [proxy opsional] → API mobile
  // TikTok langsung → halaman web TikTok. Status tiap sumber ditulis ke
  // pesan loading + dicatat ke data/diag.json bila gagal.
  if (setLoad) await setLoad('🔎 Mengambil info video…');
  const diag = [];
  const d = await resolveTiktokVideo(env, link, setLoad, diag);
  if (!d) {
    await saveDiagEntry(env, { at: new Date().toISOString(), link, outcome: 'gagal-resolve', sources: diag });
    const gagal = diag.filter((x) => x && x.err).map((x) => `${x.src}: ${x.err}`).join(' · ');
    const base =
      'Semua jalur unduhan sedang dibatasi (kuota IP server bot sedang habis ' +
      'atau video privat). Coba lagi beberapa saat ya.';
    let reason = base;
    if (isAdmin(env, from?.id)) {
      reason += `\n\n🩺 Diagnostik: ${gagal || 'tidak ada data'} (detail: telegram-bot/data/diag.json)`;
      if (!env.CORS_PROXY) {
        reason +=
          '\n\n💡 Menambah kestabilan (opsional, 2 menit): proxy unduhan gratis — ' +
          'lihat bagian "Rantai unduhan & Proxy Opsional" di telegram-bot/README.md.';
      }
    } else {
      reason += '\n\nKalau terus gagal, ketuk 🛠 Hubungi Admin.';
    }
    return { ok: false, reason };
  }
  const hd = d.hd || '';
  const nowm = d.nowm || '';
  const wm = d.wm || d.nowm || '';
  const music = d.music || '';
  const author = d.author || '-';
  const dur = formatDuration(d.dur || 0);
  const title = (d.title || '').slice(0, 300);
  const quality = hd ? 'HD tanpa watermark' : 'tanpa watermark';
  const via = d.via ? ` · via ${escapeHtml(d.via)}` : '';

  const caption =
    `🎬 <b>${escapeHtml(title)}</b>\n\n` +
    `👤 Author: ${escapeHtml(author)}\n` +
    `⏱ Durasi: ${dur}\n` +
    `📦 Kualitas: ${quality}${via}\n\n` +
    `📌 ${await developerLine(env)}`;

  await putJson(env, `job:${from?.id}`, { chatId, userId: from?.id, hd, nowm, wm, music, title, author });

  const keyboard = {
    inline_keyboard: [
      [
        { text: '💧 Versi Watermark', callback_data: 'dl:wm' },
        { text: '🎵 Musik Latar', callback_data: 'dl:music' },
      ],
    ],
  };

  await tg(env, 'sendChatAction', { chat_id: chatId, action: 'upload_video' });
  const sent = await sendVideoByUrl(env, chatId, hd || nowm, caption, keyboard);
  if (sent.ok) {
    await bumpStats(env, 'tiktok');
    await bumpUserDownloads(env, from?.id);
    // Simpan otomatis ke Video Saya (database video di GitHub).
    await saveVideoEntry(env, from?.id, {
      id: newVideoId(),
      title: (title || 'Video TikTok').slice(0, 120),
      author,
      dur,
      fileId: sent.fileId || '',
      url: link,
      added: new Date().toISOString(),
    });
    return { ok: true };
  }
  await saveDiagEntry(env, {
    at: new Date().toISOString(),
    link,
    outcome: 'gagal-kirim',
    via: d.via,
    sources: diag,
    kirim: sent.err || 'tidak diketahui',
  });
  return {
    ok: false,
    reason: `Video ditemukan (via ${d.via}) tapi gagal dikirim: ${sent.err || 'sumber menolak / terlalu besar'}.`,
  };
}

/* Catat kegagalan unduhan ke telegram-bot/data/diag.json (maks 30 entri
   terakhir) — supaya pola blokir per-sumber kelihatan dari repo.
   Anti-spam: entri identik dalam 5 menit tidak dicatat ulang. */
async function saveDiagEntry(env, entry) {
  try {
    if (!ghConf(env)) return;
    const path = 'telegram-bot/data/diag.json';
    const cur = await ghReadJson(env, path);
    const list = Array.isArray(cur?.data?.entries) ? cur.data.entries : [];
    const last = list[list.length - 1];
    if (
      last &&
      last.link === entry.link &&
      last.outcome === entry.outcome &&
      Date.now() - Date.parse(last.at || 0) < 5 * 60_000
    ) {
      return;
    }
    list.push(entry);
    await ghWriteJson(env, path, { entries: list.slice(-30) }, cur?.sha || null, 'bot: diagnostik unduhan');
  } catch (_) {
    /* diagnostik tidak boleh mengganggu alur utama */
  }
}

/* ------------------------------------------------------------------ */
/* Rantai resolver video TikTok (multi sumber + diagnostik)            */
/* Semua sumber dinormalkan ke bentuk sama:                            */
/*   { hd, nowm, wm, music, title, author, dur, via }                  */
/* diag: array {src, ms, err} per sumber — dipakai untuk pesan error   */
/* dan dicatat ke telegram-bot/data/diag.json supaya pola blokir IP    */
/* Cloudflare Workers bisa dilihat admin dari repo.                    */
/* ------------------------------------------------------------------ */

async function resolveTiktokVideo(env, link, setLoad, diag) {
  // Kuota tikwm gratis = 10.000 request/hari PER IP. IP egress Cloudflare
  // Workers DIPAKAI BERSAMA ribuan bot lain — kuotanya sering sudah habis
  // (diagnostik: "Free Api Limit"). Saat itu terdeteksi, tikwm langsung
  // dilewati 30 menit ke depan (tidak membuang waktu tiap request).
  const tikwmDead = env ? await isTikwmThrottled(env) : false;
  let d = null;

  // Sumber 1: tikwm via CORS_PROXY pribadi (mis. Google Apps Script) —
  // request keluar dari IP proxy, bukan IP Cloudflare yang kuotanya habis.
  // DIPAKAI PERTAMA bila terpasang karena inilah jalur yang stabil.
  const proxy = env?.CORS_PROXY;
  if (proxy) {
    d = await fetchTikwmViaProxy(proxy, link, diag);
    if (d) return { ...d, via: 'tikwm (proxy)' };
  }

  // Sumber 2 & 3: tikwm langsung (paling cepat saat kuota IP segar).
  // Dilewati bila kuota terdeteksi habis (Free Api Limit) dalam 30 menit
  // terakhir — hanya optimasi; tanpa KV penandanya per-isolate.
  if (!tikwmDead) {
    if (proxy) await sleep(1200);
    if (setLoad) await setLoad('🔁 Jalur layanan unduhan…');
    d = await fetchTikwmGet(env, link, true, diag);
    if (d) return { ...d, via: 'tikwm' };

    await sleep(1200);
    if (setLoad) await setLoad('🔁 Jalur cadangan layanan…');
    d = await fetchTikwmPost(env, link, diag);
    if (d) return { ...d, via: 'tikwm (POST)' };
  }

  // Sumber 4: ssstik.io (scrape) — hanya untuk link TikTok. Berjalan dari
  // IP Cloudflare manfaatkan server ssstik sendiri yang mengambil video
  // dari sisi mereka (IP-nya bukan IP Cloudflare).
  if (/tiktok\.com/i.test(link)) {
    if (proxy || !tikwmDead) await sleep(1200);
    if (setLoad) await setLoad('🔁 Jalur alternatif ssstik…');
    d = await fetchSsstik(link, diag);
    if (d) return { ...d, via: 'ssstik' };
  }

  // Sumber 3 & 4 hanya untuk link TikTok (Douyin tidak didukung API mobile).
  // Catatan: IP egress Cloudflare biasanya juga diblokir TikTok langsung
  // (body kosong / halaman pengalihan) — jalur ini cadangan terakhir.
  if (/tiktok\.com/i.test(link)) {
    await sleep(1200);
    if (setLoad) await setLoad('🔁 API TikTok langsung…');
    const t0 = Date.now();
    const info = await expandTiktokUrl(link);
    diag.push({
      src: 'buka link pendek',
      ms: Date.now() - t0,
      err: info ? null : 'ID video tidak ketemu',
      id: info?.id || undefined,
    });
    if (info) {
      d = await fetchTiktokMobile(info.id, diag);
      if (d) return { ...d, via: 'API TikTok' };

      await sleep(1500);
      if (setLoad) await setLoad('🔁 Percobaan terakhir — halaman web TikTok…');
      d = await fetchTiktokPage(info.url, diag);
      if (d) return { ...d, via: 'web TikTok' };
    }
  }
  return null;
}

/* Penanda kuota tikwm habis (dilewati 30 menit). Tersimpan di KV/memori. */
const TIKWM_THROTTLE_KEY = 'tikwm-throttled-until';

async function isTikwmThrottled(env) {
  try {
    const v = await getJson(env, TIKWM_THROTTLE_KEY, 0);
    return Date.now() < Number(v || 0);
  } catch (_) {
    return false;
  }
}

async function markTikwmThrottled(env) {
  try {
    await putJson(env, TIKWM_THROTTLE_KEY, Date.now() + 30 * 60_000);
  } catch (_) {
    /* penanda gagal ≠ fatal */
  }
}

/* Respons "Free Api Limit" = kuota IP habis → tandai supaya dilewati. */
function isTikwmQuotaError(json) {
  return json && json.code === -1 && /free api limit/i.test(String(json.msg || ''));
}

/* Link pendek (vt./vm.tiktok.com) → URL penuh + ID video. Redirect
   diambil MANUAL (hanya header Location) supaya tidak terseret ke
   halaman pengalihan datacenter (mis. /hk/about) yang tidak berisi
   data video. */
async function expandTiktokUrl(link) {
  try {
    let url = link;
    for (let i = 0; i < 3; i++) {
      if (/\/(?:video|photo|v)\/\d+/.test(url)) break;
      const res = await fetch(url, {
        redirect: 'manual',
        headers: { 'User-Agent': BROWSER_UA },
        signal: AbortSignal.timeout(8000),
      });
      const loc = res.headers.get('location');
      if (!loc) break;
      url = new URL(loc, url).toString();
    }
    const m = url.match(/\/(?:video|photo|v)\/(\d+)/);
    return m ? { url, id: m[1] } : null;
  } catch (_) {
    return null;
  }
}

/* ---- Sumber 1, 2, 2.5: tikwm.com ---------------------------------- */

function mapTikwm(d) {
  if (!d) return null;
  const hd = d.hdplay || '';
  const nowm = d.play || '';
  if (!hd && !nowm) return null;
  return {
    hd,
    nowm,
    wm: d.wmplay || nowm,
    music: d.music || '',
    title: d.title || '',
    author: d.author?.unique_id ? `@${d.author.unique_id}` : '-',
    dur: d.duration || 0,
  };
}

async function fetchTikwmGet(env, link, hd, diag) {
  const t0 = Date.now();
  const r = await fetchJsonDiag(
    `${TIKWM_API}?url=${encodeURIComponent(link)}${hd ? '&hd=1' : ''}`,
    undefined,
    10_000,
  );
  const d = r.json && r.json.code === 0 && r.json.data ? mapTikwm(r.json.data) : null;
  if (!d && isTikwmQuotaError(r.json)) await markTikwmThrottled(env);
  diag?.push({
    src: 'tikwm GET',
    ms: Date.now() - t0,
    err: d ? null : r.err || `code ${r.json?.code ?? '?'} ${String(r.json?.msg || '').slice(0, 30)}`,
  });
  return d;
}

async function fetchTikwmPost(env, link, diag) {
  const t0 = Date.now();
  const r = await fetchJsonDiag(TIKWM_API, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: `url=${encodeURIComponent(link)}&hd=1`,
  });
  const d = r.json && r.json.code === 0 && r.json.data ? mapTikwm(r.json.data) : null;
  if (!d && isTikwmQuotaError(r.json)) await markTikwmThrottled(env);
  diag?.push({
    src: 'tikwm POST',
    ms: Date.now() - t0,
    err: d ? null : r.err || `code ${r.json?.code ?? '?'} ${String(r.json?.msg || '').slice(0, 30)}`,
  });
  return d;
}

async function fetchTikwmViaProxy(proxy, link, diag) {
  const t0 = Date.now();
  const target = `${TIKWM_API}?url=${encodeURIComponent(link)}&hd=1`;
  const proxied = proxy.includes('{url}')
    ? proxy.replace('{url}', encodeURIComponent(target))
    : proxy + encodeURIComponent(target);
  const r = await fetchJsonDiag(proxied, undefined, 15_000);
  const d = r.json && r.json.code === 0 && r.json.data ? mapTikwm(r.json.data) : null;
  diag?.push({
    src: 'tikwm via proxy',
    ms: Date.now() - t0,
    err: d ? null : r.err || `code ${r.json?.code ?? '?'}`,
  });
  return d;
}

/* ---- Sumber: ssstik.io (scrape — token dari halaman + POST /abc) ---
   Alur (terverifikasi): GET halaman depan → token s_tt di inline JS →
   POST /abc?url=dl body {id: link, locale, tt} (htmx) → kartu hasil
   berisi link unduhan tikcdn.io (no-watermark + MP3). Token tidak
   terikat cookie. Douyin tidak didukung — hanya link TikTok. */
const SSSTIK_HOME = 'https://ssstik.io/id';

function unescapeHtml(s) {
  return String(s || '')
    .replace(/&amp;/g, '&')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&#0?39;/g, "'");
}

/* "00:24" / "1:02:03" → detik. */
function parseDurText(s) {
  const p = String(s || '').trim().split(':').map(Number);
  if (!p.length || p.some((x) => Number.isNaN(x))) return 0;
  return p.reduce((a, b) => a * 60 + b, 0);
}

function mapSsstik(html) {
  const nowm = html.match(/href="(https:\/\/tikcdn\.io\/ssstik\/[A-Za-z0-9]+\?[^"]*)"/)?.[1] || '';
  if (!nowm) return null;
  const music = html.match(/href="(https:\/\/tikcdn\.io\/ssstik\/m\/[^"]+)"/)?.[1] || '';
  const text = (cls) =>
    unescapeHtml(
      (html.match(new RegExp(`class="${cls}"[^>]*>([\\s\\S]*?)</`)) || [])[1]?.replace(/<[^>]+>/g, '') || '',
    ).trim();
  return {
    hd: '',
    nowm,
    wm: '',
    music,
    title: text('ssr-caption').slice(0, 300),
    author: text('ssr-author') || '-',
    dur: parseDurText(text('ssr-dur')),
  };
}

async function fetchSsstik(link, diag) {
  const t0 = Date.now();
  let err = null;
  try {
    const page = await fetch(SSSTIK_HOME, {
      headers: { 'User-Agent': BROWSER_UA, 'Accept-Language': 'id,en;q=0.8' },
      signal: AbortSignal.timeout(10_000),
    });
    if (!page.ok) {
      err = `halaman http-${page.status}`;
    } else {
      const tt = (await page.text()).match(/s_tt\s*=\s*'([^']+)'/)?.[1] || '';
      if (!tt) {
        err = 'token s_tt tidak ketemu';
      } else {
        const res = await fetch('https://ssstik.io/abc?url=dl', {
          method: 'POST',
          headers: {
            'Content-Type': 'application/x-www-form-urlencoded',
            'User-Agent': BROWSER_UA,
            Referer: SSSTIK_HOME,
            Origin: 'https://ssstik.io',
            'HX-Request': 'true',
          },
          body: `id=${encodeURIComponent(link)}&locale=id&tt=${encodeURIComponent(tt)}`,
          signal: AbortSignal.timeout(15_000),
        });
        if (!res.ok) {
          err = `abc http-${res.status}`;
        } else {
          const d = mapSsstik(await res.text());
          if (d) {
            diag?.push({ src: 'ssstik', ms: Date.now() - t0, err: null });
            return d;
          }
          err = 'kartu hasil tanpa link video (video privat / diblokir)';
        }
      }
    }
  } catch (e) {
    err = e?.name === 'TimeoutError' ? 'timeout' : `jaringan: ${String(e?.message || e).slice(0, 40)}`;
  }
  diag?.push({ src: 'ssstik', ms: Date.now() - t0, err });
  return null;
}

/* ---- Sumber 3: API mobile TikTok (aweme/v1/feed) ------------------ */

function pickUrlList(addr) {
  const list = addr?.url_list;
  if (!Array.isArray(list) || !list.length) return '';
  // Entri terakhir biasanya URL CDN langsung.
  return String(list[list.length - 1]).replace(/^http:\/\//, 'https://');
}

function mapAweme(a) {
  if (!a || !a.video) return null;
  const nowm = pickUrlList(a.video.play_addr);
  if (!nowm) return null;
  // Durasi API mobile dalam milidetik.
  let dur = Number(a.video.duration || 0);
  if (dur > 10000) dur = Math.round(dur / 1000);
  return {
    hd: '',
    nowm,
    wm: pickUrlList(a.video.download_addr) || nowm,
    music: pickUrlList(a.music?.play_url),
    title: a.desc || '',
    author: a.author?.unique_id ? `@${a.author.unique_id}` : a.author?.nickname || '-',
    dur,
  };
}

async function fetchTiktokMobile(id, diag) {
  const qs =
    `?aweme_id=${id}&version_code=262018&app_name=musical_lyrics&channel=App` +
    `&device_id=${Math.floor(1e18 + Math.random() * 9e18)}` +
    `&os_version=14.4.2&device_platform=iphone&device_type=iPhone9&region=US&carrier_region=US`;
  let last = null;
  for (let i = 0; i < TIKTOK_MOBILE_HOSTS.length; i++) {
    const t0 = Date.now();
    const r = await fetchJsonDiag(TIKTOK_MOBILE_HOSTS[i] + '/aweme/v1/feed/' + qs, undefined, 8000);
    const a = r.json?.aweme_list?.[0] || r.json?.aweme_detail;
    const d = mapAweme(a);
    const err = d
      ? null
      : r.err ||
        (r.json
          ? `status_code ${r.json.status_code ?? '?'} / tanpa video${r.json.aweme_list?.length ? ' (region beda)' : ''}`
          : 'kosong');
    last = err;
    diag?.push({ src: `API TikTok #${i + 1}`, ms: Date.now() - t0, err });
    if (d) return d;
  }
  return null;
}

/* ---- Sumber 4: halaman web TikTok --------------------------------- */

function mapItemStruct(s) {
  if (!s || !s.video) return null;
  const nowm = s.video.playAddr || '';
  if (!nowm) return null;
  return {
    hd: '',
    nowm,
    wm: s.video.downloadAddr || nowm,
    music: s.music?.playUrl || '',
    title: s.desc || '',
    author: s.author?.uniqueId ? `@${s.author.uniqueId}` : '-',
    dur: Number(s.video.duration || 0) || 0,
  };
}

async function fetchTiktokPage(url, diag) {
  const t0 = Date.now();
  let err = 'tanpa data video';
  try {
    const res = await fetch(url, {
      redirect: 'follow',
      headers: { 'User-Agent': BROWSER_UA, 'Accept-Language': 'en-US,en;q=0.9' },
      signal: AbortSignal.timeout(10_000),
    });
    if (!res.ok) {
      err = `http-${res.status}`;
    } else if (/\/(about|login|browse)(?:\/|$|\?)/.test(res.url || '')) {
      // Halaman pengalihan datacenter (mis. /hk/about) tidak berisi video.
      err = `pengalihan datacenter → ${(res.url || '').slice(-20)}`;
    } else {
      const html = await res.text();
      // Web baru: __UNIVERSAL_DATA_FOR_REHYDRATION__.
      const m = html.match(/<script id="__UNIVERSAL_DATA_FOR_REHYDRATION__"[^>]*>([\s\S]*?)<\/script>/);
      if (m) {
        try {
          const j = JSON.parse(m[1]);
          const s = j.__DEFAULT_SCOPE__?.['webapp.video-detail']?.itemInfo?.itemStruct;
          const mapped = mapItemStruct(s);
          if (mapped) {
            diag?.push({ src: 'web TikTok', ms: Date.now() - t0, err: null });
            return mapped;
          }
        } catch (_) {
          /* JSON rusak → coba format lama */
        }
      }
      // Web lama: SIGI_STATE.
      const m2 = html.match(/<script id="SIGI_STATE"[^>]*>([\s\S]*?)<\/script>/);
      if (m2) {
        try {
          const j = JSON.parse(m2[1]);
          for (const k of Object.keys(j.itemModule || {})) {
            const mapped = mapItemStruct(j.itemModule[k]);
            if (mapped) {
              diag?.push({ src: 'web TikTok', ms: Date.now() - t0, err: null });
              return mapped;
            }
          }
        } catch (_) {
          /* abaikan */
        }
      }
    }
  } catch (e) {
    err = e?.name === 'TimeoutError' ? 'timeout' : `jaringan: ${String(e?.message || e).slice(0, 40)}`;
  }
  diag?.push({ src: 'web TikTok', ms: Date.now() - t0, err });
  return null;
}

/* fetch JSON dengan klasifikasi error → {json} atau {err}. */
async function fetchJsonDiag(url, opts, timeoutMs = 10_000) {
  try {
    const res = await fetch(url, {
      ...opts,
      headers: { 'User-Agent': `Mozilla/5.0 (${BOT_TITLE}/2.0)`, ...(opts?.headers || {}) },
      signal: AbortSignal.timeout(timeoutMs),
    });
    if (!res.ok) return { err: `http-${res.status}` };
    const text = await res.text();
    try {
      return { json: JSON.parse(text) };
    } catch (_) {
      return { err: `bukan-json: ${text.slice(0, 40).replace(/\s+/g, ' ')}` };
    }
  } catch (e) {
    return { err: e?.name === 'TimeoutError' ? 'timeout' : `jaringan: ${String(e?.message || e).slice(0, 40)}` };
  }
}

async function fetchJson(url, timeoutMs = 20_000) {
  const r = await fetchJsonDiag(url, undefined, timeoutMs);
  return r.json || null;
}

function formatDuration(sec) {
  const s = Math.max(0, Math.floor(sec || 0));
  const m = Math.floor(s / 60);
  return `${m}:${String(s % 60).padStart(2, '0')}`;
}

async function sendVideoByUrl(env, chatId, url, caption, keyboard) {
  const payload = {
    chat_id: chatId,
    video: url,
    caption,
    parse_mode: 'HTML',
    supports_streaming: true,
  };
  if (keyboard) payload.reply_markup = keyboard;
  const sent = await tg(env, 'sendVideo', payload);
  if (sent.ok) return { ok: true, fileId: sent.result?.video?.file_id || '' };
  const tgErr = sent.description || 'sendVideo ditolak';

  // Cadangan: unduh manual lalu unggah sebagai file. CDN TikTok kadang
  // butuh header browser (UA + Referer) supaya mau mengirim.
  try {
    const head = await fetch(url, {
      headers: { 'User-Agent': BROWSER_UA, Referer: 'https://www.tiktok.com/' },
      signal: AbortSignal.timeout(60_000),
    });
    if (!head.ok) return { ok: false, err: `sumber http-${head.status} (${tgErr})` };
    const len = Number(head.headers.get('content-length') || 0);
    if (len > TELEGRAM_FILE_LIMIT) return { ok: false, err: `terlalu besar ${len} (${tgErr})` };
    const buf = await head.arrayBuffer();
    const form = new FormData();
    form.append('chat_id', String(chatId));
    form.append('video', new Blob([buf], { type: 'video/mp4' }), 'video.mp4');
    form.append('caption', caption);
    form.append('parse_mode', 'HTML');
    form.append('supports_streaming', 'true');
    if (keyboard) form.append('reply_markup', JSON.stringify(keyboard));
    const up = await fetch(`https://api.telegram.org/bot${env.BOT_TOKEN}/sendVideo`, {
      method: 'POST',
      body: form,
    });
    const res = await up.json();
    if (res?.ok === true) return { ok: true, fileId: res.result?.video?.file_id || '' };
    return { ok: false, err: `unggah: ${res?.description || 'gagal'} (${tgErr})` };
  } catch (e) {
    return { ok: false, err: `unduh manual: ${String(e?.message || e).slice(0, 40)}` };
  }
}

/* Kirim ulang video dari file_id yang tersimpan di Video Saya. */
async function sendVideoById(env, chatId, fileId, caption) {
  const sent = await tg(env, 'sendVideo', {
    chat_id: chatId,
    video: fileId,
    caption,
    parse_mode: 'HTML',
    supports_streaming: true,
  });
  return { ok: sent.ok, fileId: sent.ok ? fileId : '' };
}

async function sendAudioByUrl(env, chatId, url, caption) {
  const sent = await tg(env, 'sendAudio', {
    chat_id: chatId,
    audio: url,
    caption,
    parse_mode: 'HTML',
  });
  if (sent.ok) return true;
  try {
    const res0 = await fetch(url);
    if (!res0.ok) return false;
    const buf = await res0.arrayBuffer();
    const form = new FormData();
    form.append('chat_id', String(chatId));
    form.append('audio', new Blob([buf], { type: 'audio/mpeg' }), 'music.mp3');
    form.append('caption', caption);
    form.append('parse_mode', 'HTML');
    const up = await fetch(`https://api.telegram.org/bot${env.BOT_TOKEN}/sendAudio`, {
      method: 'POST',
      body: form,
    });
    return (await up.json())?.ok === true;
  } catch (_) {
    return false;
  }
}

/* ------------------------------------------------------------------ */
/* 📁 Video Saya — database video di GitHub (agar tidak hilang)         */
/* ------------------------------------------------------------------ */

/* Setiap video yang berhasil diunduh disimpan OTOMATIS:
   - GitHub: telegram-bot/data/videos/<userId>.json (commit via Contents API)
     → database permanen di repo, aman walau worker di-recycle
   - Tanpa GITHUB_TOKEN: fallback KV/memori (mode lokal)
   Yang disimpan: file_id Telegram (video tetap di-host Telegram — kirim
   ulang instan tanpa unduh ulang) + link sumber sebagai cadangan. */
const LIB_MAX = 50;
const libPath = (userId) => `telegram-bot/data/videos/${userId}.json`;

function ghConf(env) {
  const token = env.GITHUB_TOKEN;
  if (!token) return null;
  const repo = String(env.GITHUB_REPO || 'Ris-Project/apkdrama').replace(/\/+$/, '');
  return { token, repo, api: `https://api.github.com/repos/${repo}/contents` };
}

function ghHeaders(token) {
  return {
    Authorization: `Bearer ${token}`,
    Accept: 'application/vnd.github+json',
    'Content-Type': 'application/json',
    'User-Agent': `${BOT_TITLE}/2.0`,
  };
}

function b64encodeUtf8(s) {
  const bytes = new TextEncoder().encode(s);
  let bin = '';
  for (let i = 0; i < bytes.length; i += 0x8000) {
    bin += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  }
  return btoa(bin);
}

/* Baca file JSON dari repo via Contents API. Return {sha, data};
   404 → {sha:null, data:null} (file belum ada). null = GitHub tak tersedia. */
async function ghReadJson(env, path) {
  const c = ghConf(env);
  if (!c) return null;
  try {
    const r = await fetch(`${c.api}/${path}?ref=main`, {
      headers: ghHeaders(c.token),
      signal: AbortSignal.timeout(15_000),
    });
    if (!r.ok) return { sha: null, data: null }; // 404 = file baru
    const j = await r.json();
    const bin = Uint8Array.from(atob(String(j.content || '').replace(/\s/g, '')), (ch) => ch.charCodeAt(0));
    return { sha: j.sha || null, data: JSON.parse(new TextDecoder().decode(bin)) };
  } catch (_) {
    return null;
  }
}

/* Commit file JSON ke repo via Contents API. sha wajib bila file sudah ada. */
async function ghWriteJson(env, path, data, sha, message) {
  const c = ghConf(env);
  if (!c) return false;
  const body = {
    message: message || `bot: update database ${path}`,
    content: b64encodeUtf8(JSON.stringify(data, null, 1)),
    branch: 'main',
  };
  if (sha) body.sha = sha;
  try {
    const r = await fetch(`${c.api}/${path}`, {
      method: 'PUT',
      headers: ghHeaders(c.token),
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(20_000),
    });
    return r.ok;
  } catch (_) {
    return false;
  }
}

async function ghReadLib(env, userId) {
  const res = await ghReadJson(env, libPath(userId));
  if (!res) return null;
  return { sha: res.sha, videos: res.data && Array.isArray(res.data.videos) ? res.data.videos : [] };
}

async function ghWriteLib(env, userId, videos, sha) {
  return ghWriteJson(env, libPath(userId), { user: userId, videos }, sha, `bot: database video pengguna ${userId}`);
}

function newVideoId() {
  return `v${Date.now().toString(36)}${Math.random().toString(36).slice(2, 6)}`;
}

/* Muat daftar video pengguna: GitHub dulu, fallback KV/memori. */
async function loadLibrary(env, userId) {
  const gh = await ghReadLib(env, userId);
  if (gh) return { videos: gh.videos, sha: gh.sha, via: 'github' };
  const local = await getJson(env, `lib:${userId}`, null);
  return { videos: Array.isArray(local?.videos) ? local.videos : [], sha: null, via: 'local' };
}

/* Tambah/perbarui entri video (dedupe per link, maks 50 terbaru).
   Commit ke GitHub; bila commit gagal → simpan lokal supaya tidak hilang. */
async function saveVideoEntry(env, userId, entry) {
  try {
    if (!userId) return;
    const lib = await loadLibrary(env, userId);
    const videos = lib.videos.filter((v) => v && v.id !== entry.id);
    const dupe = videos.findIndex((v) => v.url === entry.url);
    if (dupe >= 0) videos[dupe] = entry;
    else videos.push(entry);
    const kept = videos.slice(-LIB_MAX);
    if (ghConf(env)) {
      let sha = lib.sha;
      for (let a = 0; a < 2; a++) {
        if (await ghWriteLib(env, userId, kept, sha)) return;
        const cur = await ghReadLib(env, userId); // sha bentrok → ambil ulang
        sha = cur ? cur.sha : null;
      }
    }
    await putJson(env, `lib:${userId}`, { videos: kept });
  } catch (_) {
    /* penyimpanan video tidak boleh menggagalkan pengiriman video */
  }
}

/* Tampilan daftar Video Saya (teks + tombol inline, 5 video per halaman). */
function libraryView(lib, page) {
  const vids = lib.videos.slice().reverse(); // terbaru dulu
  const PER = 5;
  const pages = Math.max(1, Math.ceil(vids.length / PER));
  page = Math.min(Math.max(0, page), pages - 1);
  const slice = vids.slice(page * PER, page * PER + PER);
  const rows = slice.map((v) => [
    { text: `🎬 ${String(v.title || 'Video').slice(0, 32)}`, callback_data: `vid:${v.id}` },
  ]);
  if (pages > 1) {
    rows.push([
      { text: '◀️', callback_data: `vidp:${page - 1}` },
      { text: `${page + 1}/${pages}`, callback_data: 'vidx' },
      { text: '▶️', callback_data: `vidp:${page + 1}` },
    ]);
  }
  const text = vids.length
    ? `📁 <b>Video Saya</b>\n` +
      `Total: <b>${vids.length}</b> video${lib.via === 'github' ? '' : ' (mode lokal — set GITHUB_TOKEN agar permanen)'}\n` +
      `Ketuk video untuk <b>kirim ulang</b>.`
    : `📁 <b>Video Saya</b>\n\nBelum ada video tersimpan.\nSetiap video yang berhasil diunduh lewat bot otomatis masuk ke sini — tidak akan hilang. 📌`;
  return { text, markup: { inline_keyboard: rows } };
}

async function sendLibrary(env, chatId, userId, page = 0) {
  const lib = await loadLibrary(env, userId);
  const view = libraryView(lib, page);
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text: view.text,
    parse_mode: 'HTML',
    reply_markup: lib.videos.length ? view.markup : mainKeyboard(false),
  });
}

/* ------------------------------------------------------------------ */
/* 👥 Total User — database pengguna di GitHub                          */
/* ------------------------------------------------------------------ */

/* Setiap pengguna baru dicatat ke telegram-bot/data/users.json di repo:
   { "total": N, "users": [ {id, name, username, at} ] }
   - total = jumlah pengguna sepanjang masa (dipakai menu & statistik)
   - users = daftar terakhir (maks 2000, sumber dedupe antar-isolate)
   Tanpa GITHUB_TOKEN: fallback KV/memori (users:db + users:index). */
const USERS_DB_MAX = 2000;
const USERS_DB_PATH = 'telegram-bot/data/users.json';

async function loadUsersDb(env) {
  const gh = await ghReadJson(env, USERS_DB_PATH);
  if (gh && gh.data && typeof gh.data === 'object') {
    return { data: gh.data, sha: gh.sha, via: 'github' };
  }
  const local = await getJson(env, 'users:db', null);
  if (local && typeof local === 'object') {
    return { data: local, sha: null, via: 'local' };
  }
  return { data: { total: 0, users: [] }, sha: null, via: ghConf(env) ? 'github' : 'local' };
}

/* Catat pengguna baru ke database GitHub. Idempoten (aman dipanggil ulang):
   cek daftar id dulu, commit dengan retry sekali bila sha bentrok
   (dua pengguna baru di detik yang sama). */
async function saveUserToGitHubDb(env, from) {
  try {
    if (!from?.id || !ghConf(env)) return;
    let db = await loadUsersDb(env);
    if ((db.data.users || []).some((u) => u && u.id === from.id)) return;
    let sha = db.sha;
    for (let attempt = 0; attempt < 2; attempt++) {
      const entry = {
        id: from.id,
        name: from.first_name || '',
        username: from.username || '',
        at: new Date().toISOString(),
      };
      const next = {
        total: (Number(db.data.total) || 0) + 1,
        users: [...(db.data.users || []), entry].slice(-USERS_DB_MAX),
        updatedAt: new Date().toISOString(),
      };
      if (await ghWriteJson(env, USERS_DB_PATH, next, sha, `bot: user baru ${from.id} (total ${next.total})`)) return;
      const cur = await ghReadJson(env, USERS_DB_PATH); // sha bentrok → ambil ulang
      db = { data: cur && cur.data ? cur.data : { total: 0, users: [] }, sha: cur ? cur.sha : null };
      if ((db.data.users || []).some((u) => u && u.id === from.id)) return; // dicatat proses lain
      sha = db.sha;
    }
    // GitHub gagal 2× → simpan lokal supaya angka tidak hilang total.
    const local = await getJson(env, 'users:db', { total: 0, users: [] });
    if (!(local.users || []).some((u) => u && u.id === from.id)) {
      local.total = (Number(local.total) || 0) + 1;
      local.users = [
        ...(local.users || []),
        { id: from.id, name: from.first_name || '', username: from.username || '', at: new Date().toISOString() },
      ].slice(-USERS_DB_MAX);
      await putJson(env, 'users:db', local);
    }
  } catch (_) {
    /* pencatatan pengguna tidak boleh menggagalkan alur utama */
  }
}

/* Total pengguna untuk menu/statistik: angka GitHub db dulu, dibandingkan
   dengan index lokal — ambil yang terbesar agar tidak pernah menyusut. */
async function totalUsers(env) {
  const db = await loadUsersDb(env);
  const localIndex = await getJson(env, 'users:index', []);
  const localDb = await getJson(env, 'users:db', null);
  const local = Math.max(Number(localDb?.total) || 0, Array.isArray(localIndex) ? localIndex.length : 0);
  return {
    total: Math.max(Number(db.data?.total) || 0, local),
    via: db.via === 'github' ? 'github' : 'local',
  };
}

/* ------------------------------------------------------------------ */
/* Callback tombol inline                                              */
/* ------------------------------------------------------------------ */

async function handleCallback(cb, env) {
  const data = cb.data || '';
  const msg = cb.message;
  const chatId = msg?.chat?.id;
  const fromId = cb.from?.id;

  const answer = (text) =>
    tg(env, 'answerCallbackQuery', { callback_query_id: cb.id, text: text || undefined });

  try {
    const admin = isAdmin(env, fromId);

    if (await isBanned(env, fromId)) {
      await answer('Anda diblokir dari bot ini.');
      return;
    }
    if (!admin && (await maintenanceOn(env))) {
      await answer('Bot sedang maintenance.');
      return;
    }

    // Fitur lama yang sudah dihapus — jangan pernah diam.
    if (LEGACY_CALLBACKS.test(data)) {
      await answer('Fitur ini sudah dihapus — bot kini khusus downloader TikTok.');
      return;
    }

    if (data === 'help') {
      await answer();
      await sendHelp(env, chatId);
      return;
    }

    if (data === 'retry') {
      const last = await getJson(env, `lastlink:${fromId}`, null);
      if (!last?.link) {
        await answer('Tidak ada link tersimpan. Kirim link videonya dulu.');
        return;
      }
      await answer('Baik, dicoba lagi…');
      await tg(env, 'sendChatAction', { chat_id: chatId, action: 'typing' });
      await processLink(env, chatId, cb.from, last.link);
      return;
    }

    if (data === 'vidx') {
      await answer();
      return;
    }

    // Halaman daftar Video Saya.
    if (data.startsWith('vidp:')) {
      const page = parseInt(data.slice(5), 10) || 0;
      await answer();
      const lib = await loadLibrary(env, fromId);
      const view = libraryView(lib, page);
      await tg(env, 'editMessageText', {
        chat_id: chatId,
        message_id: msg?.message_id,
        text: view.text,
        parse_mode: 'HTML',
        reply_markup: view.markup,
      });
      return;
    }

    // Kirim ulang video tersimpan: file_id dulu, bila gagal → unduh ulang.
    if (data.startsWith('vid:')) {
      const id = data.slice(4);
      const lib = await loadLibrary(env, fromId);
      const v = lib.videos.find((x) => x && x.id === id);
      if (!v) {
        await answer('Video tidak ada di daftar.');
        return;
      }
      await answer('📤 Mengirim ulang…');
      let sent = { ok: false };
      if (v.fileId) {
        sent = await sendVideoById(
          env,
          chatId,
          v.fileId,
          `🎬 <b>${escapeHtml(v.title || 'Video')}</b>\n` +
            `👤 ${escapeHtml(v.author || '-')}\n` +
            `♻️ Dikirim ulang dari <b>Video Saya</b>\n` +
            `📌 ${await developerLine(env)}`,
        );
      }
      if (!sent.ok && v.url) {
        if (detectPlatform(v.url) === 'direct') await sendDirect(env, chatId, cb.from, v.url, null);
        else await sendTiktok(env, chatId, cb.from, v.url, null);
      } else if (!sent.ok && !v.url) {
        await tg(env, 'sendMessage', {
          chat_id: chatId,
          text: '❌ Video tidak bisa dikirim ulang (sumbernya tidak tersimpan). Coba unduh lagi lewat link TikTok-nya.',
        });
      }
      return;
    }

    if (data === 'dl:wm' || data === 'dl:music') {
      const job = await getJson(env, `job:${fromId}`, null);
      if (!job) {
        await answer('Tidak ada unduhan tersimpan. Kirim link dulu.');
        return;
      }
      await answer('Siap, diproses…');
      await tg(env, 'sendChatAction', { chat_id: chatId, action: 'upload_video' });
      if (data === 'dl:wm') {
        const res = await sendVideoByUrl(
          env,
          chatId,
          job.wm || job.nowm,
          `💧 <b>${escapeHtml(job.title || 'Video')}</b> (versi watermark)\n📌 ${await developerLine(env)}`,
          null,
        );
        if (res.ok) {
          await bumpStats(env, 'tiktok');
          await bumpUserDownloads(env, fromId);
        } else {
          await tg(env, 'sendMessage', { chat_id: chatId, text: '❌ Gagal mengirim versi watermark. Coba kirim ulang linknya.' });
        }
      } else if (job.music) {
        const ok = await sendAudioByUrl(
          env,
          chatId,
          job.music,
          `🎵 <b>${escapeHtml(job.title || 'Musik')}</b>\n📌 ${await developerLine(env)}`,
        );
        if (!ok) {
          await tg(env, 'sendMessage', { chat_id: chatId, text: '❌ Gagal mengirim musiknya. Coba kirim ulang linknya.' });
        }
      } else {
        await tg(env, 'sendMessage', { chat_id: chatId, text: '❌ Musik latar tidak tersedia untuk video ini.' });
      }
      return;
    }

    // ---- panel admin ----
    if (data.startsWith('ad:')) {
      if (!admin) {
        await answer('Khusus admin.');
        return;
      }
      if (data === 'ad:panel') {
        await answer();
        await sendAdminPanel(env, chatId);
        return;
      }
      if (data === 'ad:stats') {
        await answer();
        await sendStats(env, chatId);
        return;
      }
      if (data === 'ad:users') {
        await answer();
        await sendUsers(env, chatId, '');
        return;
      }
      if (data === 'ad:bc') {
        await answer();
        await tg(env, 'sendMessage', {
          chat_id: chatId,
          text:
            '📢 <b>Broadcast</b>\n\nBalas pesan ini dengan isi pengumuman, ATAU ketik:\n<code>/broadcast Halo semua!</code>\n\nDikirim ke semua pengguna (maks 5000).',
          parse_mode: 'HTML',
          reply_markup: { force_reply: true, input_field_placeholder: 'Isi pengumuman' },
        });
        // Tandai pending broadcast: jawaban berikutnya dari admin = isi broadcast.
        await putJson(env, `pending:${fromId}`, { step: 'broadcast' });
        return;
      }
      if (data === 'ad:maint') {
        await answer();
        const cur = await maintenanceOn(env);
        const next = !cur;
        await store.put(env, 'config:maintenance', next ? '1' : '0');
        await tg(env, 'sendMessage', {
          chat_id: chatId,
          text: `🛠 Mode maintenance: <b>${next ? 'AKTIF' : 'MATI'}</b>\n${
            next ? 'Hanya admin yang bisa pakai bot.' : 'Semua pengguna bisa pakai bot lagi.'
          }`,
          parse_mode: 'HTML',
        });
        return;
      }
      if (data === 'ad:webhook') {
        await answer('Menyegarkan webhook…');
        const origin = env.WORKER_URL ? String(env.WORKER_URL).replace(/\/+$/, '') : DEFAULT_ORIGIN;
        const info = await ensureWebhook(env, origin, true);
        await tg(env, 'sendMessage', {
          chat_id: chatId,
          text:
            `🌐 <b>Webhook</b>\n` +
            `URL: <code>${escapeHtml(info?.url || '-')}</code>\n` +
            `Pending: ${info?.pending_update_count ?? 0}\n` +
            `Error terakhir: ${escapeHtml(info?.last_error_message || 'tidak ada')}`,
          parse_mode: 'HTML',
        });
        return;
      }
      if (data === 'ad:banlist') {
        await answer();
        await sendBanList(env, chatId);
        return;
      }
    }

    if (data.startsWith('unban:')) {
      if (!admin) {
        await answer('Khusus admin.');
        return;
      }
      const id = data.slice(6);
      await doBan(env, chatId, id, false);
      await answer('Pengguna dibuka blokirnya.');
      return;
    }

    await answer();
  } catch (_) {
    await answer('Terjadi kesalahan. Coba lagi.');
  }
}

/* ------------------------------------------------------------------ */
/* Alur admin: broadcast (satu-satunya alur bertahap yang tersisa)     */
/* ------------------------------------------------------------------ */

async function continueAdminFlow(env, msg, text) {
  const adminId = msg.from?.id;
  // Tombol reply keyboard & perintah selalu menang atas alur tertunda —
  // admin tidak boleh "terjebak" di dalam alur.
  if (text.startsWith('/') || isButtonLabel(text)) return false;
  const pending = await getJson(env, `pending:${adminId}`, null);
  if (!pending) return false;
  const chatId = msg.chat.id;

  if (pending.step === 'broadcast') {
    await store.del(env, `pending:${adminId}`);
    await doBroadcast(env, chatId, text);
    return true;
  }
  // Sisa alur lama (drama) — bersihkan dan abaikan.
  await store.del(env, `pending:${adminId}`);
  return false;
}

/* ------------------------------------------------------------------ */
/* Panel admin                                                         */
/* ------------------------------------------------------------------ */

async function sendAdminPanel(env, chatId) {
  const maint = (await maintenanceOn(env)) ? 'AKTIF' : 'MATI';
  const bans = await getJson(env, 'bans:index', []);
  const keyboard = {
    inline_keyboard: [
      [
        { text: '📊 Statistik', callback_data: 'ad:stats' },
        { text: '👥 Pengguna', callback_data: 'ad:users' },
      ],
      [
        { text: '📢 Broadcast', callback_data: 'ad:bc' },
        { text: `🛠 Maintenance: ${maint}`, callback_data: 'ad:maint' },
      ],
      [
        { text: `⛔ Banned (${bans.length})`, callback_data: 'ad:banlist' },
        { text: '🌐 Webhook', callback_data: 'ad:webhook' },
      ],
    ],
  };
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text:
      `🛠 <b>Panel Admin</b>\n\n` +
      `Bot kini <b>downloader TikTok</b> — katalog drama &amp; unduh APK sudah dihapus.\n\n` +
      `Semua kontrol lewat tombol di bawah:`,
    parse_mode: 'HTML',
    reply_markup: keyboard,
  });
}

async function statsLines(env) {
  const stats = await getJson(env, 'stats:global', {
    downloads: 0,
    tiktok: 0,
    direct: 0,
    errors: 0,
  });
  const tu = await totalUsers(env);
  const bans = await getJson(env, 'bans:index', []);
  return (
    `📊 <b>Statistik Bot</b>\n\n` +
    `👥 Pengguna: <b>${tu.total}</b>${tu.via === 'github' ? '' : ' (lokal)'}\n` +
    `⬇️ Total unduhan: <b>${stats.downloads || 0}</b>\n` +
    `   • TikTok/Douyin: ${stats.tiktok || 0}\n` +
    `   • Direct: ${stats.direct || 0}\n` +
    `⛔ Diblokir: ${bans.length}\n` +
    `⚠️ Error: ${stats.errors || 0}`
  );
}

async function sendStats(env, chatId) {
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text: await statsLines(env),
    parse_mode: 'HTML',
    reply_markup: mainKeyboard(true),
  });
}

async function sendUsers(env, chatId, arg) {
  const index = await getJson(env, 'users:index', []);
  const count = Math.min(Number(arg) || 10, 25);
  const tail = index.slice(-count).reverse();
  if (!tail.length) {
    await tg(env, 'sendMessage', { chat_id: chatId, text: 'Belum ada pengguna.' });
    return;
  }
  const lines = [];
  for (const id of tail) {
    const u = await getJson(env, `user:${id}`, null);
    const name = u ? `${u.name || ''}${u.username ? ` (@${u.username})` : ''}` : '(baru)';
    const dl = u?.downloads ?? 0;
    lines.push(`• <code>${id}</code> — ${escapeHtml(name || '(tanpa nama)')} • ${dl} unduhan`);
  }
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text: `👥 <b>${index.length}</b> pengguna — ${tail.length} terakhir:\n\n${lines.join('\n')}`,
    parse_mode: 'HTML',
  });
}

async function doBroadcast(env, chatId, text) {
  if (!text) {
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text: '📢 Pakai: <code>/broadcast &lt;pesan Anda&gt;</code> atau tombol Broadcast di panel.',
      parse_mode: 'HTML',
    });
    return;
  }
  const index = await getJson(env, 'users:index', []);
  const dev = await developerLine(env);
  let ok = 0;
  let fail = 0;
  for (const id of index) {
    if (await isBanned(env, id)) {
      continue;
    }
    const r = await tg(env, 'sendMessage', {
      chat_id: id,
      text: `📢 <b>Pengumuman</b>\n\n${text}\n\n📌 ${dev}`,
      parse_mode: 'HTML',
      disable_web_page_preview: true,
    });
    if (r.ok) ok += 1;
    else fail += 1;
  }
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text: `📢 Broadcast selesai:\n✅ Terkirim: ${ok}\n❌ Gagal: ${fail}\n👥 Total: ${index.length}`,
  });
}

async function doBan(env, chatId, arg, ban) {
  const id = String(arg).replace(/[^0-9]/g, '');
  if (!id) {
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text: ban ? '⛔ Pakai: <code>/ban &lt;id&gt;</code>' : '✅ Pakai: <code>/unban &lt;id&gt;</code>',
      parse_mode: 'HTML',
    });
    return;
  }
  if (isAdmin(env, id)) {
    await tg(env, 'sendMessage', { chat_id: chatId, text: '⚠️ Tidak bisa blokir admin.' });
    return;
  }
  if (ban) {
    await store.put(env, `ban:${id}`, '1');
    const bans = await getJson(env, 'bans:index', []);
    if (!bans.includes(id)) bans.push(id);
    await putJson(env, 'bans:index', bans);
    await tg(env, 'sendMessage', { chat_id: chatId, text: `⛔ Pengguna <code>${id}</code> diblokir.`, parse_mode: 'HTML' });
  } else {
    await store.del(env, `ban:${id}`);
    const bans = (await getJson(env, 'bans:index', [])).filter((b) => b !== id);
    await putJson(env, 'bans:index', bans);
    await tg(env, 'sendMessage', { chat_id: chatId, text: `✅ Pengguna <code>${id}</code> dibuka.`, parse_mode: 'HTML' });
  }
}

async function sendBanList(env, chatId) {
  const bans = await getJson(env, 'bans:index', []);
  if (!bans.length) {
    await tg(env, 'sendMessage', { chat_id: chatId, text: '⛔ Belum ada pengguna yang diblokir.' });
    return;
  }
  const keyboard = {
    inline_keyboard: bans.slice(-20).map((id) => [
      { text: `✅ Buka ${id}`, callback_data: `unban:${id}` },
    ]),
  };
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text: `⛔ <b>Diblokir (${bans.length})</b> — ketuk untuk buka blokir:`,
    parse_mode: 'HTML',
    reply_markup: keyboard,
  });
}

async function doMaintenance(env, chatId, arg) {
  const want =
    arg.toLowerCase() === 'on' ? true : arg.toLowerCase() === 'off' ? false : !(await maintenanceOn(env));
  await store.put(env, 'config:maintenance', want ? '1' : '0');
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text: `🛠 Mode maintenance: <b>${want ? 'AKTIF' : 'MATI'}</b>`,
    parse_mode: 'HTML',
  });
}

async function sendWebhookInfo(env, chatId) {
  const origin = env.WORKER_URL ? String(env.WORKER_URL).replace(/\/+$/, '') : DEFAULT_ORIGIN;
  const info = await ensureWebhook(env, origin, false);
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text:
      `🌐 <b>Status webhook</b>\n` +
      `URL: <code>${escapeHtml(info?.url || '-')}</code>\n` +
      `Pending: ${info?.pending_update_count ?? 0}\n` +
      `Error terakhir: ${escapeHtml(info?.last_error_message || 'tidak ada')}\n\n` +
      'Tombol 🌐 Webhook di panel juga bisa menyegarkan.',
    parse_mode: 'HTML',
  });
}
