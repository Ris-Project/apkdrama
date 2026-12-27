# Fallback HEIC: catatan build library asli libheif / libde265

`windows/heic_dlls/` berisi DLL dan `linux/heic_so/` berisi .so, keduanya didistribusikan bersama repo (pra-compile
artefak, CI dan build lokal sama-sama salin langsung, tanpa compile ulang); saat upgrade versi libheif/libde265 ikuti
compile ulang menurut perintah di atas lalu ganti.

## Versi & Sumber Library

| Library | Versi | Sumber | Kode lokal |
| --- | --- | --- | --- |
| libde265 | v1.1.3 | github.com/strukturag/libde265 tag `v1.1.3` | `third_party-heic/libde265` |
| libheif | v1.23.2 | github.com/strukturag/libheif tag `v1.23.2` | `third_party-heic/libheif` |

Penjelasan: yang diuji di mesin target adalah libheif 1.23.7 / libde265 1.1.3 bawaan wheel pillow-heif;
libheif 1.23.7 upstream tidak punya tag ini (1.23.2 adalah yang terbaru saat ini), itu penandaan pillow-heif sendiri.
Proyek ini memakai upstream v1.23.2 + libde265 v1.1.3, kemampuan dekode konsisten dengan sampel teruji (gambar statis HEVC/HEIC).

## Toolchain Build (Lokal)

- VS2022 (`D:/APP/MVS2022`) membawa CMake sendiri: `Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin/cmake.exe`
- MSVC x64 (v143), produk ber-ABI MSVC, CRT yang dibutuhkan konsisten dengan bagian aplikasi lain (script packaging sudah app-local).

## Perintah Build

```bash
CMAKE="D:/APP/MVS2022/Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin/cmake.exe"

# libde265: hanya aktifkan decoder
cmake -S libde265 -B build-de265 -G "Visual Studio 17 2022" -A x64 \
  -DENABLE_SDL=OFF -DENABLE_ENCODER=OFF -DENABLE_DECODER=ON \
  -DENABLE_SHERLOCK265=OFF -DENABLE_INTERNAL_DEVELOPMENT_TOOLS=OFF \
  -DBUILD_SHARED_LIBS=ON -DBUILD_TESTING=OFF
cmake --build build-de265 --config Release -- /m

# libheif: libde265 bawaan, codec/contoh/test lainnya mati semua
# (inc/ adalah folder header untuk merge: libde265 source code + de265-version.h dari build-de265)
cmake -S libheif -B build-heif -G "Visual Studio 17 2022" -A x64 \
  -DWITH_LIBDE265=ON -DLIBDE265_INCLUDE_DIR=inc \
  -DLIBDE265_LIBRARY=build-de265/libde265/Release/de265.lib \
  -DWITH_X265=OFF -DWITH_KVAZAAR=OFF -DWITH_AOM_DECODER=OFF -DWITH_AOM_ENCODER=OFF \
  -DWITH_DAV1D=OFF -DWITH_JPEG_DECODER=OFF -DWITH_JPEG_ENCODER=OFF \
  -DWITH_FFMPEG_DECODER=OFF -DWITH_OPENJPH_DECODER=OFF -DWITH_OPENJPH_ENCODER=OFF \
  -DWITH_LIBSHARPYUV=OFF -DWITH_UNCOMPRESSED_CODEC=OFF -DWITH_WEBCODECS=OFF \
  -DWITH_EXAMPLES=OFF -DBUILD_TESTING=OFF -DBUILD_DOCUMENTATION=OFF \
  -DWITH_GDK_PIXBUF=OFF -DENABLE_PLUGIN_LOADING=OFF -DBUILD_SHARED_LIBS=ON
cmake --build build-heif --config Release -- /m
```

artefak:

- `build-de265/libde265/Release/libde265.dll` (sekitar 368 KB)
- `build-heif/libheif/Release/heif.dll` (sekitar 1.4 MB)

## heifshim.dll

