/**
 * Bot Telegram "ApexDrama" — Cloudflare Worker (ES Module).
 *
 * SEMUA lewat TOMBOL (reply keyboard + inline keyboard), tanpa perintah
 * slash (permintaan pengguna). Perintah lama tetap jalan sebagai alias,
 * tapi antarmukanya tombol.
 *
 * Fitur pengguna:
 * - 📥 Download Video : kirim link TikTok / Douyin / direct .mp4 → bot balas
 *   video HD tanpa watermark bila tersedia (+ tombol versi watermark & musik).
 * - 🎬 Drama ApexDrama : katalog drama yang sudah ditambahkan admin — pilih
 *   drama → pilih episode → bot kirim videonya (dari penyimpanan Telegram).
 * - 📱 Unduh APK      : ambil rilis terbaru ApexDrama dari GitHub → tombol
 *   per-ABI → bot kirim file APK-nya langsung.
 * - ℹ️ Bantuan.
 *
 * Fitur admin (semua lewat tombol):
 * - 🛠 Panel Admin : statistik, pengguna, broadcast, maintenance, webhook,
 *   daftar banned, kelola drama.
 * - ➕ Tambah episode: admin KIRIM/FORWARD video ke bot (mis. hasil unduhan
 *   ber-watermark dari aplikasi) — bot minta nama drama & nomor episode
 *   lewat tombol/reply, lalu video masuk katalog. Format cepat: caption
 *   `Nama Drama | 3` langsung tersimpan tanpa tanya.
 *
 * Konfigurasi environment (variabel/secret worker, TIDAK di-hardcode):
 * - BOT_TOKEN  (WAJIB)  : token bot dari @BotFather — JANGAN di-commit.
 * - ADMIN_ID   (opsional): ID Telegram admin, pisah koma. Default: 7545471466.
 * - WORKER_URL (opsional): URL publik worker; otomatis dari request bila kosong.
 * - WEBHOOK_SECRET (opsional): secret_token webhook untuk verifikasi.
 * - KV         (opsional TAPI DISARANKAN): binding Cloudflare KV supaya katalog
 *   drama & data pengguna permanen. Tanpa KV data hilang saat worker restart.
 *
 * Endpoint:
 * - POST /          : webhook Telegram (dipanggil Telegram).
 * - GET /           : halaman status + AUTO SET WEBHOOK (buka sekali di browser).
 * - GET /setwebhook : paksa set ulang webhook.
 *
 * TANPA CLOUDFLARE_API_TOKEN / CLOUDFLARE_ACCOUNT_ID (permintaan pengguna):
 * deploy kodenya cukup paste worker.js di dashboard Cloudflare sekali, sisanya
 * (test respon, set webhook, notifikasi admin) otomatis oleh workflow
 * .github/workflows/bot-check.yml yang hanya butuh secret Telegram.
 */

const DEFAULT_ORIGIN = 'https://apkdrama.evoslemon832.workers.dev';
const DEFAULT_ADMIN_IDS = '7545471466';
const TIKWM_API = 'https://www.tikwm.com/api/';
const RELEASES_API =
  'https://api.github.com/repos/Ris-Project/apkdrama/releases/latest';
const RELEASES_PAGE = 'https://github.com/Ris-Project/apkdrama/releases';
const TELEGRAM_FILE_LIMIT = 45 * 1024 * 1024;

/** Label tombol reply keyboard — dipakai juga sebagai pemicu aksi. */
const BTN_DOWNLOAD = '📥 Download Video';
const BTN_DRAMA = '🎬 Drama ApexDrama';
const BTN_APK = '📱 Unduh APK';
const BTN_HELP = 'ℹ️ Bantuan';
const BTN_ADMIN = '🛠 Panel Admin';
const BTN_STATS = '📊 Statistik';

/** Lapisan memori (fallback bila KV tidak dipasang). */
const mem = new Map();

let webhookCache = { origin: '', checkedAt: 0, info: null };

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
  const rows = [
    [{ text: BTN_DOWNLOAD }, { text: BTN_DRAMA }],
    [{ text: BTN_APK }, { text: BTN_HELP }],
  ];
  if (admin) rows.push([{ text: BTN_ADMIN }, { text: BTN_STATS }]);
  return { keyboard: rows, resize_keyboard: true, is_persistent: true };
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
    drama: 0,
    apk: 0,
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
        await handleUpdate(update, env);
        return new Response('OK');
      }

      if (request.method === 'GET') {
        if (url.pathname === '/setwebhook') {
          const origin = workerOrigin(env, url);
          const info = await ensureWebhook(env, origin, true);
          return statusPage(env, origin, info, true);
        }
        if (url.pathname === '/' || url.pathname === '/status') {
          const origin = workerOrigin(env, url);
          const info = await ensureWebhook(env, origin, false);
          return statusPage(env, origin, info, false);
        }
      }
      return new Response('Not found', { status: 404 });
    } catch (err) {
      return new Response(`Error: ${escapeHtml(err.message)}`, { status: 500 });
    }
  },
};

/* ------------------------------------------------------------------ */
/* Halaman status (GET /)                                              */
/* ------------------------------------------------------------------ */

