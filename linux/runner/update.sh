#!/usr/bin/env bash
# Skrip pembaruan dalam aplikasi ApexDrama (distribusi paket: <direktori instalasi>/data/update.sh).
#
# Penggunaan:
#   update.sh <tar.gz> [direktori instalasi] [nomor proses yang menunggu keluar]
#
# Dijalankan oleh aplikasi dalam mode detached. Urutan sengaja 'lakukan semua yang bisa gagal dulu':
#   1) verifikasi paket, ekstrak ke direktori staging di sebelah direktori instalasi dan periksa isinya;
#   2) tunggu proses lama keluar (maksimal WAIT_TIMEOUT detik);
#   3) direktori lama di-rename jadi backup → staging di-rename jadi direktori instalasi → hapus backup;
#   4) Saat RELAUNCH=1 buka lagi aplikasinya.
# Jadi kerusakan paket, ruang disk tidak cukup, atau direktori tidak memiliki izin terjadi saat versi lama masih berfungsi dengan baik; mengganti nama ini
# Jika langkah gagal, backup akan dipulihkan, tidak meninggalkkan kondisi 'kedua direktori tidak bisa berjalan'.
#
# Variabel lingkungan:
#   RELAUNCH=0       setelah penggantian tidak membuka ulang aplikasi otomatis (default 1)
#   WAIT_TIMEOUT=30  detik menunggu proses lama keluar
#   APEX_UPDATE_LOG  file log (default <direktori induk instalasi>/<nama direktori>-update.log)
#
# Hanya bergantung pada bash / tar / coreutils; Ubuntu 24.04 dan Debian 13 memiliki keduanya secara default.
set -eu
set -o pipefail

exit_usage() {
  echo "Penggunaan: $0 <tar.gz> [direktori instalasi] [ID proses yang menunggu keluar]" >&2
  exit 2
}

TARBALL="${1:-}"
[ -n "$TARBALL" ] || exit_usage
APP_DIR_ARG="${2:-}"
WAIT_PID="${3:-}"
WAIT_TIMEOUT="${WAIT_TIMEOUT:-30}"
RELAUNCH="${RELAUNCH:-1}"

# Skrip di-fix di <direktori instalasi>/data//, jadi tanpa parameter dia bakal ngitung direktori instalasi dari lokasi skrip.
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd -P)"
APP_DIR="$(readlink -f "${APP_DIR_ARG:-$(dirname "$SCRIPT_DIR")}")"
APP_PARENT="$(dirname "$APP_DIR")"
APP_NAME="$(basename "$APP_DIR")"

# Log ditempatkan di direktori induk direktori instalasi: selama proses penggantian, direktori instalasi akan diganti namanya, log tidak bisa ikut berpindah.
LOG_FILE="${APEX_UPDATE_LOG:-$APP_PARENT/$APP_NAME-update.log}"

log() {
  local line
  line="$(date '+%Y-%m-%d %H:%M:%S') [update] $*"
  printf '%s\n' "$line"
  if [ -n "$LOG_FILE" ]; then
    printf '%s\n' "$line" >>"$LOG_FILE" 2>/dev/null || true
  fi
}

die() {
  log "Gagal: $* (versi lama tetap dipertahankan)"
  exit 1
}

STAGING=""
cleanup() {
  # Di jalur sukses, direktori sementara telah diganti nama menjadi direktori instalasi, tidak perlu melakukan apa-apa di sini.
  if [ -n "$STAGING" ] && [ -d "$STAGING" ]; then
    rm -rf "$STAGING" 2>/dev/null || true
  fi
}
trap cleanup EXIT

log "Mulai: paket=$TARBALL direktori instalasi=$APP_DIR menunggu proses=${WAIT_PID:-tidak ada}"

# ---- 1. Pemeriksaan pra-syarat (jika langkah ini gagal, aplikasi masih berjalan, pengguna tidak merasakan)----
[ -f "$TARBALL" ] || die "Paket pembaruan tidak ditemukan $TARBALL"
[ -s "$TARBALL" ] || die "Paket pembaruan kosong $TARBALL"
[ -d "$APP_DIR" ] || die "Direktori instalasi tidak ada $APP_DIR"
[ -w "$APP_PARENT" ] || die "Direktori induk instalasi tidak bisa ditulis $APP_PARENT"

# Direktori sementara dan direktori instalasi harus berada di sistem file yang sama: mv antar sistem file bukan rename melainkan
# 'Salin dulu lalu hapus', jika gagal di tengah jalan akan ditinggalkan setengah direktori. Ketika direktori instalasi sendiri adalah mount point, tidak dapat
# Pastikan hal ini, lebih baik menolak daripada mengambil risiko (coba lagi dengan menginstal aplikasi ke direktori biasa).
dev_app="$(stat -c %d "$APP_DIR" 2>/dev/null || true)"
dev_parent="$(stat -c %d "$APP_PARENT" 2>/dev/null || true)"
if [ -n "$dev_app" ] && [ -n "$dev_parent" ] && [ "$dev_app" != "$dev_parent" ]; then
  die "Direktori instalasi $APP_DIR tidak berada di sistem file yang sama dengan direktori saat ini, tidak bisa penggantian atomik"
fi

# Paket rusak tidak boleh ditemukan saat ekstraksi berjalan setengah jalan: biarkan tar membaca semua entri direktura terlebih dahulu.
tar -tzf "$TARBALL" >/dev/null 2>&1 || die "Paket pembaruan rusak atau bukan tar.gz: $TARBALL"

