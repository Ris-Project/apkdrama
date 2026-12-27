# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Ringkasan Proyek

ApexDrama adalah client drama pendek pihak ketiga berbasis Flutter, mendukung Android / iOS / Windows / macOS.
iOS sudah diverifikasi pemutar dan pemakaian dasar normal oleh maintainer di simulator Mac; saat rilis petunjuk instalasi self-signed tetap disertakan, tidak lagi ditulis permanen belum diuji.
Data berasal dari SDK tidak resmi `openhongguo` (git dependency menunjuk fork yang dipelihara sendiri, `ref` dikunci commit), perangkat anonim, tanpa login.
Kesepakatan keras kolaborasi dan rilis repo ada di `AGENTS.md`, wajib dibaca sebelum rilis; file ini hanya melengkapi perintah dan arsitektur yang dibutuhkan saat pengembangan.

## Perintah Umum

```bash
flutter pub get                                   # dependensi (termasuk SDK git dependency dan native library pra-compile)
flutter run                                       # menjalankan debug (perangkat default)
flutter run -d windows                            # debug desktop
flutter run --dart-define=USE_MOCK=true           # start dengan data Mock (sering dipakai di desktop dev)
flutter analyze                                   # pemeriksaan statis, wajib nol issue
flutter test                                      # seluruh unit / widget test
flutter test test/watch_store_test.dart           # satu file test
flutter test test/watch_store_test.dart --plain-name "substring"   # satu test case
flutter build apk --release --split-per-abi       # pembagian paket Android
flutter build windows --release                   # produk Windows
./tool/build_macos_sdk.sh                         # macOS: Go SDK → static library universal
./tool/package_macos.sh                           # packaging macOS (hasil di dist/)
powershell -ExecutionPolicy Bypass -File tool\package_windows.ps1   # zip + installer Inno Setup (dist/)
powershell -ExecutionPolicy Bypass -File tool\bump_version.ps1      # auto-increment versi, jangan edit manual pubspec
```

CI (`.github/workflows/ci.yml`) memakai Flutter 3.47.9 menjalankan `flutter analyze` + `flutter test`; PR wajib semua hijau.
`analysis_options.yaml` hanya menganalisis `lib/` dan `test/` (direktori platform dikecualikan), aturannya set default `flutter_lints`.

## Branch dan PR Gate

- Perubahan tunggal (total baris tambah + hapus pada `git diff --stat`) **lebih dari 400 baris wajib buka PR**, langsung push ke `master` dilarang;
  Setelah CI semua hijau, baru di-merge.
- **Gunakan merge commit untuk merge, tidak pakai squash** (pertahankan riwayat cabang di awal) , yaitu `gh pr merge <n> --merge --delete-branch`.
- **Fitur besar harus diawali dengan cabang tunggal** (prefix `feat/` / `fix/` / `refactor/`) selesai, lalu merge kembali; setelah merge, local branch dihapus dulu
  `master` sejajarkan dengan `origin/master`, lalu buka cabang berikutnya.

## Arsitektur

### Startup dan dua sistem status

`lib/main.dart` menyelesaikan seluruh inisialisasi sinkron sebelum `runApp`: `loadAppearance/loadProfile/loadPlaybackPrefs/loadDanmakuPrefs`,
Lalu membungkus `ApexApp` dengan `ProviderScope`. Perbedaan platform wajib di-gate sebelum `runApp`:
`windowManager.ensureInitialized()` hanya dipanggil di Windows (memanggil channel-nya di Android akan
`MissingPluginException`, menyebabkan layar hitam saat start, ini akar insiden online v1.1.0); `MediaKit.ensureInitialized()`
pakai try/catch degradasi (saat shell Windows kekurangan libmpv-2.dll tetap harus bisa memunculkan UI).

Proyek sengaja memiliki dua sistem status berdampingan:

