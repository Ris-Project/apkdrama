# AGENTS.md

File ini adalah kesepakatan kolaborasi dan rilis repo ini, agent otomatis mana pun wajib membaca dulu sebelum mulai.

## Lokasi Repositori (Krusial)

`Sxuan-Coder/open-apex-drama` adalah **satu-satunya repo utama**: kode, dokumentasi, tag, CI dan Release semuanya selesai di sini.

- Pembaruan dalam aplikasi membaca `api.github.com/repos/Sxuan-Coder/open-apex-drama/releases/latest`
  (lihat `lib/services/update_service.dart`), **rilis wajib dilakukan di Release repo ini**.
- Repo privat lama sudah diarsipkan, tidak lagi menerima kode, dan jangan lagi mengirim Release ke sana — salah kirim repo berarti pengguna tidak menerima pembaruan.

## Aturan Nomor Versi

```
pubspec.yaml: version: <major>.<minor>.<patch>+<buildNumber>
buildNumber = major*100 + minor*10 + patch      # 1.1.2 -> 112
```

- patch dipatok satu digit (0-9), penuh 9 otomatis membawa ke minor: `1.1.9 -> 1.2.0`
- Naikkan dengan `tool/bump_version.ps1`, jangan edit manual:
  ```
  powershell -ExecutionPolicy Bypass -File tool\bump_version.ps1        # patch+1
  powershell -ExecutionPolicy Bypass -File tool\bump_version.ps1 -Version 1.2.0
  ```
- Script ini menolak patch dua digit (mencegah `1.2.10` bertabrakan dengan `1.3.0`)

### Catatan: packaging per-ABI menambah offset

`flutter build apk --split-per-abi` membuat versionCode aktual APK menjadi
`1000*ABI + kode dasar` (arm64 → 2112). Ini konvensi historis, fenomena normal.

**Jangan** mengubah rilis APK universal demi "versionCode kebetulan sama dengan angka versi":
versionCode paket universal 112 lebih rendah dari paket per-ABI yang terinstal 2000+/4000+, dinilai downgrade dan tidak bisa terinstal;
dan paket universalnya 117MB (memasukkan libmpv seluruh ABI).

## Judul Rilis dan Catatan Pembaruan

- Format judul Release tetap: `ApexDrama vx.y.z` (x.y.z diambil dari tag, tanpa `+build number`)
- Catatan pembaruan dikelola seragam di **`updates.json`** di root repo, diindeks menurut nomor versi, field `notes` berupa
  **String Markdown** (semua format seperti judul/daftar/tebal dirender apa adanya ke tubuh Release)

```json
{
  "1.1.2": {
    "date": "2026-11-10",
    "notes": "## Pembaruan ini\n\n**Perbaikan kontrol bar untuk ponsel**\n\n- Kecepatan putar/pilih episode/koleksi dipindah ke kanan"
  }
}
```

Sebelum rilis wajib melengkapi entri versi tersebut di `updates.json`, kalau tidak rilis otomatis langsung gagal
(script langsung `sys.exit` bila terdeteksi entri hilang).

**Ucapan terima kasih kontributor (wajib)**: pada setiap blok fitur di `notes`, sebut kontributor dengan @ di **akhir baris judul fitur tersebut**,
menempel langsung setelah nama fitur, bukan kalimat terpisah "Terima kasih...":

```markdown
## Pembaruan Terkini

**Pemuatan sampul kini lebih cepat** @ELDment

- Sampul yang pernah dilihat tersimpan di ponsel atau komputer; dibuka lagi dalam seminggu langsung dibaca lokal, tanpa unduh ulang
```

Hanya @ kontributor eksternal yang benar-benar punya kode ter-merge untuk fitur ini pada versi ini (username GitHub); milik maintainer sendiri
tidak dihitung; fitur tanpa kontributor eksternal tidak diberi @.

Terima kasih ditulis di isi Release (yaitu `notes`), ini **item tulisan manual**; blok avatar "Kontribusi Kode" README
Disegarkan otomatis oleh CI (lihat di bawah), keduanya tidak saling menggantikan.

## Konvensi Penamaan Hasil Build

