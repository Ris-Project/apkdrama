/**
 * Bot Telegram "ApexDrama Video Downloader" — Cloudflare Worker (ES Module).
 *
 * Fitur:
 * - Kirim link TikTok / Douyin -> bot balas VIDEO siap unggah (HD tanpa
 *   watermark bila tersedia), plus tombol versi watermark & musik latar.
 * - Kirim link direct .mp4/.mov -> bot kirim videonya langsung.
 * - Panel admin lengkap lewat bot (semua bisa dari Telegram):
 *   statistik, daftar pengguna, broadcast, ban/unban, mode maintenance,
 *   status & refresh webhook.
 * - AUTO SET WEBHOOK: cukup buka URL worker di browser — worker memanggil
 *   setWebhook ke Telegram dengan URL-nya sendiri, tanpa curl manual.
 *
 * Konfigurasi environment (variabel/secret worker, TIDAK di-hardcode):
 * - BOT_TOKEN  (WAJIB) : token bot dari @BotFather — JANGAN di-commit.
 * - ADMIN_ID   (opsional): ID Telegram admin, pisah koma untuk beberapa.
 *                        Default: 7545471466 (pemilik).
 * - WORKER_URL (opsional): URL publik worker; otomatis terdeteksi dari
 *   request bila tidak diset.
 * - WEBHOOK_SECRET (opsional): secret_token webhook untuk verifikasi.
 * - KV         (opsional): binding Cloudflare KV agar data permanen
 *   (pengguna, statistik, ban, maintenance). Tanpa KV bot tetap jalan —
 *   data tersimpan di memori isolate (hilang saat worker restart).
 *
 * Endpoint:
 * - POST /            : webhook Telegram (dipanggil Telegram, jangan dipanggil manual)
 * - GET /             : halaman status + auto set webhook
 * - GET /setwebhook   : paksa set ulang webhook lalu tampilkan status
 *
 * Deploy otomatis: .github/workflows/deploy-bot.yml (wrangler) — lihat
 * telegram-bot/README.md untuk daftar secret GitHub yang perlu diisi.
 */

const DEFAULT_ORIGIN = 'https://apkdrama.evoslemon832.workers.dev';
const DEFAULT_ADMIN_IDS = '7545471466';
const TIKWM_API = 'https://www.tikwm.com/api/';
const TELEGRAM_FILE_LIMIT = 45 * 1024 * 1024; // batas upload bot API ±50 MB

/** Lapisan memori (fallback bila KV tidak dipasang). */
const mem = new Map();

/** Webhook terakhir yang dipastikan (cache isolate, refresh tiap 5 menit). */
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
    errors: 0,
  });
  stats[field] = (stats[field] || 0) + 1;
  if (field === 'tiktok' || field === 'direct') stats.downloads = (stats.downloads || 0) + 1;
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
  const fresh = !force && webhookCache.origin === origin && now - webhookCache.checkedAt < 5 * 60_000;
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
        // Update dari Telegram. Verifikasi secret bila dikonfigurasi.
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
    ? `${escapeHtml(info.last_error_message)} (${info.last_error_date ?? '-'})`
    : 'tidak ada';
  const pending = info?.pending_update_count ?? 0;
  const me = env.BOT_TOKEN ? null : null; // getMe dipanggil async di bawah bila perlu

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
<h1>&#127916; ApexDrama Video Downloader</h1>
<div class="sub">Bot Telegram di Cloudflare Workers ${forced ? '&mdash; webhook dipaksa diset ulang' : ''}</div>
<div class="row"><span>Token bot</span><b class="${configured ? 'ok' : 'bad'}">${configured ? 'terpasang' : 'BELUM diset'}</b></div>
<div class="row"><span>Webhook</span><b class="${ok ? 'ok' : 'bad'}">${ok ? 'aktif' : 'belum aktif'}</b></div>
<div class="row"><span>URL webhook</span><code>${escapeHtml(webhookUrl)}</code></div>
<div class="row"><span>Update tertunda</span><b>${pending}</b></div>
<div class="row"><span>Error terakhir</span><b>${lastError}</b></div>
<div class="row"><span>Admin</span><b>${escapeHtml(adminIds(env).join(', '))}</b></div>
<div class="row"><span>Penyimpanan</span><b>${env.KV ? 'Cloudflare KV' : 'memori (opsional pasang KV)'}</b></div>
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
    if (!msg || !msg.text) return;
    const chatId = msg.chat.id;
    const from = msg.from;
    const text = msg.text.trim();

    await registerUser(env, from);

    if (await isBanned(env, from?.id)) {
      await tg(env, 'sendMessage', {
        chat_id: chatId,
        text: '\u{1F6AB} Anda diblokir dari bot ini. Hubungi admin bila ini salah.',
      });
      return;
    }

    if (!isAdmin(env, from?.id) && (await maintenanceOn(env))) {
      await tg(env, 'sendMessage', {
        chat_id: chatId,
        text: '\u{1F527} Bot sedang maintenance sebentar. Coba lagi nanti ya.',
      });
      return;
    }

    if (text.startsWith('/')) {
      await handleCommand(env, msg, text);
      return;
    }
    if (/^https?:\/\//i.test(text)) {
      await processLink(env, chatId, from, text);
      return;
    }
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text:
        'Kirim <b>link video</b> (TikTok / Douyin / direct .mp4) atau ketik /help.',
      parse_mode: 'HTML',
    });
  } catch (err) {
    // Jangan pernah balas 500 ke Telegram — cukup log lewat error stats.
    await bumpStats(env, 'errors');
  }
}