function statusPage(env, origin, info, forced) {
  const configured = Boolean(env.BOT_TOKEN);
  const webhookUrl = info?.url || '-';
  const ok = webhookUrl === `${origin}/`;
  const lastError = info?.last_error_message
    ? `${escapeHtml(info.last_error_message)}`
    : 'tidak ada';
  const pending = info?.pending_update_count ?? 0;

  const html = `<!doctype html>
<html lang="id"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>ApexDrama Bot — Status</title>
<style>
  body{background:#05070f;color:#dfe9ff;font-family:system-ui,Segoe UI,Roboto,sans-serif;
       display:flex;align-items:center;justify-content:center;min-height:100vh;margin:0}
  .card{max-width:560px;width:92%;background:#0b1120;border:1px solid #14304d;
        border-radius:16px;padding:28px;box-shadow:0 0 40px rgba(62,225,255,.18)}
  h1{margin:0 0 4px;font-size:22px;color:#40e5ff}
  .sub{color:#7f95b5;font-size:13px;margin-bottom:18px}
  .row{display:flex;justify-content:space-between;gap:12px;padding:9px 0;
       border-bottom:1px dashed #16283f;font-size:14px}
  .row:last-child{border-bottom:none}
  b{color:#ffffff}
  .ok{color:#38e08a}.bad{color:#ff5f6d}
  code{background:#0f1a2e;padding:2px 6px;border-radius:6px;color:#9fdcff;word-break:break-all}
</style></head><body><div class="card">
<h1>&#127916; ApexDrama Bot</h1>
<div class="sub">Bot Telegram di Cloudflare Workers ${forced ? '&mdash; webhook dipaksa diset ulang' : ''}</div>
<div class="row"><span>Token bot</span><b class="${configured ? 'ok' : 'bad'}">${configured ? 'terpasang' : 'BELUM diset'}</b></div>
<div class="row"><span>Webhook</span><b class="${ok ? 'ok' : 'bad'}">${ok ? 'aktif' : 'belum aktif'}</b></div>
<div class="row"><span>URL webhook</span><code>${escapeHtml(webhookUrl)}</code></div>
<div class="row"><span>Update tertunda</span><b>${pending}</b></div>
<div class="row"><span>Error terakhir</span><b>${lastError}</b></div>
<div class="row"><span>Admin</span><b>${escapeHtml(adminIds(env).join(', '))}</b></div>
<div class="row"><span>Penyimpanan</span><b>${env.KV ? 'Cloudflare KV (permanen)' : 'memori — pasang KV supaya katalog tidak hilang'}</b></div>
${configured ? '' : `<div class="row"><span>Cara setup</span><b>set variabel <code>BOT_TOKEN</code> di worker ini</b></div>`}
</div></body></html>`;

  return new Response(html, {
    headers: { 'Content-Type': 'text/html; charset=utf-8' },
  });
}

/* ------------------------------------------------------------------ */
/* Penanganan update Telegram                                          */
/* ------------------------------------------------------------------ */

async function handleUpdate(update, env) {
  try {
    if (update.callback_query) {
      await handleCallback(update.callback_query, env);
      return;
    }
    const msg = update.message;
    if (!msg) return;
    const chatId = msg.chat.id;
    const from = msg.from;

    await registerUser(env, from);
    const admin = isAdmin(env, from?.id);

    if (await isBanned(env, from?.id)) {
      await tg(env, 'sendMessage', {
        chat_id: chatId,
        text: '\u{1F6AB} Anda diblokir dari bot ini. Hubungi admin bila ini salah.',
      });
      return;
    }
    if (!admin && (await maintenanceOn(env))) {
      await tg(env, 'sendMessage', {
        chat_id: chatId,
        text: '\u{1F527} Bot sedang maintenance sebentar. Coba lagi nanti ya.',
      });
      return;
    }

    // Admin mengirim video/document → alur tambah episode katalog.
    if (admin && (msg.video || isVideoDocument(msg.document))) {
      await handleAdminVideo(env, msg);
      return;
    }

    const text = (msg.text || '').trim();
    if (!text) {
      if (!admin) {
        await tg(env, 'sendMessage', {
          chat_id: chatId,
          text: 'Gunakan tombol di bawah ini ya \u{1F447}',
          reply_markup: mainKeyboard(false),
        });
      }
      return;
    }

    // Lanjutan alur tambah episode (jawaban ForceReply admin).
    if (admin) {
      const done = await continueAdminFlow(env, msg, text);
      if (done) return;
    }

    await routeText(env, msg, text, admin);
  } catch (_) {
    // Jangan pernah balas 500 ke Telegram.
    await bumpStats(env, 'errors');
  }
}

function isVideoDocument(doc) {
  return Boolean(doc && doc.mime_type && doc.mime_type.startsWith('video/'));
}

function isButtonLabel(text) {
  return [BTN_DOWNLOAD, BTN_DRAMA, BTN_APK, BTN_HELP, BTN_ADMIN, BTN_STATS].includes(text);
}

async function routeText(env, msg, text, admin) {
  const chatId = msg.chat.id;

  // Tombol reply keyboard (utama) & alias perintah lama.
  switch (text) {
    case BTN_DOWNLOAD:
    case '/download':
      await sendDownloadHelp(env, chatId);
      return;
    case BTN_DRAMA:
    case '/drama':
      await sendCatalog(env, chatId);
      return;
    case BTN_APK:
    case '/apk':
      await sendApkMenu(env, chatId);
      return;
    case BTN_HELP:
    case '/help':
    case '/start':
      await sendStart(env, chatId, admin);
      return;
    case BTN_ADMIN:
    case '/admin':
      if (admin) await sendAdminPanel(env, chatId);
      return;
    case BTN_STATS:
    case '/stats':
      if (admin) await sendStats(env, chatId);
      return;
  }

  // Alias admin lain (tetap didukung walau UI-nya tombol).
  if (admin && text.startsWith('/')) {
    const [cmdRaw, ...rest] = text.split(/\s+/);
    const cmd = cmdRaw.split('@')[0].toLowerCase();
    const arg = rest.join(' ').trim();
    if (cmd === '/users') return sendUsers(env, chatId, arg);
    if (cmd === '/broadcast') return doBroadcast(env, chatId, arg);
    if (cmd === '/ban') return doBan(env, chatId, arg, true);
    if (cmd === '/unban') return doBan(env, chatId, arg, false);
    if (cmd === '/maintenance') return doMaintenance(env, chatId, arg);
    if (cmd === '/webhook') return sendWebhookInfo(env, chatId);
    if (cmd === '/id') {
      await tg(env, 'sendMessage', {
        chat_id: chatId,
        text: `ID Telegram Anda: <code>${msg.from?.id}</code>`,
        parse_mode: 'HTML',
      });
      return;
    }
  }

  // Link video → unduh TikTok/direct.
  if (/^https?:\/\//i.test(text)) {
    await processLink(env, chatId, msg.from, text);
    return;
  }

  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text: 'Pakai tombol di bawah \u{1F447} — atau kirim link video / video untuk admin.',
    reply_markup: mainKeyboard(admin),
  });
}

