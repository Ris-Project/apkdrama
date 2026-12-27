# Bot Telegram ApexDrama

Bot Telegram **semua lewat tombol** (tanpa perintah slash) yang jalan di
**Cloudflare Workers** — webhook di-set **otomatis**, dan **tanpa
CLOUDFLARE_API_TOKEN / CLOUDFLARE_ACCOUNT_ID**.

## Fitur

**Pengguna (tombol reply keyboard di bawah chat):**
- 📥 **Download Video** — kirim link TikTok / Douyin / direct `.mp4`, bot balas
  video HD (tanpa watermark bila tersedia) + tombol versi watermark & musik.
- 🎬 **Drama ApexDrama** — katalog drama: pilih drama → pilih episode → video
  langsung dikirim (dari penyimpanan Telegram, instan).
- 📱 **Unduh APK** — APK ApexDrama versi terbaru dari GitHub Releases, pilih
  varian arm64/arm32 → file APK langsung terkirim ke chat.
- ℹ️ **Bantuan**.

**Admin (semua lewat tombol):**
- 🛠 **Panel Admin**: statistik, pengguna, broadcast, maintenance, webhook,
  daftar banned, kelola drama (lihat/hapus episode).
- ➕ **Tambah episode katalog**: kirim/forward video ke bot (mis. hasil unduhan
  ber-watermark dari aplikasi). Caption cepat: `Nama Drama | 3` → langsung
  tersimpan. Tanpa caption → bot tanya drama (tombol) + nomor episode (reply).
- Tombol 📊 Statistik, alias perintah lama tetap jalan (`/stats`, `/users`,
  `/broadcast`, `/ban`, `/unban`, `/maintenance`, `/webhook`).

## Cara pasang (TANPA token Cloudflare)

1. Buka **Cloudflare Dashboard → Workers & Pages → apkdrama → Edit code**
   (atau buat worker bernama `apkdrama`), lalu **paste seluruh isi
   `worker.js`** → Deploy.
2. **Settings → Variables and Secrets** → tambah:
   - `BOT_TOKEN` = token dari @BotFather (secret)
   - `ADMIN_ID` = `7545471466` (opsional — sudah jadi default)
3. Buka `https://apkdrama.evoslemon832.workers.dev/` sekali di browser —
   **webhook ter-set otomatis** (atau biarkan workflow yang men-set-nya).

Selesai. Setelah itu semua perubahan bot di repo diikuti workflow
**Test Bot Telegram** (test respon + auto set webhook + notifikasi ke chat
admin) — tidak butuh secret Cloudflare sama sekali.

## Workflow Test Bot Telegram (`.github/workflows/bot-check.yml`)

- **Tes respon bot** (`getMe`) — gagal = workflow merah.
- **Auto set webhook** ke `https://apkdrama.evoslemon832.workers.dev/`.
- **Cek status webhook** + kirim notifikasi ke chat admin.
- Jalan otomatis: setiap push yang menyentuh `telegram-bot/`, harian jam
  09:00 WIB, dan manual via *Run workflow*.
- Secret yang dipakai hanya `TELEGRAM_BOT_TOKEN` + `TELEGRAM_ADMIN_ID`
  (sudah terpasang di repo sebagai GitHub Secrets terenkripsi).

## KV permanen (DISARANKAN untuk katalog drama)

Tanpa KV, katalog drama/episode tersimpan di memori worker dan hilang saat
worker restart. Supaya permanen:

```bash
npx wrangler kv namespace create KV   # atau buat lewat dashboard
# salin id ke telegram-bot/wrangler.toml (binding "KV") lalu deploy ulang,
# atau di dashboard: Settings → Bindings → KV namespace → binding "KV"
```

File video episode sendiri disimpan oleh Telegram (file_id) — tidak memakan
storage KV berarti; hanya pemetaan drama → episode → file_id.

## Keamanan

- Token bot **tidak pernah** ditulis di dalam kode repo — hanya lewat
  secret/variabel.
- Kalau token pernah tersebar di tempat lain, revoke di @BotFather
  (`/revoke`) lalu ganti secret GitHub + var worker.
