<div align="center">
  <img src="assets/images/logo-transparent.svg" alt="ApexDrama Logo" width="160">
  <h1>ApexDrama</h1>

  Klien drama pihak ketiga — tidak resmi, tanpa login, gratis dipakai.

  Bahasa Indonesia | [English](README_EN.md)

  [![Build APK](https://github.com/Ris-Project/apkdrama/actions/workflows/build-apk.yml/badge.svg)](https://github.com/Ris-Project/apkdrama/actions/workflows/build-apk.yml) [![Platforms](https://img.shields.io/badge/Platforms-Android%20%C2%B7%20iOS%20%C2%B7%20Windows%20%C2%B7%20macOS%20%C2%B7%20Linux-3DDC84?style=flat)](https://github.com/Ris-Project/apkdrama/releases)

  [![License](https://img.shields.io/badge/License-AGPL_v3-blue?style=flat)](https://www.gnu.org/licenses/agpl-3.0)
  [![Telegram](https://img.shields.io/badge/Telegram-ApexDrama-26A5E4?style=flat&logo=telegram&logoColor=white)](https://t.me/ApexDrama)
</div>

> Fork berbahasa Indonesia dari [open-apex-drama](https://github.com/Sxuan-Coder/open-apex-drama) (ApexDrama).
> Seluruh antarmuka aplikasi dan dokumentasi repo ini menggunakan Bahasa Indonesia.
> APK dibangun otomatis oleh GitHub Actions pada setiap push ke `main` — hasilnya ada di
> tab [Actions](https://github.com/Ris-Project/apkdrama/actions) sebagai artifact `ApexDrama-APK`.

## Tangkapan Layar

### Seluler

<table>
  <tr><th>Beranda</th><th>Nonton</th><th>Detail</th><th>Halaman Putar</th><th>Peringkat</th></tr>
  <tr>
    <td><img src="docs/screenshots/mobile-home.jpg" width="140"></td>
    <td><img src="docs/screenshots/mobile-watch.jpg" width="140"></td>
    <td><img src="docs/screenshots/mobile-detail.jpg" width="140"></td>
    <td><img src="docs/screenshots/mobile-player.jpg" width="140"></td>
    <td><img src="docs/screenshots/mobile-rank.jpg" width="140"></td>
  </tr>
</table>

### Desktop

<table>
  <tr><th>Beranda</th><th>Halaman Putar</th><th>Peringkat</th><th>Detail</th></tr>
  <tr>
    <td><img src="docs/screenshots/macos-home.jpg" width="300"></td>
    <td><img src="docs/screenshots/macos-player.jpg" width="300"></td>
    <td><img src="docs/screenshots/macos-rank.jpg" width="300"></td>
    <td><img src="docs/screenshots/windows-detail.jpg" width="300"></td>
  </tr>
</table>

## Fitur

Tanpa login, langsung anonim ke server — bisa menonton seluruh situs tanpa akun. Mendukung
Android, iOS, Windows, macOS, dan Linux; kelima platform memakai satu basis kode Flutter yang
menyediakan penjelajahan konten, pemutaran, cast, unduhan, dan sinkronisasi data tontonan.
Linux berstatus eksperimental: bisa menonton data nyata dan menerima notifikasi pembaruan
(diunduh via web, diganti manual); belum mendukung cast dan sinkronisasi WebDAV.

### Penjelajahan Konten

- **Rekomendasi beranda**: alur konten multi-channel dengan tombol 「Ganti」, pembaruan terbaru
  langsung terlihat dalam satu layar
- **Pencarian**: cari berdasarkan judul, hasil langsung bisa ditonton; riwayat pencarian lokal
  tersimpan, hasil drama multi-musim diberi badge 「Musim N」, film / drama animasi diberi label
  sesuai tipenya
- **Kategori & peringkat**: filter berdasarkan genre dengan mengingat scene terakhir; di desktop
  bilah filter memakai dropdown ringkas; peringkat popularitas seluruh situs diperbarui harian
- **Halaman detail**: sinopsis, pergantian multi-musim, grid pemilihan episode (ketuk nomor
  episode untuk langsung masuk pemutar), satu ketuk untuk favorit & bagikan sistem

### Pemutar (Inti)

- **Memutar stream terenkripsi**: dekripsi dan protokol pemutaran terpasang di dalam, tanda
  tangan dan kedaluwarsa ditangani otomatis
- **Multi tingkat kualitas**: ganti kualitas langsung saat memutar, tanpa keluar-masuk ulang
- **Kecepatan & tekan-lama untuk percepat**: 0.5x sampai 6x tersedia; di ponsel tekan lama
  layar untuk percepat sementara, lepas kembali normal; di desktop tekan lama tombol → untuk
  percepat sementara (ketuk → maju 5 detik), interaksi mouse tidak berubah
- **Pilih episode & autoplay**: panel pemilih episode selalu siap, otomatis lanjut ke episode
  berikutnya; di ponsel episode berikutnya disiapkan lebih awal sehingga peralihan lebih cepat
- **Lanjut dari progres**: progres disimpan tiap 5 detik, masuk kembali otomatis melompat ke
  posisi terakhir
- **Timer mati otomatis**: 15 / 30 / 60 / 90 menit, atau 「Setelah Episode Ini」 berhenti & keluar
- **Gerakan sentuh**: ketuk untuk putar/jeda, ketuk dua kali di landscape untuk beralih, geser
  kiri-kanan untuk maju-mundur
- **Kunci lapisan kontrol**: bisa dikunci di layar penuh landscape agar tidak salah sentuh;
  ketuk ikon gembok untuk membuka
- **Danmaku**: lapisan pemutaran terpisah, on/off, ukuran huruf, kecepatan, posisi kemunculan
  (berjalan / atas / bawah) bisa diatur, langsung berlaku saat dipilih

### Cast ke TV

- **Cast satu ketuk**: pintu masuk di bilah atas halaman pemutar, bisa cast ke smart TV /
  TV box di rumah; saat cast bisa menggeser progres, ganti episode, jeda-lanjut, ganti
  perangkat, selesai otomatis lanjut episode berikutnya, progres tetap tercatat di riwayat
- **Drama terenkripsi bisa di-cast**: drama terenkripsi langsung bisa di-cast dan diputar
  normal di TV
- **Kembali ke lokal**: saat cast diakhiri, perangkat otomatis melanjutkan dari episode dan
  detik terakhir yang diputar di TV
- **Platform**: Android / Windows / macOS aktif secara bawaan; iOS eksperimental — aktifkan di
  Pengaturan lalu tambahkan perangkat dengan memasukkan IP TV secara manual; Linux belum
  mendukung cast

### Unduh Drama & Tonton Offline

- **Unduh satu & massal**: tekan lama satu episode di halaman detail untuk mengunduh, atau
  masuk mode massal untuk memilih banyak episode sekaligus; halaman pemutar juga bisa mengunduh
- **Tonton offline**: setelah terunduh tetap bisa ditonton tanpa jaringan
- **Manajemen unduhan**: halaman unduhan dikelompokkan per drama, progres real-time, kapan pun
  bisa ditonton offline atau dihapus
- **Lokasi penyimpanan**: ponsel menyimpan di direktori khusus aplikasi (tanpa izin penyimpanan);
  Windows di 「Video\ApexDrama\downloads」, macOS di 「Film/ApexDrama/downloads」; di desktop bisa
  diganti lewat setelan penyimpanan
- **Cakupan**: sebagian besar drama mendukung unduhan; format khusus tertentu belum didukung dan
  akan diberi pesan yang jelas

### TV & Remote (Android TV)

- **Item terpilih terlihat jelas**: item yang difokuskan remote disorot di layar
- **Tombol kembali berfungsi baik**: mundur bertahap — keluar konten dulu, kembali beranda,
  terakhir keluar aplikasi
- **Tombol arah langsung bisa dipakai**: beranda & halaman nonton bisa dipaging dengan tombol
  arah, daftar episode bisa dipilih dengan arah
- **Mencari di TV**: mode remote memanggil keyboard sistem, layout pinyin kiri (mengetik) dan
  hasil kanan, tombol pencarian memfokuskan kandidat pertama dulu
- **Masalah lama di TV sudah diperbaiki**: dua audio berbunyi bersamaan, awal episode yang sama
  diputar dua kali, sisa suara saat ganti drama cepat, dan lain-lain

### Desktop (Windows / macOS / Linux)

- **Pintasan keyboard**: spasi putar/jeda, ←/→ mundur/maju 10 detik, ↑/↓ atau PageUp/PageDown
  ganti episode, F layar penuh, M bisukan, Esc keluar layar penuh / jendela kecil
- **Mode jendela kecil (Windows / macOS)**: jendela melayang kecil tetap memutar, bisa kerja
  sambil menonton
- **Putar gambar (Windows / macOS)**: arah gambar bisa diputar di halaman pemutar, cocok untuk
  monitor dipasang vertikal
- **Windows lebih hemat daya**: render perangkat keras D3D11, otomatis turun ke dekode lunak
  bila hard decode tidak tersedia
- **Sidebar kaca cair & layout adaptif**: jendela lebar memakai navigasi blur di kiri,
  「Peringkat」 dan 「Pembaruan Terbaru」 jadi pintu masuk level satu; jendela sempit memakai
  navigasi bawah
- **Layout dua kolom**: jendela lebar menampilkan info drama di kiri dan pemilih episode di
  kanan; pusat pengaturan juga dua kolom; halaman cari & kategori juga adaptif layar lebar

### Data Tontonan & Sinkronisasi Multi-Perangkat

- **Mengikuti / favorit / riwayat**: tersimpan lokal, dipulihkan saat aplikasi dibuka, tanpa login
- **Sinkronisasi WebDAV**: isi alamat WebDAV sendiri untuk menyinkronkan riwayat tontonan antar
  perangkat; mendukung sinkron otomatis（dengan debounce & pembatasan cooldown）dan pemeriksaan
  harian otomatis
- **Ekstraksi warna sampul**: lokal hanya menyimpan seed warna, gradien sampul tetap bisa
  direkonstruksi setelah URL kedaluwarsa

### Pembaruan Dalam Aplikasi

- **Pemeriksaan otomatis**: dicek di latar belakang setelah aplikasi berjalan; jika API GitHub
  gagal, beralih ke daftar mirror
- **Unduh multi-mirror paralel**: tiga mirror + tautan resmi berjalan bersamaan, yang tercepat
  menang
- **Uji kecepatan sebelum mengunduh**: latensi byte pertama tiap mirror diukur di latar
  belakang, hasil di-cache 6 jam
- **Verifikasi sebelum instal**: paket diverifikasi integritasnya sebelum dipasang; paket yang
  gagal tidak akan dipasang
- **Instal satu ketuk**: Android langsung memanggil instalasi setelah unduhan selesai; Windows
  menyediakan installer & zip; iOS saat SideStore / AltStore terpasang bisa langsung menyerahkan
  IPA; macOS & Linux diberi unduhan web, ganti manual setelah ekstrak

### Pengaturan & Privasi

- **Kontrol privasi**: statistik penggunaan anonim bisa dimatikan di Pengaturan
- **Umpan balik**: pintu masuk langsung dari halaman 「Saya」
- **Penyimpanan & cache**: bersihkan cache sampul satu ketuk, tidak mengganggu riwayat & favorit

### Tampilan

- **Tema gelap & terang**: mendukung mengikuti sistem, warna semantik di seluruh alur; halaman
  detail mengikuti tema global
- **Sampul imersif**: gradien ekstraksi warna sampul & cahaya atmosfer di halaman detail;
  pengalaman imersif portrait di ponsel

## Persyaratan Sistem

- Android 7.0+
- Windows 10 / 11 (x64)
- iOS 15.0+
- macOS 13.0+ (paket Universal, mendukung Intel x86_64 & Apple Silicon arm64 secara native)
- Linux x64 (eksperimental, perlu GTK 3 & libmpv; dibangun di Ubuntu 24.04, teruji jalan di
  Ubuntu 20.04 ke atas)

## Unduh & Instal

Buka tab [Actions](https://github.com/Ris-Project/apkdrama/actions) repo ini — setiap push ke
`main` otomatis membangun APK (artifact `ApexDrama-APK`, berlaku 30 hari). Rilis versi lengkap
dibuat dengan men-push tag `v*.*.*` (workflow Release).

- **Android**: unduh APK, izinkan instalasi sesuai petunjuk sistem.
- **Windows**: unduh setup.exe, atau ekstrak zip portabel lalu jalankan.
- **iOS**: unduh IPA tak bertanda tangan, pasang via AltStore / SideStore / Sideloadly.
- **macOS**: unduh macos-universal.zip, ekstrak, seret ApexDrama.app ke 「Applications」.
  Paket ditandatangani ad-hoc tanpa notarisasi Apple; buang quarantine dengan:

  ```bash
  xattr -dr com.apple.quarantine /Applications/ApexDrama.app
  ```
- **Linux**: unduh linux-x64.tar.gz, ekstrak `bundle/`, jalankan `./apexduanju` di terminal.
  Perlu GTK 3 & libmpv: Ubuntu 24.04 / Debian 13 `sudo apt install libmpv2`; Ubuntu 20.04 /
  22.04 nama paketnya `libmpv1`.

## Bangun dari Sumber

```bash
flutter pub get
flutter run                            # jalankan debug
flutter build apk --release --split-per-abi   # paket Android
flutter build windows                  # build Windows
powershell -ExecutionPolicy Bypass -File tool\package_windows.ps1  # paket Windows (zip + installer)
flutter build ios --release --no-codesign    # iOS tanpa tanda tangan (bangun di Mac)
./tool/package_macos.sh                     # paket universal macOS (bangun di Mac)
flutter build linux --release               # desktop Linux (perlu GTK 3 / libmpv / Go)
```

Persyaratan lingkungan & konfigurasi tanda tangan lihat [docs/build.md](docs/build.md).

### Catatan SDK

SDK adalah pustaka pihak ketiga tidak resmi untuk drama platform sumber (Apache-2.0),
dirujuk sebagai git dependency dari fork yang dipelihara sendiri（berisi pustaka native
pra-kompilasi & perbaikan protokol pemutaran terbaru），mendukung Android / iOS / Windows /
Linux; macOS lewat saluran Swift di Runner, Linux lewat native bridge yang dibangun Go saat
build — semuanya menyambung ke inti Go SDK yang sama（lihat bagian desktop Linux di
[docs/build.md](docs/build.md)）.

## Komunitas

Bergabung di grup Telegram untuk melapor masalah, memberi saran fitur, atau berbagi pengalaman:

[![Telegram](https://img.shields.io/badge/Telegram-ApexDrama-26A5E4?style=flat&logo=telegram&logoColor=white)](https://t.me/ApexDrama)

## Berkontribusi

Kontribusi dalam bentuk apa pun diterima: perbaikan bug, fitur baru, perbaikan dokumentasi,
penambahan test. Sebelum mulai, buka Issue dulu agar tidak dikerjakan dua kali.

Sebelum mengirim PR wajib lolos `flutter analyze`（nol issue）dan `flutter test`（semua lolos）.

```bash
git clone https://github.com/Ris-Project/apkdrama.git
cd apkdrama
flutter pub get
flutter run                              # jalankan debug
flutter run --dart-define=USE_MOCK=true  # jalankan dengan data demo bawaan, tanpa API nyata
```

## Lisensi

Proyek ini open source dengan lisensi [GNU AGPL-3.0](LICENSE): bebas digunakan, dimodifikasi,
dan didistribusikan ulang; versi closed-source atau layanan jaringan berbasis proyek ini juga
wajib membuka sumber hasil modifikasinya. Dependensi pihak ketiga `openhongguo` berlisensi
Apache-2.0 dengan pernyataan lisensinya sendiri.

## Penafian

Proyek ini hanya untuk pembelajaran & riset; penggunaan komersial dan pengambilan data
skala besar dilarang. Hak cipta API dan konten milik platform asli, risiko penggunaan
ditanggung sendiri; jika mengganggu kepentingan pemilik hak cipta, hubungi untuk penghapusan.

**Penjelasan lengkap:**

1. **Proyek tidak resmi**: proyek ini adalah klien pihak ketiga, tidak berafiliasi dengan
   platform sumber dan perusahaan terkait, tidak mendapat otorisasi, dukungan, atau sponsor;
   nama platform yang muncul di proyek hanya untuk menjelaskan sumber data.
2. **Hanya untuk pembelajaran & riset**: hanya untuk belajar & bertukar teknologi; dilarang
   untuk tujuan komersial, dilarang melakukan pengambilan/crawling skala besar atau tindakan
   apa pun yang membebani platform.
