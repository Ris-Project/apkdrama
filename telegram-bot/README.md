# DnTiktok Bot (@DnTiktokbot) — Downloader Video TikTok

[![Deploy to Cloudflare](https://deploy.workers.cloudflare.com/button)](https://deploy.workers.cloudflare.com/?url=https://github.com/Ris-Project/apkdrama/tree/main/telegram-bot)

Bot Telegram **semua lewat tombol** (tanpa perintah slash) yang jalan di
**Cloudflare Workers** — webhook di-set **otomatis**, deploy **otomatis**, dan
**tanpa CLOUDFLARE_API_TOKEN / CLOUDFLARE_ACCOUNT_ID**.

## Fitur

**Pengguna (tombol reply keyboard di bawah chat):**
- 📥 **Download Video** — kirim link TikTok / Douyin / direct `.mp4`, bot balas
  video HD (tanpa watermark bila tersedia) + tombol versi watermark & musik.
- 📁 **Video Saya** — setiap video yang berhasil diunduh **tersimpan otomatis**
  ke database video di GitHub (JSON per pengguna) supaya tidak hilang; buka
  kapan saja untuk daftar + kirim ulang satu ketukan.
- Menu utama berupa **foto banner** (`assets/banner.jpg`, diserve worker di
  `/banner.jpg`; bila gagal otomatis jatuh ke banner teks) dan setiap aksi
  selalu ada umpan balik ("⏳ Video sedang didownload…" → hasil; retry
  berjenjang 4× ±20 detik ke layanan TikTok sebelum gagal → tombol
  **🔄 Coba Lagi**, anti-diam).

**Admin (semua lewat tombol):**
- 🛠 **Panel Admin**: statistik, pengguna, broadcast, maintenance, webhook,
  daftar banned.
- Tombol 📊 Statistik, alias perintah lama tetap jalan (`/stats`, `/users`,
  `/broadcast`, `/ban`, `/unban`, `/maintenance`, `/webhook`, `/id`).
- 🛠 **Kredit Developer otomatis**: diambil dari `ADMIN_ID` (getChat →
  @username, cache 10 menit) dan tampil di menu/caption/halaman status —
  ganti `ADMIN_ID` di dashboard, kredit ikut berubah sendiri. Fallback:
  @RiswanTSM bila getChat gagal.

> Fitur katalog Drama ApexDrama dan Unduh APK sudah dihapus (permintaan
> pemilik) — tombol lama di chat pengguna akan diberi tahu bahwa fitur itu
> sudah dihapus, bukan diam.

## Deploy OTOMATIS (tanpa token Cloudflare)

Pasang **SEKALI** — setelah itu semua perubahan bot di repo ter-deploy
sendiri, tidak pernah perlu paste manual lagi. Pilih salah satu jalur:

### Jalur A — tombol "Deploy to Cloudflare" (paling cepat, 1 klik)

1. Klik tombol di atas → login Cloudflare → halaman setup memakai
   subdirektori `telegram-bot/` ini sebagai root dan **menanyakan secret
   `BOT_TOKEN`** (token dari @BotFather) — isikan di sana.
2. Klik **Deploy**. Worker bernama `apkdrama` terbuat di akun Anda →
   `https://apkdrama.evoslemon832.workers.dev/` langsung hidup.
3. Buka sekali `https://apkdrama.evoslemon832.workers.dev/` — **webhook
   ter-set otomatis** (atau biarkan workflow harian yang men-set-nya).

Catatan: jalur ini membuat salinan repo di akun GitHub Anda (cara kerja
setup tombol). Supaya deploy mengikuti repo `Ris-Project/apkdrama` ini
langsung, pakai Jalur B.

### Jalur B — Workers Builds "Connect to Git" (deploy dari repo ini, DISARANKAN)

1. Cloudflare Dashboard → **Workers & Pages → Create → Workers → Connect to
   Git** → pilih repo `Ris-Project/apkdrama` (branch `main`).
2. Pengaturan build: **Root directory = `telegram-bot`**, deploy command
   default `npx wrangler deploy` (tidak perlu build command).
   > Root directory ini sekarang **opsional**: ada `wrangler.toml` di root repo
   > yang menunjuk ke `telegram-bot/worker.js`, jadi deploy command yang jalan
   > di root repo juga berhasil. Dua-duanya meng-deploy worker `apkdrama`
   > dengan hasil yang sama.
3. Kalau diminta, tambah secret `BOT_TOKEN` (Settings → Variables and
   Secrets); `ADMIN_ID` opsional — default sudah `7545471466`.
4. **Deploy.** Selesai — **setiap push yang menyentuh `telegram-bot/`
   otomatis ter-deploy** ke `apkdrama.evoslemon832.workers.dev`, tanpa
   CLOUDFLARE_API_TOKEN sama sekali.

### Jalur C — paste manual (cadangan)

1. **Workers & Pages → apkdrama → Edit code** (atau buat worker bernama
   `apkdrama`), paste seluruh isi `worker.js` → Deploy.
2. **Settings → Variables and Secrets** → tambah `BOT_TOKEN` = token dari
   @BotFather (secret); `ADMIN_ID` opsional (default `7545471466`).
3. Buka `https://apkdrama.evoslemon832.workers.dev/` sekali di browser —
   **webhook ter-set otomatis**.

> File `.dev.vars.example` berisi daftar secret yang diminta halaman setup
> (Jalur A). Untuk `wrangler dev` di lokal, salin jadi `.dev.vars`
> (tidak di-commit).

## Workflow Test Bot Telegram (`.github/workflows/bot-check.yml`)

- **Tes respon bot** (`getMe`) — gagal = workflow merah.
- **Cek worker hidup** (`GET /` worker harus jawab 200) — kalau worker belum
  terpasang (404), workflow kirim pesan Telegram ke admin berisi langkah
  pemasangan sekali-klik lalu merah supaya jelas terlihat.
- **Auto set webhook** ke `https://apkdrama.evoslemon832.workers.dev/`.
- **Cek status webhook** + kirim notifikasi "bot online" ke chat admin.
- Jalan otomatis: setiap push yang menyentuh `telegram-bot/`, harian jam
  09:00 WIB, dan manual via *Run workflow*.
- Secret yang dipakai hanya `TELEGRAM_BOT_TOKEN` + `TELEGRAM_ADMIN_ID`
  (sudah terpasang di repo sebagai GitHub Secrets terenkripsi).

## KV permanen (DISARANKAN untuk data pengguna & statistik)

Tanpa KV, data pengguna, statistik, dan status maintenance tersimpan di memori
worker dan hilang saat worker restart. Supaya permanen:

```bash
npx wrangler kv namespace create KV   # atau buat lewat dashboard
# salin id ke telegram-bot/wrangler.toml (binding "KV") lalu deploy ulang,
# atau di dashboard: Settings → Bindings → KV namespace → binding "KV"
```

## Rantai unduhan & Proxy Opsional

Bot mencoba beberapa sumber bergantian sampai satu berhasil (caption video
menampilkan `via <sumber>` yang dipakai):

1. `tikwm` via proxy pribadi (bila `CORS_PROXY` diset)
2. `tikwm` langsung (GET lalu POST) — kuota 10.000/hari per IP; IP Cloudflare
   yang shared sering sudah habis dipakai bot lain, otomatis dilewati 30
   menit saat terdeteksi
3. `ssstik.io` (scrape) — **jalur andalan saat kuota tikwm habis**: video
   diambil server ssstik sendiri, bukan dari IP worker
4. API mobile TikTok & halaman web (biasanya memblokir IP Cloudflare —
   cadangan terakhir)

**Proxy (opsional, menambah kestabilan):** bot berjalan di Cloudflare
Workers yang IP egress-nya dipakai bersama ribuan bot lain — kalau semua
jalur di atas sedang dibatasi sekaligus, proxy kecil di Google Apps Script
(IP Google, kuota segar) memastikan bot tetap jalan:

1. Buka <https://script.google.com> → **New project**.
2. Hapus isi `Code.gs`, tempel seluruh isi [`proxy-appscript.gs`](proxy-appscript.gs), simpan.
3. **Deploy → New deployment** → ikon ⚙ → **Web app**:
   - Execute as: **Me** · Who has access: **Anyone** → **Deploy**.
4. Salin **Web app URL** (`https://script.google.com/macros/s/…/exec`).
5. Cloudflare dashboard → worker ini → **Settings → Variables → Add**:
   - Name: `CORS_PROXY` · Value: URL tadi **plus `?url=` di ujungnya**,
     contoh: `https://script.google.com/macros/s/XXXX/exec?url=`
6. Deploy ulang worker bila diminta. Selesai — halaman status bot kini
   menampilkan **"Proxy unduhan: terpasang"**.

Tanpa proxy pun bot sudah berjalan normal berkat ssstik (terverifikasi:
4 unduhan beruntun sukses saat kuota tikwm habis). Proxy hanya untuk
menambah kestabilan bila ssstik ikut dibatasi. Kegagalan & status tiap
sumber tercatat di `data/diag.json`; cek juga
`https://…workers.dev/probe?url=…` (allowlist host sumber) untuk menguji
akses langsung dari IP worker.



Dua database disimpan otomatis di repo ini lewat GitHub Contents API —
satu token `GITHUB_TOKEN` mengaktifkan keduanya:

| Database | File | Isi |
| --- | --- | --- |
| 📁 Video Saya | `telegram-bot/data/videos/<userId>.json` | video tersimpan per pengguna (judul, author, durasi, `file_id`, link sumber), maks 50 terbaru |
| 👥 Total User | `telegram-bot/data/users.json` | `total` pengguna sepanjang masa + daftar pengguna terakhir (maks 2000) — tampil di menu utama, statistik & halaman status |

Setiap video yang berhasil diunduh otomatis dicatat (judul, author, durasi,
`file_id` Telegram, link sumber) ke:

```
telegram-bot/data/videos/<userId>.json
```

— satu file JSON per pengguna, di-commit bot langsung ke repo ini lewat
GitHub Contents API (maks 50 video terbaru per pengguna). `file_id` berarti
video tetap di-host Telegram: kirim ulang dari Video Saya **instan tanpa
unduh ulang**; kalau `file_id` bermasalah, bot otomatis unduh ulang dari
link sumber yang ikut tersimpan.

Aktivasi (sekali saja):

1. Buat token: GitHub → Settings → Developer settings → **Personal access
   tokens** → Fine-grained → pilih repo `Ris-Project/apkdrama`, permission
   **Contents: Read and write** (atau token classic dengan scope `repo`).
2. Cloudflare Dashboard → Workers → `apkdrama` → **Settings → Variables and
   Secrets** → tambah secret **`GITHUB_TOKEN`** = token tadi.
3. (Opsional) var **`GITHUB_REPO`** bila database mau di repo lain — default
   `Ris-Project/apkdrama`.

Tanpa `GITHUB_TOKEN`, daftar video & total pengguna jatuh ke mode lokal
(KV/memori worker) — bot tetap jalan, tapi data bisa hilang saat worker
restart. Mode aktif terlihat di halaman `GET /` (baris "Database video").

> Catatan: repo ini publik, jadi isi database (judul & link video) terbaca
> publik. `file_id` hanya berlaku untuk bot ini, jadi video tetap tidak bisa
> diakses orang lain lewat file_id. Bila mau privat, arahkan `GITHUB_REPO`
> ke repo privat milik Anda.

## Keamanan

- Token bot **tidak pernah** ditulis di dalam kode repo — hanya lewat
  secret/variabel.
- Kalau token pernah tersebar di tempat lain, revoke di @BotFather
  (`/revoke`) lalu ganti secret GitHub + var worker.