- `lib/app_state/`: singleton `ValueNotifier` global + SharedPreferences, menyimpan preferensi pengguna (tema, preferensi pemutar,
  Preferensi dan setelan sinkronisasi). Ini dimuat sebelum `runApp`, UI menggunakan `ValueListenableBuilder` untuk monitoring langsung.
- Riverpod: permintaan data, riwayat tontonan, sinkronisasi WebDAV dan status asinkron lain dipusatkan di `lib/providers/`.

Preferensi pengguna baru mengikuti pola `app_state` "load/save dalam file + notifier top-level"; data bisnis baru memakai Riverpod.

### Lapisan data: interface → implementasi ganda SDK / Mock

```
screens/widgets  ──dependensi──▶  models/ (model domain App)
      │
      ▼
providers/data_providers.dart ──watch(dataModeProvider)──▶  data/repository/
                                                             ├─ sdk_repositories.dart
                                                             └─ mock_repositories.dart
```

- Kontrak ada di `lib/data/repository/repositories.dart` (`CatalogRepository` / `RankRepository` /
  `PlaybackRepository`) . Model bisnis (`models/drama.dart`, `playback.dart`, `series_detail.dart`, dll) 
  Decoupling dari tipe SDK, konversi terpusat di `lib/data/mappers.dart`.
- **UI tidak import langsung `package:openhongguo`**. SDK hanya muncul di `data/remote/openhongguo_service.dart`
  Dengan `sdk_repositories.dart`. `OpenhongguoService` adalah singleton, akses pertama mendaftarkan perangkat anonim dan digunakan kembali.
- `dataModeProvider` beralih SDK / Mock saat runtime (halaman debug SDK bisa ganti manual, `USE_MOCK` hanya mengubah nilai awal).
- Error diseragamkan menjadi `ApiException` (dengan `code` / `retryable` / `userMessage`), `_guard` di repository layer
  Bertanggung jawab untuk wrapping.
- `homeFeedProvider` punya strategi fallback: bila kanal SDK gagal atau belum terhubung, kembali ke data Mock dan menandai `isFallback`.
- `SdkPlaybackRepository.resolve()` **men-cache hasil resolve per episodeId** — jatah resolve perangkat anonim terbatas,
  Tidak pernah parse ulang; server yang goyah punya retry backoff 1s/3s/6s. Saat mengubah jalur pemutar jangan melewati cache ini.
- Semua API multi-halaman (episode, danmaku, pencarian) memakai cursor untuk halaman dan punya batas halaman, jangan asumsikan sekali panggil mengembalikan semua.

### Data tontonan dan sinkronisasi WebDAV

- `data/local/watch_store.dart`: satu JSON SharedPreferences yang dipakai bersama riwayat/koleksi. `WatchSnapshot`
  **Sengaja tidak persisten `Drama` lengkap**: URL cover asli dengan tanda tangan akan kedaluwarsa, hanya menyimpan `coverColorsSeed`, saat ditampilkan menggunakan
  `mappers.paletteFor` bangun ulang gradien tiga warna; rating / viewers dan bidang lain yang sering berubah tidak disimpan. SharedPreferences tidak tersedia
  otomatis downgrade ke implementasi memory (env test) ,  saat ini `watch_providers.dart` akan seed data demo.
- `providers/watch_providers.dart`：`historyProvider` / `favoritesProvider` /
  `continueWatchingProvider`, ketiganya berasal dari store yang sama, status koleksi secara alami terhubung.
- `services/watch_sync_service.dart` + `providers/sync_providers.dart`: sinkronisasi WebDAV.
  `WebDavSyncController` diawasi oleh `AppShell` `watch` (dengarkan saat startup dan periksa harian) , 
  Auto-sync ada 15s debounce, minimal interval, gagal 15 menit cooldown——saat memutar tulis progress setiap 5 detik, 
  Menghilangkan batas rate ini akan menghabiskan kuota permintaan WebDAV.

