#!/usr/bin/env bash
#
# Skrip pasang / pembaruan ApexDrama Linux (x64).
#
# Pasang satu baris:
#   curl -fsSL https://github.com/Ris-Project/apkdrama/releases/latest/download/ApexDrama-install.sh | bash
#
# Alur: cari versi terbaru -> unduh `ApexDrama-<versi>-linux-x64.tar.gz`
# lewat rantai cermin -> pasang ke ~/.local/opt/apexduanju (diekstrak dan
# diverifikasi dulu di folder staging di sebelahnya, lalu ditukar dengan dua
# rename; versi lama tetap utuh bila gagal) -> tulis entri menu aplikasi dan
# ikon -> tautkan ke ~/.local/bin. Menjalankan ulang skrip berarti memperbarui:
# favorit / riwayat tontonan ada di direktori data XDG dan tidak disentuh.
#
# Variabel lingkungan:
#   APEX_VERSION  tentukan versi, lewati resolusi versi
#   APEX_TARBALL  tar.gz lokal, lewati unduhan (luring / intranet / uji)
#   APEX_PREFIX   direktori pasang, bawaan ~/.local/opt/apexduanju
#
# Perlu: curl, tar; saat berjalan juga perlu libmpv sistem (tidak dibawa
# paket; bila hilang hanya diberi peringatan).

set -eu
set -o pipefail

OWNER="Ris-Project"
REPO="apkdrama"
PREFIX="${APEX_PREFIX:-$HOME/.local/opt/apexduanju}"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
APPS_DIR="$DATA_HOME/applications"
ICON_DIR="$DATA_HOME/icons/hicolor/128x128/apps"
BIN_DIR="$HOME/.local/bin"

say() { printf '%s\n' "$*"; }
warn() { printf 'Peringatan: %s\n' "$*" >&2; }
die() {
  printf 'Kesalahan: %s\n' "$*" >&2
  exit 1
}

WORK_DIR=""
STAGING=""
cleanup() {
  if [ -n "$WORK_DIR" ] && [ -d "$WORK_DIR" ]; then rm -rf "$WORK_DIR" 2>/dev/null || true; fi
  if [ -n "$STAGING" ] && [ -d "$STAGING" ]; then rm -rf "$STAGING" 2>/dev/null || true; fi
}
trap cleanup EXIT

# API resmi lebih dulu; saat kena rate limit / tak terjangkau baca cermin
# updates.json (urutan sama seperti aplikasi, lihat lib/services/update_service.dart).
latest_tag_from_api() {
  curl -fsSL --connect-timeout 6 --max-time 15 \
    -H 'User-Agent: ApexDrama-Installer' \
    "https://api.github.com/repos/$OWNER/$REPO/releases/latest" 2>/dev/null |
    sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -n 1
}

latest_version_from_manifest() {
  local url body ver
  for url in \
    "https://xget.xi-xu.me/gh/$OWNER/$REPO/raw/master/updates.json" \
    "https://cdn.jsdelivr.net/gh/$OWNER/$REPO@master/updates.json" \
    "https://fastly.jsdelivr.net/gh/$OWNER/$REPO@master/updates.json" \
    "https://raw.githubusercontent.com/$OWNER/$REPO/master/updates.json"; do
    body="$(curl -fsSL --connect-timeout 6 --max-time 15 "$url" 2>/dev/null || true)"
    [ -n "$body" ] || continue
    # Kunci tingkat atas adalah nomor versi; ambil yang terbesar.
    ver="$(printf '%s\n' "$body" |
      sed -n 's/^ *"\([0-9][0-9.]*\)": *{.*/\1/p' |
      sort -V | tail -n 1)"
    if [ -n "$ver" ]; then
      printf '%s\n' "$ver"
      return 0
    fi
  done
  return 1
}

resolve_version() {
  local tag ver
  if [ -n "${APEX_VERSION:-}" ]; then
    printf '%s\n' "${APEX_VERSION#v}"
    return 0
  fi
  say "Mencari versi terbaru..."
  tag="$(latest_tag_from_api || true)"
  if [ -n "$tag" ]; then
    printf '%s\n' "${tag#v}"
    return 0
  fi
  warn "API GitHub tidak tersedia, membaca cermin updates.json"
  ver="$(latest_version_from_manifest || true)"
  if [ -n "$ver" ]; then
    printf '%s\n' "$ver"
    return 0
  fi
  return 1
}

