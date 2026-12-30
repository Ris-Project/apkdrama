// Uji lokal rantai resolver TikTok yang DI-EKSTRAK PERSIS dari worker.js
// (blok 'Rantai resolver video TikTok' s.d. fetchJson), jadi yang diuji
// benar-benar kode yang sama yang akan dideploy.
import { readFileSync } from 'node:fs';

const src = readFileSync(new URL('../telegram-bot/worker.js', import.meta.url), 'utf8');
const start = src.indexOf('/* ------------------------------------------------------------------ */\n/* Rantai resolver video TikTok');
const end = src.indexOf('function formatDuration');
if (start < 0 || end < 0 || end <= start) throw new Error('blok resolver tidak ketemu');
let block = src.slice(start, end);

// Sumbu依赖 dari worker.js yang dibutuhkan blok ini:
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
`;

// Mode: simulasikan tikwm diblokir (seperti dari IP Cloudflare Worker).
const BLOCK_TIKWM = process.env.BLOCK_TIKWM === '1';
if (BLOCK_TIKWM) {
  block = block
    .replace(/async function fetchTikwmGet\(link, hd, diag\) \{/, 'async function fetchTikwmGet(link, hd, diag) { diag?.push({src:"tikwm GET (blokir simulasi)",ms:0,err:"http-403"}); return null;')
    .replace(/async function fetchTikwmPost\(link, diag\) \{/, 'async function fetchTikwmPost(link, diag) { diag?.push({src:"tikwm POST (blokir simulasi)",ms:0,err:"http-403"}); return null;');
}

const mod = await import(
  'data:text/javascript;base64,' +
    Buffer.from(prelude + block + `
export { resolveTiktokVideo, expandTiktokUrl, mapTikwm, mapAweme, mapItemStruct, fetchTikwmGet, fetchTiktokMobile };
`).toString('base64')
);

const pad = (s) => String(s).padEnd(48);
const assert = (cond, msg) => {
  if (!cond) { console.error('  ❌', msg); process.exitCode = 1; } else console.log('  ✅', msg);
};

console.log('MODE: tikwm ' + (BLOCK_TIKWM ? 'DIBLOKIR (simulasi IP Cloudflare Worker)' : 'normal'));

// ---- 1. Unit: mapTikwm (data asli respons tikwm) ----
console.log('\n[1] mapTikwm — mapping data tikwm');
const t = mod.mapTikwm({
  hdplay: 'https://v26.douyinvod.com/hd.mp4', play: 'https://v26.douyinvod.com/nowm.mp4',
  wmplay: 'https://v26.douyinvod.com/wm.mp4', music: 'https://v26.douyinvod.com/m.mp3',
  title: 'Judul video', duration: 37,
  author: { unique_id: 'riswantsm' },
});
assert(t.nowm === 'https://v26.douyinvod.com/nowm.mp4', 'nowm terisi');
assert(t.author === '@riswantsm', 'author jadi @handle');
assert(t.dur === 37, 'durasi detik utuh');

// ---- 2. Unit: mapAweme (durasi ms → detik) ----
console.log('\n[2] mapAweme — mapping API mobile (durasi ms)');
const a = mod.mapAweme({
  video: { duration: 27500, play_addr: { url_list: ['https://api.example/x', 'https://v16m.tiktokcdn.com/vid.mp4'] }, download_addr: { url_list: ['http://v16m.tiktokcdn.com/wm.mp4'] } },
  music: { play_url: { url_list: ['https://v16m.tiktokcdn.com/mus.mp3'] } },
  desc: 'Deskripsi aweme', author: { unique_id: 'tiktok', nickname: 'TikTok' },
});
assert(a.dur === 28, '27500ms → 28 dtk');
assert(a.nowm === 'https://v16m.tiktokcdn.com/vid.mp4', 'nowm = entri TERAKHIR url_list');
assert(a.wm === 'https://v16m.tiktokcdn.com/wm.mp4', 'wm http:// dipaksa https://');
assert(a.author === '@tiktok', 'author dari unique_id');

// ---- 3. Unit: mapItemStruct (halaman web) ----
console.log('\n[3] mapItemStruct — mapping data halaman web');
const s = mod.mapItemStruct({
  video: { playAddr: 'https://www.tiktok.com/obj/play.mp4', downloadAddr: 'https://www.tiktok.com/obj/dl.mp4', duration: 42 },
  music: { playUrl: 'https://www.tiktok.com/obj/m.mp3' }, desc: 'Judul web',
  author: { uniqueId: 'webuser' },
});
assert(s.nowm === 'https://www.tiktok.com/obj/play.mp4' && s.dur === 42 && s.author === '@webuser', 'mapping web benar');

// ---- 4. expandTiktokUrl: short link → id (jalur Location manual) ----
console.log('\n[4] expandTiktokUrl — resolusi vt.tiktok.com');
const info = await mod.expandTiktokUrl('https://vt.tiktok.com/ZStF6RLSd/');
assert(!!info?.id && /^\d+$/.test(info.id), `id numerik didapat: ${info?.id} (${info?.url?.slice(0, 60)}…)`);
assert(/^https:\/\/www\.tiktok\.com\/@.+\/video\/\d+/.test(info?.url || ''), 'URL penuh valid, bukan halaman stub');

// ---- 5. Rantai penuh: link penuh ----
console.log('\n[5] resolveTiktokVideo — link penuh @tiktok');
const diag5 = [];
const d5 = await mod.resolveTiktokVideo(null, 'https://www.tiktok.com/@tiktok/video/7106594312292453675', null, diag5);
for (const x of diag5) console.log(`     • ${x.src}: ${x.ms}ms ${x.err ? '✗ ' + x.err : '✓'}`);
if (!BLOCK_TIKWM) assert(!!d5?.nowm, d5 ? `sukses; nowm: ${d5.nowm.slice(0, 60)}…` : 'gagal total');
else console.log(`     (mode blokir: sukses=${!!d5?.nowm} — dari IP datacenter sumber 3/4 memang diblokir TikTok)`);
if (d5) console.log(`     author=${d5.author} dur=${d5.dur}dtk via=${d5.via}`);

// ---- 6. Rantai penuh: short link ----
console.log('\n[6] resolveTiktokVideo — short link vt.tiktok.com');
const d6 = await mod.resolveTiktokVideo(null, 'https://vt.tiktok.com/ZStFFrQbM/', null, []);
if (!BLOCK_TIKWM) assert(!!d6?.nowm, d6 ? 'sukses via rantai' : 'gagal total');
else console.log(`     (mode blokir: sukses=${!!d6?.nowm})`);

// ---- 7. Rantai dengan tikwm diblokir → jatuh ke sumber 3/4 ----
if (!BLOCK_TIKWM) {
  console.log('\n[7] jalankan ulang dengan BLOCK_TIKWM=1 untuk uji fallback');
} else {
  console.log('\n[7] resolveTiktokVideo — tikwm diblokir');
  const diag7 = [];
  const d7 = await mod.resolveTiktokVideo(null, 'https://www.tiktok.com/@tiktok/video/7106594312292453675', null, diag7);
  for (const x of diag7) console.log(`     • ${x.src}: ${x.ms}ms ${x.err ? '✗ ' + x.err : '✓'}`);
  console.log('     hasil:', d7 ? 'BERHASIL via API mobile/web' : 'null (graceful, tidak crash)');
  assert(diag7.length >= 3 && diag7.every((x) => x && typeof x.ms === 'number'), 'diag per sumber terisi rapi');
}

console.log('\nSELESAI. exitCode =', process.exitCode || 0);
