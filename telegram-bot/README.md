# Bot Telegram ApexDrama Video Downloader

Bot Telegram pengunduh video yang jalan di **Cloudflare Workers** — tanpa
server, gratis, dan webhook-nya di-set **otomatis**.

## Fitur

**Pengguna:**
- Kirim link TikTok / Douyin → bot balas video HD (tanpa watermark bila
  tersedia) + tombol *Versi Watermark* dan *Musik Latar*.
- Kirim link direct `.mp4` → bot kirim videonya langsung.
- `/help`, `/id`.

**Admin (semua bisa lewat bot):**
- `/admin` → panel tombol: Statistik, Pengguna, Broadcast, Maintenance,
  Webhook, daftar Banned (buka blokir langsung dari tombol).
- `/stats`, `/users [n]`, `/broadcast <teks>`, `/ban <id>`, `/unban <id>`,
  `/maintenance on|off`, `/webhook`.

**Teknis:**
- `GET /` → halaman status + **auto set webhook** (worker memanggil
  `setWebhook` ke URL-nya sendiri, tidak perlu curl manual).
- `GET /setwebhook` → paksa set ulang webhook.
- Penyimpanan: Cloudflare KV kalau binding `KV` dipasang (data permanen);
  tanpa KV tetap jalan dengan penyimpanan memori (hilang saat restart).

## Deploy otomatis (GitHub Actions)

Workflow [`.github/workflows/deploy-bot.yml`](../.github/workflows/deploy-bot.yml)
men-deploy worker dan set webhook otomatis **setiap kali folder
`telegram-bot/` berubah di branch `main`**.

Isi 4 secret di **Settings → Secrets and variables → Actions**:

| Secret | Isi | Keterangan |
| --- | --- | --- |
| `CLOUDFLARE_API_TOKEN` | API token Cloudflare | Edit Worker + Account: Workers Scripts:Edit |
| `CLOUDFLARE_ACCOUNT_ID` | Account ID Cloudflare | Ada di dashboard (kanan) |
| `TELEGRAM_BOT_TOKEN` | Token dari @BotFather | Sudah diset otomatis bila ada koneksi |
| `TELEGRAM_ADMIN_ID` | `7545471466` | Sudah diset otomatis bila ada koneksi |

Tanpa `TELEGRAM_*` pun deploy tetap jalan: token diambil dari var worker
yang sudah tersimpan, dan webhook di-set sendiri saat URL worker dibuka.

## Deploy manual (alternatif)

```bash
cd telegram-bot
npx wrangler deploy --var BOT_TOKEN:ISI_TOKEN --var ADMIN_ID:7545471466
```

Atau lewat dashboard Cloudflare: **Workers & Pages → apkdrama → Settings →
Variables** → tambah `BOT_TOKEN` (dan `ADMIN_ID` bila perlu), lalu paste
isi `worker.js`. Setelah itu buka
`https://apkdrama.evoslemon832.workers.dev/` sekali di browser → webhook
langsung aktif.

## KV permanen (opsional)

```bash
npx wrangler kv namespace create KV
# salin id ke telegram-bot/wrangler.toml lalu deploy ulang
```

## Keamanan

- Token bot **tidak pernah** ditulis di dalam kode repo — hanya lewat
  secret/variabel.
- Kalau token pernah tersebar di tempat lain, revoke di @BotFather
  (`/revoke`) lalu ganti secret GitHub + var worker.