Dart tidak langsung memanggil `heif.dll`: C API libheif semuanya mengembalikan struct `heif_error` by value,
Dart FFI di Windows AOT (release) lewat ABI ini mengalami access violation (di JIT normal).
`windows/heic_dlls/heifshim.c` memipihkannya dengan MSVC menjadi 3 fungsi ekspor flat:
`heifshim_decode` (mengembalikan handle sesi), `heifshim_copy_rgba`, `heifshim_release`.
Sumber didistribusikan bersama repo, setelah mengubah interface compile ulang dan ganti DLL menurut rumus di bawah (`inc/` sama seperti di atas, tambah butuh libheif
`heif.lib` import library hasil build):

```bat
call "<VS>\VC\Auxiliary\Build\vcvars64.bat"
cl /nologo /utf-8 /LD /O2 /I inc heifshim.c /link /DLL /OUT:heifshim.dll build-heif\libheif\Release\heif.lib
```

`/utf-8` tidak boleh dihilangkan: sumber ada komentar Tionghoa, MSVC di sistem Tionghoa default membaca file sumber sebagai GBK,
akan bergeser menelan newline, menggabungkan baris kode berikutnya ke dalam komentar, melaporkan rangkaian
"identifier tidak dideklarasikan".

Verifikasi artefak: `dumpbin /EXPORTS heifshim.dll` seharusnya hanya `heifshim_decode`,
`heifshim_copy_rgba`, `heifshim_release` tiga ekspor.

`heif_context_read_from_memory_without_copy` tidak menyalin input: `heifshim_decode`
sampai kembali ke `heifshim_release`, pemanggil wajib menjaga buffer input tetap valid (sisi Dart pada
di `finally` dulu `release` baru melepas buffer).

## Linux（`linux/heic_so/`）

Engine Flutter desktop Linux tidak membawa dekoder HEIF (`Invalid image data`), sama seperti Windows
Memakai libheif + libde265 yang dibundel sebagai fallback. **`heifshim.c` yang sama** dikompilasi, hanya makro ekspor
(`__declspec(dllexport)` → `__attribute__((visibility("default")))`) dan
`strncpy_s` → `snprintf` bercabang menurut platform, sisi Dart nol perubahan.

Toolchain: Ubuntu 20.04, **libheif wajib dikompilasi dengan clang** — ia memakai C++20
`bool operator!=(...) const = default`, GCC 9.4 Ubuntu 20.04 tidak mendukung penulisan ini
(`cannot be defaulted`). clang 10 bisa; libde265 dengan gcc tak masalah.

```bash
# libde265: hanya aktifkan decoder
cmake -S libde265-1.1.3 -B build-de265 -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX=$PREFIX \
  -DENABLE_SDL=OFF -DENABLE_ENCODER=OFF -DENABLE_DECODER=ON \
  -DENABLE_SHERLOCK265=OFF -DENABLE_INTERNAL_DEVELOPMENT_TOOLS=OFF \
  -DBUILD_SHARED_LIBS=ON -DBUILD_TESTING=OFF
cmake --build build-de265 -j"$(nproc)" && cmake --install build-de265

# libheif: libde265 ditemukan via pkg-config; codec/contoh/test lainnya mati semua
export PKG_CONFIG_PATH=$PREFIX/lib/pkgconfig
CC=clang CXX=clang++ cmake -S libheif-1.23.2 -B build-heif -G Ninja \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=$PREFIX \
  -DCMAKE_PREFIX_PATH=$PREFIX -DCMAKE_INSTALL_RPATH='$ORIGIN' \
  -DWITH_LIBDE265=ON \
  -DWITH_X265=OFF -DWITH_KVAZAAR=OFF -DWITH_AOM_DECODER=OFF -DWITH_AOM_ENCODER=OFF \
  -DWITH_DAV1D=OFF -DWITH_JPEG_DECODER=OFF -DWITH_JPEG_ENCODER=OFF \
  -DWITH_FFMPEG_DECODER=OFF -DWITH_OPENJPH_DECODER=OFF -DWITH_OPENJPH_ENCODER=OFF \
  -DWITH_LIBSHARPYUV=OFF -DWITH_UNCOMPRESSED_CODEC=OFF -DWITH_WEBCODECS=OFF \
  -DWITH_EXAMPLES=OFF -DBUILD_TESTING=OFF -DBUILD_DOCUMENTATION=OFF \
  -DWITH_GDK_PIXBUF=OFF -DENABLE_PLUGIN_LOADING=OFF -DBUILD_SHARED_LIBS=ON
cmake --build build-heif -j"$(nproc)" && cmake --install build-heif

# heifshim.so: $ORIGIN membuatnya menemukan libheif.so.1 di direktori yang sama berdasarkan SONAME
gcc -O2 -fPIC -shared -fvisibility=hidden -I "$PREFIX/include" \
  -o "$PREFIX/lib/libheifshim.so" heifshim.c \
  -L "$PREFIX/lib" -lheif -Wl,-rpath,'$ORIGIN' -Wl,--no-undefined

strip --strip-unneeded "$PREFIX/lib"/{libheif.so.1.23.2,libde265.so.0.2.3,libheifshim.so}
```

