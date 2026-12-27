#!/usr/bin/env bash
#
# Kompilasi openhongguo Go SDK menjadi library statis universal untuk macOS
# macos/Frameworks/libopenhongguo.a, untuk di-link langsung oleh Runner.
#
# Mengapa menggunakan library statis daripada dylib:
#   - Static library ditautkan ke executable Runner, penandatanganan hanya perlu menutup .app itu sendiri. dylib terpisah
#     biner, dan distribusi tanpa tanda tangan juga harus mengurus path embed dan hardened runtime, paling rawan
#     bermasalah dalam skema distribusi "tidak punya sertifikat developer, hanya bisa minta user hapus penanda karantina".
#   - Sisi iOS SDK memang sudah berupa static framework buatan gomobile
#     (s.static_framework = true pada openhongguo.podspec), di darwin
#     jalur c-archive sudah diverifikasi.
#
# Diekspor adalah 5 simbol OHG* di bindings/windowspoc/main.go—murni Go +
# Library standar cgo, tidak bergantung pada platform, darwin langsung digunakan ulang, tidak mengubah kode sumber SDK.
#
# Penggunaan:
#   tool/build_macos_sdk.sh              # memakai checkout terkini dari repo SDK
#   OHG_SDK_DIR=/path/to/sdk tool/build_macos_sdk.sh
#   OHG_REF=9572638 tool/build_macos_sdk.sh   # checkout commit tertentu (untuk CI)
#
# Dibutuhkan: Go 1.22+, Xcode command line tools (clang, lipo).

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="$REPO_ROOT/macos/Frameworks"
OUT_LIB="$OUT_DIR/libopenhongguo.a"

# Tetap konsisten dengan ref dari git dependency openhongguo di pubspec.yaml.
# Default value nggak hardcode lagi: Baca ref openhongguo dari pubspec.yaml otomatis — hardcode
# Default value bisa berubah ikut upgrade pubspec (di era v1.9.x default value ketinggalan 6 commit,
# Baik paket lokal maupun CI di macOS pernah secara diam-diam menggunakan inti lama). Variabel lingkungan masih dapat menimpanya (CI /
# Digunakan saat checkout commit tertentu).
if [ -z "${OHG_REF:-}" ]; then
  OHG_REF="$(sed -n '/^  openhongguo:/,/^[^ ]/p' "$REPO_ROOT/pubspec.yaml" \
    | sed -n 's/^.*ref: *"\([^"]*\)".*$/\1/p' | head -n 1)"
fi
if [ -z "${OHG_REF:-}" ]; then
  echo "Kesalahan: Tidak dapat membaca ref openhongguo dari pubspec.yaml, silakan berikan OHG_REF=<commit> secara eksplisit" >&2
  exit 1
fi
OHG_SDK_DIR="${OHG_SDK_DIR:-}"

GO="${GO:-go}"
if ! command -v "$GO" >/dev/null 2>&1; then
  echo "Kesalahan: Tidak dapat menemukan go. Silakan instal Go 1.22+ atau atur variabel lingkungan GO ke file eksekutif." >&2
  exit 1
fi

# Kompilasi silang/multi-arsitektur harus mengaktifkan cgo (c-archive bergantung pada linker eksternal).
export CGO_ENABLED=1

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if [ -z "$OHG_SDK_DIR" ]; then
  OHG_SDK_DIR="$WORK/openhongguo"
  echo "==> Meng-kloning SDK (ref=${OHG_REF})"
  # Tanpa --filter, clone dangkal tidak dapat mendapatkan riwayat commit tertentu, di sini digunakan clone penuh kemudian checkout.
  # Repository tidak besar (sekitar 20MB tanpa precompiled native library).
  git clone --quiet https://github.com/Sxuan-Coder/openhongguo.git "$OHG_SDK_DIR"
  git -C "$OHG_SDK_DIR" checkout --quiet "$OHG_REF"
fi

if [ ! -f "$OHG_SDK_DIR/bindings/windowspoc/main.go" ]; then
  echo "Kesalahan: $OHG_SDK_DIR bukan checkout openhongguo yang diharapkan (kurang bindings/windowspoc/main.go)" >&2
  exit 1
fi

echo "==> Versi SDK: $(git -C "$OHG_SDK_DIR" rev-parse --short HEAD 2>/dev/null || echo 'tidak diketahui')"
echo "==> Go：$($GO version)"

mkdir -p "$OUT_DIR"
BUILD="$WORK/build"
mkdir -p "$BUILD"

for arch in amd64 arm64; do
  echo "==> Mengompilasi darwin/$arch (c-archive)"
  (
    cd "$OHG_SDK_DIR/bindings/windowspoc"
    CGO_ENABLED=1 GOOS=darwin GOARCH="$arch" \
      "$GO" build \
        -buildmode=c-archive \
        -trimpath \
        -ldflags="-s -w" \
        -o "$BUILD/libopenhongguo-$arch.a" .
  )
done

echo "==> lipo digabung menjadi universal"
lipo -create \
  "$BUILD/libopenhongguo-amd64.a" \
  "$BUILD/libopenhongguo-arm64.a" \
  -output "$OUT_LIB"

# File header hanya untuk referensi (sisi Swift menggunakan deklarasi implisit, tidak perlu import). Dua arsitektur
# Tabel ekspor konsisten, cukup simpan versi amd64.
cp "$BUILD/libopenhongguo-amd64.h" "$OUT_DIR/libopenhongguo.h"

echo "==> Verifikasi simbol ekspor"
missing=0
for sym in _OHGVersion _OHGCreateClient _OHGCall _OHGReleaseClient _OHGFreeString; do
  if ! nm -gU "$OUT_LIB" 2>/dev/null | grep -q " T $sym\$"; then
    echo "  Hilang simbol: $sym" >&2
    missing=1
  fi
done
if [ "$missing" -ne 0 ]; then
  echo "Kesalahan: Ekspor pustaka statis tidak lengkap" >&2
  exit 1
fi

echo
echo "Selesai: $OUT_LIB"
lipo -info "$OUT_LIB"
ls -lh "$OUT_LIB"