/* ------------------------------------------------------------------ */
/* Menu utama & bantuan                                                */
/* ------------------------------------------------------------------ */

async function sendStart(env, chatId, admin) {
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text:
      '\u{1F3AC} <b>Selamat datang di ApexDrama Bot!</b>\n\n' +
      'Semua fitur lewat TOMBOL di bawah \u{2014} tanpa perintah:\n' +
      '\u{2022} <b>\u{1F4E5} Download Video</b> \u2014 kirim link TikTok/Douyin, bot balas videonya\n' +
      '\u{2022} <b>\u{1F3AC} Drama ApexDrama</b> \u2014 nonton & unduh episode drama\n' +
      '\u{2022} <b>\u{1F4F1} Unduh APK</b> \u2014 APK ApexDrama versi terbaru\n' +
      '\u{2022} <b>\u{2139}\u{FE0F} Bantuan</b> \u2014 cara pakai\n' +
      (admin ? '\u{2022} <b>\u{1F6E0} Panel Admin</b> \u2014 kelola bot & katalog\n' : '\n') +
      '\u{1F4CC} @RiswanTSM \u{2022} Episode \u00A9 RiswanTSM',
    parse_mode: 'HTML',
    reply_markup: mainKeyboard(admin),
  });
}

async function sendHelp(env, chatId) {
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text:
      '\u{2753} <b>Cara pakai (semua lewat tombol)</b>\n\n' +
      '\u{1F4E5} <b>Download Video</b>: ketuk tombolnya, lalu kirim link TikTok / Douyin / direct .mp4. ' +
      'Bot balas video HD tanpa watermark bila tersedia.\n\n' +
      '\u{1F3AC} <b>Drama ApexDrama</b>: ketuk tombolnya \u2192 pilih drama \u2192 pilih episode \u2192 video langsung dikirim.\n\n' +
      '\u{1F4F1} <b>Unduh APK</b>: ketuk tombolnya \u2192 pilih varian HP \u2192 APK terbaru langsung terkirim.\n\n' +
      '\u{1F4CC} @RiswanTSM \u{2022} Episode \u00A9 RiswanTSM',
    parse_mode: 'HTML',
    reply_markup: mainKeyboard(false),
  });
}

async function sendDownloadHelp(env, chatId) {
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text:
      '\u{1F4E5} <b>Download Video</b>\n\n' +
      'Sekarang <b>kirim link</b> videonya ke chat ini:\n' +
      '\u{2022} TikTok / Douyin (contoh: <code>https://vt.tiktok.com/xxxx</code>)\n' +
      '\u{2022} Direct link .mp4\n\n' +
      'Bot langsung balas videonya \u{1F3AC}',
    parse_mode: 'HTML',
  });
}

/* ------------------------------------------------------------------ */
/* Katalog drama (pengguna)                                            */
/* ------------------------------------------------------------------ */

async function getDramas(env) {
  return getJson(env, 'dramas:index', []);
}

async function getDrama(env, name) {
  return getJson(env, `drama:${name}`, null);
}

async function sendCatalog(env, chatId) {
  const dramas = await getDramas(env);
  if (!dramas.length) {
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text:
        '\u{1F3AC} <b>Drama ApexDrama</b>\n\nKatalog masih kosong. Admin bisa menambahkannya lewat Panel Admin.',
      parse_mode: 'HTML',
    });
    return;
  }
  const rows = dramas.slice(0, 50).map((name, i) => [
    { text: `\u{1F3AC} ${name}`, callback_data: `drama:${i}` },
  ]);
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text: `\u{1F3AC} <b>Drama ApexDrama</b> (${dramas.length})\n\nPilih drama:`,
    parse_mode: 'HTML',
    reply_markup: { inline_keyboard: rows },
  });
}

async function sendEpisodes(env, chatId, idx) {
  const dramas = await getDramas(env);
  const name = dramas[idx];
  if (name === undefined) return;
  const drama = (await getDrama(env, name)) || { episodes: {} };
  const numbers = Object.keys(drama.episodes || {})
    .map(Number)
    .sort((a, b) => a - b);
  if (!numbers.length) {
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text: `\u{1F3AC} <b>${escapeHtml(name)}</b> belum punya episode.`,
      parse_mode: 'HTML',
    });
    return;
  }
  const rows = [];
  for (let i = 0; i < numbers.length; i += 5) {
    rows.push(
      numbers
        .slice(i, i + 5)
        .map((n) => ({
          text: `Ep ${n}`,
          callback_data: `ep:${idx}:${n}`,
        })),
    );
  }
  rows.push([{ text: '\u{2B05} Daftar Drama', callback_data: 'cat' }]);
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text: `\u{1F3AC} <b>${escapeHtml(name)}</b> \u2014 ${numbers.length} episode. Pilih episode:`,
    parse_mode: 'HTML',
    reply_markup: { inline_keyboard: rows },
  });
}