Tiga produk dinamai menurut SONAME lalu masuk `linux/heic_so/` (sekitar 2.8 MB):

| File | Sumber | Penjelasan |
| --- | --- | --- |
| `libheifshim.so` | perintah gcc di atas | hanya 3 ekspor flat |
| `libheif.so.1` | `build-heif/libheif/libheif.so.1.23.2` | RUNPATH `$ORIGIN` |
| `libde265.so.0` | `build-de265/libde265/libde265.so.0.2.3` | direferensikan oleh DT_NEEDED milik libheif |

Nama file tidak boleh diubah: yang ditulis permanen DT_NEEDED adalah nama dengan SONAME. `linux/CMakeLists.txt` ketiganya
diinstal bersama ke `${INSTALL_BUNDLE_LIB_DIR}`, sisi Dart dari
Menyusun path absolut dlopen dari direktori saudara `lib/` milik `Platform.resolvedExecutable`, tidak dapat fallback
nama file telanjang (dipakai `flutter run` masa pengembangan).

## Verifikasi Ketergantungan (dumpbin /DEPENDENTS hasil uji)

- `heif.dll`: `libde265.dll` + MSVCP140/VCRUNTIME140(_1) + UCRT (api-ms-win-crt-*, sudah bawaan sistem).
- `libde265.dll`: hanya MSVC CRT + UCRT.
- `heifshim.dll`: hanya `heif.dll` + KERNEL32.
- Tanpa runtime MinGW, tanpa dependensi x265/encoder apa pun; langsung dipakai setelah ekstrak, tidak bergantung PATH mesin build.

Linux (teruji readelf -d):

- `libheif.so.1`: `libde265.so.0` + libstdc++/libm/libgcc_s/libpthread/libc (pustaka dasar distro).
- `libde265.so.0`：libstdc++/libm/libgcc_s/libpthread/libc。
- `libheifshim.so`: hanya `libheif.so.1`, RUNPATH `$ORIGIN`.
- Ketiganya tidak punya dependensi x265 / encoder apa pun; seperti Windows, langsung dipakai setelah ekstrak.

## Lisensi

libheif berlisensi LGPL-3.0 (sebagian subkomponen berlisensi lain), libde265 LGPL-3.0, teks penuh lihat
`windows/heic_dlls/licenses/` (`linux/heic_so/licenses/` adalah salinan file yang sama,
Packaging Linux diambil menurut masing-masing direktori), entri terima kasih README sudah tercantum. Patent stream HEVC diketahui:
hanya dekode, praktik open source distribusi non-komersial risikonya rendah, bila berubah menjadi distribusi komersial perlu dievaluasi ulang.
