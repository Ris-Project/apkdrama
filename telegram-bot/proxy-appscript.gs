/**
 * PROXY UNDUHAN untuk DnTiktok Bot — Google Apps Script (gratis).
 *
 * Kenapa perlu? Bot berjalan di Cloudflare Workers yang IP-nya DIPAKAI
 * BERSAMA ribuan bot lain. Layanan unduh tikwm.com membatasi 10.000
 * request/hari PER IP — kuota IP Cloudflare sering sudah habis dipakai
 * bot lain, sehingga semua unduhan gagal. Proxy ini mengambil data
 * tikwm dari IP Google (kuota segar), lalu meneruskannya ke bot.
 *
 * Cara pasang (±2 menit, butuh akun Google/Gmail apa pun):
 *  1. Buka https://script.google.com → "New project" (Projek baru).
 *  2. Hapus isi Code.gs, tempel SELURUH file ini, simpan (Ctrl+S).
 *  3. Klik "Deploy" → "New deployment" (Deployment baru).
 *  4. Ikon ⚙ → pilih "Web app":
 *       - Description    : DnTiktok proxy
 *       - Execute as     : Me (Akun Anda)
 *       - Who has access : Anyone (Siapa saja)
 *  5. Klik "Deploy" → izinkan akses (akun Anda sendiri) → salin
 *     "Web app URL" yang berbentuk:
 *       https://script.google.com/macros/s/XXXXX.../exec
 *  6. Cloudflare dashboard → Workers & Pages → worker "apkdrama" →
 *     Settings → Variables → "Add" :
 *       Name  : CORS_PROXY
 *       Value : https://script.google.com/macros/s/XXXXX.../exec?url=
 *     (WAJIB diakhiri "?url=" — bot menambahkan alamat tikwm otomatis.)
 *     Deploy ulang worker bila diminta.
 *  7. Selesai — tes kirim link TikTok ke bot. Halaman status bot
 *     (https://…workers.dev/) kini menampilkan "Proxy unduhan: terpasang".
 *
 * Keamanan: proxy HANYA mengizinkan host tikwm.com — bukan proxy
 * terbuka, tidak bisa dipakai pihak lain untuk hal lain.
 * Kuota Apps Script gratis: ±20.000 request/hari — jauh di atas
 * kebutuhan bot.
 */

function doGet(e) {
  var json = function (obj) {
    return ContentService.createTextOutput(JSON.stringify(obj)).setMimeType(
      ContentService.MimeType.JSON
    );
  };

  var url = (e && e.parameter && e.parameter.url) || '';
  var m = url.match(/^https?:\/\/([^\/?]+)/i);
  if (!m) {
    return json({ ok: false, error: 'parameter ?url= wajib berisi URL tikwm' });
  }
  var host = m[1].toLowerCase();
  if (host !== 'www.tikwm.com' && host !== 'tikwm.com') {
    return json({ ok: false, error: 'hanya tikwm.com yang diizinkan' });
  }

  try {
    var res = UrlFetchApp.fetch(url, {
      muteHttpExceptions: true,
      followRedirects: true,
      headers: { 'User-Agent': 'Mozilla/5.0 (DnTiktok Bot/2.0)' },
    });
    // Teruskan apa adanya — bot mem-parse JSON tikwm di sisi sana.
    return ContentService.createTextOutput(res.getContentText()).setMimeType(
      ContentService.MimeType.JSON
    );
  } catch (err) {
    return json({ ok: false, error: String(err).slice(0, 200) });
  }
}
