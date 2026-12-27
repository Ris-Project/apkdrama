import 'package:apexduanju/widgets/carousel_key_handler.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Tombol kiri-kanan carousel atas: hanya bila carousel memegang fokus sendiri baru mengganti halaman.
///
/// Saat fokus ada di kartu dalam carousel, tombol bubble dulu ke Focus milik carousel; tanpa menilai
/// `hasPrimaryFocus` akan menelan tombol kiri/kanan pada kartu dan membalik halaman — bagi pengguna tampak
/// "Tombol arah ditekan, halaman ikut bergeser"。
///
/// Di sini dipasang [CarouselKeyHandler] yang nyata: carousel beranda hanya dirender di mobile
/// (`HomeScreen` menilai platform lewat Platform `dart:io`), milik desktop / CI Linux
/// Di test halaman penuh sama sekali tidak ada PageView, jadi tidak bisa mengandalkan beranda untuk regresi ini.
void main() {
  late PageController controller;

  setUp(() {
    controller = PageController();
  });

  tearDown(() {
    controller.dispose();
  });

  Future<void> pumpCarousel(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              height: 240,
              child: CarouselKeyHandler(
                controller: controller,
                count: 3,
                child: PageView.builder(
                  controller: controller,
                  itemCount: 3,
                  itemBuilder: (BuildContext context, int index) {
                    return InkWell(
                      onTap: () {},
                      child: Center(child: Text('卡片 $index')),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder card(int index) => find.text('卡片 $index');

  /// Node Focus luaran untuk carousel (leluhur Focus terdekat dari PageView).
  FocusNode handlerNode(WidgetTester tester) =>
      Focus.of(tester.element(find.byType(PageView)));

  testWidgets('Carousel memegang fokus sendiri, tombol kiri-kanan mengganti halaman', (WidgetTester tester) async {
    await pumpCarousel(tester);
    final FocusNode node = handlerNode(tester);
    node.requestFocus();
    await tester.pump();
    expect(node.hasPrimaryFocus, isTrue, reason: 'Fokus seharusnya tetap di carousel');
    expect(controller.page, 0);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(controller.page, 1, reason: 'Carousel memegang fokus: → harus mengganti ke halaman berikutnya');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(controller.page, 0, reason: '← harus membalik ke halaman sebelumnya');

    // Di halaman utama, menekan ← sudah di batas: tidak boleh melebihi batas, dan juga tidak boleh melempar exception.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(controller.page, 0, reason: 'Sudah di halaman pertama ← tidak melewati batas');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Fokus di kartu carousel: tombol kiri-kanan tidak membuat carousel ganti halaman', (
    WidgetTester tester,
  ) async {
    await pumpCarousel(tester);
    final FocusNode cardNode = Focus.of(tester.element(card(0)));
    cardNode.requestFocus();
    await tester.pump();
    expect(cardNode.hasPrimaryFocus, isTrue, reason: 'Fokus seharusnya sudah di kartu');
    expect(handlerNode(tester).hasPrimaryFocus, isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();

    expect(controller.page, 0, reason: 'Fokus di kartu anak: carousel tidak boleh mengganti halaman');
    expect(
      FocusManager.instance.primaryFocus,
      same(cardNode),
      reason: 'Tombol tidak boleh ditelan carousel, fokus tetap di kartu',
    );
    expect(tester.takeException(), isNull);
  });
}