| Platform | Nama file |
|---|---|
| Android arm64 | `ApexDrama-v<ver>-arm64-v8a.apk` |
| Android armv7 | `ApexDrama-v<ver>-armeabi-v7a.apk` |
| Installer Windows | `ApexDrama-<ver>-windows-x64-setup.exe` |
| Versi portable Windows | `ApexDrama-<ver>-windows-x64.zip` |
| iOS (tanpa tanda tangan) | `ApexDrama-<ver>_ios_unsigned.ipa` |
| Paket universal macOS | `ApexDrama-<ver>-macos-universal.zip` |
| Paket desktop Linux x64 | `ApexDrama-<ver>-linux-x64.tar.gz` |
| Script instalasi Linux | `ApexDrama-install.sh` |

APK membawa prefix `v`, paket Windows tidak. Penamaan wajib memuat `arm64-v8a` / `windows-x64` /
`linux-x64`, kalau tidak penyaringan aset `update_service.dart` tidak memilihnya (fallback ke halaman Release).

Paket iOS menghubungkan nomor versi dengan underscore, dan tanpa prefix `v`; paket ini **tidak ditandatangani**, perlu memakai
Instal self-signed lewat AltStore / SideStore / Sideloadly. Tanggal 2026-12-01 telah diverifikasi maintainer di Mac
Simulator iOS memverifikasi pemutar dan pemakaian dasar normal. Rilis berikutnya hanya menambahkan panduan instalasi self-signed, tidak lagi menambah permanen
Info "iOS belum diuji / belum diverifikasi / mungkin tidak bisa diputar"; verifikasi simulator tidak dilabeli verifikasi perangkat nyata.
macOS memakai paket Universal, mendukung Intel x86_64 dan Apple Silicon arm64, minimum macOS 13.0.
Paket Linux setelah ekstrak menghasilkan `bundle/`, sudah terhubung pembaruan dalam aplikasi: aset dipilih menurut `linux-x64.tar.gz`,
Setelah unduhan selesai `data/update.sh` yang dibundel menunggu proses ini keluar, mengganti direktori instalasi dan membuka ulang.
`ApexDrama-install.sh` adalah salinan rilis dari `tool/install.sh` (sekali klik instal ke
`~/.local/opt/apexduanju` dan menulis entri menu), upgrade juga menjalankan ulang skrip ini.

## Proses Rilis

Disarankan langsung lewat CI: push tag `v*.*.*` otomatis membangun dan merilis ke Release repo ini.

```bash
# 1. Naikkan nomor versi
powershell -ExecutionPolicy Bypass -File tool\bump_version.ps1

# 2. Commit dan buat tag
git add -A && git commit -m "chore: rilis v<ver> (<ringkasan>)"
git tag -a v<ver> -m "ApexDrama v<ver>"
git push origin HEAD:master && git push origin v<ver>
```

Saat butuh build fallback lokal:

```bash
# Build bersih (ketika ada perubahan yang belum di-commit di ruang kerja paralel, harus menggunakan worktree untuk isolasi)
git worktree add ../_release_v<ver> v<ver>
cd ../_release_v<ver> && flutter pub get
flutter build apk --release --split-per-abi
powershell -ExecutionPolicy Bypass -File tool\package_windows.ps1
```

Rilis manual (hanya saat CI tidak tersedia):

```bash
gh release create v<ver> -R Sxuan-Coder/open-apex-drama \
  --title "ApexDrama v<ver>" --notes-file <keterangan.md> --target master \
  "dist/ApexDrama-v<ver>-arm64-v8a.apk" \
  "dist/ApexDrama-v<ver>-armeabi-v7a.apk" \
  "dist/ApexDrama-<ver>-windows-x64-setup.exe" \
  "dist/ApexDrama-<ver>-windows-x64.zip" \
  "dist/ApexDrama-<ver>_ios_unsigned.ipa"

# Verifikasi
gh api repos/Sxuan-Coder/open-apex-drama/releases/latest --jq '.tag_name, .name'
```

## Branch dan PR Gate

- **Perubahan lebih dari 400 baris harus lewat PR**: perubahan tunggal (total baris ditambah + dikurangi di `git diff --stat`) melebihi
  baris 400, larangan push langsung ke `master`, harus membuat branch baru → submit PR → CI semua hijau → merge.
- **Fitur besar harus dikembangkan di cabang tunggal**: perubahan fitur yang lintas modul, melibatkan banyak file, atau butuh banyak commit, buat cabang baru
  `feat/` / `fix/` / `refactor/` awal cabang selesai, semua perubahan dikumpulkan di cabang tersebut, setelah digabungkan pertama-tama
  Local `master` disinkronkan dengan `origin/master` sebelum membuka branch berikutnya; tidak diizinkan adanya beberapa branch paralel untuk fitur
  Ubah file yang sama dalam satu batch.
