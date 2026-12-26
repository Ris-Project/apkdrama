import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:apexduanju/services/download/watermark_burn.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel = MethodChannel('apexduanju/wm');

  tearDown(() {
    WatermarkBurn.androidPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('WatermarkBurn', () {
    test('teks watermark adalah RiswanTSM', () {
      expect(WatermarkBurn.watermarkText, 'RiswanTSM');
    });

    test('brand tengah-atas adalah Wartamax', () {
      expect(WatermarkBurn.wartamaxBrand, 'Wartamax');
    });

    test('teks episode mengikuti nomor episode', () {
      expect(WatermarkBurn.episodeText(1), 'Wartamax Episode 1');
      expect(WatermarkBurn.episodeText(12), 'Wartamax Episode 12');
    });

    test('baris gabungan sejajar: Wartamax Episode N • RiswanTSM', () {
      // Permintaan pengguna: RiswanTSM & Episode dirapatkan SEJAJAR jadi
      // satu baris, bukan dua teks di dua sudut berbeda.
      expect(WatermarkBurn.combinedLine(1), 'Wartamax Episode 1 • RiswanTSM');
      expect(WatermarkBurn.combinedLine(25), 'Wartamax Episode 25 • RiswanTSM');
      // Baris gabungan memuat episodeText & watermarkText apa adanya.
      expect(WatermarkBurn.combinedLine(7), contains(WatermarkBurn.episodeText(7)));
      expect(WatermarkBurn.combinedLine(7), contains(WatermarkBurn.watermarkText));
    });

    test('platform non-Android langsung false tanpa menyentuh channel', () async {
      // androidPlatformOverride null → host test (Linux) bukan Android.
      final List<String> called = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        called.add(call.method);
        return true;
      });
      expect(await WatermarkBurn.burn('/in.mp4', '/out.mp4'), isFalse);
      expect(called, isEmpty);
    });

    test('channel menjawab true → burn sukses', () async {
      WatermarkBurn.androidPlatformOverride = true;
      List<MethodCall>? calls;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        (calls ??= <MethodCall>[]).add(call);
        return call.method == 'wmBurn';
      });
      final bool ok = await WatermarkBurn.burn('/in.mp4', '/out.mp4');
      expect(ok, isTrue);
      final List<MethodCall> sent = calls ?? <MethodCall>[];
      expect(sent.single.method, 'wmBurn');
      expect(sent.single.arguments['input'], '/in.mp4');
      expect(sent.single.arguments['output'], '/out.mp4');
      expect(sent.single.arguments['text'], 'RiswanTSM');
      // Tanpa topText: argumen tengah-atas kosong (tidak dirender native).
      expect(sent.single.arguments['topText'], '');
      expect(sent.single.arguments['jobId'], '/out.mp4');
    });

    test('topText ikut dikirim via channel', () async {
      WatermarkBurn.androidPlatformOverride = true;
      List<MethodCall>? calls;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        (calls ??= <MethodCall>[]).add(call);
        return call.method == 'wmBurn';
      });
      final bool ok = await WatermarkBurn.burn(
        '/in.mp4',
        '/out.mp4',
        topText: WatermarkBurn.episodeText(3),
      );
      expect(ok, isTrue);
      final List<MethodCall> sent = calls ?? <MethodCall>[];
      expect(sent.single.method, 'wmBurn');
      expect(sent.single.arguments['text'], 'RiswanTSM');
      expect(sent.single.arguments['topText'], 'Wartamax Episode 3');
    });

    test('channel menjawab false → burn gagal tanpa melempar', () async {
      WatermarkBurn.androidPlatformOverride = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async => false);
      expect(await WatermarkBurn.burn('/in.mp4', '/out.mp4'), isFalse);
    });

    test('channel tidak terpasang (MissingPlugin) → false tanpa melempar', () async {
      WatermarkBurn.androidPlatformOverride = true;
      expect(await WatermarkBurn.burn('/in.mp4', '/out.mp4'), isFalse);
    });

    test('PlatformException dari channel → false tanpa melempar', () async {
      WatermarkBurn.androidPlatformOverride = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        throw PlatformException(code: 'boom');
      });
      expect(await WatermarkBurn.burn('/in.mp4', '/out.mp4'), isFalse);
    });
  });
}