### Perbedaan Platform macOS

Paket Flutter fork SDK tidak punya platform macos, jadi **macOS tidak lewat plugin**:
`macos/Runner/OpenhongguoPlugin.swift` mengimplementasikan MethodChannel bernama sama di Runner
`dev.openhongguo/flutter`, meneruskan ke C ABI static library Go c-archive. Detail dan cara distribusi
(tanda tangan ad-hoc, hapus penanda karantina) lihat bagian "Distribusi macOS" di `docs/build.md`.

- `windowManager.ensureInitialized()` juga wajib dipanggil di macOS (dipakai layar penuh dan pin jendela halaman pemutar);
  Mini channel `apexduanju/mini_player` memiliki implementasi native di kedua sisi: Windows
  `MiniPlayerWindow` (windows/runner/flutter_window.cpp)  dan macOS
  `macos/Runner/MiniPlayerWindow.swift`, arsitektur yang sama — satu-satunya Flutter view
  Pindahkan ke floating window independen, engine dan status playback secara alami terbagi. Perbedaan macOS: fullscreen native adalah window
  Space, saat masuk mode picture-in-screen native keluar full-screen dulu lalu pindah view, saat keluar picture-in-screen Dart cek `_miniWasFullscreen`
  Setelah window_manager mengembalikan fullscreen (`_isFullscreen` tetap false) ; 
  `_isWindowFullscreenPlatform` adalah kriteria untuk 'layar penuh jendela'.
- Pin di atas macOS adalah pin bilah judul native (`MainFlutterWindow.swift` di macos/Runner,
  `WindowPinManager`, sebangun dengan `caption_pin.cpp` Windows, Dart tidak mengelola statusnya) : 
  Saat window tertutup,  AppKit akan throttle rendering menyebabkan frame beku dan audio berhenti,  set always-on top untuk terus memutar.
  Native sendiri mendengar `didExitFullScreenNotification` untuk mengembalikan floating level (fullscreen native
  Jika space independen, akan dihapus); saat keluar dari halaman playback, Dart mengirim via channel `apexduanju/window_pin`
  `unpin` reset, hindari jendela melayang permanen. Tidak persisten, konsisten dengan Windows.
- Cabang platform jalur pembaruan diseragamkan lewat `UpdateTarget` (android / windows / macos / linux / ios),
  Nama aset `ApexDrama-<versi>-macos-universal.zip`. macOS hanya untuk web download, 
  `UpdatePrompt` menyembunyikan tombol 'unduh langsung'; iOS juga tidak mendukung unduh langsung dalam aplikasi (IPA tidak ditandatangani tidak dapat diinstal) , 
  tapi terdeteksi SideStore / AltStore ada tombol tambahan "Pasang dengan SideStore" untuk link instalasi langsung.
  Android memilih paket berdasarkan ABI perangkat (32-bit device hanya dapat paket armeabi).
- `MACOSX_DEPLOYMENT_TARGET = 13.0` ditentukan oleh versi runtime minimum Go 1.27, jangan diturunkan.

### Pemutar (player)

`lib/screens/player_screen.dart` (sekitar 2.7k baris) memikul UI; keputusan render yang terkait platform dipusatkan di
`lib/player/video_output.dart`, sebelum mengubah wajib membaca komentar file itu:

- Android pakai `vo=mediacodec_embed` + `hwdec=mediacodec` (di emulator, gagal buat GL context akan layar hitam total) ; 
- Desktop wajib memakai `texture` (pipeline tekstur `vo=libmpv` default media_kit) — di desktop menyetel eksplisit `vo=gpu` akan memunculkan
  Jendela native mpv yang independen, video tidak masuk ke Flutter widget;
- Menarik stream wajib membawa `kCdnUserAgent` (UA client resmi), kalau tidak CDN menolak / memutus.

### Screen casting (DLNA)

