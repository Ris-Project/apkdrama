import 'package:apexduanju/player/screen_rotation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Transposisi MediaQuery milik ScreenRotationScope: size selalu ditranspos;
/// rotateInsets (palsu-lanskap Android) padding/viewPadding/viewInsets ikut
/// Rotasi kuartan siku (searah jarum jam: kiri←atas, atas←kanan, kanan←bawah, bawah←kiri),
/// Dan jendela itu sendiri sudah lanskap (sebagian model mengabaikan kunci potret) tidak diputar kedua kalinya.
void main() {
  tearDown(() {
    screenRotationTurns.value = 0;
  });

  /// Pasang scope di b MediaQuery eksplisit, untuk menangkap MediaQueryData yang sebenarnya terlihat di pohon turunan.
  Future<MediaQueryData> pumpCaptured(
    WidgetTester tester, {
    required int turns,
    required bool rotateInsets,
    required Size size,
    EdgeInsets padding = const EdgeInsets.fromLTRB(10, 20, 30, 40),
  }) async {
    screenRotationTurns.value = turns;
    MediaQueryData? captured;
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(
          size: size,
          padding: padding,
          viewPadding: padding,
          // Keyboard avoidance: bagian bawah 300, berikan viewInsets nilai yang unik dan dapat dibedakan.
          viewInsets: const EdgeInsets.only(bottom: 300),
        ),
        child: ScreenRotationScope(
          rotateInsets: rotateInsets,
          child: Builder(
            builder: (BuildContext context) {
              captured = MediaQuery.of(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    await tester.pump();
    return captured!;
  }

  testWidgets('Searah jarum jam 90°: size ditranspos, padding berputar menurut sudut siku', (tester) async {
    final MediaQueryData data = await pumpCaptured(
      tester,
      turns: 1,
      rotateInsets: true,
      size: const Size(400, 800),
    );
    expect(find.byType(RotatedBox), findsOneWidget);
    expect(data.size, const Size(800, 400));
    // Rotasi empat arah searah jarum jam: kiri=atas asli(20), atas=kanan asli(30), kanan=bawah asli(40), bawah=kiri asli(10).
    expect(data.padding, const EdgeInsets.fromLTRB(20, 30, 40, 10));
    expect(data.viewPadding, const EdgeInsets.fromLTRB(20, 30, 40, 10));
    // viewInsets 300 di bagian bawah diputar searah jarum jam ke tepi kanan. 
    expect(data.viewInsets, const EdgeInsets.fromLTRB(0, 0, 300, 0));
  });

  testWidgets('Berlawanan jarum jam 90°: padding berputar terbalik', (tester) async {
    final MediaQueryData data = await pumpCaptured(
      tester,
      turns: 3,
      rotateInsets: true,
      size: const Size(400, 800),
    );
    expect(data.size, const Size(800, 400));
    // Rotasi kuaternion berlawanan arah jarum jam: kiri=bawah asli(40), atas=kiri asli(10), kanan=atas asli(20), bawah=kanan asli(30).
    expect(data.padding, const EdgeInsets.fromLTRB(40, 10, 20, 30));
    expect(data.viewPadding, const EdgeInsets.fromLTRB(40, 10, 20, 30));
    // viewInsets 300 di bagian bawah diputar berlawanan arah jarum jam ke tepi kiri. 
    expect(data.viewInsets, const EdgeInsets.fromLTRB(300, 0, 0, 0));
  });

  testWidgets('Mode desktop (rotateInsets=false): hanya size diputar, padding tidak disentuh', (
    tester,
  ) async {
    final MediaQueryData data = await pumpCaptured(
      tester,
      turns: 1,
      rotateInsets: false,
      size: const Size(400, 800),
    );
    expect(find.byType(RotatedBox), findsOneWidget);
    expect(data.size, const Size(800, 400));
    expect(data.padding, const EdgeInsets.fromLTRB(10, 20, 30, 40));
    expect(data.viewInsets, const EdgeInsets.only(bottom: 300));
  });

  testWidgets('Mode Android jendela sudah lanskap: tidak diputar kedua kali, size/padding apa adanya', (
    tester,
  ) async {
    final MediaQueryData data = await pumpCaptured(
      tester,
      turns: 1,
      rotateInsets: true,
      size: const Size(800, 400),
    );
    expect(find.byType(RotatedBox), findsNothing);
    expect(data.size, const Size(800, 400));
    expect(data.padding, const EdgeInsets.fromLTRB(10, 20, 30, 40));
  });

  testWidgets('turns=0: diteruskan apa adanya', (tester) async {
    final MediaQueryData data = await pumpCaptured(
      tester,
      turns: 0,
      rotateInsets: true,
      size: const Size(400, 800),
    );
    expect(find.byType(RotatedBox), findsNothing);
    expect(data.size, const Size(400, 800));
    expect(data.padding, const EdgeInsets.fromLTRB(10, 20, 30, 40));
  });
}