# Urutan kandidat unduhan sama seperti rantai cermin aplikasi:
# gh-proxy -> ghfast.top -> xget -> tautan resmi.
# Setiap kandidat dianggap berhasil hanya bila "selesai diunduh + bisa
# diekstrak sebagai tar.gz".
download_tarball() {
  local version="$1" dest="$2"
  local asset base url
  asset="ApexDrama-$version-linux-x64.tar.gz"
  base="https://github.com/$OWNER/$REPO/releases/download/v$version/$asset"
  for url in \
    "https://gh-proxy.com/$base" \
    "https://ghfast.top/$base" \
    "https://xget.xi-xu.me/gh/$OWNER/$REPO/releases/download/v$version/$asset" \
    "$base"; do
    say "Mengunduh: $url"
    if curl -fL --connect-timeout 10 --max-time 600 --retry 1 --retry-delay 1 \
      -o "$dest" "$url" 2>/dev/null &&
      [ -s "$dest" ] &&
      tar -tzf "$dest" >/dev/null 2>&1; then
      return 0
    fi
    rm -f "$dest"
  done
  return 1
}

# ---- 0. Lingkungan ----
arch="$(uname -m)"
[ "$arch" = "x86_64" ] || die "Hanya tersedia paket x86_64, arsitektur Anda: $arch"
command -v curl >/dev/null 2>&1 || die "curl belum ada, pasang dulu (sudo apt install curl)"
command -v tar >/dev/null 2>&1 || die "tar belum ada"

# libmpv adalah dependensi runtime (media_kit menaut ke pustaka sistem) dan
# tidak dibawa paket; tanpanya aplikasi tak bisa start. Hanya memperingatkan,
# tidak menghentikan: paketnya sendiri utuh, pustaka bisa ditambah belakangan.
if ! ldconfig -p 2>/dev/null | grep -q 'libmpv\.so\.2'; then
  warn "libmpv.so.2 tidak ditemukan, aplikasi mungkin tidak bisa start atau memutar"
  warn "Di Ubuntu 24.04 / Debian 13 jalankan: sudo apt install libmpv2"
fi

# ---- 1. Ambil paket ----
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/apexduanju-install.XXXXXX")" ||
  die "Tidak bisa membuat direktori sementara"

if [ -n "${APEX_TARBALL:-}" ]; then
  TARBALL="$APEX_TARBALL"
  [ -f "$TARBALL" ] || die "File APEX_TARBALL tidak ada: $TARBALL"
  # Ambil versi dari nama paket rilis; hanya untuk info.
  version="$(basename "$TARBALL" |
    sed -n 's/^ApexDrama-\([0-9][0-9.]*\)-linux-x64\.tar\.gz$/\1/p')"
  version="${APEX_VERSION:-${version:-unknown}}"
  say "Memakai paket lokal: $TARBALL"
else
  version="$(resolve_version)" ||
    die "Tidak bisa menentukan versi terbaru; gunakan APEX_VERSION=x.y.z lalu coba lagi"
  TARBALL="$WORK_DIR/ApexDrama-$version-linux-x64.tar.gz"
  say "Versi target: $version"
  download_tarball "$version" "$TARBALL" ||
    die "Unduhan gagal: semua cermin tidak tersedia; unduh manual dari halaman Release"
fi
tar -tzf "$TARBALL" >/dev/null 2>&1 || die "Paket rusak: $TARBALL"

# ---- 2. Ekstrak ke staging dan verifikasi ----
say "Memasang ke $PREFIX (versi $version)"
if [ -e "$PREFIX" ] && [ ! -d "$PREFIX" ]; then
  die "$PREFIX sudah ada dan bukan direktori"
fi
parent="$(dirname "$PREFIX")"
mkdir -p "$parent" || die "Tidak bisa membuat $parent"
[ -w "$parent" ] || die "$parent tidak dapat ditulis"

# mv lintas sistem berkas bukan atomik (salin lalu hapus); saat pembaruan
# menemui direktori semacam ini lebih baik menolak daripada menyisakan
# setengah direktori bila gagal di tengah.
if [ -d "$PREFIX" ]; then
  dev_prefix="$(stat -c %d "$PREFIX" 2>/dev/null || true)"
  dev_parent="$(stat -c %d "$parent" 2>/dev/null || true)"
  if [ -n "$dev_prefix" ] && [ -n "$dev_parent" ] && [ "$dev_prefix" != "$dev_parent" ]; then
    die "$PREFIX dan direktori induknya berada di sistem berkas berbeda, tidak bisa ditukar secara atomik"
  fi
fi

# Staging satu induk dengan direktori pasang -> satu sistem berkas ->
# langkah terakhir bersifat atomik.
STAGING="$parent/$(basename "$PREFIX").new.$$"
rm -rf "$STAGING" 2>/dev/null || true
mkdir -p "$STAGING" || die "Tidak bisa membuat direktori staging $STAGING"
tar -xzf "$TARBALL" -C "$STAGING" || die "Ekstraksi gagal (disk penuh atau paket rusak)"

