import 'package:apexduanju/app_state/tv_prefs.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/focus_ring_overlay.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Persyaratan wajib outline fokus global:
///
/// - Outline kontrol yang di-scroll harus mengikuti (dulu hanya diukur sekali saat fokus berubah, koordinatnya mentok di tempat lama);
/// - Interaksi layar sentuh tidak boleh dipaksa highlight;
/// - Input teks menggambar kursornya sendiri, tanpa outline tambahan;
/// - Hanya dikontrol toggle "mode remote TV" (issue #88), tidak lagi melihat platform yang di-hardcode.
void main() {
  const Key buttonKey = Key('ring-target');

  setUp(() {
    // Strategi otomatis default di platform tes (Android) adalah sentuhan, garis tepi seharusnya tidak muncul.
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    // Kasus lama default outline tersedia: switch global defaultnya mati, buka sementara di sini, kembalikan saat selesai.
    tvControlModeNotifier.value = true;
  });

  tearDown(() {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
    tvControlModeNotifier.value = false;
  });

  /// Sumber toggle yang dibaca komponen outline bisa di-inject: di sini dipakai notifier lokal saja, tidak menyentuh global.
  Widget app(Widget home, {ValueListenable<bool>? tvControlEnabled}) {
    return MaterialApp(
      theme: AppTheme.light,
      builder: (BuildContext context, Widget? child) => FocusRingOverlay(
        tvControlEnabled: tvControlEnabled,
        child: child ?? const SizedBox.shrink(),
      ),
      home: home,
    );
  }

  Future<void> pumpScrollable(
    WidgetTester tester,
    Widget child, {
    ScrollController? controller,
    ValueListenable<bool>? tvControlEnabled,
  }) async {
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      app(
        Scaffold(
          body: ListView(
            controller: controller,
            children: <Widget>[child, const SizedBox(height: 1600)],
          ),
        ),
        tvControlEnabled: tvControlEnabled,
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder ringPainter() {
    return find.byWidgetPredicate(
      (Widget widget) =>
          widget is CustomPaint &&
          widget.painter.runtimeType.toString() == '_FocusRingPainter',
    );
  }

  Rect? ringRect(WidgetTester tester) {
    final Finder finder = ringPainter();
    if (finder.evaluate().isEmpty) {
      return null;
    }
    final CustomPaint paint = tester.widget<CustomPaint>(finder);
    return (paint.painter as dynamic).rect as Rect;
  }

  testWidgets('Setelah kontrol difokus di-scroll, outline ikut bergerak', (WidgetTester tester) async {
    final ScrollController controller = ScrollController();
    addTearDown(controller.dispose);
    await pumpScrollable(
      tester,
      ElevatedButton(
        key: buttonKey,
        onPressed: () {},
        child: const Text('目标'),
      ),
      controller: controller,
    );

    Focus.of(tester.element(find.text('目标'))).requestFocus();
    await tester.pumpAndSettle();

    expect(ringRect(tester), isNotNull);
    // Garis tepi digambar di RenderBox node fokus sendiri (sedikit lebih dalam dari kerangka tombol),
    // Jadi yang dibandingkan adalah posisi relatifnya terhadap tombol, bukan kesetaraan absolut.
    final double gap = ringRect(tester)!.top -
        tester.getTopLeft(find.byKey(buttonKey)).dy;

    controller.jumpTo(24);
    await tester.pumpAndSettle();

    final double movedTo = tester.getTopLeft(find.byKey(buttonKey)).dy;
    expect(movedTo, lessThan(-10), reason: 'Kontrol seharusnya sudah tergulung naik sebentar');
    expect(
      ringRect(tester)!.top,
      closeTo(movedTo + gap, 1),
      reason: 'Outline wajib mengikuti posisi setelah scroll, bukan mentok di koordinat lama',
    );
  });

  testWidgets('Outline mengikuti setelah perpindahan non-scroll dan perubahan jendela, saat idle tidak menjadwalkan frame sendiri', (tester) async {
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final offset = ValueNotifier<double>(0);
    addTearDown(offset.dispose);
    await tester.pumpWidget(app(Scaffold(
      body: Center(child: ValueListenableBuilder<double>(
        valueListenable: offset,
        builder: (_, value, child) => Transform.translate(
          offset: Offset(0, value), child: child,
        ),
        child: ElevatedButton(
          key: buttonKey, onPressed: () {}, child: const Text('目标'),
        ),
      )),
    )));
    Focus.of(tester.element(find.text('目标'))).requestFocus();
    await tester.pumpAndSettle();
    final original = ringRect(tester)!;
    offset.value = 40;
    await tester.pumpAndSettle();
    expect(ringRect(tester)!.top, closeTo(original.top + 40, 1));
    tester.view.physicalSize = const Size(400, 800);
    await tester.pumpAndSettle();
    expect(ringRect(tester)!.top, closeTo(original.top + 140, 1));
    expect(tester.binding.hasScheduledFrame, isFalse,
        reason: 'Mengamati frame yang sudah dirender tidak membuat UI idle terus menyegarkan');
  });

  testWidgets('Beralih ke interaksi layar sentuh menarik kembali outline fokus', (WidgetTester tester) async {
    await pumpScrollable(
      tester,
      ElevatedButton(
        key: buttonKey,
        onPressed: () {},
        child: const Text('目标'),
      ),
    );

    final FocusNode node = Focus.of(tester.element(find.text('目标')));
    node.requestFocus();
    await tester.pumpAndSettle();
    expect(ringPainter(), findsOneWidget, reason: 'Remote / keyboard-mouse harus menampilkan');

    // Saat tombol ditekan, akan beralih ke mode touch; di sini langsung beralih strategi, menggunakan jalur notifikasi yang sama.
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTouch;
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.highlightMode,
      FocusHighlightMode.touch,
      reason: 'Setelah strategi berganti mode seharusnya menjadi touch',
    );
    expect(ringPainter(), findsNothing);
  });

  testWidgets('Input difokus tidak menggambar outline fokus', (WidgetTester tester) async {
    await pumpScrollable(tester, const TextField());

    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();

    expect(FocusManager.instance.primaryFocus?.context, isNotNull);
    expect(ringPainter(), findsNothing, reason: 'Input hanya menampilkan kursornya sendiri');
  });

  testWidgets('Mode remote TV mati tidak menggambar outline (desktop default mati)', (WidgetTester tester) async {
    final ValueNotifier<bool> enabled = ValueNotifier<bool>(false);
    addTearDown(enabled.dispose);
    await pumpScrollable(
      tester,
      ElevatedButton(
        key: buttonKey,
        onPressed: () {},
        child: const Text('目标'),
      ),
      tvControlEnabled: enabled,
    );

    Focus.of(tester.element(find.text('目标'))).requestFocus();
    await tester.pumpAndSettle();

    expect(
      ringPainter(),
      findsNothing,
      reason: 'Toggle mati tidak menggambar outline di platform apa pun (issue #88)',
    );
  });

  testWidgets('Mode remote TV aktif, kontrol yang difokus digambar outline', (WidgetTester tester) async {
    final ValueNotifier<bool> enabled = ValueNotifier<bool>(true);
    addTearDown(enabled.dispose);
    await pumpScrollable(
      tester,
      ElevatedButton(
        key: buttonKey,
        onPressed: () {},
        child: const Text('目标'),
      ),
      tvControlEnabled: enabled,
    );

    Focus.of(tester.element(find.text('目标'))).requestFocus();
    await tester.pumpAndSettle();

    expect(ringPainter(), findsOneWidget, reason: 'Skenario remote butuh fokus yang terlihat');
    // Saat berjalan, mematikan saklar harus langsung berpengaruh, tidak perlu menunggu fokus berubah lagi.
    enabled.value = false;
    await tester.pumpAndSettle();
    expect(ringPainter(), findsNothing, reason: 'Mengubah toggle langsung efektif');
  });
}