- **Gunakan merge commit untuk merge, tidak pakai squash**: pertahankan riwayat cabang di awal proyek, untuk memudahkan trace perubahan
  urutan commit lengkap;  `gh pr merge <n> --merge --delete-branch`.
- Judul PR mengikuti `<type>(scope): <summary>`, deskripsi menjelaskan isi perubahan, cara verifikasi dan titik risikonya.

## Batasan Lainnya

- **Penandatanganan (penting) **: build release menggunakan keystore tetap, **jangan pernah pakai debug signature lagi**——
  Setiap kali GitHub Actions runner menghasilkan debug.keystore yang berbeda, menyebabkan APK tidak bisa ditimpa/diupgrade
  (versi historis sebelum v1.2.0 gagal karena hal ini).
  - keystore disimpan di direktori kunci lokal di luar **repository**, misalnya `<direktori kunci lokal>/apex-release.jks`
    (alias `apex`, password dan fingerprint sertifikat dibackup offline; jika hilang semua pengguna yang terinstal tidak dapat lagi melakukan upgrade) 
  - Lokal: `android/key.properties` (sudah di-gitignore) menunjuk ke file tersebut
  - CI：Secrets `ANDROID_KEYSTORE_BASE64` / `ANDROID_KEYSTORE_PASSWORD` /
    `ANDROID_KEY_ALIAS` / `ANDROID_KEY_PASSWORD`, dipulihkan sebelum build di release.yml; 
    Saat secret hilang, Android job langsung error dan keluar, **tidak diizinkan** fallback ke penandatanganan sementara
  - Jika path keystore di `android/key.properties` berisi karakter non-ASCII: Gradle harus menggunakan
    `InputStreamReader(FileInputStream(file), Charsets.UTF_8)` digunakan untuk membaca.
    Java `Properties.load(InputStream)` secara default mendekode dengan ISO-8859-1, yang akan menghasilkan karakter yang salah.
  - Verifikasi tanda tangan (harus `CN=ApexDrama`, jika muncul `CN=Android Debug` berarti konfigurasi tanda tangan tidak berfungsi):
    ```bash
    apksigner verify --print-certs build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
    ```
  - **Biaya sekali untuk mengganti tanda tangan**: pengguna versi v1.2.0 dan lebih lama perlu uninstall dan install ulang saat mengupgrade ke v1.2.1+
    (private key debug signature untuk APK lama ikut CI runner dihancurkan dan tidak bisa ditemukan ulang); setelah diinstal ulang melalui WebDAV
    Sinkronisasi koleksi dan riwayat tonton yang dapat dipulihkan.
- **Inno Setup**: `tool/package_windows.ps1` di jalur instalasi umum dan direktori alat native opsional
  Cari ISCC, jika tidak ada hanya buat zip tanpa setup.exe; CI menggunakan `choco install innosetup`.
- **Arsip Hasil Build**: `dist/` lokal sudah di-gitignore, hasil build disimpan terpisah untuk arsip.
- **Library SDK Native**: `openhongguo` di-referensikan sebagai git dependency dari fork yang dipelihara sendiri (dengan pra-kompilasi
  `libgojni.so` / `core.jar` / `openhongguo.dll`) . Ketika rilis upstream tidak tepat waktu, selama upstream
  `main` sudah berisi perbaikan, kita di fork harus bangun ulang dari sumber, tingkatkan versi plugin dan perbarui `pubspec.yaml`
  dari upstream;  langkahnya ada di fork `windows/BUILD_DLL.md`.

## Rilis Otomatis (GitHub Actions)

`.github/workflows/release.yml`: push tag `v*.*.*` langsung memicu, build dan rilis penuh-otomatis ke
**Release repo ini**, tanpa perlu packaging lokal.

Alur:

1. `android` (ubuntu): parse `x.y.z` dari tag, isikan balik menurut `major*100+minor*10+patch`
   `pubspec.yaml` versi → `flutter build apk --release --split-per-abi`
2. `windows` (windows-latest): sama mengisi balik versi → `choco install innosetup` →
   `tool/package_windows.ps1` menghasilkan zip + setup.exe
3. `publish` (ubuntu): unduh artefak kedua job → ambil `notes` versi tersebut dari `updates.json`
   Tulis menjadi NOTES.md → `gh release create` ke repositori ini, judul `ApexDrama vx.y.z`