async function sendEpisodeVideo(env, chatId, userId, idx, n) {
  const dramas = await getDramas(env);
  const name = dramas[idx];
  if (name === undefined) return;
  const drama = (await getDrama(env, name)) || { episodes: {} };
  const fileId = drama.episodes?.[String(n)];
  if (!fileId) {
    await tg(env, 'sendMessage', { chat_id: chatId, text: 'Episode tidak ditemukan.' });
    return;
  }
  await tg(env, 'sendChatAction', { chat_id: chatId, action: 'upload_video' });
  const sent = await tg(env, 'sendVideo', {
    chat_id: chatId,
    video: fileId,
    caption:
      `\u{1F3AC} <b>${escapeHtml(name)}</b> \u2014 Episode ${n}\n\n` +
      `\u{1F4CC} Episode ${n} \u00A9 RiswanTSM`,
    parse_mode: 'HTML',
    reply_markup: {
      inline_keyboard: [
        [{ text: '\u{1F3AC} Episode Lain', callback_data: `drama:${idx}` }],
      ],
    },
  });
  if (sent.ok) {
    await bumpStats(env, 'drama');
    await bumpUserDownloads(env, userId);
  }
}

/* ------------------------------------------------------------------ */
/* Alur admin: tambah episode katalog lewat video                      */
/* ------------------------------------------------------------------ */

async function handleAdminVideo(env, msg) {
  const chatId = msg.chat.id;
  const adminId = msg.from?.id;
  const fileId = msg.video?.file_id || msg.document?.file_id;
  const caption = (msg.caption || '').trim();

  // Format cepat: "Nama Drama | 3" / "Nama Drama ep 3" → langsung simpan.
  const parsed = caption.match(/^(.+?)\s*(?:\||-|\u2013|\bep\b|\beps\b|\bepisode\b)\s*(\d{1,4})\s*$/i);
  if (parsed) {
    const name = parsed[1].trim();
    const n = Number(parsed[2]);
    await saveEpisode(env, chatId, name, n, fileId, adminId);
    return;
  }

  // Tanpa format → tanya drama dulu (tombol), lalu nomor episode (reply).
  const dramas = await getDramas(env);
  const rows = dramas.slice(0, 40).map((name, i) => [
    { text: `\u{1F3AC} ${name}`, callback_data: `vset:${i}` },
  ]);
  rows.push([{ text: '\u{2795} Drama Baru', callback_data: 'vnew' }]);
  await putJson(env, `pending:${adminId}`, { fileId, step: 'drama' });
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text:
      '\u{2795} <b>Tambah Episode</b>\n\nVideo diterima. Pilih drama untuk video ini ' +
      '(atau buat drama baru). Tips: lain kali sertakan caption ' +
      '<code>Nama Drama | 3</code> biar langsung tersimpan.',
    parse_mode: 'HTML',
    reply_markup: { inline_keyboard: rows, force_reply: false },
  });
}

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
  if (pending.step === 'dramaName') {
    const name = text.slice(0, 80).trim();
    await putJson(env, `pending:${adminId}`, {
      fileId: pending.fileId,
      step: 'episode',
      drama: name,
    });
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text: `Drama <b>${escapeHtml(name)}</b>. Sekarang <b>balas pesan ini</b> dengan nomor episode (contoh: <code>3</code>).`,
      parse_mode: 'HTML',
      reply_markup: { force_reply: true, input_field_placeholder: 'Nomor episode' },
    });
    return true;
  }
  if (pending.step === 'episode') {
    const n = Number(text.replace(/[^0-9]/g, ''));
    if (!n || n <= 0) {
      await tg(env, 'sendMessage', {
        chat_id: chatId,
        text: 'Nomor episode harus angka. Balas lagi dengan angka (contoh: <code>3</code>).',
        parse_mode: 'HTML',
        reply_markup: { force_reply: true, input_field_placeholder: 'Nomor episode' },
      });
      return true;
    }
    await store.del(env, `pending:${adminId}`);
    await saveEpisode(env, chatId, pending.drama, n, pending.fileId, adminId);
    return true;
  }
  return false;
}

async function saveEpisode(env, chatId, name, n, fileId, adminId) {
  const dramas = await getDramas(env);
  if (!dramas.includes(name)) {
    dramas.push(name);
    await putJson(env, 'dramas:index', dramas);
  }
  const key = `drama:${name}`;
  const drama = (await getDrama(env, key)) || { episodes: {} };
  drama.episodes[String(n)] = fileId;
  await putJson(env, key, drama);
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text:
      `\u{2705} Tersimpan: <b>${escapeHtml(name)}</b> \u2014 Episode ${n}\n` +
      `Katalog kini: ${dramas.length} drama. Pengguna bisa langsung lihat lewat tombol \u{1F3AC} Drama ApexDrama.`,
    parse_mode: 'HTML',
  });
}

