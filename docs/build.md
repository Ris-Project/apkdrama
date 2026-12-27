# Panduan build

## Persyaratan Lingkungan

| Platform | Persyaratan |
|---|---|
| Umum | Flutter versi stabil (`sdk: ^3.13.7`, disarankan mengikuti ritme rilis Flutter upstream) |
| Android | Android SDK + toolchain build (`flutter doctor` semua hijau cukup), menjalankan butuh Android 7.0+ |
| Windows | workload Visual Studio 2022 "Desktop development with C++", menjalankan butuh Win10/11 x64 |
| Packaging Windows | opsional Inno Setup 6 (script mencari ISCC otomatis di path instalasi standar dan `../.tooling/InnoSetup6/`, tidak ketemu hanya menghasilkan zip tanpa setup.exe) |
| macOS | Xcode lengkap (command line tools saja tidak cukup, `flutter build macos` langsung melaporkan `Xcode not installed`) + Go 1.22+, menjalankan butuh macOS 13.0+ |
| Linux (eksperimen) | toolchain desktop Flutter Linux, GTK 3, libmpv, serta Go 1.22+ (saat build meng-compile bridge native SDK) |

Konfigurasi build sudah terhubung mirror lokal (Gradle sumber Tencent + Alibaba maven), lihat `android/build.gradle.kts` dan `android/settings.gradle.kts`.

## Perintah Umum

```bash
flutter pub get                       # menarik dependensi
flutter run                           # menjalankan debug
flutter analyze                       # pemeriksaan statis
flutter test                          # unit test
flutter build apk --release --split-per-abi  # Android: bagi paket menurut ABI
flutter build windows --release       # produk Windows (seluruh direktori)
powershell -ExecutionPolicy Bypass -File tool\package_windows.ps1
                                      # Windows packaging: portable zip + Inno Setup installer (hasil di dist/)
./tool/build_macos_sdk.sh             # macOS: Go SDK → static library universal (macos/Frameworks/)
./tool/package_macos.sh               # packaging macOS: compile SDK + build + tanda tangan ad-hoc + zip (hasil di dist/)
```

## Pengembangan desktop Linux

Di Ubuntu 24.04 atau Debian 12 instal dependensi build dan runtime library pemutaran (Go sudah di PATH, atau pakai `GO=/path/to/go`):

```bash
sudo apt-get install clang cmake ninja-build pkg-config libgtk-3-dev libstdc++-12-dev libmpv-dev libepoxy-dev
flutter pub get
flutter run -d linux
flutter build linux --release
```

Executable dan resource runtime berada di `build/linux/<arsitektur>/release/bundle/`. Linux seperti platform lain memakai SDK
Langsung: implementasi `linux/` milik plugin `openhongguo` saat build memakai Go meng-compile core SDK menjadi
`libopenhongguo.so`, lalu ikut disalin plugin ke bundle (direktori sumber hanya-baca, hasil compile jatuh di CMake binary dir).
Build pertama memakan satu-dua menit ekstra meng-compile core Go; `--dart-define=USE_MOCK=true` tetap bisa memulai versi data demo murni,
`--dart-define=LINUX_SDK_BRIDGE=false` untuk trimmed build tanpa bridge native.

Rilis dibangun CI di `ubuntu-24.04`, mengemas `build/linux/x64/release/bundle/` menjadi
`ApexDrama-<versi>-linux-x64.tar.gz` (ekstrak menghasilkan `bundle/`); paket tidak berisi libmpv, menjalankan butuh instalasi sistem,
glibc butuh 2.39 ke atas.

Riwayat tontonan dan koleksi versi eksperimen Linux disimpan di mesin, sinkronisasi cloud WebDAV menampilkan "Segera hadir".

Pembaruan dalam aplikasi sudah terhubung di Linux: `update_service` memilih `ApexDrama-<versi>-linux-x64.tar.gz`,
Setelah unduhan selesai `data/update.sh` yang dibundel (`linux/runner/update.sh`, dipasang CMake ke `bundle/data/`)
menunggu aplikasi keluar, rename kedua mengganti direktori instalasi dan membuka ulang. Ekstrak manual dan jalankan pun
`tool/install.sh` menginstal ke `~/.local/opt/apexduanju` kedua cara instalasi berlaku.

