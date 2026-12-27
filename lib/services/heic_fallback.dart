import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

/// Dekode fallback sampul HEIC (Windows / Linux).
///
/// Windows (Win10 LTSC 2021) tanpa ekstensi HEIF/HEVC terinstal, Flutter terhadap sampul HEIC
/// dekode WIC akan gagal (0x88982F8B); engine Flutter desktop Linux tidak membawa dekoder HEIF,
/// langsung melempar `Invalid image data`. Kedua platform memakai libheif + libde265 yang dibundel
/// (Windows lihat windows/heic_dlls/, Linux lihat linux/heic_so/) diselesaikan di dalam aplikasi
/// mendekode, menghasilkan piksel RGBA.
///
/// Hanya dekode: keduanya build dekode murni (libde265 1.1.3 + libheif v1.23.2,
/// semua codec plugin selain libde265 dimatikan, switch build lihat tool/build_heic_dlls.md).
///
@visibleForTesting
const List<String> kHeicBrands = <String>[
  'heic', 'heix', 'heim', 'heis', 'hevc', 'hevx', 'mif1', 'msf1', 'mif2',
];

bool _isHeifBrand(List<int> bytes, int offset) {
  if (offset + 4 > bytes.length) {
    return false;
  }
  final String brand = String.fromCharCodes(bytes.sublist(offset, offset + 4));
  return kHeicBrands.contains(brand);
}

/// Menilai apakah kepala file adalah kontainer HEIF/HEIC (box brand ftyp).
///
/// Selain brand utama (offset 8) juga memindai daftar compatible brands: sebagian wrapper menaruh `heic`/`mif1`
/// Hanya ditulis ke compatible_brands, brand utama adalah nilai generik seperti `mp42`.
bool looksLikeHeic(Uint8List header) {
  if (header.length < 12) {
    return false;
  }
  if (String.fromCharCodes(header.sublist(4, 8)) != 'ftyp') {
    return false;
  }
  if (_isHeifBrand(header, 8)) {
    return true;
  }
  // Panjang total box ftyp (32-bit big-endian) di offset 0; offset 12 adalah minor_version 4 byte,
  // Daftar kompatibilitas dimulai dari offset 16, 4 byte per entri.
  final int boxSize =
      (header[0] << 24) | (header[1] << 16) | (header[2] << 8) | header[3];
  if (boxSize < 20 || boxSize > 1024) {
    return false; // ftip normal hanya puluhan byte; batas atas untuk pencegahan kesalahan.
  }
  final int end = boxSize < header.length ? boxSize : header.length;
  for (int offset = 16; offset + 4 <= end; offset += 4) {
    if (_isHeifBrand(header, offset)) {
      return true;
    }
  }
  return false;
}

/// Membaca header file cepat dan menilai apakah HEIC; baca gagal diperlakukan bukan-HEIC.
///
/// Membaca 64 byte agar menutup wrapper dengan daftar compatible brands yang panjang.
Future<bool> fileLooksLikeHeic(String path) async {
  try {
    final RandomAccessFile f = await File(path).open();
    try {
      final Uint8List header = await f.read(64);
      return looksLikeHeic(header);
    } finally {
      await f.close();
    }
  } catch (_) {
    return false;
  }
}

/// Hasil dekode: piksel RGBA dan ukurannya.
class HeicDecodeResult {
  const HeicDecodeResult({
    required this.width,
    required this.height,
    required this.rgba,
  });

  final int width;
  final int height;
  final Uint8List rgba;
}

/// Apakah platform berjalan saat ini mengaktifkan dekode fallback HEIC; test bisa menimpanya lewat eicFallbackPlatformOverride].
@visibleForTesting
bool Function()? heicFallbackPlatformOverride;

/// Dekoder override untuk test, menghindari memicu FFI di lingkungan CI tanpa DLL.
@visibleForTesting
Future<HeicDecodeResult> Function(String path)? heicDecoderOverride;

/// Apakah saat ini berada di platform pendukung fallback HEIC (Windows / Linux).
bool isHeicFallbackPlatform() {
  final bool Function()? override = heicFallbackPlatformOverride;
  return override != null ? override() : heicFallbackEnabledFor();
}

/// Kriteria platform itu sendiri; parameternya bisa di-inject, memudahkan menimpa cabang Linux di host mana pun.
///
/// macOS tidak lewat sini: sistem punya dekoder HEIF sendiri, jalur CoreImage Flutter bisa dipakai.
@visibleForTesting
bool heicFallbackEnabledFor({bool? isWindows, bool? isLinux}) {
  return (isWindows ?? Platform.isWindows) || (isLinux ?? Platform.isLinux);
}

/// Kandidat path dynamic library shim, dicoba menurut urutan.
///
/// Linux menyusun path absolut dari `lib/` di root bundle dulu — `INSTALL_BUNDLE_LIB_DIR`
/// adalah `<bundle>/lib`, sedangkan `Platform.resolvedExecutable` adalah `<bundle>/apexduanju`;
/// lalu serahkan nama file telanjang ke pencarian default sistem (saat `flutter run` masa pengembangan belum tentu sudah terinstal ke bundle).
/// Windows tetap memakai nama file telanjang: direktori proses sudah ada di jalur pencarian, dan installer menaruh DLL di samping exe.
@visibleForTesting
List<String> heicShimCandidates({
  required bool isWindows,
  required String executablePath,
}) {
  if (isWindows) {
    return const <String>['heifshim.dll'];
  }
  final String exeDir = File(executablePath).parent.path;
  return <String>['$exeDir/lib/libheifshim.so', 'libheifshim.so'];
}