async function handleAdminVideoPick(env, cb, idx, isNew) {
  const adminId = cb.from?.id;
  const pending = await getJson(env, `pending:${adminId}`, null);
  const chatId = cb.message?.chat?.id;
  if (!pending || !pending.fileId) {
    await tg(env, 'answerCallbackQuery', {
      callback_query_id: cb.id,
      text: 'Kirim video dulu ke chat ini.',
    });
    return;
  }
  if (isNew) {
    await putJson(env, `pending:${adminId}`, { fileId: pending.fileId, step: 'dramaName' });
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text: 'Balas pesan ini dengan <b>nama drama baru</b>:',
      parse_mode: 'HTML',
      reply_markup: { force_reply: true, input_field_placeholder: 'Nama drama' },
    });
  } else {
    const dramas = await getDramas(env);
    const name = dramas[idx];
    if (name === undefined) {
      await tg(env, 'answerCallbackQuery', { callback_query_id: cb.id });
      return;
    }
    await putJson(env, `pending:${adminId}`, {
      fileId: pending.fileId,
      step: 'episode',
      drama: name,
    });
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text: `Drama <b>${escapeHtml(name)}</b>. Balas pesan ini dengan <b>nomor episode</b> (contoh: <code>3</code>).`,
      parse_mode: 'HTML',
      reply_markup: { force_reply: true, input_field_placeholder: 'Nomor episode' },
    });
  }
  await tg(env, 'answerCallbackQuery', { callback_query_id: cb.id });
}

/* ------------------------------------------------------------------ */
/* Unduh APK ApexDrama                                                 */
/* ------------------------------------------------------------------ */

async function fetchLatestRelease() {
  try {
    const res = await fetch(RELEASES_API, {
      headers: { Accept: 'application/vnd.github+json' },
    });
    if (!res.ok) return null;
    return await res.json();
  } catch (_) {
    return null;
  }
}

function apkChoices(release) {
  const assets = (release?.assets || []).filter((a) => /\.apk$/i.test(a.name));
  return assets.map((a) => {
    const isArm64 = /arm64/i.test(a.name);
    const isArm32 = /armeabi|arm32/i.test(a.name);
    const label = isArm64
      ? `\u{1F4F1} HP Modern (arm64) \u2014 ${mb(a.size)}`
      : isArm32
        ? `\u{1F4F1} HP Lama (arm32) \u2014 ${mb(a.size)}`
        : `\u{1F4F1} ${a.name} \u2014 ${mb(a.size)}`;
    return { label, name: a.name, url: a.browser_download_url, size: a.size };
  });
}

function mb(bytes) {
  return `${(Number(bytes || 0) / 1024 / 1024).toFixed(1)} MB`;
}

async function sendApkMenu(env, chatId) {
  const release = await fetchLatestRelease();
  if (!release || !Array.isArray(release.assets)) {
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text: `\u{1F4F1} Unduh APK ApexDrama:\n${RELEASES_PAGE}`,
      disable_web_page_preview: true,
    });
    return;
  }
  const choices = apkChoices(release);
  const rows = choices.map((c, i) => [{ text: c.label, callback_data: `apk:${i}` }]);
  rows.push([{ text: '\u{1F310} Semua versi (GitHub)', url: RELEASES_PAGE }]);
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text:
      `\u{1F4F1} <b>ApexDrama ${escapeHtml(release.tag_name || '')}</b>\n` +
      `Rilis terbaru \u2014 pilih varian sesuai HP Anda:`,
    parse_mode: 'HTML',
    reply_markup: { inline_keyboard: rows },
  });
}

async function sendApkFile(env, chatId, userId, index) {
  const release = await fetchLatestRelease();
  const choices = apkChoices(release || {});
  const pick = choices[index];
  if (!pick) {
    await tg(env, 'sendMessage', { chat_id: chatId, text: 'Varian APK tidak ditemukan.' });
    return;
  }
  await tg(env, 'sendChatAction', { chat_id: chatId, action: 'upload_document' });
  if (pick.size > TELEGRAM_FILE_LIMIT) {
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text: `\u{1F4E5} <b>ApexDrama</b> (${mb(pick.size)})\nFile melebihi batas kirim Telegram. Unduh langsung:\n${pick.url}`,
      parse_mode: 'HTML',
      disable_web_page_preview: true,
    });
    return;
  }
  const sent = await tg(env, 'sendDocument', {
    chat_id: chatId,
    document: pick.url,
    caption:
      `\u{1F4F1} <b>ApexDrama</b> \u2014 ${escapeHtml(pick.name)}\n` +
      `Pasang: buka file \u2192 izinkan sumber tidak dikenal \u2192 pasang.\n\n` +
      `\u{1F4CC} @RiswanTSM`,
    parse_mode: 'HTML',
  });
  if (sent.ok) {
    await bumpStats(env, 'apk');
    await bumpUserDownloads(env, userId);
  } else {
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text: `\u{1F4E5} Gagal kirim file, unduh langsung:\n${pick.url}`,
      disable_web_page_preview: true,
    });
  }
}

/* ------------------------------------------------------------------ */
/* Unduhan TikTok / direct (tetap didukung)                            */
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
        '\u{274C} Link belum didukung. Saat ini saya bisa:\n' +
        '\u{2022} TikTok / Douyin\n\u{2022} Direct link .mp4',
    });
    return;
  }
  await tg(env, 'sendChatAction', { chat_id: chatId, action: 'upload_video' });

  if (platform === 'direct') {
    await sendDirect(env, chatId, from, link);
  } else {
    await sendTiktok(env, chatId, from, link);
  }
}

async function sendDirect(env, chatId, from, link) {
  const sent = await sendVideoByUrl(env, chatId, link, `\u{1F4E5} <b>Video</b>\n\u{1F4CC} @RiswanTSM`, null);
  if (sent) {
    await bumpStats(env, 'direct');
    await bumpUserDownloads(env, from?.id);
  } else {
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text: `\u{26A0}\u{FE0F} Gagal mengambil video. Coba buka langsung:\n${escapeHtml(link)}`,
    });
    await bumpStats(env, 'errors');
  }
}