Saat sampul HEIC engine Linux tidak bisa mendekode (`Invalid image data`), seperti Windows dibungkus oleh
`linux/heic_so/` (libheif + libde265 + shim) dekode fallback dalam aplikasi; perintah build dan verifikasi produk lihat
`tool/build_heic_dlls.md`. Tiga `.so` dipasang ke `bundle/lib/` oleh `linux/CMakeLists.txt`, sisi Dart menurut
Dimuat dari direktori saudara `lib/` milik `Platform.resolvedExecutable`.

Di sesi OpenGL software seperti VNC, menyetel eksplisit `LIBGL_ALWAYS_SOFTWARE=1` membuat launcher memakai render Skia. Debian 12 + TigerVNC sudah terverifikasi frame video menyegarkan normal di konfigurasi ini.

```bash
LIBGL_ALWAYS_SOFTWARE=1 flutter run -d linux

# Memulai dari bundle yang dibangun (contoh untuk x64)
cd build/linux/x64/release/bundle
LIBGL_ALWAYS_SOFTWARE=1 ./apexduanju
```

## Nomor Versi

```
pubspec.yaml: version: <major>.<minor>.<patch>+<buildNumber>
buildNumber = major*100 + minor*10 + patch      # 1.4.0 -> 140
```

- patch dipatok satu digit (0-9), penuh 9 otomatis membawa ke minor (`1.1.9 -> 1.2.0`)
- Naikkan lewat script, jangan edit manual:

```bash
powershell -ExecutionPolicy Bypass -File tool\bump_version.ps1          # patch+1
powershell -ExecutionPolicy Bypass -File tool\bump_version.ps1 -Version 1.2.0
```

## Signature Android (opsional)

Build release lokal default memakai tanda tangan debug, bisa langsung diinstal untuk test. Kalau butuh tanda tangan resmi:

1. Buat keystore milikmu sendiri (**jangan commit ke repo**, `.gitignore` sudah memblokir `*.jks` / `*.keystore` / `key.properties`):

   ```bash
   keytool -genkey -v -keystore <signature Anda>.jks -keyalg RSA -keysize 2048 -validity 36500 -alias <alias>
   ```

2. Buat `key.properties` di bawah `android/` (path mengandung karakter Tionghoa sudah dibaca Gradle sebagai UTF-8):

   ```properties
   storeFile=<absolute path keystore>
   storePassword=<password store>
   keyAlias=<alias>
   keyPassword=<password key>
   ```

   Jika file ini ada, build release otomatis beralih ke penandatanganan resmi; dihapus akan kembali ke debug.

3. Verifikasi tanda tangan:

   ```bash
   apksigner verify --print-certs build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
   ```

## Konvensi Penamaan Hasil Build

`update_service` menyaring aset Release menurut nama file (cek pembaruan dalam aplikasi), penamaan wajib memuat:

| Platform | Nama file |
|---|---|
| Android arm64 | `ApexDrama-v<versi>-arm64-v8a.apk` |
| Android armv7 | `ApexDrama-v<versi>-armeabi-v7a.apk` |
| Installer Windows | `ApexDrama-<versi>-windows-x64-setup.exe` |
| Versi portable Windows | `ApexDrama-<versi>-windows-x64.zip` |
| Paket universal macOS | `ApexDrama-<versi>-macos-universal.zip` |

APK membawa prefix `v`, paket Windows dan macOS tidak.

## Distribusi macOS

memilih distribusi gratis: `tool/package_macos.sh` hanya melakukan **tanda tangan ad-hoc** (`codesign -s -`),
Tidak punya sertifikat Developer ID, juga tidak melakukan notarisasi Apple. Konsekuensi dan penanganannya:

- Saat pertama dibuka pengguna pasti dihentikan Gatekeeper ("tidak bisa memverifikasi developer" atau "rusak").
  Catatan rilis dan petunjuk pemakaian di dalam zip juga menjelaskan perintah ini, tinggal hapus penanda karantina:

  ```bash
  xattr -dr com.apple.quarantine /Applications/ApexDrama.app
  ```

