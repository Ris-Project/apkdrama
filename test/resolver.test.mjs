// Uji lokal rantai resolver TikTok yang DI-EKSTRAK PERSIS dari worker.js
// (blok 'Rantai resolver video TikTok' s.d. fetchJson), jadi yang diuji
// benar-benar kode yang sama yang akan dideploy.
import { readFileSync } from 'node:fs';

const src = readFileSync(new URL('../telegram-bot/worker.js', import.meta.url), 'utf8');
const start = src.indexOf('/* ------------------------------------------------------------------ */\n/* Rantai resolver video TikTok');
const end = src.indexOf('function formatDuration');
if (start < 0 || end < 0 || end <= start) throw new Error('blok resolver tidak ketemu');
let block = src.slice(start, end);

// dependensi worker.js yang dibutuhkan blok ini (stub env-aware utk KV):
const prelude = `
const TIKWM_API = 'https://www.tikwm.com/api/';
const TIKTOK_MOBILE_HOSTS = [
  'https://api16-normal-c-useast1a.tiktokv.com',
  'https://api22-normal-c-useast2a.tiktokv.com',
  'https://api16-normal-c-useast2a.tiktokv.com',
];
const BROWSER_UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';
const BOT_TITLE = 'DnTiktok Bot';
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const getJson = async (env, key, fb) => {
  const s = env && env.__store;
  if (s && s.has(key)) return JSON.parse(s.get(key));
  return fb;
};
const putJson = async (env, key, v) => {
  const s = env && env.__store;
  if (s) s.set(key, JSON.stringify(v));
};
`;

