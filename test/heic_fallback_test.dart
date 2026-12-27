// Test khusus fallback sampul HEIC: penentuan format + perilaku fallback, reuse dan pelepasan resource komponen sampul.
// Rantai FFI→libheif bergantung pada DLL yang dibundel; di sini verifikasi lifecycle komponen dan manajemen state lewat injeksi test.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/data/mappers.dart' show paletteFor;
import 'package:apexduanju/services/heic_fallback.dart';
import 'package:apexduanju/services/cover_cache.dart';
import 'package:apexduanju/widgets/poster_artwork.dart';

Drama _testDrama(String id, {String coverUrl = 'http://example.com/c.heic'}) {
  return Drama(
    id: id,
    title: '测试剧$id',
    kind: '短剧',
    category: '短剧',
    tags: const <String>['短剧'],
    episodes: 1,
    rating: 0,
    viewers: '',
    description: '',
    coverColors: paletteFor('测试剧$id'),
    episodeTitles: const <String>[],
    coverUrl: coverUrl,
  );
}

HeicDecodeResult _rgbaResult(int width, int height) {
  return HeicDecodeResult(
    width: width,
    height: height,
    rgba: Uint8List(width * height * 4)..fillRange(0, width * height * 4, 255),
  );
}

Future<void> _settleRealIo(WidgetTester tester, {int rounds = 8}) async {
  for (int i = 0; i < rounds; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await tester.pump();
  }
}

/// Box ftyp standar: size(4) + 'ftyp'(4) + major_brand(4) + minor_version(4) + compatible brands.
Uint8List _ftypBox({
  String major = 'heic',
  List<String> minorVersion = const ['\u0000\u0000\u0000\u0000'],
  List<String> compat = const [],
}) {
  final Uint8List b = Uint8List(16 + compat.length * 4);
  final int size = b.length;
  b[0] = (size >> 24) & 0xFF;
  b[1] = (size >> 16) & 0xFF;
  b[2] = (size >> 8) & 0xFF;
  b[3] = size & 0xFF;
  b.setAll(4, 'ftyp'.codeUnits);
  b.setAll(8, major.codeUnits);
  for (int i = 0; i < minorVersion.length; i++) {
    b.setAll(12 + i * 4, minorVersion[i].codeUnits);
  }
  for (int i = 0; i < compat.length; i++) {
    b.setAll(16 + i * 4, compat[i].codeUnits);
  }
  return b;
}

