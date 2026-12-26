// Konfigurasi global flutter_test: muat font asli agar metrik teks widget
// test mendekati perangkat nyata. Tanpa ini, flutter test memakai font Ahem
// yang menghitung SEMUA karakter selebar fontSize — teks Bahasa Indonesia
// (Latin, banyak huruf) menjadi jauh lebih lebar daripada aslinya sehingga
// banyak tes layout gagal padahal di perangkat nyata tidak overflow.
//
// Font diambil dari artefak Material milik Flutter SDK (Apache License 2.0,
// lihat https://github.com/google/fonts/tree/main/ofl/roboto untuk keterangan
// lisensi Roboto).
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  await _loadFont('Roboto', <String>[
    'test/fonts/Roboto-Regular.ttf',
    'test/fonts/Roboto-Medium.ttf',
    'test/fonts/Roboto-Bold.ttf',
  ]);
  await _loadFont('MaterialIcons', <String>[
    'test/fonts/MaterialIcons-Regular.otf',
  ]);
  await testMain();
}

Future<void> _loadFont(String family, List<String> paths) async {
  final FontLoader loader = FontLoader(family);
  for (final String path in paths) {
    final File file = File(path);
    if (!file.existsSync()) {
      continue;
    }
    final Uint8List bytes = file.readAsBytesSync();
    loader.addFont(Future<ByteData>.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
}