Android / Windows / macOS menampilkan pintu masuk default (tombol cast di bar atas `player_screen`); iOS oleh halaman setelan
Dikontrol toggle "Screen cast ke TV (eksperimen)" (`app_state/cast_prefs.dart`). Protokolnya DLNA AVTransport,
Implementasi murni Dart, tanpa dependensi pihak ketiga, kode di `lib/services/dlna/`:

- Menemukan `dlna_discovery.dart` (SSDP M-SEARCH, kirim paket per interface, empat jenis search target); parsing deskripsi
  `dlna_description.dart`; SOAP kontrol `dlna_control.dart` (abstraksi menjadi `CastTransport`, memudahkan pengujian dengan objek palsu) ; 
  Sesi `cast_controller.dart` (polling, autoplay, setelah memulai mainkan `PLAYING` lalu Seek) ; halaman pemutaran terintegrasi di
  `screens/player_cast_part.dart` (bagian dari `player_screen.dart`).
- **TV tidak bisa memutar alamat langsung**: CDN hanya mengenali UA resmi, dan episode adalah MP4 terenkripsi `cenc-aes-ctr`. Saat screen casting, jalankan
  `CastProxyServer` (`cast_proxy.dart` + `cast_proxy_cenc.dart`) , TV dari
  `http://<IP LAN>:<port>/cast/<token>.mp4` ambil stream, sumber lokal berdasarkan Range, dekripsi dan teruskan secara bersamaan.
- **Pemecahan enkripsi tidak bergantung pada FFmpeg, juga tidak mengubah Go SDK**: `cenc/` sendiri mengurai `moov` (`cenc_layout.dart`) , 
  Ganti `encv`/`enca` kembali ke encoding label asli, `sinf`/`senc`/`saiz`/`saio` diubah menjadi `free` dengan panjang sama,
  Kemudian lakukan AES-128-CTR untuk setiap sampel (`aes_ctr.dart`, Dart murni) . Panjang file dan offset tetap, TV dibaca sebagai MP4 biasa.
  Saat mengubah playback chain, jangan lewati cache parsing dari `SdkPlaybackRepository`—ganti episode casting juga mengikuti aturan ini.
  `resolveForPlayback`, episode saat ini langsung gunakan ulang `_bundle`.
- Hanya mendukung MP4 file tunggal: `bytevc2`, DASH tersegmentasi (trek audio terpisah), HLS (plaintext dan terenkripsi) semuanya
  `pickCastStream` dikecualikan — proxy lokal hanya teruskan satu stream byte, tidak menulis ulang daftar putar juga tidak memproksi segmen.
  Plaintext diutamakan dari yang terenkripsi, H.264 diutamakan dari encoding lain di kualitas sama (TV tua biasanya hanya mendekode H.264).
- `CastController.stop()` langsung membatalkan start dan polling yang sedang berjalan begitu masuk, dan selama pernah mengirim alamat ke perangkat akan mengirim Stop
  (termasuk beberapa detik masih menyambung); retry wajib `fresh: true` untuk ambil alamat ulang. Sebelum mengubah bagian ini baca dulu
  `cast_controller.dart` komentar untuk `stop` / `playEpisode`.
- Setelah setiap `await` pada polling dan start, wajib memvalidasi "sesi masih milikku" (`_current` / `_stale`): timer batal
  Tidak dapat mencegah putaran di mana perangsa menunggu respon. Sumber `CastProxyServer.start` ditempatkan di variabel lokal, setiap langkah dicek
  `_session`, sesi lama hanya dapat menutup apa yang dibukanya sendiri.
- Selama screen casting pemutar lokal hanya dipause: `_togglePlay` / `_playNext` / `_playPrevious` / `_seekBy` /
  `_seekToFraction` harus menempatkan sesi casting di urutan pertama (jika tidak, suara lokal dan TV muncul bersamaan, atau pramuat episode berikutnya
  Fast path melewati casting). Saat menambahkan local playback entry point, ikuti prosedur ini.
