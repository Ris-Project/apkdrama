# Panduan kontribusi

Terima kasih sudah mau berkontribusi untuk ApexDrama! File ini adalah satu-satunya sumber detail aturan kontribusi: lingkungan pengembangan, menjalankan lokal,
Aturan branch dan commit, syarat PR dan kesepakatan kode semuanya mengacu di sini. Beranda README hanya menyisakan ringkasan dan menautkan ke file ini,
Tolong jangan memelihara rincian di dua tempat secara bersamaan. Aturan lengkap build, tanda tangan, packaging dan versi lihat [docs/build.md](docs/build.md).

## Memulai Cepat

Kontribusi bentuk apa pun diterima: perbaiki bug, tambah fitur, perbaiki dokumentasi, tambah test. Sebelum mulai tolong buka satu Issue dulu
Jelaskan apa yang ingin kamu lakukan, menghindari kerja dua kali dengan orang lain.

### Lingkungan pengembangan

| Proyek | Persyaratan |
|---|---|
| Flutter | versi stabil, Dart SDK `^3.13.7` (mengacu `pubspec.yaml`), CI memakai 3.47.9 |
| Android | Android SDK dan toolchain build, JDK 17; `flutter doctor` semua hijau cukup |
| Windows | Visual Studio 2022, centang workload "Desktop development with C++" |
| iOS / macOS | Mac + Xcode lengkap + CocoaPods; build static library SDK macOS juga butuh Go |
| Linux | toolchain desktop Flutter Linux, dev library GTK 3, libmpv, serta Go (saat build meng-compile bridge native SDK) |
| Git | dependensi ada SDK berbentuk repo git, harus bisa mengakses GitHub |

Setelah Flutter terinstal, verifikasi dulu lingkungannya:

```bash
flutter doctor
```

### Menjalankan lokal

```bash
git clone https://github.com/Sxuan-Coder/open-apex-drama.git
cd open-apex-drama
flutter pub get          # menarik dependensi (termasuk SDK git dependency dan native library pra-compile)
flutter run              # menjalankan debug, bila ada banyak perangkat akan diminta memilih
flutter run -d windows   # hanya menjalankan versi desktop Windows
flutter run -d linux     # hanya menjalankan versi desktop Linux (butuh GTK 3 / libmpv / Go)
flutter run --dart-define=USE_MOCK=true   # start dengan data palsu bawaan, tidak menyambung API nyata
```

SDK ditarik otomatis sebagai dependensi git, tanpa langkah ekstra; detail build dan tanda tangan lihat [docs/build.md](docs/build.md).

## Wajib Lulus Sebelum Submit PR

```bash
flutter analyze          # pemeriksaan statis, wajib nol issue
flutter test             # seluruh unit / widget test
```

Di PR tolong tulis jelas verifikasi yang benar-benar kamu jalankan: perintah, hasil, dan bagian yang belum terverifikasi. Baru menjalankan satu saja dari
Tolong jelaskan di deskripsi PR, jangan default menulis "sudah diverifikasi".

## Branch dan Konvensi Commit

- Tarik branch fitur dari `master` terbaru, jangan commit langsung di `master`. Beri prefix menurut jenis perubahan:
  `feat/` (fitur baru), `fix/` (perbaikan bug), `docs/` (dokumentasi), `refactor/` (refaktorisasi),
  `test/` (tes), `chore/` (tambahan).
- Fitur besar harus diselesaikan dalam satu branch terpisah, jangan lama-lama memparalelkan beberapa branch fitur mengubah file yang sama;
  Setelah merge, sinkronkan lokal `master` dengan remote dulu, baru buka branch atau requirement berikutnya.
- Commit gunakan format semantik `<type>(scope): <ringkasan>`, contoh `feat(player): dukukan tekan lama untuk kecepatan putar sementara`; 
  Ringkasan dalam bahasa Mandarin, dimulai dengan kata kerja, satu commit hanya satu hal.
- Satu PR fokus satu hal, granularitas seringkat mungkin; fitur besar silakan dipecah jadi beberapa PR kecil yang bisa digabung independen,
  Perubahan besar dibuka dengan Issue untuk diskusi.