- Mulai macOS 15 klik kanan "Buka" di Finder tidak lagi bisa mengakali, perintah di atas atau
  "Pengaturan Sistem → Privasi & Keamanan → Tetap Buka" adalah satu-satunya dua cara.

- Pembaruan dalam aplikasi di macOS hanya menyediakan "unduh lewat web": paket berbentuk zip, mengganti `.app` yang sedang berjalan
  Harus menghentikan dirinya dulu lalu menjalankan proses pembantu, tidak sepadan. `UpdatePrompt` memakai `Platform.isMacOS`
  Sembunyikan tombol 'direct download',  `update_service` pilih zip berdasarkan `macos` di nama aset.

## Cara Mengakses SDK macOS

`flutter.plugin.platforms` milik paket Flutter fork SDK hanya android / ios /
windows, tidak ada macos, jadi **macOS tidak lewat plugin**, diganti Runner sendiri mengimplementasikan nama sama
MethodChannel：

```
Dart (package:openhongguo)
  └─ MethodChannel 'dev.openhongguo/flutter'
       └─ macos/Runner/OpenhongguoPlugin.swift   ← Implementasi di dalam Runner
            └─ libopenhongguo.a（Go c-archive，universal）
```

- `tool/build_macos_sdk.sh` memakai `bindings/windowspoc/main.go` milik SDK (Go murni +
  Standard library cgo, mengeksport 5 fungsi `OHG*`)  untuk `darwin/amd64` dan `darwin/arm64`, 
  `lipo` gabungkan `macos/Frameworks/libopenhongguo.a`. Dengan Windows
  `openhongguo.dll` adalah sumber yang sama, jangan ubah SDK.
- Sisi Swift memakai `macos/Runner/OpenhongguoBridge.h` sebagai bridging header,
  `OHGCall` dimasukkan ke dalam antrian konkuren (panggilan sinkron dapat memblokir hingga 5 menik) , kemudian kembali ke utama.
- **Minimum macOS versi untuk Go 1.27 adalah 13.0** (ditetapkan di `cmd/link`) , sehingga
  `MACOSX_DEPLOYMENT_TARGET` dinaikkan ke 13.0; `media_kit_libs_macos_video`
  butuh 12.0,  ambil yang lebih tinggi.
- Sandbox dimatikan (`app-sandbox = false` di `Release.entitlements`): di bawah sandbox menulis
  `~/Downloads`, menggunakan `Process` untuk membuka program sistem akan diblokir, dan proyek ini tidak akan diunggah ke to aplikasi
  Mac App Store. Seiring dengan itu ditambahkan `com.apple.security.network.client`——Flutter
  Konfigurasi Release template macOS secara default tidak memiliki ini, jika terlewatkan akan membuat setiap permintaan pada paket release
  semua gagal.

Static library sekitar 18 MB, `.gitignore` sudah mengecualikan `macos/Frameworks/`, dikompilasi saat build.

## Build Lokal macOS (Pengembangan / Paket Uji)

Di Mac menarik branch apa pun lalu menghasilkan `.app` yang langsung bisa dijalankan, alur lengkap:

```bash
git fetch origin && git checkout <branch>
./tool/build_macos_sdk.sh     # hasil macos/Frameworks/libopenhongguo.a, tidak masuk repo
flutter pub get
flutter build macos --release
# Produk: build/macos/Build/Products/Release/apexduanju.app
```

Untuk menghasilkan zip distribusi jalankan `./tool/package_macos.sh` (lihat "Distribusi macOS" di atas).

### Daftar jebakan (sesuai urutan pernah terkena)

1. **Static library wajib dikompilasi saat itu juga, dan ref tidak boleh drift**. `libopenhongguo.a` tidak masuk repo,
   Melewati `build_macos_sdk.sh` dan langsung `flutter build macos` akan menyebabkan Xcode linker
   gagal di tahap tersebut. Versi inti SDK ditentukan oleh dependency openhongguo di `pubspec.yaml`
   `ref` menentukan, nilai default skrip pernah tertinggal 6 commit dari ref tersebut (pada era v1.9.x lokal dan
   semua paket macOS CI secara diam-diam menggunakan core lama). Sekarang saat skrip dijalankan secara otomatis dari
   `pubspec.yaml` membaca ref, tidak perlu diteruskan secara manual; masih bisa
   `OHG_REF=<commit> ./tool/build_macos_sdk.sh` untuk menimpa.