- Screen casting pertama kali di Windows akan memunculkan dialog otorisasi firewall sistem (mesin lokal harus listen port LAN); saat pengguna menekan "Batal" akibatnya
  TV terus loading. Android hanya memerlukan izin `INTERNET`: respons SSDP adalah unicast, tidak perlu multicast lock.
- Alamat keluar mesin lokal ditanyakan ke tabel routing dengan "mengirim paket UDP ke arah TV" (`resolveLanHost`), jangan menebak menurut nama interface:
  Multi NIC (VPN / VMware / kabel + nirkabel) memilih subnet yang salah.
- HTTP LAN (dokumen deskripsi, SOAP) wajib lewat client koneksi langsung di `lan_http.dart` (`findProxy` tetap
  `DIRECT`) : Mesin dijalankan dengan perangkat lunak proxy, klien secara default akan menyerahkan permintaan ke proxy, mendapatkan 502 / timeout, seperti
  "TV tidak terhubung". Klien CDN sumber tidak terbatas oleh ini.
- iOS 14+ mengirim multicast SSDP butuh otorisasi multicast yang disetujui Apple, paket self-signed tidak bisa membawanya: iOS tidak mencari otomatis, hanya bisa
  "Tambahkan TV secara manual" (`dlna_manual.dart` coba satu per satu path deskripsi publik merek) , perangkat yang ditambahkan manual
  Simpan SharedPreferences. Sa casting, App berfungsi sebagai proxy dekripsi; berpindah ke background / layar kunci memutus stream.
- Keluar halaman putar, ganti episode / ganti kualitas lokal keduanya menghentikan screen casting dulu; mengakhiri casting menyambungkan kembali nomor episode dan progres yang berhenti di TV ke pemutaran lokal.
- `player.open()` tidak menunggu stream selesai dimuat, `seek` yang mengejutkan langsung setelahnya bisa terbuang: saat butuh "mulai stream lalu lompat ke posisi tertentu" tunggu dulu
  `_durationWhenLoaded` (perubahan resolusi, rebuild soft-decode, kembali dari casting) , jangan langsung `open` lalu `seek`.
- Uji bersama di komputer (tanpa TV): `dart run tool/dlna_receiver.dart` akan menjawab sebagai MediaRenderer
  SSDP dan SOAP, dan saat Play ambil 256KB awal video untuk cek 'tanpa enkripsi'; saat multi NIC di mesin lokal, ia per-NIC
  joinMulticast, jika tidak tidak akan menerima M-SEARCH yang dikirim oleh ponsel.

### UI & Tema

- Warna selalu lewat token semantik di `lib/theme/app_colors.dart` (`ThemeExtension`), pakai
  `context.colors` / `context.isDark` untuk nilai, **jangan menulis warna secara hardcoded**.
- `screens/app_shell.dart` adalah shell: lebar ≥ 720 memakai navigasi samping, jika tidak navigasi bawah; `IndexedStack` menjaga lima tab utama tetap hidup.
- Teks UI Mandarin, identifier Inggris; platform dalam teks dan komentar disebut "buah" secara seragam, tidak menyebut langsung.
- Unduhan (`services/download/`, `providers/download_providers.dart`) sudah terhubung kemampuan nyata, halaman membership masih shell UI /
  Mock display. Hasil akhir berada di `<root>/ApexDrama/downloads/<seriesId>/<episodeId>.mp4`, kedua ID berasal dari
  remote interface,  sebelum ke disk harus lewat `DownloadIds.isSafeId` (hanya huruf, angka dan `_` `-`) ,  jangan lewati saat rewrite path.

## Pembaruan & Rilis (Ringkasan, lihat AGENTS.md untuk detail)

