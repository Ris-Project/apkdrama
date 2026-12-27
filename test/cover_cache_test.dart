import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/services/cover_cache.dart';
import 'package:apexduanju/widgets/poster_artwork.dart';

/// PNG transparan 1x1, cukup agar ImageProvider berhasil dekode.
final List<int> _pngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk'
  'YPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

/// Menulis satu PNG sementara secara sinkron. Widget test default berjalan di fake clock, file IO asinkron tidak akan kembali.
File _writePng(String name) {
  final File file = File(
    '${Directory.systemTemp.path}${Platform.pathSeparator}'
    'apex_cover_$name.png',
  );
  file.writeAsBytesSync(_pngBytes, flush: true);
  addTearDown(file.delete);
  return file;
}

/// Fungsi ambil gambar yang hanya mencatat permintaan dan mengembalikan file tetap, tidak menyentuh implementasi cache disk.
Stream<File> Function(String url, String key) _recordingFetch({
  List<(String url, String key)>? requests,
  Object? failWith,
}) {
  return (String url, String key) async* {
    requests?.add((url, key));
    if (failWith != null) {
      throw failWith;
    }
    yield _writePng('${identityHashCode(requests)}_${requests?.length}');
  };
}

/// Path file sampul yang sedang tampil; saat dekode menurut lebar, lapisan luar membungkus satu lapis ResizeImage.
String _shownPath(WidgetTester tester) {
  final Image image = tester.widget<Image>(find.byType(Image));
  ImageProvider provider = image.image;
  if (provider is ResizeImage) {
    provider = provider.imageProvider;
  }
  return (provider as FileImage).file.path;
}

/// Bolak-balik antara clock nyata dan fake clock beberapa ronde: baca file, dekode adalah IO nyata, callback menunggu
/// waktu, microtask setelah callback juga harus di-flush dengan pump.
Future<void> _settle(WidgetTester tester) async {
  for (int i = 0; i < 5; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await tester.pump();
  }
}

void _useCoverCache(Stream<File> Function(String url, String key) fetch) {
  final CoverCache original = CoverCache.instance;
  CoverCache.instance = CoverCache.forTesting(fetch);
  addTearDown(() => CoverCache.instance = original);
}

Drama _drama({String id = 's1', String coverUrl = 'https://cdn/a.png'}) {
  return Drama(
    id: id,
    title: '测试剧',
    kind: '短剧',
    category: '都市',
    tags: const <String>[],
    episodes: 1,
    rating: 9.0,
    viewers: '1万',
    description: '',
    coverColors: const <Color>[Colors.red, Colors.blue, Colors.green],
    episodeTitles: const <String>[],
    coverUrl: coverUrl,
  );
}

void main() {
  testWidgets('Kunci cache sampul memakai ID drama, bukan alamat bersignature', (WidgetTester tester) async {
    final List<(String url, String key)> requests = <(String, String)>[];
    _useCoverCache(_recordingFetch(requests: requests));

    await tester.pumpWidget(
      MaterialApp(
        home: PosterArtwork(drama: _drama(coverUrl: 'https://cdn/a?sig=1')),
      ),
    );
    await tester.pump();
    await tester.pumpWidget(
      MaterialApp(
        home: PosterArtwork(drama: _drama(coverUrl: 'https://cdn/a?sig=2')),
      ),
    );
    await tester.pump();

    expect(
      requests.map(((String url, String key) r) => r.$2).toList(),
      <String>['cover:s1', 'cover:s1'],
    );
  });

  testWidgets('Gagal membaca cache senyap fallback ke placeholder gradasi, tanpa melempar pengecualian', (WidgetTester tester) async {
    _useCoverCache(_recordingFetch(failWith: const SocketException('断网')));

    await tester.pumpWidget(MaterialApp(home: PosterArtwork(drama: _drama())));
    await tester.pump();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('Saat kedaluwarsa tampilkan sampul lama dulu, sampul baru tiba baru diganti', (WidgetTester tester) async {
    // Seluruh blok dijalankan di jam aktual: membaca file, dekode adalah IO aktual, di bawah jam palsu tidak akan pernah selesai,
    // File gambar juga akan terus digunakan.
    await tester.runAsync(() async {
      final StreamController<File> stream = StreamController<File>();
      addTearDown(stream.close);
      _useCoverCache((_, _) => stream.stream);
      final File oldFile = _writePng('old');
      final File newFile = _writePng('new');

      await tester.pumpWidget(
        MaterialApp(home: PosterArtwork(drama: _drama())),
      );
      stream.add(oldFile);
      await _settle(tester);
      expect(_shownPath(tester), oldFile.path);

      stream.add(newFile);
      await _settle(tester);
      expect(_shownPath(tester), newFile.path);

      // Gagal mengunduh ulang: sampul yang sudah ditampilkan tetap diam, tidak kembali ke placeholder yang berkedip.
      stream.addError(const SocketException('断网'));
      await _settle(tester);
      expect(_shownPath(tester), newFile.path);
      expect(tester.takeException(), isNull);

      // On Windows when image file is locked by reader, component destruction and decode cleanup required before deletion.
      await tester.pumpWidget(const SizedBox());
      await _settle(tester);
    });
  });
}
