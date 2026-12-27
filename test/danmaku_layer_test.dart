import 'package:apexduanju/app_state/danmaku_prefs.dart';
import 'package:apexduanju/models/danmaku_cue.dart';
import 'package:apexduanju/widgets/danmaku_layer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Saat pause jam danmaku berhenti di posisi pemutaran saat ini, tidak maju mengikuti waktu berlalu', () {
    const Duration base = Duration(seconds: 5);
    const Duration baseAtTick = Duration(seconds: 1);
    const Duration tickNow = Duration(seconds: 3);

    expect(
      danmakuClockAt(
        base: base,
        baseAtTick: baseAtTick,
        tickNow: tickNow,
        playing: false,
      ),
      base,
    );
    // Saat memutar, lakukan interpolasi berdasarkan waktu berlalu antara pembaruan posisi aktual.
    expect(
      danmakuClockAt(
        base: base,
        baseAtTick: baseAtTick,
        tickNow: tickNow,
        playing: true,
      ),
      const Duration(seconds: 7),
    );
    // Saat memutar dengan kecepatan lebih, tween juga maju dengan kecepatan yang sama untuk menghindari ketinggalan progress bar.
    expect(
      danmakuClockAt(
        base: base,
        baseAtTick: baseAtTick,
        tickNow: tickNow,
        playing: true,
        rate: 2.0,
      ),
      const Duration(seconds: 9),
    );
  });

  test('Ponsel potret dipusatkan menurut rasio video, danmaku menghindari letterbox atas-bawah', () {
    final Rect rect = danmakuVideoRect(
      area: const Size(360, 800),
      videoWidth: 1920,
      videoHeight: 1080,
    );
    expect(rect.width, 360);
    expect(rect.height, closeTo(202.5, 0.01));
    // Posisi tengah vertikal: bagian atas dibiarkan untuk status bar dan title bar, bagian bawah untuk control bar.
    expect(rect.top, closeTo(298.75, 0.01));
  });

  test('Ukuran video tak diketahui danmaku memakai seluruh area tersedia', () {
    final Rect rect = danmakuVideoRect(
      area: const Size(360, 800),
      videoWidth: 0,
      videoHeight: 0,
    );
    expect(rect, const Rect.fromLTWH(0, 0, 360, 800));
  });

  testWidgets('Layer danmaku maju mengikuti posisi pemutaran tanpa melempar pengecualian', (WidgetTester tester) async {
    final ValueNotifier<Duration> position = ValueNotifier<Duration>(
      Duration.zero,
    );
    final ValueNotifier<bool> playing = ValueNotifier<bool>(true);
    addTearDown(position.dispose);
    addTearDown(playing.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 300,
            child: DanmakuLayer(
              cues: const <DanmakuCue>[
                DanmakuCue(text: '第一条弹幕', offsetMs: 0),
                DanmakuCue(text: '第二条弹幕，稍长一点', offsetMs: 1200),
                DanmakuCue(text: '第三条弹幕', offsetMs: 3000),
              ],
              position: position,
              playing: playing,
            ),
          ),
        ),
      ),
    );

    // Lanjutkan posisi secara berurutan: masuk, tengah, meninggalkan jendela, menimpa cabang gambar.
    for (final int ms in <int>[0, 600, 1600, 4000, 12000]) {
      position.value = Duration(milliseconds: ms);
      await tester.pump(const Duration(milliseconds: 16));
    }

    expect(tester.takeException(), isNull);
    expect(find.byType(DanmakuLayer), findsOneWidget);
  });

  testWidgets('Danmaku atas-bawah disusun ulang menurut parameter baru tanpa melempar pengecualian', (WidgetTester tester) async {
    final ValueNotifier<Duration> position = ValueNotifier<Duration>(
      Duration.zero,
    );
    final ValueNotifier<bool> playing = ValueNotifier<bool>(true);
    addTearDown(position.dispose);
    addTearDown(playing.dispose);

    Widget buildLayer(DanmakuArea area, double fontSize) {
      return MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 300,
            child: DanmakuLayer(
              cues: const <DanmakuCue>[
                DanmakuCue(text: '顶部弹幕', offsetMs: 0),
                DanmakuCue(text: '会话弹幕', offsetMs: 1500),
              ],
              position: position,
              playing: playing,
              area: area,
              fontSize: fontSize,
            ),
          ),
        ),
      );
    }

    await tester.pumpWidget(buildLayer(DanmakuArea.top, 13));
    position.value = const Duration(milliseconds: 100);
    await tester.pump(const Duration(milliseconds: 16));

    await tester.pumpWidget(buildLayer(DanmakuArea.bottom, 19));
    position.value = const Duration(milliseconds: 1600);
    await tester.pump(const Duration(milliseconds: 16));

    expect(tester.takeException(), isNull);
  });

  test('Deviasi posisi dilengkapi linear dalam 300ms', () {
    expect(
      danmakuCorrectionProgress(
        startedAt: Duration.zero,
        now: Duration.zero,
        window: const Duration(milliseconds: 300),
      ),
      0,
    );
    expect(
      danmakuCorrectionProgress(
        startedAt: Duration.zero,
        now: const Duration(milliseconds: 150),
        window: const Duration(milliseconds: 300),
      ),
      closeTo(0.5, 0.001),
    );
    expect(
      danmakuCorrectionProgress(
        startedAt: Duration.zero,
        now: const Duration(milliseconds: 300),
        window: const Duration(milliseconds: 300),
      ),
      1,
    );
    expect(
      danmakuCorrectionProgress(
        startedAt: Duration.zero,
        now: const Duration(seconds: 1),
        window: const Duration(milliseconds: 300),
      ),
      1,
    );
  });

  testWidgets('Lonjakan balik kecil posisi tidak teleport, menyusul mulus dalam 300ms', (WidgetTester tester) async {
    final ValueNotifier<Duration> position = ValueNotifier<Duration>(
      Duration.zero,
    );
    final ValueNotifier<bool> playing = ValueNotifier<bool>(true);
    addTearDown(position.dispose);
    addTearDown(playing.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 300,
            child: DanmakuLayer(
              cues: const <DanmakuCue>[DanmakuCue(text: '平滑', offsetMs: 0)],
              position: position,
              playing: playing,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    final dynamic state = tester.state(find.byType(DanmakuLayer));
    final Duration before = state.clockForTest as Duration;

    // Pemutar posisi tertinggal 200ms dari jam interpolasi: tidak bisa langsung kembali, hanya bisa dikoreksi sedikit.
    position.value = const Duration(milliseconds: 300);
    await tester.pump(const Duration(milliseconds: 16));
    final Duration after = state.clockForTest as Duration;
    expect((after - before).abs(), lessThan(const Duration(milliseconds: 50)));

    // Menyusul selisih dalam 300ms.
    await tester.pump(const Duration(milliseconds: 300));
    final Duration caughtUp = state.clockForTest as Duration;
    expect(caughtUp, greaterThanOrEqualTo(const Duration(milliseconds: 580)));
  });

  testWidgets('Danmaku pada saat sama tidak dipaksa menumpuk jalur, melebihi jumlah jalur langsung dibuang', (WidgetTester tester) async {
    final ValueNotifier<Duration> position = ValueNotifier<Duration>(
      Duration.zero,
    );
    final ValueNotifier<bool> playing = ValueNotifier<bool>(true);
    addTearDown(position.dispose);
    addTearDown(playing.dispose);

    final List<DanmakuCue> cues = List<DanmakuCue>.generate(
      20,
      (int i) => DanmakuCue(text: 'Danmaku $i', offsetMs: 0),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 300,
            child: DanmakuLayer(
              cues: cues,
              position: position,
              playing: playing,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final dynamic state = tester.state(find.byType(DanmakuLayer));
    final int count = state.layoutCountForTest as int;
    final List<double> tops = state.layoutTopsForTest as List<double>;
    expect(count, lessThanOrEqualTo(5));
    expect(tops.toSet().length, tops.length);
  });

  testWidgets('Danmaku sangat panjang dipotong menurut lebar tersedia', (WidgetTester tester) async {
    final ValueNotifier<Duration> position = ValueNotifier<Duration>(
      Duration.zero,
    );
    final ValueNotifier<bool> playing = ValueNotifier<bool>(true);
    addTearDown(position.dispose);
    addTearDown(playing.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 300,
            child: DanmakuLayer(
              cues: <DanmakuCue>[DanmakuCue(text: '长' * 300, offsetMs: 0)],
              position: position,
              playing: playing,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final dynamic state = tester.state(find.byType(DanmakuLayer));
    final List<double> widths = state.layoutWidthsForTest as List<double>;
    expect(widths, isNotEmpty);
    expect(widths.single, lessThanOrEqualTo(400 * 0.75 + 1));
  });

  testWidgets('Tanpa danmaku tidak membangun layer gambar', (WidgetTester tester) async {
    final ValueNotifier<Duration> position = ValueNotifier<Duration>(
      Duration.zero,
    );
    final ValueNotifier<bool> playing = ValueNotifier<bool>(true);
    addTearDown(position.dispose);
    addTearDown(playing.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DanmakuLayer(
            cues: const <DanmakuCue>[],
            position: position,
            playing: playing,
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    // Hanya lihat di dalam layer danmaku: Material/Scaffold juga punya CustomPaint-nya sendiri.
    expect(
      find.descendant(
        of: find.byType(DanmakuLayer),
        matching: find.byType(CustomPaint),
      ),
      findsNothing,
    );
  });
}