async function sendTiktok(env, chatId, from, link) {
  const api = await fetchJson(`${TIKWM_API}?url=${encodeURIComponent(link)}&hd=1`);
  if (!api || api.code !== 0 || !api.data) {
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text: '\u{274C} Gagal memproses link TikTok itu. Pastikan link valid dan publik, lalu coba lagi.',
    });
    await bumpStats(env, 'errors');
    return;
  }
  const d = api.data;
  const hd = d.hdplay || '';
  const nowm = d.play || '';
  const wm = d.wmplay || '';
  const music = d.music || '';
  const author = d.author?.unique_id ? `@${d.author.unique_id}` : '-';
  const dur = formatDuration(d.duration || 0);
  const title = (d.title || '').slice(0, 300);
  const quality = hd ? 'HD tanpa watermark' : 'tanpa watermark';

  const caption =
    `\u{1F3AC} <b>${escapeHtml(title)}</b>\n\n` +
    `\u{1F464} Author: ${escapeHtml(author)}\n` +
    `\u{23F1} Durasi: ${dur}\n` +
    `\u{1F4E6} Kualitas: ${quality}\n\n` +
    `\u{1F4CC} @RiswanTSM \u{2022} Episode \u00A9 RiswanTSM`;

  await putJson(env, `job:${from?.id}`, { chatId, userId: from?.id, hd, nowm, wm, music, title, author });

  const keyboard = {
    inline_keyboard: [
      [
        { text: '\u{1F4A7} Versi Watermark', callback_data: 'dl:wm' },
        { text: '\u{1F3B5} Musik Latar', callback_data: 'dl:music' },
      ],
    ],
  };

  const sent = await sendVideoByUrl(env, chatId, hd || nowm, caption, keyboard);
  if (sent) {
    await bumpStats(env, 'tiktok');
    await bumpUserDownloads(env, from?.id);
  } else {
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text: '\u{274C} Video gagal dikirim (bisa jadi terlalu besar). Coba link lain.',
    });
    await bumpStats(env, 'errors');
  }
}

async function fetchJson(url) {
  try {
    const res = await fetch(url, {
      headers: { 'User-Agent': 'Mozilla/5.0 (ApexDramaBot/1.0)' },
    });
    return await res.json();
  } catch (_) {
    return null;
  }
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
  if (sent.ok) return true;

  try {
    const head = await fetch(url, { method: 'GET' });
    if (!head.ok) return false;
    const len = Number(head.headers.get('content-length') || 0);
    if (len > TELEGRAM_FILE_LIMIT) return false;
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
    return res?.ok === true;
  } catch (_) {
    return false;
  }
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
    if (data === 'help') {
      await answer();
      await sendHelp(env, chatId);
      return;
    }
    if (data === 'cat') {
      await answer();
      await sendCatalog(env, chatId);
      return;
    }
    if (data.startsWith('drama:')) {
      await answer();
      await sendEpisodes(env, chatId, Number(data.slice(6)));
      return;
    }
    if (data.startsWith('ep:')) {
      const [, idx, n] = data.split(':');
      await answer('Mengirim episode...');
      await sendEpisodeVideo(env, chatId, fromId, Number(idx), Number(n));
      return;
    }
    if (data.startsWith('apk:')) {
      await answer('Mengambil APK...');
      await sendApkFile(env, chatId, fromId, Number(data.slice(4)));
      return;
    }
    if (data === 'dl:wm' || data === 'dl:music') {
      const job = await getJson(env, `job:${fromId}`, null);
      if (!job) {
        await answer('Tidak ada unduhan tersimpan. Kirim link dulu.');
        return;
      }
      await answer('Siap, diproses...');
      await tg(env, 'sendChatAction', { chat_id: chatId, action: 'upload_video' });
      if (data === 'dl:wm') {
        const ok = await sendVideoByUrl(
          env,
          chatId,
          job.wm || job.nowm,
          `\u{1F4A7} <b>${escapeHtml(job.title || 'Video')}</b> (versi watermark)\n\u{1F4CC} @RiswanTSM`,
          null,
        );
        if (!ok) {
          await tg(env, 'sendMessage', { chat_id: chatId, text: '\u{274C} Gagal mengirim versi watermark.' });
        }
      } else if (job.music) {
        const ok = await sendAudioByUrl(
          env,
          chatId,
          job.music,
          `\u{1F3B5} <b>${escapeHtml(job.title || 'Musik')}</b>\n\u{1F4CC} @RiswanTSM`,
        );
        if (!ok) {
          await tg(env, 'sendMessage', { chat_id: chatId, text: '\u{274C} Gagal mengirim musiknya.' });
        }
      } else {
        await tg(env, 'sendMessage', { chat_id: chatId, text: '\u{274C} Musik latar tidak tersedia untuk video ini.' });
      }
      return;
    }

    // ---- alur admin: pilih drama untuk video yang dikirim ----
    if (data === 'vnew' || data.startsWith('vset:')) {
      await handleAdminVideoPick(env, cb, Number(data.slice(5)), data === 'vnew');
      return;
    }

    // ---- panel admin ----
    if (!isAdmin(env, fromId)) {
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
          '\u{1F4E2} <b>Broadcast</b>\n\nBalas pesan ini dengan isi pengumuman, ATAU ketik:\n<code>/broadcast Halo semua!</code>\n\nDikirim ke semua pengguna (maks 5000).',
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
        text: `\u{1F527} Mode maintenance: <b>${next ? 'AKTIF' : 'MATI'}</b>\n${
          next ? 'Hanya admin yang bisa pakai bot.' : 'Semua pengguna bisa pakai bot lagi.'
        }`,
        parse_mode: 'HTML',
      });
      return;
    }
    if (data === 'ad:webhook') {
      await answer('Menyegarkan webhook...');
      const origin = env.WORKER_URL ? String(env.WORKER_URL).replace(/\/+$/, '') : DEFAULT_ORIGIN;
      const info = await ensureWebhook(env, origin, true);
      await tg(env, 'sendMessage', {
        chat_id: chatId,
        text:
          `\u{1F310} <b>Webhook</b>\n` +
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
    if (data === 'ad:manage') {
      await answer();
      await sendManageDramas(env, chatId);
      return;
    }
    if (data.startsWith('adm:drama:')) {
      await answer();
      await sendManageEpisodes(env, chatId, Number(data.slice(10)));
      return;
    }
    if (data.startsWith('del:')) {
      const [, idx, n] = data.split(':');
      await answer('Episode dihapus');
      await deleteEpisode(env, chatId, Number(idx), Number(n));
      return;
    }
    if (data.startsWith('unban:')) {
      const id = data.slice(6);
      await doBan(env, chatId, id, false);
      await answer('Pengguna dibuka blokirnya.');
      return;
    }
    await answer();
  } catch (_) {
    await answer('Terjadi kesalahan.');
  }
}

/* ------------------------------------------------------------------ */
/* Panel admin                                                         */
/* ------------------------------------------------------------------ */

async function sendAdminPanel(env, chatId) {
  const maint = (await maintenanceOn(env)) ? 'AKTIF' : 'MATI';
  const bans = await getJson(env, 'bans:index', []);
  const dramas = await getDramas(env);
  const keyboard = {
    inline_keyboard: [
      [
        { text: '\u{1F4CA} Statistik', callback_data: 'ad:stats' },
        { text: '\u{1F465} Pengguna', callback_data: 'ad:users' },
      ],
      [
        { text: '\u{1F4E2} Broadcast', callback_data: 'ad:bc' },
        { text: `\u{1F527} Maintenance: ${maint}`, callback_data: 'ad:maint' },
      ],
      [
        { text: `\u{1F3AC} Kelola Drama (${dramas.length})`, callback_data: 'ad:manage' },
        { text: `\u{1F6AB} Banned (${bans.length})`, callback_data: 'ad:banlist' },
      ],
      [
        { text: '\u{1F310} Webhook', callback_data: 'ad:webhook' },
      ],
    ],
  };
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text:
      '\u{1F6E0} <b>Panel Admin</b>\n\n' +
      '\u{2795} <b>Tambah episode</b>: langsung kirim/forward video ke chat ini ' +
      '(caption <code>Nama Drama | 3</code> = langsung simpan).\n\n' +
      'Semua kontrol lewat tombol di bawah:',
    parse_mode: 'HTML',
    reply_markup: keyboard,
  });
}