/* ------------------------------------------------------------------ */
/* Perintah                                                            */
/* ------------------------------------------------------------------ */

async function handleCommand(env, msg, text) {
  const chatId = msg.chat.id;
  const from = msg.from;
  const [cmdRaw, ...rest] = text.split(/\s+/);
  const cmd = cmdRaw.split('@')[0].toLowerCase();
  const arg = rest.join(' ').trim();
  const admin = isAdmin(env, from?.id);

  switch (cmd) {
    case '/start':
      await sendStart(env, chatId, admin);
      return;
    case '/help':
      await sendHelp(env, chatId);
      return;
    case '/id':
      await tg(env, 'sendMessage', {
        chat_id: chatId,
        text: `ID Telegram Anda: <code>${from?.id}</code>`,
        parse_mode: 'HTML',
      });
      return;
    case '/admin':
      if (admin) await sendAdminPanel(env, chatId);
      return;
    case '/stats':
      if (admin) await sendStats(env, chatId);
      return;
    case '/users':
      if (admin) await sendUsers(env, chatId, arg);
      return;
    case '/broadcast':
      if (admin) await doBroadcast(env, chatId, arg || (msg.reply_to_message?.text ?? ''));
      return;
    case '/ban':
      if (admin) await doBan(env, chatId, arg, true);
      return;
    case '/unban':
      if (admin) await doBan(env, chatId, arg, false);
      return;
    case '/maintenance':
      if (admin) await doMaintenance(env, chatId, arg);
      return;
    case '/webhook':
      if (admin) await sendWebhookInfo(env, chatId);
      return;
    default:
      await tg(env, 'sendMessage', {
        chat_id: chatId,
        text: 'Perintah tidak dikenal. Ketik /help untuk daftar perintah.',
      });
  }
}

async function sendStart(env, chatId, admin) {
  const buttons = {
    inline_keyboard: [
      [
        { text: '\u{1F4E5} Cara Pakai', callback_data: 'help' },
        { text: admin ? '\u{1F6E0} Panel Admin' : '\u{1F4CA} Info', callback_data: admin ? 'ad:panel' : 'help' },
      ],
    ],
  };
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text:
      '\u{1F3AC} <b>ApexDrama Video Downloader</b>\n\n' +
      'Kirim <b>link TikTok / Douyin</b> — saya kirim videonya siap unggah (HD, tanpa watermark bila tersedia).\n' +
      'Bisa juga <b>link direct .mp4</b>.\n\n' +
      '\u{1F4CC} @RiswanTSM \u{2022} Episode \u00A9 RiswanTSM',
    parse_mode: 'HTML',
    reply_markup: buttons,
  });
}

