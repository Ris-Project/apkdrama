import 'dart:io';
import 'dart:typed_data';

import '../dlna/cenc/cenc_layout.dart';
import '../dlna/cenc/cenc_media.dart';
import '../dlna/mp4_range.dart';
import 'download_media.dart';

/// Tugas unduhan dibatalkan.
class DownloadCancelled implements Exception {
  const DownloadCancelled();
}

/// Target unduhan tidak punya stream yang bisa diunduh (HLS / DASH / tanpa kunci dll).
class DownloadUnsupported implements Exception {
  const DownloadUnsupported(this.reason);

  final String reason;

  @override
  String toString() => reason;
}

/// Snapshot progres unduhan: byte dan total (0 bila tidak diketahui).
class DownloadProgress {
  const DownloadProgress({required this.bytes, required this.total});

  final int bytes;
  final int total;

  /// 0.0 ~ 1.0; kembali 0 jika panjang total tidak diketahui.
  double get fraction => total <= 0 ? 0 : (bytes / total).clamp(0.0, 1.0);
}

/// Mesin unduh satu episode: tarik dari sumber (UA resmi) → dekripsi → tersimpan atomik.
///
/// Hasilnya adalah MP4 standar yang sudah didekripsi:
/// - Stream plaintext langsung diteruskan streaming ke disk;
/// - Stream terenkripsi CENC: ambil `moov` menurut Range dulu untuk membangun layout dekripsi, lalu unduh per blok tetap,
///   Setiap blok didekripsi di tempat oleh `CencLayout.apply` lalu ditambahkan ke disk (`apply` untuk offset dan
///   Blok yang melewati batas sampel semuanya benar, memakai implementasi yang sama dengan penerusan screen casting).
///
/// Penulisan disk memakai nama perantara `.part`, setelah semua sukses rename atomik, residu tidak dianggap produk jadi.
class DownloadTask {
  DownloadTask({
    required this.media,
    required this.userAgent,
    required this.partFile,
    this.chunkSize = 1 << 20,
    HttpClient? client,
  }) : _clientFactory = client == null ? null : (() => client);

  final DownloadMedia media;
  final String userAgent;
  final File partFile;

  /// Ukuran blok: aliran terenkripsi dipotong menjadi blok-blok dan didekripsi secara bertahap (harus dapat diproses `apply` pada batas apa pun,
  /// Implementasi ini memenuhi), sambil membatasi penggunaan memori per satu kali.
  final int chunkSize;

  final HttpClient Function()? _clientFactory;

  bool _cancelled = false;
  bool _ran = false;

  /// Batalkan tugas: akan melempar [DownloadCancelled] sebelum jaringan berikutnya atau penulisan disk.
  void cancel() => _cancelled = true;