# Ruang dihitung berdasarkan ukuran aktual file di dalam paket (setelah diekstrak), ditambah 8MB buffer.
need_bytes="$(tar -tzvf "$TARBALL" 2>/dev/null | awk '{s += $3} END {print s + 0}')"
avail_kb="$(df -Pk "$APP_PARENT" 2>/dev/null | awk 'NR == 2 {print $4}')"
if [ "${need_bytes:-0}" -gt 0 ] && [ -n "${avail_kb:-}" ]; then
  if [ $((avail_kb * 1024)) -lt $((need_bytes + 8388608)) ]; then
    die "Ruang disk tidak cukup: ekstraksi membutuhkan sekitar $((need_bytes / 1048576))MB, tersedia $((avail_kb / 1024))MB"
  fi
fi

# ---- 2. Ekstrak ke direktori sementara dan verifikasi konten ----
# Direktori sementara dan direktori instalasi berada di direktori induk yang sama → sistem file yang sama → langkah terakhir adalah rename atomik.
STAGING="$APP_PARENT/$APP_NAME.new.$$"
if [ -e "$STAGING" ]; then
  rm -rf "$STAGING" || die "Tidak dapat membersihkan direktori sementara sisa $STAGING"
fi
mkdir -p "$STAGING" || die "Tidak bisa membuat direktori staging $STAGING"
log "Ekstrak ke $STAGING"
tar -xzf "$TARBALL" -C "$STAGING" || die "Ekstrak gagal (disk penuh atau paket rusak)"

# Paket rilis hanya memiliki satu bundle/ di tingkat atas; juga kompatibel dengan paket yang langsung mengemas konten ke akar.
if [ -d "$STAGING/bundle" ]; then
  NEW_ROOT="$STAGING/bundle"
else
  NEW_ROOT="$STAGING"
fi

[ -f "$NEW_ROOT/apexduanju" ] || die "Paket pembaruan tidak punya executable apexduanju"
chmod +x "$NEW_ROOT/apexduanju" 2>/dev/null || true
[ -x "$NEW_ROOT/apexduanju" ] || die "apexduanju dalam paket pembaruan tidak bisa dieksekusi"
[ -f "$NEW_ROOT/lib/libopenhongguo.so" ] || die "Paket pembaruan kekurangan lib/libopenhongguo.so"
if [ ! -f "$NEW_ROOT/data/update.sh" ]; then
  # Tidak dihentikan: pembaruan ini tetap dilakukan, tetapi pembaruan dalam aplikasi akan kembali ke unduhan web di pembaruan berikutnya.
  log "Peringatan: Paket baru tidak berisi data/update.sh, pembaruan berikutnya memerlukan unduhan manual"
fi
log "Verifikasi isi versi baru lolos"

# ---- 3. Tunggu proses lama keluar ----
# kill -0 langsung akan menganggap 'proses zombie yang sudah keluar tapi belum di-reclaim' masih hidup, jadi lihat
# status /proc/<pid>; saat /proc tidak ada, fallback ke kill -0.
is_running() {
  local check_pid="$1"
  local rest
  if [ -d /proc ]; then
    [ -d "/proc/$check_pid" ] || return 1
    rest="$(sed 's/^.*) //' "/proc/$check_pid/stat" 2>/dev/null || true)"
    [ -n "$rest" ] || return 1
    [ "${rest%% *}" != "Z" ]
    return $?
  fi
  kill -0 "$check_pid" 2>/dev/null
}

if [ -n "$WAIT_PID" ]; then
  waited=0
  while is_running "$WAIT_PID"; do
    if [ "$waited" -ge "$WAIT_TIMEOUT" ]; then
      die "Waktu tunggu prosi lama $WAIT_PID habis (${WAIT_TIMEOUT}s)"
    fi
    sleep 1
    waited=$((waited + 1))
  done
  log "Proses lama telah keluar (menunggu ${waited}s)"
fi

# ---- 4. Ganti (dua kali rename, jika gagal harus mengembalikan cadangan)----
BACKUP="$APP_PARENT/$APP_NAME.bak.$$"
if [ -e "$BACKUP" ]; then
  rm -rf "$BACKUP" || die "Tidak dapat membersihkan direktori cadangan sisa $BACKUP"
fi
log "Mencadangkan versi saat ini: $BACKUP"
mv "$APP_DIR" "$BACKUP" || die "Tidak bisa me-rename direktori instalasi saat ini (ada file yang terpakai?)"
if ! mv "$NEW_ROOT" "$APP_DIR"; then
  if mv "$BACKUP" "$APP_DIR"; then
    die "Versi baru tidak dapat disiapkan, versi lama telah dipulihkan"
  fi
  die "Versi baru tidak bisa di tempatkan, dan pemulihan gagal; versi lama ada di $BACKUP"
fi
log "Sudah beralih ke versi baru"

# Backup penghapusan hanya untuk mendisk ruang: kegagalan tidak mempengaruhi jalannya versi baru.
if ! rm -rf "$BACKUP" 2>/dev/null; then
  log "Peringatan: Tidak dapat menghapus cadangan $BACKUP (dapat dihapus manual)"
fi

# ---- 5. Mulai ulang ----
if [ "$RELAUNCH" = "1" ]; then
  log "Memulai ulang aplikasi"
  ( cd "$APP_DIR" && nohup ./apexduanju >/dev/null 2>&1 & )
fi

log "Pembaruan selesai"
exit 0