async function sendHelp(env, chatId) {
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text:
      '\u{2753} <b>Cara pakai</b>\n\n' +
      '1. Salin link video TikTok / Douyin (contoh: <code>https://vt.tiktok.com/xxxx</code>)\n' +
      '2. Tempel ke chat ini, kirim\n' +
      '3. Bot balas videonya — HD tanpa watermark bila tersedia\n\n' +
      '<b>Perintah:</b>\n' +
      '/start \u2014 mulai\n/help \u2014 bantuan\n/id \u2014 lihat ID Telegram Anda\n\n' +
      '<b>Admin:</b> /admin, /stats, /users, /broadcast &lt;teks&gt;, /ban &lt;id&gt;, ' +
      '/unban &lt;id&gt;, /maintenance on|off, /webhook',
    parse_mode: 'HTML',
  });
}

/* ------------------------------------------------------------------ */
/* Unduhan video                                                       */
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

  // Simpan job untuk tombol varian (callback_data cuma muat 64 byte).
  const job = { chatId, userId: from?.id, hd, nowm, wm, music, title, author };
  await putJson(env, `job:${from?.id}`, job);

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

  // Fallback: unduh lalu unggah sebagai file (bila ukuran masih masuk akal).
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
      const lines = await statsLines(env);
      await tg(env, 'sendMessage', { chat_id: chatId, text: lines, parse_mode: 'HTML' });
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
          '\u{1F4E2} <b>Broadcast</b>\n\nKirim perintah:\n<code>/broadcast Halo semua!</code>\n\n' +
          'Pesan dikirim ke semua pengguna yang pernah /start (maks 5000).',
        parse_mode: 'HTML',
      });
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
/* Fitur admin                                                         */
/* ------------------------------------------------------------------ */

async function sendAdminPanel(env, chatId) {
  const maint = (await maintenanceOn(env)) ? 'AKTIF' : 'MATI';
  const bans = await getJson(env, 'bans:index', []);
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
        { text: '\u{1F310} Webhook', callback_data: 'ad:webhook' },
        { text: `\u{1F6AB} Banned (${bans.length})`, callback_data: 'ad:banlist' },
      ],
    ],
  };
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text:
      '\u{1F6E0} <b>Panel Admin</b>\n\nSemua kontrol ada di tombol ini, atau pakai perintah:\n' +
      '<code>/stats</code> \u{2022} <code>/users</code> \u{2022} <code>/broadcast &lt;teks&gt;</code>\n' +
      '<code>/ban &lt;id&gt;</code> \u{2022} <code>/unban &lt;id&gt;</code> \u{2022} ' +
      '<code>/maintenance on|off</code> \u{2022} <code>/webhook</code>',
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
  const users = await getJson(env, 'users:index', []);
  const bans = await getJson(env, 'bans:index', []);
  return (
    `\u{1F4CA} <b>Statistik Bot</b>\n\n` +
    `\u{1F465} Pengguna: <b>${users.length}</b>\n` +
    `\u{2B07} Total unduhan: <b>${stats.downloads || 0}</b>\n` +
    `   \u{2022} TikTok/Douyin: ${stats.tiktok || 0}\n` +
    `   \u{2022} Direct: ${stats.direct || 0}\n` +
    `\u{1F6AB} Diblokir: ${bans.length}\n` +
    `\u{26A0}\u{FE0F} Error: ${stats.errors || 0}`
  );
}

async function sendStats(env, chatId) {
  await tg(env, 'sendMessage', { chat_id: chatId, text: await statsLines(env), parse_mode: 'HTML' });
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
      text: '\u{1F4E2} Pakai: <code>/broadcast &lt;pesan Anda&gt;</code>',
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
  const want = arg.toLowerCase() === 'on' ? true : arg.toLowerCase() === 'off' ? false : !(await maintenanceOn(env));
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
      'Buka tombol \u{1F310} Webhook di panel untuk menyegarkan, atau buka ' +
      `<code>${escapeHtml(origin)}/setwebhook</code> di browser.`,
    parse_mode: 'HTML',
  });
}