**Persyaratan izin**: job `publish` memakai `GITHUB_TOKEN` bawaan repo, perlu `contents: write`
(sudah dideklarasikan di workflow). Tidak lagi butuh PAT lintas repo.

### Avatar kontributor (disegarkan tiap rilis)

`.github/workflows/contributors.yml`: sama dipicu tag `v*.*.*` (bisa juga manual),
Menulis ulang bagian "Kontribusi Kode" README menurut API kontributor GitHub (`<!-- contributors:start/end -->`
daftar avatar) dan dikomit ke `master`; bila daftar tidak berubah tidak dikomit. **Jangan edit manual di antara dua penanda ini**
konten**, rilis berikutnya akan tertimpa; untuk mengubah gaya, ubah template di workflow.

Kegagalan umum:

| Gejala | Sebab | Penanganan |
|---|---|---|
| 403 `Resource not accessible by integration` | job kekurangan `contents: write` | periksa `publish.permissions` |
| Job Android melaporkan kekurangan Secrets tanda tangan | 4 `ANDROID_*` belum dikonfigurasi | lengkapi 4 item di Settings → Secrets repo |

kegagalan `publish` tidak memengaruhi artefak yang sudah dibangun, bisa rilis fallback lokal:

```bash
RUN=<run-id>
gh run download $RUN -n android -D /tmp/rel
gh run download $RUN -n windows -D /tmp/rel
# Setelah menggunakan notes dari updates.json untuk menghasilkan NOTES.md:
gh release create v<ver> -R Sxuan-Coder/open-apex-drama \
  --title "ApexDrama v<ver>" --notes-file NOTES.md --target master \
  /tmp/rel/ApexDrama-v<ver>-arm64-v8a.apk \
  /tmp/rel/ApexDrama-v<ver>-armeabi-v7a.apk \
  /tmp/rel/ApexDrama-<ver>-windows-x64-setup.exe \
  /tmp/rel/ApexDrama-<ver>-windows-x64.zip
```

## Masalah Saat Rilis (Wajib Dibaca untuk Sesi Silang)

1. **Nomor versi hanya mengenali tag**: CI akan menimpa version di `pubspec.yaml` dengan tag, edit manual lokal tidak mengubah
   versi Release; tag harus `vx.y.z` (patch single digit). Setelah tag di-push **jangan pindah/hapus ulang**,
   Perlu diperbaiki dengan merilis versi baru.
2. **Gagal upgrade cek tanda tangan dulu baru cek nomor versi**: `INSTALL_FAILED_UPDATE_INCOMPATIBLE` hampir selalu
   Tanda tangan sertifikat tidak konsisten (gunakan `apksigner` di atas untuk bandingkan SHA-256 dari dua APK). versionCode
   Setelah memisah ABI akan ditambahkan offset 2000/1000, membandingkan langsung ukuran bisa menyebabkan kesalahan penilaian.
3. **Release v1.2.0 dan lebih awal semuanya tanda tangan debug sementara** (dibuat ulang tiap CI runner),
   Tidak bisa saling menimpa instalasi; mulai dari v1.2.1 baru digunakan keystore yang tetap. Jangan anggap kemampuan upgrade versi lama sebagai preseden.
4. **Jangan berikan pengguna paket `--dart-define=USE_MOCK=true` untuk acceptance**: seluruh konten situs akan menjadi mock
   Drama pendek, akan dikira ada masalah data/sinkronasi; build rilis tidak menggunakan define ini.
5. **Sebelum rilis wajib menulis `updates.json`**: entri hilang CI langsung gagal; publish memakai `notes`-nya
   Sebagai konten Release.
6. **Build release lokal**: `android/key.properties` ada memakai tanda tangan resmi; tidak ada akan fallback
   debug, hanya untuk pengembangan, jangan dipakai untuk rilis.

Catatan:

- Saat memakai rilis otomatis **jangan** lagi menjalankan `gh release create` manual, kalau tidak terjadi rilis ganda
- `gh release create` tidak menimpa release dengan tag yang sudah ada; sebelum dijalankan ulang harus hapus dulu Release versi tersebut
- `tool/bump_version.ps1` lokal masih bisa dipakai mengubah nomor versi saat pengembangan; CI akan menimpanya menurut tag
- Build Android butuh unduh 4 libmpv jar media_kit dari internet, GitHub runner bisa langsung; 
  Jika nanti ada batasan network,  perlu pake Actions cache pre-set
