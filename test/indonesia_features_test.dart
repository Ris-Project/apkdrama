import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:apexduanju/data/local/feed_cache.dart';
import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/services/gallery_export.dart';
import 'package:apexduanju/services/translate/translate_service.dart';
import 'package:apexduanju/utils/copy_title.dart';
import 'package:apexduanju/utils/zh_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('episodeUi', () {
    test('Episode N dikonversi ke Episode N', () {
      expect(episodeUi('第01集'), 'Episode 01');
      expect(episodeUi('第12集'), 'Episode 12');
    });

    test('angka China dikonversi', () {
      expect(episodeUi('第一集'), 'Episode 1');
      expect(episodeUi('第二十二集'), 'Episode 22');
    });

    test('Musim N dikonversi ke Musim N', () {
      expect(episodeUi('第二季'), 'Musim 2');
      expect(episodeUi('第3季'), 'Musim 3');
    });

    test('teks lain tidak diubah', () {
      expect(episodeUi('特别篇'), '特别篇');
      expect(episodeUi('Episode 5'), 'Episode 5');
      expect(episodeUi(''), '');
    });
  });

  group('hasChinese', () {
    test('mendeteksi ideograf CJK', () {
      expect(hasChinese('惹谁都别惹世子夫人'), isTrue);
      expect(hasChinese('Cinta · 76 episode'), isFalse);
      expect(hasChinese(''), isFalse);
      expect(hasChinese(null), isFalse);
    });
  });

  group('endpoint kandidat terjemahan', () {
    test('tiga host cadangan, utama googleapis', () {
      final TranslateService service = TranslateService.forTesting(
        (String text) async => null,
      );
      final List<Uri> candidates = service.endpointCandidatesFor('你好');
      expect(candidates.length, 3);
      expect(candidates[0].host, 'translate.googleapis.com');
      expect(candidates[1].host, 'translate.google.com');
      expect(candidates[2].host, 'clients5.google.com');
      for (final Uri uri in candidates) {
        expect(uri.path, '/translate_a/single');
        expect(uri.queryParameters['tl'], 'id');
        expect(uri.queryParameters['sl'], 'auto');
        expect(uri.queryParameters['q'], '你好');
      }
    });
  });

  group('copyTitle', () {
    late TranslateService original;

    setUp(() {
      original = TranslateService.instance;
    });

    tearDown(() {
      TranslateService.instance = original;
    });

    test('judul China diterjemahkan dulu sebelum masuk clipboard', () async {
      TranslateService.instance = TranslateService.forTesting(
        (String text) async => 'ID[$text]',
      );
      String? clipboard;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const OptionalMethodChannel('flutter/platform', JSONMethodCodec()),
        (MethodCall call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map<dynamic, dynamic>)['text']
                as String?;
          }
          return null;
        },
      );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(const OptionalMethodChannel('flutter/platform', JSONMethodCodec()), null);
      });
      await copyTitle('惹谁都别惹世子夫人');
      expect(clipboard, 'ID[惹谁都别惹世子夫人]');
      // Bersihkan timer debounce tulis cache disk agar test tidak menggantung.
      await TranslateService.instance.flush();
    });

    test('judul Latin disalin apa adanya (tanpa jaringan)', () async {
      TranslateService.instance = TranslateService.forTesting(
        (String text) async => 'ID[$text]',
      );
      String? clipboard;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const OptionalMethodChannel('flutter/platform', JSONMethodCodec()),
        (MethodCall call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map<dynamic, dynamic>)['text']
                as String?;
          }
          return null;
        },
      );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(const OptionalMethodChannel('flutter/platform', JSONMethodCodec()), null);
      });
      await copyTitle('Drama Romantis');
      expect(clipboard, 'Drama Romantis');
      // Bersihkan timer debounce tulis cache disk agar test tidak menggantung.
      await TranslateService.instance.flush();
    });

    test('judul kosong tidak menyentuh clipboard', () async {
      TranslateService.instance = TranslateService.forTesting(
        (String text) async => 'ID[$text]',
      );
      bool touched = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const OptionalMethodChannel('flutter/platform', JSONMethodCodec()),
        (MethodCall call) async {
          touched = true;
          return null;
        },
      );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(const OptionalMethodChannel('flutter/platform', JSONMethodCodec()), null);
      });
      await copyTitle('   ');
      expect(touched, isFalse);
      await TranslateService.instance.flush();
    });
  });

  group('TranslateService', () {
    late TranslateService service;

    setUp(() {
      service = TranslateService.forTesting(
        (String text) async => 'TERJEMAHAN[$text]',
      );
    });

    test('teks CJK diterjemahkan lewat injeksi', () async {
      expect(await service.translate('你好世界'), 'TERJEMAHAN[你好世界]');
    });

    test('hasil disimpan di cache memori', () async {
      await service.translate('你好世界');
      expect(await service.translate('你好世界'), 'TERJEMAHAN[你好世界]');
    });

    test('teks Latin lolos tanpa jaringan', () async {
      expect(await service.translate('Hello world'), 'Hello world');
    });

    test('injeksi gagal mengembalikan teks asli', () async {
      final failing = TranslateService.forTesting((String text) async => null);
      expect(await failing.translate('你好'), '你好');
    });

    test('translateAll mempertahankan urutan', () async {
      final List<String> result = await service.translateAll(<String>[
        '你好',
        'hello',
        '世界',
      ]);
      expect(result, <String>['TERJEMAHAN[你好]', 'hello', 'TERJEMAHAN[世界]']);
    });
  });

  group('GalleryExporter.displayNameFor', () {
    test('menghasilkan nama file rapi', () {
      expect(
        GalleryExporter.displayNameFor('惹谁都别惹世子夫人', 12),
        'ApexDrama - 惹谁都别惹世子夫人 - EP12.mp4',
      );
    });

    test('karakter tidak aman diganti', () {
      expect(
        GalleryExporter.displayNameFor('a/b\\c:d*e?f"g<h>i|j', 1),
        'ApexDrama - a_b_c_d_e_f_g_h_i_j - EP1.mp4',
      );
    });

    test('judul kosong memakai fallback', () {
      expect(
        GalleryExporter.displayNameFor('///', 2),
        'ApexDrama - Drama - EP2.mp4',
      );
    });
  });

  group('FeedCache', () {
    late Directory tempDir;
    late FeedCache cache;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('feed_cache_test');
      cache = FeedCache.forTesting(tempDir);
    });

    tearDown(() async {
      await tempDir.delete(recursive: true);
    });

    Drama drama(String id, String title) => Drama(
          id: id,
          title: title,
          kind: '短剧',
          category: '爱情',
          tags: const <String>['爱情'],
          episodes: 76,
          rating: 0,
          viewers: '',
          description: 'deskripsi',
          coverColors: const <Color>[Color(0xFF112233), Color(0xFF445566)],
          coverUrl: 'https://contoh.test/cover.jpg',
          episodeTitles: const <String>[],
        );

    test('tulis lalu baca mengembalikan data yang sama', () async {
      final List<Drama> items = <Drama>[drama('id-1', '惹谁都别惹世子夫人'), drama('id-2', '野蔷薇')];
      await cache.write('feed:Rekomendasi',
          items: items, cursor: 'cursor-x', hasMore: true);

      final FeedEntry? entry = await cache.read('feed:Rekomendasi');
      expect(entry, isNotNull);
      expect(entry!.cursor, 'cursor-x');
      expect(entry.hasMore, isTrue);
      expect(entry.items.length, 2);
      expect(entry.items[0].id, 'id-1');
      expect(entry.items[0].title, '惹谁都别惹世子夫人');
      expect(entry.items[0].episodes, 76);
      expect(entry.items[0].coverColors.length, 2);
      expect(entry.items[0].coverColors[0], const Color(0xFF112233));
      expect(entry.items[1].title, '野蔷薇');
    });

    test('key tidak ada mengembalikan null', () async {
      expect(await cache.read('feed:TidakAda'), isNull);
    });

    test('cache kedaluwarsa dianggap tidak ada', () async {
      await cache.write('feed:Rekomendasi',
          items: <Drama>[drama('id-1', 'judul')], cursor: '', hasMore: false);
      // Patch langsung file JSON: savedAt diundur 3 hari supaya basi.
      final File file = File(
        '${tempDir.path}${Platform.pathSeparator}feed_cache.json',
      );
      final Map<String, dynamic> doc =
          Map<String, dynamic>.from(jsonDecode(file.readAsStringSync()));
      final Map<String, dynamic> entry =
          Map<String, dynamic>.from(doc['feed:Rekomendasi'] as Map);
      entry['savedAt'] =
          DateTime.now().subtract(const Duration(days: 4)).millisecondsSinceEpoch;
      doc['feed:Rekomendasi'] = entry;
      file.writeAsStringSync(jsonEncode(doc));
      // Instance baru membaca ulang dari disk: dokumen basi tidak dipakai.
      final FeedCache reloaded = FeedCache.forTesting(tempDir);
      expect(await reloaded.read('feed:Rekomendasi'), isNull);
    });

    test('clear menghapus seluruh entri', () async {
      await cache.write('feed:A',
          items: <Drama>[drama('id-1', 'judul')], cursor: '', hasMore: false);
      await cache.clear();
      expect(await cache.read('feed:A'), isNull);
    });
  });
}
