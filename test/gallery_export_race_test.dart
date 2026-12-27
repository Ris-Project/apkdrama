import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:apexduanju/services/download/watermark_burn.dart';
import 'package:apexduanju/services/gallery_export.dart';

/// Uji race ekspor galeri: jalur unduhan baru (bakar watermark, berlangsung
/// lama di antrean native) vs jalur sinkronisasi migrasi di halaman Unduhan.
///
/// Bug lama: selama bakar masih berjalan file belum ditandai `.gallery`,
/// sinkronisasi memindai file itu dan mengekspor file ASLI TANPA watermark
/// → video galeri tanpa "Episode N RiswanTSM" (keluhan pengguna).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel wmChannel = MethodChannel('apexduanju/wm');
  const MethodChannel pathProviderChannel =
      MethodChannel('plugins.flutter.io/path_provider');

  late Directory tempDir;
  late Directory workDir;
  late List<String> wmBurnCalls;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('gallery_export_test');
    workDir = Directory('${tempDir.path}/downloads');
    await workDir.create(recursive: true);
    wmBurnCalls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (MethodCall call) async {
      if (call.method == 'getTemporaryDirectory') {
        return tempDir.path;
      }
      return null;
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(wmChannel, (MethodCall call) async {
      if (call.method == 'wmBurn') {
        wmBurnCalls.add(call.arguments['text'] as String);
        return true;
      }
      return null;
    });
    WatermarkBurn.androidPlatformOverride = true;
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(wmChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    WatermarkBurn.androidPlatformOverride = null;
    await tempDir.delete(recursive: true);
  });

  File newEpisodeFile(String name) {
    final File file = File('${workDir.path}/$name');
    file.writeAsStringSync('video-bytes');
    return file;
  }

  test('file yang sedang diproses tidak diambil alih jalur lain (race)',
      () async {
    final File video = newEpisodeFile('ep1.mp4');

    // Panggilan A "sedang memproses": tahan di tengah bakar memakai
    // completer, mensimulasikan antrean bakar native yang butuh waktu.
    final Completer<void> burnEntered = Completer<void>();
    final Completer<bool> burnRelease = Completer<bool>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(wmChannel, (MethodCall call) async {
      if (call.method == 'wmBurn') {
        wmBurnCalls.add(call.arguments['text'] as String);
        burnEntered.complete();
        return burnRelease.future;
      }
      return null;
    });

    final Future<bool> callA = GalleryExporter.exportDownloadedEpisode(
      filePath: video.path,
      dramaTitle: 'Drama Race',
      episodeNumber: 1,
    );

    // Tunggu sampai A benar-benar di tengah proses (bakar berjalan).
    await burnEntered.future;

    // Panggilan B (mis. dari sinkronisasi migrasi) untuk file yang sama
    // HARUS langsung false: tanpa bakar kedua, tanpa ekspor ganda.
    final bool callB = await GalleryExporter.exportDownloadedEpisode(
      filePath: video.path,
      dramaTitle: 'Drama Race',
      episodeNumber: 1,
    );
    expect(callB, isFalse);
    expect(wmBurnCalls.length, 1);

    // Lepaskan bakar A. Di host test saveVideo selalu false (bukan Android),
    // jadi A selesai dengan false — yang penting registry in-flight lepas.
    burnRelease.complete(true);
    expect(await callA, isFalse);

    // Setelah A selesai, panggilan baru untuk file yang sama diproses lagi
    // (bakar dipanggil sekali lagi) — registry tidak bocor/macet.
    final bool callC = await GalleryExporter.exportDownloadedEpisode(
      filePath: video.path,
      dramaTitle: 'Drama Race',
      episodeNumber: 1,
    );
    expect(wmBurnCalls.length, 2);
    expect(callC, isFalse);
  });

  test('ekspor mengirim baris watermark Episode N RiswanTSM', () async {
    final File video = newEpisodeFile('ep7.mp4');
    await GalleryExporter.exportDownloadedEpisode(
      filePath: video.path,
      dramaTitle: 'Drama Race',
      episodeNumber: 7,
    );
    expect(wmBurnCalls.single, 'Episode 7 © RiswanTSM');
  });
}