  /// Eksekusi unduhan; [onProgress] dipanggil sekali per blok. Mengembalikan file hasil jika berhasil.
  Future<File> run({void Function(DownloadProgress)? onProgress}) async {
    if (_ran) {
      throw StateError('Tugas yang sama hanya bisa dijalankan sekali');
    }
    _ran = true;
    final HttpClient client = (_clientFactory ?? HttpClient.new)()
      ..connectionTimeout = const Duration(seconds: 10)
      ..idleTimeout = const Duration(seconds: 5)
      ..autoUncompress = false;
    try {
      final List<Uri> candidates = <Uri>[
        media.upstream,
        if (media.backupUpstream != null) media.backupUpstream!,
      ];
      await partFile.parent.create(recursive: true);
      if (media.encrypted) {
        await _runEncrypted(client, candidates, onProgress);
      } else {
        await _runPlain(client, candidates, onProgress);
      }
      final File done = File(_stripPart(partFile.path));
      try {
        await partFile.rename(done.path);
      } on FileSystemException {
        // Pada Windows, kasus ekstrem seperti file digunakan: konten sudah lengkap, menyimpan .part pun tidak aman,
        // Hapus file setengah jadi dan langsung throw.
        try {
          await partFile.delete();
        } catch (_) {}
        rethrow;
      }
      return done;
    } on DownloadCancelled {
      // Batalkan tanpa meninggalkan setengah jadi, hindari sisa terdeteksi sebagai tugas sedang berjalan.
      try {
        await partFile.delete();
      } catch (_) {}
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  /// Aliran terenkripsi: setelah layout selesai, unduh sepotong-sepotong, dekripsi sepotong dan tulis ke disk.
  Future<void> _runEncrypted(
    HttpClient client,
    List<Uri> candidates,
    void Function(DownloadProgress)? onProgress,
  ) async {
    final RandomAccessFile out = await partFile.open(mode: FileMode.write);
    try {
      final CencLayout layout = await loadCencLayout(
        fetch: (int start, int end) => _rangeFetch(client, candidates, start, end),
        key: decodeContentKey(media.contentKeyHex),
      );
      _checkCancelled();
      final int total = layout.total;
      int position = 0;
      while (position < total) {
        final int end =
            (position + chunkSize < total ? position + chunkSize : total) - 1;
        final RangeChunk chunk = await _rangeFetch(client, candidates, position, end);
        _checkCancelled();
        final Uint8List data = chunk.bytes;
        layout.apply(position, data);
        await out.writeFrom(data);
        position += data.length;
        onProgress?.call(DownloadProgress(bytes: position, total: total));
      }
    } finally {
      await out.close();
    }
  }

  /// Aliran teks biasa: GET blok demi blok (dengan Range mulai dari 0, dapatkan total panjang dari Content-Range).
  Future<void> _runPlain(
    HttpClient client,
    List<Uri> candidates,
    void Function(DownloadProgress)? onProgress,
  ) async {
    final IOSink out = partFile.openWrite();
    try {
      int received = 0;
      int total = 0;
      try {
        // Download dan tulis stream secara bersamaan; saat alamat utama terputus tidak retry bagian yang sudah ditulis (setengah jadi akan tersisa,
        // (dibersihkan oleh caller), langsung throw agar user download ulang.
        await for (final List<int> chunk
            in _openStream(client, candidates, (int t) {
          total = t;
        })) {
          _checkCancelled();
          out.add(chunk);
          received += chunk.length;
          onProgress?.call(DownloadProgress(bytes: received, total: total));
        }
        await out.flush();
      } on DownloadCancelled {
        rethrow;
      } catch (error) {
        // konsisten dengan pesan error untuk path terenkripsi, jangan langsung tampilkan HttpException aslinya ke user.
        throw DownloadUnsupported('Tidak bisa menyambung ke server video: $error');
      }
    } finally {
      await out.close();
    }
  }

  Stream<List<int>> _openStream(
    HttpClient client,
    List<Uri> candidates,
    void Function(int total) onTotal,
  ) async* {
    Object? failure;
    for (final Uri uri in candidates) {
      try {
        final HttpClientResponse response = await _request(
          client, uri, 'bytes=0-');
        if (response.statusCode != HttpStatus.partialContent &&
            response.statusCode != HttpStatus.ok) {
          final int status = response.statusCode;
          await response.listen((_) {}).cancel();
          throw HttpException('HTTP $status', uri: uri);
        }
        final String? range = response.headers.value(HttpHeaders.contentRangeHeader);
        if (range != null) {
          final int slash = range.lastIndexOf('/');
          final int? total = slash < 0 ? null : int.tryParse(range.substring(slash + 1));
          if (total != null) {
            onTotal(total);
          }
        }
        yield* response;
        return;
      } on DownloadCancelled {
        rethrow;
      } catch (error) {
        failure = error;
      }
    }
    throw DownloadUnsupported('Tidak bisa menyambung ke server video: $failure');
  }

  Future<HttpClientResponse> _request(
    HttpClient client,
    Uri uri,
    String range,
  ) async {
    final HttpClientRequest request =
        await client.getUrl(uri).timeout(const Duration(seconds: 10));
    request.headers.set(HttpHeaders.userAgentHeader, userAgent);
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    request.headers.set(HttpHeaders.rangeHeader, range);
    final HttpClientResponse response =
        await request.close().timeout(const Duration(seconds: 30));
    return response;
  }

  Future<RangeChunk> _rangeFetch(
    HttpClient client,
    List<Uri> candidates,
    int start,
    int end,
  ) async {
    Object? failure;
    for (final Uri uri in candidates) {
      try {
        final HttpClientResponse response =
            await _request(client, uri, 'bytes=$start-$end');
        if (response.statusCode != HttpStatus.partialContent) {
          final int status = response.statusCode;
          await response.listen((_) {}).cancel();
          throw HttpException('HTTP $status', uri: uri);
        }
        final BytesBuilder buffer = BytesBuilder(copy: true);
        await for (final List<int> chunk in response) {
          _checkCancelled();
          buffer.add(chunk);
        }
        final int total = _totalOf(response) ?? end + 1;
        return RangeChunk(buffer.takeBytes(), total);
      } on DownloadCancelled {
        rethrow;
      } catch (error) {
        failure = error;
      }
    }
    throw DownloadUnsupported('Tidak bisa menyambung ke server video: $failure');
  }

  static int? _totalOf(HttpClientResponse response) {
    final String? range =
        response.headers.value(HttpHeaders.contentRangeHeader);
    if (range != null) {
      final int slash = range.lastIndexOf('/');
      if (slash >= 0) {
        final int? total = int.tryParse(range.substring(slash + 1));
        if (total != null) {
          return total;
        }
      }
    }
    return response.contentLength >= 0 ? response.contentLength : null;
  }

  void _checkCancelled() {
    if (_cancelled) {
      throw const DownloadCancelled();
    }
  }

  static String _stripPart(String path) {
    const String suffix = '.part';
    return path.endsWith(suffix)
        ? path.substring(0, path.length - suffix.length)
        : path;
  }
}