void main() {
  group('Penilaian format looksLikeHeic', () {
    test('Brand utama heic/mif1 langsung kena', () {
      expect(looksLikeHeic(_ftypBox(major: 'heic')), isTrue);
      expect(looksLikeHeic(_ftypBox(major: 'mif1')), isTrue);
      expect(looksLikeHeic(_ftypBox(major: 'heix')), isTrue);
    });

    test('Brand utama nilai generik, compatible brands mengandung heic juga kena', () {
      expect(
        looksLikeHeic(_ftypBox(major: 'mp42', compat: ['isom', 'heic'])),
        isTrue,
      );
    });

    test('MP4 murni (isom/mp42, tanpa brand HEIF) tidak kena', () {
      expect(
        looksLikeHeic(_ftypBox(major: 'isom', compat: ['mp42'])),
        isFalse,
      );
    });

    test('Field minor_version kebetulan byte brand tidak salah deteksi', () {
      // Offset 12 adalah minor_version bukan kompatibilitas brand, tidak boleh dianggap sebagai heic.
      expect(
        looksLikeHeic(_ftypBox(major: 'isom', minorVersion: ['heic'])),
        isFalse,
      );
    });

    test('Header JPEG (FF D8 FF) tidak kena', () {
      final Uint8List jpeg = Uint8List(16);
      jpeg[0] = 0xFF;
      jpeg[1] = 0xD8;
      jpeg[2] = 0xFF;
      expect(looksLikeHeic(jpeg), isFalse);
    });

    test('Terpotong sampai kurang 12 byte tidak kena', () {
      expect(looksLikeHeic(_ftypBox().sublist(0, 8)), isFalse);
      expect(looksLikeHeic(Uint8List(0)), isFalse);
    });

    test('Panjang box ftyp tidak normal (melewati batas atas) tidak kena', () {
      final Uint8List bad = _ftypBox(major: 'isom');
      bad[0] = 0x7F;
      bad[1] = 0xFF;
      bad[2] = 0xFF;
      bad[3] = 0xFF; // Deklarasi kotak sebagai nilai super besar
      expect(looksLikeHeic(bad), isFalse);
    });

    test('fileLooksLikeHeic: file JPEG nyata tidak kena', () async {
      final File f = File(
        '${Directory.systemTemp.path}/heic_test_jpg.bin',
      );
      await f.writeAsBytes(<int>[0xFF, 0xD8, 0xFF, 0xE0, ...List.filled(32, 0)]);
      addTearDown(f.delete);
      expect(await fileLooksLikeHeic(f.path), isFalse);
    });

    test('fileLooksLikeHeic: file yang tidak ada diperlakukan bukan-HEIC', () async {
      expect(await fileLooksLikeHeic('Z:/no/such/file.heic'), isFalse);
    });
  });

  group('Kriteria platform dan path shim', () {
    test('Windows dan Linux mengaktifkan fallback, macOS / mobile tidak', () {
      expect(heicFallbackEnabledFor(isWindows: true, isLinux: false), isTrue);
      expect(heicFallbackEnabledFor(isWindows: false, isLinux: true), isTrue);
      expect(heicFallbackEnabledFor(isWindows: false, isLinux: false), isFalse);
    });

    test('Windows hanya mencoba nama file telanjang', () {
      expect(
        heicShimCandidates(isWindows: true, executablePath: 'C:/app/x.exe'),
        <String>['heifshim.dll'],
      );
    });

    test('Linux mencoba path absolut bundle/lib dulu, baru fallback nama file telanjang', () {
      const String exe = '/opt/apex/apexduanju';
      final List<String> candidates =
          heicShimCandidates(isWindows: false, executablePath: exe);
      expect(candidates.length, 2);
      expect(
        candidates.first,
        '${File(exe).parent.path}/lib/libheifshim.so',
      );
      expect(candidates.last, 'libheifshim.so');
    });
  });

  group('Perilaku fallback komponen sampul', () {
    testWidgets('Dekode gagal dan bukan file HEIC tetap placeholder gradasi, tidak memengaruhi halaman',
        (WidgetTester tester) async {
      // Masukkan cache palsu yang me-return file gambar rusak: Image.file decode gagal → jalankan fallback check
      // → Bukan file HEIC → tidak memanggil decoder di dalam package → menampilkan placeholder gradien dasar.
      // Nama file unik: decoder mungkin masih punya handle, penghapusan di teardown akan gagal; biarkan sistem membersihkan di direktori temporary.
      final File bad = File(
        '${Directory.systemTemp.path}/heic_test_bad_'
        '${DateTime.now().microsecondsSinceEpoch}.bin',
      );
      await tester.runAsync(() async {
        await bad.writeAsBytes(List<int>.filled(64, 0x00));
      });
      final Drama drama = Drama(
        id: 't1',
        title: '测试剧',
        kind: '短剧',
        category: '短剧',
        tags: const <String>['短剧'],
        episodes: 1,
        rating: 0,
        viewers: '',
        description: '',
        coverColors: paletteFor('测试剧'),
        episodeTitles: const <String>[],
        coverUrl: 'http://example.com/cover.jpg',
      );
      final CoverCache original = CoverCache.instance;
      CoverCache.instance = CoverCache.forTesting(
        (String url, String key) => Stream<File>.value(File(bad.path)),
      );
      addTearDown(() => CoverCache.instance = original);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox.expand(child: PosterArtwork(drama: drama)),
          ),
        ),
      );
      // Gunakan frame count tetap sebagai ganti pumpAndSettle: retry decoding file gambar buruk mungkin berlanjut terus.
      await tester.pump();
      // runAsync biarkan I/O sebenarnya (baca header file) selesai, baru kembali ke fakeAmbil frame.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));

      // Placeholder gradient masih ada (GradientArtwork tidak rusak), page tidak crash.
      expect(tester.takeException(), isNull);
    });

    testWidgets('Reuse fallback HEIC saat ganti drama me-reset dan melepas ui.Image lama, dan drama baru bisa fallback lagi',
        (WidgetTester tester) async {
      await tester.runAsync(() async {
        final int ts = DateTime.now().microsecondsSinceEpoch;
        final File fileA = File('${Directory.systemTemp.path}/heic_a_$ts.heic');
        final File fileB = File('${Directory.systemTemp.path}/heic_b_$ts.heic');
        await fileA.writeAsBytes(_ftypBox(major: 'heic'));
        await fileB.writeAsBytes(_ftypBox(major: 'heic'));

        final CoverCache originalCache = CoverCache.instance;
        CoverCache.instance = CoverCache.forTesting(
          (String url, String key) =>
              Stream<File>.value(key == 'cover:a' ? fileA : fileB),
        );
        heicFallbackPlatformOverride = () => true;
        heicDecoderOverride = (String path) async =>
            path == fileA.path ? _rgbaResult(2, 2) : _rgbaResult(4, 3);
        addTearDown(() {
          CoverCache.instance = originalCache;
          heicFallbackPlatformOverride = null;
          heicDecoderOverride = null;
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox.expand(child: PosterArtwork(drama: _testDrama('a'))),
            ),
          ),
        );
        await _settleRealIo(tester);

        final RawImage rawA = tester.widget<RawImage>(find.byType(RawImage));
        final ui.Image imageA = rawA.image!;
        expect(imageA.width, 2);
        expect(imageA.height, 2);
        expect(imageA.debugDisposed, isFalse);

        // Lokasi yang sama digunakan untuk drama B: ui.Image dari drama A harus dilepaskan, dan drama B melewati fallback HEIC.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox.expand(child: PosterArtwork(drama: _testDrama('b'))),
            ),
          ),
        );
        expect(imageA.debugDisposed, isTrue);
        await _settleRealIo(tester);

        final RawImage rawB = tester.widget<RawImage>(find.byType(RawImage));
        final ui.Image imageB = rawB.image!;
        expect(imageB.width, 4);
        expect(imageB.height, 3);
        expect(imageB.debugDisposed, isFalse);

        // Uninstall komponen: ui.Image dari drama B juga harus dilepaskan.
        await tester.pumpWidget(const SizedBox.shrink());
        expect(imageB.debugDisposed, isTrue);
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('Dekode HEIC episode lama yang datang terlambat sebelum ganti drama tidak menimpa sampul drama baru',
        (WidgetTester tester) async {
      await tester.runAsync(() async {
        final int ts = DateTime.now().microsecondsSinceEpoch;
        final File fileA = File('${Directory.systemTemp.path}/heic_race_a_$ts.heic');
        final File fileB = File('${Directory.systemTemp.path}/heic_race_b_$ts.heic');
        await fileA.writeAsBytes(_ftypBox(major: 'heic'));
        await fileB.writeAsBytes(List<int>.filled(64, 0x00)); // B adalah gambar rusak yang bukan HEIC

        final Completer<HeicDecodeResult> slowDecodeA =
            Completer<HeicDecodeResult>();
        final Completer<void> decodeStarted = Completer<void>();
        final CoverCache originalCache = CoverCache.instance;
        CoverCache.instance = CoverCache.forTesting(
          (String url, String key) =>
              Stream<File>.value(key == 'cover:a' ? fileA : fileB),
        );
        heicFallbackPlatformOverride = () => true;
        heicDecoderOverride = (String path) {
          if (!decodeStarted.isCompleted) {
            decodeStarted.complete();
          }
          return slowDecodeA.future;
        };
        addTearDown(() {
          CoverCache.instance = originalCache;
          heicFallbackPlatformOverride = null;
          heicDecoderOverride = null;
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox.expand(child: PosterArtwork(drama: _testDrama('a'))),
            ),
          ),
        );
        await _settleRealIo(tester);
        expect(decodeStarted.isCompleted, isTrue);

        // A belum selesai decoding saat beralih ke B.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox.expand(child: PosterArtwork(drama: _testDrama('b'))),
            ),
          ),
        );
        await tester.pump();

        // Saat ini hasil decode terlambat dari A harus diabaikan, tidak boleh mempengaruhi B.
        slowDecodeA.complete(_rgbaResult(2, 2));
        await _settleRealIo(tester);

        expect(find.byType(RawImage), findsNothing);
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('Cabang Linux: sampul HEIC setelah dekode asli gagal memakai dekode dalam paket dan menghasilkan gambar',
        (WidgetTester tester) async {
      await tester.runAsync(() async {
        final int ts = DateTime.now().microsecondsSinceEpoch;
        final File file = File('${Directory.systemTemp.path}/heic_linux_$ts.heic');
        await file.writeAsBytes(_ftypBox(major: 'heic', compat: ['mif1']));

        final CoverCache originalCache = CoverCache.instance;
        CoverCache.instance = CoverCache.forTesting(
          (String url, String key) => Stream<File>.value(file),
        );
        // Di Linux isHeicFallbackPlatform() benar; gunakan kriteria yang sama untuk injeksi di sini,
        // Biarkan seluruh jalur 'platform izinkan → header file → dekode dalam paket → tampil gambar' bisa diassert.
        int decodeCalls = 0;
        heicFallbackPlatformOverride = () => heicFallbackEnabledFor(
              isWindows: false,
              isLinux: true,
            );
        heicDecoderOverride = (String path) async {
          decodeCalls++;
          expect(path, file.path);
          return _rgbaResult(3, 2);
        };
        addTearDown(() {
          CoverCache.instance = originalCache;
          heicFallbackPlatformOverride = null;
          heicDecoderOverride = null;
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox.expand(child: PosterArtwork(drama: _testDrama('l'))),
            ),
          ),
        );
        await _settleRealIo(tester);

        expect(decodeCalls, 1);
        final RawImage raw = tester.widget<RawImage>(find.byType(RawImage));
        expect(raw.image!.width, 3);
        expect(raw.image!.height, 2);
        expect(tester.takeException(), isNull);
      });
    });
  });
}