## Proses Kontribusi & Persyaratan Merge

1. **Fork** repo ini, lalu clone ke lokal.
2. **Buat branch baru**: tarik dari `master` terbaru dan beri nama menurut bagian di atas.
3. **Commit**: tulis commit dengan format semantik di bagian atas.
4. **Buka PR**: target merge `master`. Kalau PR ini menutup suatu Issue, tulis di deskripsi
   `Closes #nomor`, Issue tidak akan otomatis ditutup setelah merge, papan kerja akan menjadi tidak akurat.
5. **Tunggu CI**: setelah `flutter analyze` dan `flutter test` semua hijau, maintainer yang merge.

Gerbang keras level repo (konsisten dengan [AGENTS.md](AGENTS.md)):

- Perubahan tunggal (total baris tambah + hapus pada `git diff --stat`) **lebih dari 400 baris wajib lewat PR**,
  tidak bisa push langsung ke `master`.
- Merge memakai **merge commit, bukan squash**, demi mempertahankan riwayat branch.

## Format Deskripsi PR

Deskripsi PR tetap terbagi tiga blok, **boleh melampirkan gambar atau GIF sebagai bantuan** (perubahan UI disarankan menyertakan screenshot sebelum-sesudah).

```markdown
## Why to do

Mengapa perubahan ini dilakukan? Jelaskan latar belakang dan masalah yang mau diselesaikan, misalnya:
- Umpan balik pengguna: saat mode lanskap sering salah sentuh
- Issue #123: panel pemilihan episode tidak bisa diklik

## How to do

Bagaimana melakukannya? Jelaskan ide implementasi dan bagian mana yang diubah, misalnya:
- Menambah status lock lapisan kontrol, setelah terkunci gestur diblokir
- File yang berubah: `lib/screens/player_screen.dart`, `lib/widgets/...`

## How to test

Bagaimana memverifikasinya? Tulis jelas perintah dan hasil yang benar-benar dijalankan, bagian yang belum terverifikasi juga dijelaskan, misalnya:
- `flutter analyze` nol issue
- `flutter test` lulus semua
- Pengujian di Android emulator: setelah kunci, gesture tidak merespons (lihat gambar di bawah) 
- Teruji di simulator iOS: pemutar dan pemakaian dasar normal
```

## Konvensi Kode

- Dalam teks dan komentar, platform selalu disebut "buah", tidak menyebut langsung; istilah SDK memakai "SDK sisi perangkat", "SDK sisi buah"
- Teks UI bahasa Mandarin, identifier kode bahasa Inggris
- Warna tema memakai token semantik dari `lib/theme/app_colors.dart` (ThemeExtension),
  Ambil nilai dari `context.colors`,  jangan hardcode color
- Layer UI jangan langsung mengakses SDK lapisan bawah, akses data diseragamkan lewat repository layer
- Saat menambah perubahan perilaku yang terlihat pengguna, tolong tambahkan atau perbarui test yang sesuai bersamaan
- Tidak memasukkan materi tanda tangan apa pun (keystore / key.properties / kata sandi), kunci, path absolut mesin —
  `.gitignore` akan memblokir `*.jks` / `*.keystore` / `key.properties`, tidak diizinkan di PR


## Versi SDK

SDK (`openhongguo`) adalah dependensi git, menunjuk fork maintainer, `ref` dikunci ke commit.
Kontributor **tidak perlu** dan tidak seharusnya mengubah `ref` dependensi ini; kalau PR bergantung kemampuan baru SDK,
Tolong jelaskan di deskripsi PR, maintainer akan menyinkronkan fork lalu memperbarui.

## Rilis

Rilis dieksekusi maintainer: setelah push tag `v*.*.*` CI otomatis membangun paket instalasi tiap platform dan merilis ke repo ini
Release, kontributor tak perlu peduli. Aturan nomor versi lihat [docs/build.md](docs/build.md).

## Protokol

Meng-commit berarti kamu setuju meng-licensikan kontribusimu dengan [AGPL-3.0](LICENSE).
