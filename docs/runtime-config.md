# Konfigurasi runtime (runtime.json)

`runtime.json` di root repo adalah switch runtime yang bisa diubah online, selesai diubah push ke `master` langsung efektif,
tanpa perlu rilis ulang.

```json
{
  "playback": { "channel": "" },
  "signer": { "url": "", "token": "", "scope": "playback" }
}
```

## playback.channel

Izin kanal resolve server berubah menurut jam, keadaan satu kanal bisa dipakai yang lain kosong total sudah berulang muncul,
jadi kanal tidak di-hardcode di client.

| Nilai | Perilaku |
|---|---|
| `""` (default) | mencoba berurutan v5 → video_tab → legacy |
| `v5` | hanya memakai kanal v5 |
| `video_tab` | hanya memakai kanal video_tab |
| `legacy` | hanya memakai API pemutar lama |

Nilai yang tidak dikenali diperlakukan `""` — saat konfigurasi salah lebih baik fallback, daripada satu episode pun tak bisa diputar.

## signer: Layanan Penandatanganan

`signer.url` diisi alamat layanan tanda tangan (misal `http://192.168.1.10:19830`) setelah itu, permintaan bersignature diganti oleh
Layanan itu mengeluarkan tanda tangan, tanda tangan bawaan SDK tidak lagi dipakai. Layanan tanda tangan cukup dijalankan menurut petunjuk proyeknya sendiri.

`signer.token` hanya diisi saat server mengaktifkan autentikasi; dibiarkan kosong berarti tanpa token.

`signer.scope` menentukan permintaan mana yang diserahkan ke layanan tanda tangan:

| Nilai | Perilaku |
|---|---|
| `playback` (default) | hanya menandatangani resolve pemutaran, sisanya tanda tangan bawaan |
| `all` | semua permintaan bersignature diserahkan ke layanan tanda tangan |

Tanda tangan bawaan untuk direktori, detail, danmaku masih cukup, hanya menandatangani pemutaran menekan volume tanda tangan ke sekitar tiga puluh persen; suatu hari API direktori
juga mulai tertahan, ubah scope menjadi `all` saja, tanpa perlu rilis.

Paket instalasi juga membawa satu alamat layanan tanda tangan default bawaan, untuk keadaan konfigurasi sekali pun tidak terambil (baru terinstal dan mirror tak terjangkau),
Saat itu tetap lewat layanan tanda tangan; konfigurasi jaringan hanya sebagai item penimpa.

Layanan tanda tangan tidak tersedia (tak terjangkau, mengembalikan error) auto circuit-breaker: dulu kembali ke tanda tangan bawaan SDK 30 detik, setelah habis
Resolve berikutnya kembali ke layanan tanda tangan dan coba sekali lagi, sukses langsung pulih, gagal cooldown digandakan (maksimum 5 menit); circuit breaker
Selama itu tanda tangan bawaan juga ditolak server, cooldown dipersingkat ke 10 detik, menghindari menunggu kering ketika kedua jalur buntu. Tidak akan terjadi
Keadaan "goyang sekali, seluruh proses tak bisa kembali ke layanan tanda tangan"; "Setelan → Penyimpanan & Cache → Segarkan konfigurasi runtime"
Bisa langsung pulih. Layanan tanda tangan dibaca sekali saat client dibuat, setelah mengubah konfigurasi perlu menekan refresh.

Di log diagnostik yang diekspor, `signer_fallback` (dengan `phase` tahap gagal, `elapsed_ms` durasi kali ini,
`attempt` jumlah kegagalan beruntun, `cooldown_s` durasi cooldown) dan `signer_recovered` bisa memulihkan proses ini.

## Cara Membaca

`RuntimeConfig.load()` dijalankan non-blokir di `main()`, mencoba berurutan menurut rantai mirror:

1. `https://xget.xi-xu.me/gh/<owner>/<repo>/raw/master/runtime.json`
2. `https://cdn.jsdelivr.net/gh/<owner>/<repo>@master/runtime.json`
3. `https://fastly.jsdelivr.net/gh/<owner>/<repo>@master/runtime.json`
4. `https://raw.githubusercontent.com/<owner>/<repo>/master/runtime.json`

Setelah berhasil dibaca ditulis ke SharedPreferences dan di-cache 6 jam; cache belum kedaluwarsa tidak meminta lagi. Semua mirror gagal
memakai cache terakhir; tanpa cache berarti rantai fallback default — konfigurasi tak terambil tidak mengganggu startup.

## Waktu Berlaku

- Cold start: terapkan cache dulu, baru putuskan menyegarkan atau tidak; perubahan toggle paling cepat berlaku setelah satu siklus cache (6 jam).
- Episode yang sudah resolve tetap memakai alamat cache lokal, tidak terpengaruh toggle; hanya permintaan alamat baru yang lewat kanal baru.

## Batasan

Toggle hanya menentukan "minta alamat ke kanal mana", tidak mengubah cara tanda tangan, juga tidak bisa melewati kebijakan izin server.
Saat server menolak seluruh ronde resolve anonim, semua kanal mengembalikan hasil kosong, ini tidak terkait toggle.