/// Mendekode satu file HEIC. Dieksekusi di isolate background, gagal melempar [HeicDecodeException].
///
/// Hanya dipanggil di platform yang [isHeicFallbackPlatform]-nya true (pemanggil menilai platform dulu).
Future<HeicDecodeResult> decodeHeicFile(String path) {
  final Future<HeicDecodeResult> Function(String path)? override =
      heicDecoderOverride;
  if (override != null) {
    return override(path);
  }
  return Isolate.run(() => _decodeOnIsolate(path));
}

class HeicDecodeException implements Exception {
  HeicDecodeException(this.message);
  final String message;

  @override
  String toString() => 'HeicDecodeException: $message';
}

// ---------------------------------------------------------------------------
// Panggilan FFI dalam isolate: lewat heifshim yang dibundel (lihat tool/build_heic_dlls.md).
//
// Kenapa tidak langsung memanggil libheif: semua C API libheif mengembalikan struct heif_error by value,
// Dart FFI di Windows AOT (release) lewat ABI ini mengalami access violation (JIT normal). shim
// Meratakan error menjadi int + buffer pesan error, semuanya signature flat, sumber kedua platform adalah satu file yang sama.
// ---------------------------------------------------------------------------

/// Handle sesi dekode (ShimSession* di dalam shim).
const int _kErrBufCap = 512;

typedef _DecodeC = IntPtr Function(Pointer<Uint8> data, IntPtr size,
    Pointer<Int32> outW, Pointer<Int32> outH, Pointer<Uint8> errbuf,
    IntPtr errCap);
typedef _DecodeDart = int Function(Pointer<Uint8> data, int size,
    Pointer<Int32> outW, Pointer<Int32> outH, Pointer<Uint8> errbuf, int errCap);
typedef _CopyC = Int32 Function(IntPtr session, Pointer<Uint8> dst, IntPtr len);
typedef _CopyDart = int Function(int session, Pointer<Uint8> dst, int len);
typedef _ReleaseC = Void Function(IntPtr session);
typedef _ReleaseDart = void Function(int session);

/// Batas atas jumlah piksel hasil dekode (16384 x 16384); melebihi diperlakukan file rusak, mencegah alokasi super besar.
const int _kMaxPixels = 1 << 28;

/// Memuat shim menurut urutan eicShimCandidates], semua gagal melempar error terakhir.
DynamicLibrary _openShim() {
  final List<String> candidates = heicShimCandidates(
    isWindows: Platform.isWindows,
    executablePath: Platform.resolvedExecutable,
  );
  Object? lastError;
  for (final String candidate in candidates) {
    try {
      return DynamicLibrary.open(candidate);
    } catch (error) {
      lastError = error;
    }
  }
  throw HeicDecodeException('Gagal memuat heifshim(${candidates.join(', ')}): '
      '$lastError');
}

HeicDecodeResult _decodeOnIsolate(String path) {
  final DynamicLibrary lib = _openShim();
  final _DecodeDart decode = lib
      .lookupFunction<_DecodeC, _DecodeDart>('heifshim_decode');
  final _CopyDart copyRgba = lib
      .lookupFunction<_CopyC, _CopyDart>('heifshim_copy_rgba');
  final _ReleaseDart release = lib
      .lookupFunction<_ReleaseC, _ReleaseDart>('heifshim_release');

  final Uint8List bytes = _readFileSync(path);
  final Pointer<Uint8> data = malloc<Uint8>(bytes.length);
  final Pointer<Int32> outW = malloc<Int32>();
  final Pointer<Int32> outH = malloc<Int32>();
  // Reset ke nol: shim menulis pesan error dengan strncpy_s, buffer dijamin diakhiri dengan NUL.
  final Pointer<Uint8> errbuf = calloc<Uint8>(_kErrBufCap);
  Pointer<Uint8>? dst;
  int session = 0;
  try {
    data.asTypedList(bytes.length).setAll(0, bytes);
    session = decode(data, bytes.length, outW, outH, errbuf, _kErrBufCap);
    if (session == 0) {
      throw HeicDecodeException(
          errbuf.cast<Utf8>().toDartString());
    }
    final int width = outW.value;
    final int height = outH.value;
    if (width <= 0 || height <= 0 || width * height > _kMaxPixels) {
      throw HeicDecodeException('Ukuran tidak wajar: ${width}x$height');
    }
    final int rgbaLen = width * height * 4;
    dst = malloc<Uint8>(rgbaLen);
    final int rc = copyRgba(session, dst, rgbaLen);
    if (rc != 0) {
      throw HeicDecodeException('copy_rgba rc=$rc');
    }
    return HeicDecodeResult(
      width: width,
      height: height,
      rgba: Uint8List.fromList(dst.asTypedList(rgbaLen)),
    );
  } finally {
    // Sesi merujuk ke buffer input (without_copy), harus melepaskan sesi dulu baru buffer.
    if (session != 0) {
      release(session);
    }
    calloc.free(errbuf);
    malloc
      ..free(data)
      ..free(outW)
      ..free(outH);
    if (dst != null) {
      malloc.free(dst);
    }
  }
}

Uint8List _readFileSync(String path) {
  final RandomAccessFile f = File(path).openSync();
  try {
    return f.readSync(f.lengthSync());
  } finally {
    f.closeSync();
  }
}
