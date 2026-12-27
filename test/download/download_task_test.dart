import 'dart:io';
import 'dart:typed_data';

import 'package:apexduanju/services/download/download_media.dart';
import 'package:apexduanju/services/download/download_task.dart';
import 'package:flutter_test/flutter_test.dart';

import '../dlna/cenc_test_support.dart';

void main() {
  const List<int> key = <int>[
    0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37, //
    0x38, 0x39, 0x61, 0x62, 0x63, 0x64, 0x65, 0x66,
  ];
  const String keyHex = '30313233343536373839616263646566';
  const String userAgent = 'official-ua';

  late HttpServer upstream;
  late Uint8List bytes;
  int requests = 0;

  setUp(() async {
    requests = 0;
    upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    upstream.listen((HttpRequest request) async {
      requests++;
      expect(
        request.headers.value(HttpHeaders.userAgentHeader),
        userAgent,
        reason: 'Menarik dari sumber wajib membawa UA resmi',
      );
      final HttpResponse out = request.response;
      final String? range = request.headers.value(HttpHeaders.rangeHeader);
      // Untuk kasus pembatalan, perlu membatalkan permintaan yang sedang menunggu jaringan: setiap permintaan sedikit ditunda.
      await Future<void>.delayed(const Duration(milliseconds: 30));
      if (range != null && range.startsWith('bytes=')) {
        final List<String> parts = range.substring(6).split('-');
        final int start = int.parse(parts[0]);
        final int end = parts[1].isEmpty
            ? bytes.length - 1
            : int.parse(parts[1]).clamp(start, bytes.length - 1);
        out.statusCode = HttpStatus.partialContent;
        out.headers
          ..set(HttpHeaders.contentLengthHeader, end - start + 1)
          ..set(HttpHeaders.contentRangeHeader,
              'bytes $start-$end/${bytes.length}');
        out.add(bytes.sublist(start, end + 1));
      } else {
        out.headers
          ..set(HttpHeaders.contentLengthHeader, bytes.length)
          ..set(HttpHeaders.contentRangeHeader, 'bytes 0-${bytes.length - 1}/${bytes.length}');
        out.statusCode = HttpStatus.partialContent;
        out.add(bytes);
      }
      await out.close();
    });
  });

  tearDown(() async {
    await upstream.close(force: true);
  });

  Future<DownloadTask> task(String name, DownloadMedia media,
      {int chunkSize = 512}) async {
    final Directory dir =
        await Directory.systemTemp.createTemp('apexdl_test');
    addTearDown(() async {
      try {
        await dir.delete(recursive: true);
      } catch (_) {
        // Pada Windows, penanganan handle memiliki delay, jika tidak bisa dihapus maka biarkan di direktori sementara sistem.
      }
    });
    return DownloadTask(
      media: media,
      userAgent: userAgent,
      partFile: File('${dir.path}${Platform.pathSeparator}$name.mp4.part'),
      chunkSize: chunkSize,
    );
  }

  test('Hasil dekripsi unduhan tersegmentasi stream terenkripsi konsisten dengan blok utuh (blok kecil melintasi batas sampel)', () async {
    const List<List<int>> spans = <List<int>>[
      <int>[5, 10, 25, 0],
      <int>[0, 33],
      <int>[1, 49],
    ];
    //offset media harus dihitung menggunakan yang sama spans: ukuran moov berubah sesuai tabel subsampel.
    final int offset = cencTestFile(key, spans).media;
    final (:Uint8List file, :Uint8List plain, :int media) = cencTestFile(
      key,
      spans,
      chunkOffsets: <int>[offset, offset + 73 + 8],
    );
    bytes = file;
    final DownloadTask t = await task(
      'enc',
      DownloadMedia(
        upstream: Uri.parse('http://127.0.0.1:${upstream.port}/v.mp4'),
        contentKeyHex: keyHex,
        definition: '720p',
      ),
    );
    final File done = await t.run();
    final Uint8List got = await done.readAsBytes();
    // Hasil = seluruh file (moov ditulis ulang, media di-dekripsi), panjang tetap.
    expect(got.length, file.length);
    //payload mdat harus konsisten dengan plaintext yang diharapkan.
    expect(
      Uint8List.sublistView(got, media, media + plain.length),
      plain,
    );
    // moov tidak lagi membawa flag enkripsi (encv → avc1), kriteria yang sama dengan tes tata letak. 
    final String header = String.fromCharCodes(got.take(media));
    expect(header, contains('avc1'));
    expect(header, isNot(contains('encv')));
    expect(header, isNot(contains('senc')));
    expect(done.path.endsWith('.mp4'), isTrue);
    // Potongan kecil harus memicu beberapa permintaan (dengan ukuran blok default 1MB, file ini hanya memerlukan 1-2 permintaan).
    expect(requests, greaterThan(2));
  });

  test('Stream plaintext tersimpan apa adanya, total dari Content-Range', () async {
    bytes = Uint8List.fromList(List<int>.generate(9000, (i) => i & 0xff));
    final DownloadTask t = await task(
      'plain',
      DownloadMedia(
        upstream: Uri.parse('http://127.0.0.1:${upstream.port}/v.mp4'),
        contentKeyHex: '',
        definition: '720p',
      ),
    );
    double? last;
    final File done = await t.run(onProgress: (p) => last = p.fraction);
    expect(await done.readAsBytes(), bytes);
    expect(last, 1.0);
  });

  test('Membatalkan tugas melempar DownloadCancelled dan menghapus setengah jadi', () async {
    bytes = cencTestFile(key, null).file;
    // Ubah ke blok 64 byte, pastikan callback progress sebelum selesai, pembatalan jatuh ke dalam tunggu jaringan.
    final DownloadTask t = await task(
      'cancel',
      DownloadMedia(
        upstream: Uri.parse('http://127.0.0.1:${upstream.port}/v.mp4'),
        contentKeyHex: keyHex,
        definition: '720p',
      ),
      chunkSize: 64,
    );
    int rounds = 0;
    await expectLater(
      t.run(onProgress: (_) {
        rounds++;
        if (rounds == 1) {
          t.cancel();
        }
      }),
      throwsA(isA<DownloadCancelled>()),
    );
    expect(File(t.partFile.path).existsSync(), isFalse,
        reason: 'Setelah batal setengah jadi .part seharusnya sudah terhapus');
  });
}