// Mode: simulasikan tikwm kena batas kuota "Free Api Limit" (kondisi nyata
// di IP Cloudflare Workers).
const TIKWM_QUOTA = process.env.TIKWM_QUOTA === '1';
if (TIKWM_QUOTA) {
  const inject = (fn) =>
    fn +
    `\n  if (globalThis.__TIKWM_QUOTA__) { await markTikwmThrottled(env); diag?.push({src:"${fn.includes('Get') ? 'tikwm GET' : 'tikwm POST'}",ms:0,err:"code -1 Free Api Limit"}); return null; }`;
  block = block
    .replace(/async function fetchTikwmGet\(env, link, hd, diag\) \{/, () => inject('async function fetchTikwmGet(env, link, hd, diag) {'))
    .replace(/async function fetchTikwmPost\(env, link, diag\) \{/, () => inject('async function fetchTikwmPost(env, link, diag) {'));
  // aktifkan penanda mode kuota di module
  block = `globalThis.__TIKWM_QUOTA__ = true;\n` + block;
}

const mod = await import(
  'data:text/javascript;base64,' +
    Buffer.from(
      prelude +
        block +
        `
export { resolveTiktokVideo, expandTiktokUrl, mapTikwm, mapAweme, mapItemStruct, mapSsstik, parseDurText, fetchSsstik, isTikwmQuotaError, isTikwmThrottled, markTikwmThrottled };
`,
    ).toString('base64')
);

const assert = (cond, msg) => {
  if (!cond) {
    console.error('  ❌', msg);
    process.exitCode = 1;
  } else console.log('  ✅', msg);
};

console.log('MODE: tikwm ' + (TIKWM_QUOTA ? 'KUOTA HABIS (Free Api Limit — kondisi IP Cloudflare)' : 'normal'));

// ---- 1. Unit: mapTikwm ----
console.log('\n[1] mapTikwm — mapping data tikwm');
const t = mod.mapTikwm({
  hdplay: 'https://v26.douyinvod.com/hd.mp4',
  play: 'https://v26.douyinvod.com/nowm.mp4',
  wmplay: 'https://v26.douyinvod.com/wm.mp4',
  music: 'https://v26.douyinvod.com/m.mp3',
  title: 'Judul video',
  duration: 37,
  author: { unique_id: 'riswantsm' },
});
assert(t.nowm === 'https://v26.douyinvod.com/nowm.mp4' && t.author === '@riswantsm' && t.dur === 37, 'mapping benar');

// ---- 2. Unit: mapAweme ----
console.log('\n[2] mapAweme — mapping API mobile (durasi ms)');
const a = mod.mapAweme({
  video: {
    duration: 27500,
    play_addr: { url_list: ['https://api.example/x', 'https://v16m.tiktokcdn.com/vid.mp4'] },
    download_addr: { url_list: ['http://v16m.tiktokcdn.com/wm.mp4'] },
  },
  music: { play_url: { url_list: ['https://v16m.tiktokcdn.com/mus.mp3'] } },
  desc: 'Deskripsi aweme',
  author: { unique_id: 'tiktok', nickname: 'TikTok' },
});
assert(a.dur === 28 && a.nowm === 'https://v16m.tiktokcdn.com/vid.mp4' && a.wm === 'https://v16m.tiktokcdn.com/wm.mp4', 'mapping benar (ms→dtk, entri terakhir, https)');

// ---- 3. Unit: mapItemStruct ----
console.log('\n[3] mapItemStruct — mapping data halaman web');
const s = mod.mapItemStruct({
  video: { playAddr: 'https://www.tiktok.com/obj/play.mp4', downloadAddr: 'https://www.tiktok.com/obj/dl.mp4', duration: 42 },
  music: { playUrl: 'https://www.tiktok.com/obj/m.mp3' },
  desc: 'Judul web',
  author: { uniqueId: 'webuser' },
});
assert(s.nowm === 'https://www.tiktok.com/obj/play.mp4' && s.dur === 42 && s.author === '@webuser', 'mapping benar');

// ---- 4. Unit: deteksi kuota & penanda throttle ----
console.log('\n[4] isTikwmQuotaError + throttle KV');
assert(mod.isTikwmQuotaError({ code: -1, msg: 'Free Api Limit: 10000 request/ 1 day.' }), 'pesan kuota terdeteksi');
assert(!mod.isTikwmQuotaError({ code: -1, msg: 'Url parsing is failed!' }), 'error lain bukan kuota');
const env = { __store: new Map() };
assert(!(await mod.isTikwmThrottled(env)), 'awal: tidak throttle');
await mod.markTikwmThrottled(env);
assert(await mod.isTikwmThrottled(env), 'setelah ditandai: throttle aktif');
env.__store.clear(); // bersihkan — request [6] mulai dari kondisi segar

// ---- 4b. Unit: mapSsstik + parseDurText (respons asli tersimpan) ----
console.log('\n[4b] mapSsstik — parse kartu hasil ssstik (respons asli)');
let ssstikHtml = null;
try {
  ssstikHtml = readFileSync('/tmp/ssstik_res.html', 'utf8');
} catch (_) {
  /* sandbox lain mungkin tak punya file ini */
}
if (ssstikHtml && mod.mapSsstik) {
  const sv = mod.mapSsstik(ssstikHtml);
  assert(!!sv?.nowm && sv.nowm.startsWith('https://tikcdn.io/ssstik/'), 'link no-watermark terambil');
  assert(!!sv?.music && sv.music.startsWith('https://tikcdn.io/ssstik/m/'), 'link MP3 terambil');
  assert(sv.dur === 24, `durasi "00:24" → 24 dtk (dapat ${sv.dur})`);
  assert(/frogs/.test(sv.title) && sv.author === 'TikTok', `judul & author terparse ("${sv.title.slice(0, 30)}…" / ${sv.author})`);
} else if (mod.mapSsstik) {
  assert(mod.parseDurText('1:02:03') === 3723 && mod.parseDurText('00:24') === 24, 'parseDurText benar');
} else {
  console.log('     (mapSsstik tidak diekspor — skip)');
}

// ---- 4c. Live: fetchSsstik end-to-end dari IP sandbox ----
if (mod.fetchSsstik) {
  console.log('\n[4c] fetchSsstik — live dari IP sandbox');
  const diagS = [];
  const ds = await mod.fetchSsstik('https://www.tiktok.com/@tiktok/video/7106594312292453675', diagS);
  for (const x of diagS) console.log(`     • ${x.src}: ${x.ms}ms ${x.err ? '✗ ' + x.err : '✓'}`);
  assert(!!ds?.nowm, ds ? `sukses; nowm: ${ds.nowm.slice(0, 60)}…` : 'gagal');
}

// ---- 5. expandTiktokUrl ----
console.log('\n[5] expandTiktokUrl — resolusi vt.tiktok.com');
const info = await mod.expandTiktokUrl('https://vt.tiktok.com/ZStF6RLSd/');
assert(!!info?.id && /^\d+$/.test(info.id), `id numerik: ${info?.id}`);
assert(/^https:\/\/www\.tiktok\.com\/@.+\/video\/\d+/.test(info?.url || ''), 'URL penuh valid, bukan stub');

// ---- 6. Rantai penuh ----
console.log('\n[6] resolveTiktokVideo — link penuh @tiktok');
const diag6 = [];
const d6 = await mod.resolveTiktokVideo(env, 'https://www.tiktok.com/@tiktok/video/7106594312292453675', null, diag6);
for (const x of diag6) console.log(`     • ${x.src}: ${x.ms}ms ${x.err ? '✗ ' + x.err : '✓'}`);
if (!TIKWM_QUOTA) assert(!!d6?.nowm, d6 ? `sukses via=${d6.via}` : 'gagal total');
else console.log(`     (mode kuota: sukses=${!!d6?.nowm} — dari IP datacenter sumber lain memang diblokir TikTok)`);

// ---- 7. Kuota habis → tikwm dilewati otomatis di request berikutnya ----
if (TIKWM_QUOTA) {
  console.log('\n[7] kuota terdeteksi → request kedua skip tikwm');
  assert(await mod.isTikwmThrottled(env2()), 'penanda throttle tersimpan setelah request pertama');
  const diag7 = [];
  await mod.resolveTiktokVideo(env2(), 'https://www.tiktok.com/@tiktok/video/7106594312292453675', null, diag7);
  assert(!diag7.some((x) => x.src.startsWith('tikwm')), 'tikwm tidak dicoba lagi (dilewati)');
  assert(diag7.some((x) => x.src === 'API TikTok #1'), 'lanjut ke sumber cadangan');
} else {
  console.log('\n[7] jalankan ulang dengan TIKWM_QUOTA=1 untuk uji skip kuota');
}

function env2() {
  return env; // env yang sudah ditandai throttle oleh request [6]
}

console.log('\nSELESAI. exitCode =', process.exitCode || 0);