async function statsLines(env) {
  const stats = await getJson(env, 'stats:global', {
    downloads: 0,
    tiktok: 0,
    direct: 0,
    drama: 0,
    apk: 0,
    errors: 0,
  });
  const users = await getJson(env, 'users:index', []);
  const bans = await getJson(env, 'bans:index', []);
  const dramas = await getDramas(env);
  let episodes = 0;
  for (const name of dramas) {
    const d = (await getDrama(env, name)) || { episodes: {} };
    episodes += Object.keys(d.episodes || {}).length;
  }
  return (
    `\u{1F4CA} <b>Statistik Bot</b>\n\n` +
    `\u{1F465} Pengguna: <b>${users.length}</b>\n` +
    `\u{2B07} Total unduhan: <b>${stats.downloads || 0}</b>\n` +
    `   \u{2022} TikTok/Douyin: ${stats.tiktok || 0}\n` +
    `   \u{2022} Direct: ${stats.direct || 0}\n` +
    `   \u{2022} Episode drama: ${stats.drama || 0}\n` +
    `   \u{2022} APK: ${stats.apk || 0}\n` +
    `\u{1F3AC} Katalog: ${dramas.length} drama / ${episodes} episode\n` +
    `\u{1F6AB} Diblokir: ${bans.length}\n` +
    `\u{26A0}\u{FE0F} Error: ${stats.errors || 0}`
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
    lines.push(`\u{2022} <code>${id}</code> \u2014 ${escapeHtml(name || '(tanpa nama)')} \u{2022} ${dl} unduhan`);
  }
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text: `\u{1F465} <b>${index.length}</b> pengguna \u2014 ${tail.length} terakhir:\n\n${lines.join('\n')}`,
    parse_mode: 'HTML',
  });
}

async function doBroadcast(env, chatId, text) {
  if (!text) {
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text: '\u{1F4E2} Pakai: <code>/broadcast &lt;pesan Anda&gt;</code> atau tombol Broadcast di panel.',
      parse_mode: 'HTML',
    });
    return;
  }
  const index = await getJson(env, 'users:index', []);
  let ok = 0;
  let fail = 0;
  for (const id of index) {
    if (await isBanned(env, id)) {
      continue;
    }
    const r = await tg(env, 'sendMessage', {
      chat_id: id,
      text: `\u{1F4E2} <b>Pengumuman</b>\n\n${text}\n\n\u{1F4CC} @RiswanTSM`,
      parse_mode: 'HTML',
      disable_web_page_preview: true,
    });
    if (r.ok) ok += 1;
    else fail += 1;
  }
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text: `\u{1F4E2} Broadcast selesai:\n\u{2705} Terkirim: ${ok}\n\u{274C} Gagal: ${fail}\n\u{1F465} Total: ${index.length}`,
  });
}

