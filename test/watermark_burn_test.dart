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
    test('brand watermark adalah RiswanTSM', () {
      expect(WatermarkBurn.watermarkText, 'RiswanTSM');
    });

    test('satu baris watermark: Episode N © RiswanTSM', () {
      // Permintaan pengguna: "Episode 1 RiswanTSM" kini jadi
      // "Episode 1 © RiswanTSM" — ada simbol © sebelum merek,
      // satu banner rapi di bagian tengah (sama di APK dan di galeri).
      expect(WatermarkBurn.watermarkLine(1), 'Episode 1 © RiswanTSM');
      expect(WatermarkBurn.watermarkLine(12), 'Episode 12 © RiswanTSM');
      expect(
        WatermarkBurn.watermarkLine(1),
        contains(WatermarkBurn.watermarkSeparator),
      );
      expect(WatermarkBurn.watermarkLine(1), contains(WatermarkBurn.watermarkText));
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
      expect(sent.single.arguments['jobId'], '/out.mp4');
    });

    test('baris watermark dikirim utuh via channel', () async {
      WatermarkBurn.androidPlatformOverride = true;
      List<MethodCall>? calls;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        (calls ??= <MethodCall>[]).add(call);
        return call.method == 'wmBurn';
      });
      final String line = WatermarkBurn.watermarkLine(3);
      final bool ok = await WatermarkBurn.burn('/in.mp4', '/out.mp4', text: line);
      expect(ok, isTrue);
      final List<MethodCall> sent = calls ?? <MethodCall>[];
      expect(sent.single.method, 'wmBurn');
      expect(sent.single.arguments['text'], 'Episode 3 © RiswanTSM');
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