- Pembaruan dalam aplikasi membaca `api.github.com/repos/Sxuan-Coder/open-apex-drama/releases/latest` lebih dulu; bila gagal
  (403/jaringan) membaca mirror lokal `updates.json` (xget → jsDelivr → raw), lalu menurut penamaan rilis
  Gabungkan asset URL (`services/update_manifest.dart`). Setelah start, lakukan speed test untuk tiga mirror download di background
  (probe 512KB, hasil di-cache 6 jam), unduhan dicoba menurut urutan hasil pengukuran dari yang tercepat; default gh-proxy →
  xget → ghfast.top → tautan resmi. ID repositori juga dihardcode dalam
  `app_state/project_info.dart`, ubah repo memerlukan sinkronisasi di dua tempat.
- `update_service` menyaring aset Release menurut nama file: `ApexDrama-v<ver>-arm64-v8a.apk`,
  `-armeabi-v7a.apk`, `ApexDrama-<ver>-windows-x64-setup.exe`, `-windows-x64.zip`. Penamaan tidak sesuai akan fallback ke Halaman Release.
- Mirror perantara hanya meneruskan byte dan tidak dipercaya (`services/update_integrity.dart`): `downloadUrl` hanya menerima
  `https://github.com/<repo ini>/releases/…` unduh path versi ini, nilai `downloads` di daftar juga harus
  Whitelist; setelah kandidat selesai diunduh, hitung SHA-256 dulu,  jika ada `digest` dari aset GitHub API,  gunakannya untuk verifikasi,  jika tidak,  minta dua `ref` independen
  sumber dari operasi harus sama dengan byte,  baru rename ke disk (`update_download_race.dart`) ;  sebelum dibuka oleh system,  nama file masih
  Harus menggunakan nama konvensi platform. Saat mengubah update chain, jangan lewati `IntegrityGate`, `launchUrl` hanya menerima http/https.
- Nomor versi hanya mengenali tag: `buildNumber = major*100 + minor*10 + patch`, patch satu digit;
  Rilis gunakan `tool/bump_version.ps1`, jangan diubah manual.
- Sebelum rilis wajib melengkapi entri versi tersebut di `updates.json` (`notes` berformat Markdown), bila hilang script rilis langsung gagal.
- Setiap blok fitur di `notes` harus menyebut kontributor dengan @ di akhir baris judulnya, misal `**Pemuatan sampul kini lebih cepat** @xxx`,
  Hanya @ kontributor eksternal yang memiliki merge kode untuk fitur ini di versi ini (nama pengguna GitHub) , maintainer tidak dihitung.
  Blok avatar 'Kontributor' di README diperbarui otomatis oleh `.github/workflows/contributors.yml` saat rilis baru,
  Jangan diubah manual; @ di catatan rilisan adalah item yang ditulis manual, keduanya tidak saling menggantikan.
- `--split-per-abi` membuat versionCode mendapat offset ABI (arm64 → +2000), itu normal, jangan ubah ke paket universal demi menyamakan angka.
- Paket rilis wajib memakai release keystore tetap (`android/key.properties`, disimpan di luar repo); sama sekali tidak boleh rilis dengan tanda tangan debug.
  Gagal upgrade periksa konsistensi tanda tangan dulu, lihat versionCode.
- Jangan berikan paket dengan `USE_MOCK=true` untuk acceptance pengguna.

## Tes

Test semuanya di `test/`, tanpa framework mock, mengandalkan stub / implementasi memori buatan sendiri:

- Widget test memakai `ProviderScope(overrides: [...])` untuk meng-inject repository Mock (`mock_repositories.dart`),
  dan `SharedPreferences.setMockInitialValues({})`.
- `test/ui_layout_check_test.dart` adalah test regresi layout skala besar, mem-pump semua halaman utama satu per satu;
  Setelah mengubah shared widget atau tema, jalankan ini.
- Test yang menyentuh pemutar / platform perlu memperhatikan bahwa `defaultTargetPlatform` di widget test default-nya Android.
