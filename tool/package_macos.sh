#!/usr/bin/env bash
#
# Membuat distribusi macOS: zip berisi ApexDrama.app (universal), tidak ditandatangani untuk distribusi.
#
# Mengapa tidak menggunakan Developer ID signing + notarisasi:
#   Apple Developer Program berbasis iuran tahunan ($99/tahun), proyek ini memilih distribusi gratis. Konsekuensinya
#   Saat pertama kali dibuka, pengguna akan diblokir oleh Gatekeeper, harus membersihkan tanda karantina secara manual atau pergi ke "Pengaturan Sistem →
#   Privasi & Keamanan → Tetap Buka". Skrip akan menulis instruksi ini ke dalam panduan pengguna di dalam zip.
#
# Produk: dist/ApexDrama-<versi>-macos-universal.zip
#   —— Nama file harus mengandung `macos`, update_service memilih aset platform berdasarkan ini.
#
# Penggunaan:
#   tool/package_macos.sh              # compile static library SDK dulu baru paket
#   SKIP_SDK=1 tool/package_macos.sh   # pakai ulang macos/Frameworks/*.a yang sudah ada
#
# Dibutuhkan: Flutter (termasuk Xcode), Go, Xcode command line tools.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

APP_NAME="ApexDrama"
BUNDLE="apexduanju.app"

if [ "${SKIP_SDK:-0}" != "1" ]; then
  ./tool/build_macos_sdk.sh
elif [ ! -f macos/Frameworks/libopenhongguo.a ]; then
  echo "Kesalahan: SKIP_SDK=1 tetapi macos/Frameworks/libopenhongguo.a tidak ada" >&2
  exit 1
fi

VERSION="$(sed -n 's/^version: *//p' pubspec.yaml | head -1 | cut -d+ -f1)"
if [ -z "$VERSION" ]; then
  echo "Kesalahan: Tidak dapat membaca versi dari pubspec.yaml" >&2
  exit 1
fi
echo "==> Versi $VERSION"

# Penggantian kompatibilitas DT_TOOLCHAIN_DIR → TOOLCHAIN_DIR di macos/Podfile
# Dilakukan di post_install. xcconfig dihasilkan selama pod install, sedangkan pod install
# Dipicu oleh flutter build di bawah; diletakkan di sini akan terlalu dulu, patch akan ditambahkan saat checkout bersih
# Run gagal langsung, build gagal langsung.

echo "==> flutter build macos --release"
flutter build macos --release

APP="build/macos/Build/Products/Release/$BUNDLE"
if [ ! -d "$APP" ]; then
  echo "Kesalahan: Tidak dapat menemukan $APP" >&2
  exit 1
fi

# Universal verification: x86_64 + arm64 harus ada, jika tidak, setengah mesin tidak akan bisa menjalankannya.
ARCHS="$(lipo -archs "$APP/Contents/MacOS/apexduanju")"
echo "==> Arsitektur Runner: $ARCHS"
case "$ARCHS" in
  *x86_64*arm64* | *arm64*x86_64*) ;;
  *)
    echo "Error: Runner bukan universal (saat ini ${ARCHS}) , periksa ONLY_ACTIVE_ARCH / ARCHS" >&2
    exit 1
    ;;
esac

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

# Di dalam zip harus ada .app, Buka-Perdana.command, dan Cara-Pakai.txt di level teratas, dan semuanya harus diakses dari root zip,
# Jadi kita letakkan semuanya di direktori kosong, lalu pakai seluruh direktori (ditto hanya menerima satu sumber).
PAYLOAD="$STAGE/payload"
mkdir -p "$PAYLOAD"

cp -R "$APP" "$PAYLOAD/$APP_NAME.app"

# Penandatanganan ad-hoc: distribusi gratis hanya sampai sini. Penandatanganan mencakup seluruh .app, termasuk
# Kode sudah ada di file eksekutif utama, tidak perlu ditandatangani secara terpisah.
echo "==> Tanda tangan ad-hoc"
codesign --force --deep --sign - "$PAYLOAD/$APP_NAME.app"

cat > "$PAYLOAD/Buka-Perdana.command" <<'OPEN'
#!/bin/bash
# Klik dua kali untuk menghapus penanda karantina hasil unduhan lalu
# membuka aplikasi, tanpa perlu mengetik perintah xattr manual.
# Menangani ApexDrama.app di folder yang sama maupun di "Applications".
set -u
DIR="$(cd "$(dirname "$0")" && pwd)"
SELF="$DIR/$(basename "$0")"
for candidate in "$DIR/ApexDrama.app" "/Applications/ApexDrama.app"; do
  if [ -d "$candidate" ]; then
    xattr -dr com.apple.quarantine "$candidate" 2>/dev/null || true
    echo "Penanda karantina dibersihkan: $candidate"
  fi
done
xattr -dr com.apple.quarantine "$SELF" 2>/dev/null || true
if [ -d "$DIR/ApexDrama.app" ]; then
  open "$DIR/ApexDrama.app"
else
  echo "Tidak ada ApexDrama.app di folder ini; aplikasi di /Applications sudah diproses."
fi
OPEN
chmod +x "$PAYLOAD/Buka-Perdana.command"

cat > "$PAYLOAD/Cara-Pakai.txt" <<'README'
ApexDrama (macOS)

Pemasangan
1. Setelah diekstrak, letakkan ApexDrama.app dan "Buka-Perdana.command" di folder yang sama.
2. Klik dua kali "Buka-Perdana.command"; ia otomatis membersihkan penanda karantina
   dan membuka aplikasi. Setelah itu klik dua kali ApexDrama.app seperti aplikasi biasa.
   ApexDrama.app yang sudah dipindah ke "Applications" juga ikut diproses.

Bila klik dua kali .command diblokir sistem: klik kanan → Buka → klik "Open".
Bisa juga manual lewat "Terminal" dengan satu perintah:
    xattr -dr com.apple.quarantine /Applications/ApexDrama.app

Kebutuhan sistem
macOS 13.0 atau lebih baru (Apple Silicon maupun Intel).

Catatan
Aplikasi ini adalah klien pihak ketiga tidak resmi, hanya untuk pembelajaran
 dan penelitian, mohon tidak digunakan untuk tujuan komersial.
README

OUT_DIR="$REPO_ROOT/dist"
mkdir -p "$OUT_DIR"
ZIP="$OUT_DIR/ApexDrama-$VERSION-macos-universal.zip"
rm -f "$ZIP"

echo "==> Mengemas $ZIP"
# ditto pertahankan branch resource dan symlink, zip harus diekstrak untuk double-click normal.
# -c untuk memaketkan, -k untuk format zip; sumbernya adalah direktori payload, di dalam zip adalah
# ApexDrama.app/ dan petunjuk penggunaan.txt/ dua entri tingkat atas.
ditto -c -k --sequesterRsrc "$PAYLOAD" "$ZIP"

echo
echo "Selesai: $ZIP"
ls -lh "$ZIP"
echo
echo "Saat mengunggah ke Release nama file harus tetap ApexDrama-$VERSION-macos-universal.zip,"
echo "Pembaruan dalam aplikasi memilih aset menurut kata macos di nama."