# Paket rilis hanya berisi satu bundle/ tingkat atas; kompatibel juga dengan
# paket yang isinya langsung di akar.
if [ -d "$STAGING/bundle" ]; then
  NEW_ROOT="$STAGING/bundle"
else
  NEW_ROOT="$STAGING"
fi
[ -f "$NEW_ROOT/apexduanju" ] || die "Paket tidak berisi berkas eksekusi apexduanju"
[ -f "$NEW_ROOT/lib/libopenhongguo.so" ] || die "Paket kekurangan lib/libopenhongguo.so"
chmod +x "$NEW_ROOT/apexduanju" 2>/dev/null || true
[ -x "$NEW_ROOT/apexduanju" ] || die "apexduanju dalam paket tidak dapat dieksekusi"

# ---- 3. Tukar (bila gagal, versi lama dikembalikan) ----
if [ -d "$PREFIX" ]; then
  BACKUP="$parent/$(basename "$PREFIX").bak.$$"
  rm -rf "$BACKUP" 2>/dev/null || true
  say "Mencadangkan versi lama: $BACKUP"
  mv "$PREFIX" "$BACKUP" || die "Tidak bisa mengganti nama versi lama (apakah ada proses yang memakainya?)"
  if ! mv "$NEW_ROOT" "$PREFIX"; then
    if mv "$BACKUP" "$PREFIX"; then
      die "Versi baru gagal ditempatkan, versi lama sudah dipulihkan"
    fi
    die "Versi baru gagal ditempatkan dan pemulihan juga gagal; versi lama ada di $BACKUP"
  fi
  rm -rf "$BACKUP" 2>/dev/null || warn "Cadangan $BACKUP belum terhapus (bisa dihapus manual)"
  say "Pembaruan selesai"
else
  mv "$NEW_ROOT" "$PREFIX" || die "Tidak bisa menempatkan versi baru"
  say "Pemasangan selesai"
fi

# ---- 4. Entri desktop / ikon / perintah ----
mkdir -p "$ICON_DIR" "$APPS_DIR" 2>/dev/null || true
ICON_PATH="$PREFIX/data/apexduanju.png"
if [ -f "$ICON_PATH" ] && cp -f "$ICON_PATH" "$ICON_DIR/apexduanju.png" 2>/dev/null; then
  ICON_PATH="$ICON_DIR/apexduanju.png"
fi

# Kegagalan menulis menu tidak boleh menggagalkan seluruh pemasangan:
# aplikasi sudah ada di disk, pengguna tetap bisa menjalankannya langsung
# dari direktori pasang.
if cat >"$APPS_DIR/apexduanju.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=ApexDrama
GenericName=Short Drama Player
Comment=Aplikasi drama pendek
Exec="$PREFIX/apexduanju"
Icon=$ICON_PATH
Terminal=false
Categories=AudioVideo;Video;Player;
StartupWMClass=com.apex.apexduanju
EOF
then
  chmod 0644 "$APPS_DIR/apexduanju.desktop" 2>/dev/null || true
else
  warn "Tidak bisa menulis entri menu $APPS_DIR/apexduanju.desktop (tidak mengganggu pemakaian)"
fi

# Cache menu: refresh bila ada update-desktop-database; tanpanya juga tidak
# masalah (kebanyakan desktop menemukan berkas baru sendiri).
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database "$APPS_DIR" >/dev/null 2>&1 || true
fi

SHELL_HINT="$BIN_DIR/apexduanju"
if mkdir -p "$BIN_DIR" 2>/dev/null && [ -w "$BIN_DIR" ]; then
  if ln -sfn "$PREFIX/apexduanju" "$BIN_DIR/apexduanju"; then
    :
  else
    SHELL_HINT=""
  fi
else
  SHELL_HINT=""
fi

cat <<EOF

Pemasangan selesai: $version
  Direktori pasang: $PREFIX
  Entri menu:       $APPS_DIR/apexduanju.desktop
Cara menjalankan:
  - Cari "ApexDrama" di menu aplikasi
  - Lewat terminal: $PREFIX/apexduanju
EOF
if [ -n "$SHELL_HINT" ]; then
  cat <<EOF
  - Atau (bila ~/.local/bin ada di PATH): apexduanju
EOF
fi
cat <<EOF

Untuk memperbarui nanti, cukup jalankan ulang skrip ini (atau tunggu notifikasi
pembaruan di dalam aplikasi).
EOF