2. **Git override global membuat macOS mengompilasi plugin stub kosong**. Jika mesin
   `git config --global` yang dikonfigurasi `url.<...>.insteadOf` untuk openhongguo
   redirect ke tempat lain, `flutter pub get` akan mengambil dependency sesuai override, Flutter akan
   SPM build, `OpenhongguoPlugin.swift` di dalam Runner diganti dengan stub kosong,
   Manifestasinya adalah **layar hitam saat startup / tidak ada respons saat memutar** (akar masalah insiden v1.9.0 online).
   Periksa dan bersihkan sebelum build:

   ```bash
   git config --global --get-regexp 'url\..*\.insteadof'
   ```

3. **`MACOSX_DEPLOYMENT_TARGET` jangan di bawah 13.0**: runtime Go 1.27
   Di `cmd/link` ditetapkan minimal 13.0, menurunkan versi akan menyebabkan error di tahap linking (lihat di atas).

4. **Mesin build butuh Go 1.22+ dan Xcode command line tools** (clang, lipo), tanpa itu
   `build_macos_sdk.sh` akan keluar dan memberi petunjuk di langkah pertama.

### Cek mandiri cepat

Setelah build verifikasi dua hal dulu, menghindari test tidak berguna "paket terbuka tapi pemutaran tak merespons":

```bash
# Library statis benar-benar di-link (kalau stub kosong di sini nggak ada simbol OHG)
nm build/macos/Build/Products/Release/apexduanju.app/Contents/MacOS/apexduanju | grep OHGCall
# Jalan nggak crash, log nggak ada MissingPluginException
open build/macos/Build/Products/Release/apexduanju.app
```


## Penjelasan SDK

Proyek mereferensikan SDK tidak resmi drama pendek platform buah lewat **git dependency** (Apache-2.0), menunjuk fork yang dipelihara sendiri
[Sxuan-Coder/openhongguo](https://github.com/Sxuan-Coder/openhongguo) (`ref` dikunci ke commit),
Proyek upstream lihat terima kasih README:

- Android / iOS: library native pra-kompilasi (core.jar / libgojni.so / xcframework) didistribusikan bersama git dependency, 
  `pub get` kemudian bisa dibangun dan dijalankan, termasuk perbaikan protokol pemutaran terbaru
- Windows: fork berisi jembatan DLL cgo dan openhongguo.dll yang sudah dikompilasi, build dari sumber bisa dipakai penuh;
  Petunjuk build untuk bridging ada di fork repository `bindings/flutter/windows/BUILD_DLL.md`
- Linux: fork berisi implementasi plugin `bindings/flutter/linux` (jembatan C++ MethodChannel), saat build memakai
  Go 1.22+ mengompilasi inti SDK menjadi `libopenhongguo.so`, hanya mendukung x86_64 (divalidasi saat build)
- macOS: tidak lewat plugin, Runner sendiri mengimplementasikan kanal dengan nama sama (lihat "cara integrasi SDK di macOS" di atas)
- Upgrade SDK: setelah menyinkronkan kode upstream terbaru ke fork (atau menggabungkan PR upstream yang dibutuhkan), perbarui manual `ref` dependensi tersebut di `pubspec.yaml`
- **Rebuild library native Android harus pakai Go 1.26.3 atau lebih tinggi**: Go 1.26.0/1.26.1 di 32-bit
  Pada Android 8.0–10 (API 26–29) akan memanggil `futex_time64` yang diblokir seccomp, proses menerima
  SIGSYS langsung crash ([golang/go#77621](https://github.com/golang/go/issues/77621)).
  Upstream v0.4.0 `natives.tgz` masih build Go 1.26.0, langsung menggunakannya akan mereproduksi masalah ini; setelah dibangun ulang
  Di fork, commit dan update `ref` (lihat [issue #15](https://github.com/Sxuan-Coder/open-apex-drama/issues/15))