async function doBan(env, chatId, arg, ban) {
  const id = String(arg).replace(/[^0-9]/g, '');
  if (!id) {
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text: ban ? '\u{1F6AB} Pakai: <code>/ban &lt;id&gt;</code>' : '\u{2705} Pakai: <code>/unban &lt;id&gt;</code>',
      parse_mode: 'HTML',
    });
    return;
  }
  if (isAdmin(env, id)) {
    await tg(env, 'sendMessage', { chat_id: chatId, text: '\u{26A0}\u{FE0F} Tidak bisa blokir admin.' });
    return;
  }
  if (ban) {
    await store.put(env, `ban:${id}`, '1');
    const bans = await getJson(env, 'bans:index', []);
    if (!bans.includes(id)) bans.push(id);
    await putJson(env, 'bans:index', bans);
    await tg(env, 'sendMessage', { chat_id: chatId, text: `\u{1F6AB} Pengguna <code>${id}</code> diblokir.`, parse_mode: 'HTML' });
  } else {
    await store.del(env, `ban:${id}`);
    const bans = (await getJson(env, 'bans:index', [])).filter((b) => b !== id);
    await putJson(env, 'bans:index', bans);
    await tg(env, 'sendMessage', { chat_id: chatId, text: `\u{2705} Pengguna <code>${id}</code> dibuka.`, parse_mode: 'HTML' });
  }
}

async function sendBanList(env, chatId) {
  const bans = await getJson(env, 'bans:index', []);
  if (!bans.length) {
    await tg(env, 'sendMessage', { chat_id: chatId, text: '\u{1F6AB} Belum ada pengguna yang diblokir.' });
    return;
  }
  const keyboard = {
    inline_keyboard: bans.slice(-20).map((id) => [
      { text: `\u{2705} Buka ${id}`, callback_data: `unban:${id}` },
    ]),
  };
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text: `\u{1F6AB} <b>Diblokir (${bans.length})</b> \u2014 ketuk untuk buka blokir:`,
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
    text: `\u{1F527} Mode maintenance: <b>${want ? 'AKTIF' : 'MATI'}</b>`,
    parse_mode: 'HTML',
  });
}

async function sendWebhookInfo(env, chatId) {
  const origin = env.WORKER_URL ? String(env.WORKER_URL).replace(/\/+$/, '') : DEFAULT_ORIGIN;
  const info = await ensureWebhook(env, origin, false);
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text:
      `\u{1F310} <b>Status webhook</b>\n` +
      `URL: <code>${escapeHtml(info?.url || '-')}</code>\n` +
      `Pending: ${info?.pending_update_count ?? 0}\n` +
      `Error terakhir: ${escapeHtml(info?.last_error_message || 'tidak ada')}\n\n` +
      'Tombol \u{1F310} Webhook di panel juga bisa menyegarkan.',
    parse_mode: 'HTML',
  });
}

/* ------------------------------------------------------------------ */
/* Kelola drama (admin)                                                */
/* ------------------------------------------------------------------ */

async function sendManageDramas(env, chatId) {
  const dramas = await getDramas(env);
  if (!dramas.length) {
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text:
        '\u{1F3AC} <b>Kelola Drama</b>\n\nKatalog kosong. Kirim video ke chat ini untuk menambah episode ' +
        '(caption <code>Nama Drama | 3</code>).',
      parse_mode: 'HTML',
    });
    return;
  }
  const rows = dramas.slice(0, 40).map((name, i) => [
    { text: `\u{1F3AC} ${name}`, callback_data: `adm:drama:${i}` },
  ]);
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text: '\u{1F3AC} <b>Kelola Drama</b> \u2014 pilih drama untuk lihat/hapus episode:',
    parse_mode: 'HTML',
    reply_markup: { inline_keyboard: rows },
  });
}

async function sendManageEpisodes(env, chatId, idx) {
  const dramas = await getDramas(env);
  const name = dramas[idx];
  if (name === undefined) return;
  const drama = (await getDrama(env, name)) || { episodes: {} };
  const numbers = Object.keys(drama.episodes || {})
    .map(Number)
    .sort((a, b) => a - b);
  const rows = [];
  for (let i = 0; i < numbers.length; i += 5) {
    rows.push(
      numbers.slice(i, i + 5).map((n) => ({
        text: `\u{1F5D1} Ep ${n}`,
        callback_data: `del:${idx}:${n}`,
      })),
    );
  }
  rows.push([{ text: '\u{2B05} Daftar Drama', callback_data: 'ad:manage' }]);
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text:
      `\u{1F3AC} <b>${escapeHtml(name)}</b> \u2014 ${numbers.length} episode.\n` +
      'Ketuk episode untuk MENGHAPUS dari katalog:',
    parse_mode: 'HTML',
    reply_markup: { inline_keyboard: rows },
  });
}

async function deleteEpisode(env, chatId, idx, n) {
  const dramas = await getDramas(env);
  const name = dramas[idx];
  if (name === undefined) return;
  const key = `drama:${name}`;
  const drama = (await getDrama(env, key)) || { episodes: {} };
  delete drama.episodes[String(n)];
  await putJson(env, key, drama);
  if (!Object.keys(drama.episodes).length) {
    await store.del(env, key);
    await putJson(
      env,
      'dramas:index',
      dramas.filter((d) => d !== name),
    );
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text: `\u{1F5D1} Episode ${n} dihapus \u2014 drama <b>${escapeHtml(name)}</b> kosong, ikut dihapus dari katalog.`,
      parse_mode: 'HTML',
    });
    return;
  }
  await tg(env, 'sendMessage', { chat_id: chatId, text: `\u{1F5D1} Episode ${n} dihapus dari <b>${escapeHtml(name)}</b>.`, parse_mode: 'HTML' });
}
