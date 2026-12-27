import 'dart:convert';
import 'dart:io';

import 'package:apexduanju/services/download/download_ids.dart';
import 'package:apexduanju/services/download/download_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('apexdl_store');
  });

  tearDown(() async {
    try {
      await root.delete(recursive: true);
    } catch (_) {}
  });

  test('Memindai drama dan episode, meta.json menyediakan nama drama', () async {
    final String dramaDir =
        '${root.path}${Platform.pathSeparator}d1';
    await Directory(dramaDir).create(recursive: true);
    await File(
      '$dramaDir${Platform.pathSeparator}meta.json',
    ).writeAsString(jsonEncode(<String, dynamic>{
      'title': '闪婚老公是财阀',
      'coverSeed': <int>[1, 2, 3],
    }));
    await File('$dramaDir${Platform.pathSeparator}e1.mp4')
        .writeAsBytes(<int>[1, 2, 3]);
    await File('$dramaDir${Platform.pathSeparator}e2.mp4')
        .writeAsBytes(<int>[1, 2, 3, 4]);

    final DownloadSnapshot snapshot = await DownloadStore(<String>[root.path]).scan();
    expect(snapshot.dramas, hasLength(1));
    final DownloadedDrama drama = snapshot.dramas.first;
    expect(drama.title, '闪婚老公是财阀');
    expect(drama.coverSeed, <int>[1, 2, 3]);
    expect(drama.hasEpisode('e1'), isTrue);
    expect(drama.hasEpisode('e2'), isTrue);
    expect(drama.episodes['e2']!.sizeBytes, 4);
    expect(snapshot.hasEpisode('d1', 'e1'), isTrue);
    expect(snapshot.hasEpisode('d1', 'missing'), isFalse);
  });

  test('Setengah jadi .part dan direktori kosong tidak masuk indeks', () async {
    final String dramaDir =
        '${root.path}${Platform.pathSeparator}d2';
    await Directory(dramaDir).create(recursive: true);
    // Setel mtime ke 25 jam yang lalu, mensimulasikan sisa interupsi.
    await File('$dramaDir${Platform.pathSeparator}e9.mp4.part')
        .writeAsBytes(<int>[1]);
    await File('$dramaDir${Platform.pathSeparator}e9.mp4.part')
        .setLastModified(DateTime.now().subtract(const Duration(hours: 25)));

    final DownloadSnapshot snapshot =
        await DownloadStore(<String>[root.path]).scan();
    expect(snapshot.dramas, isEmpty);
  });

  test('meta.json rusak fallback ke nama direktori', () async {
    final String dramaDir =
        '${root.path}${Platform.pathSeparator}d3';
    await Directory(dramaDir).create(recursive: true);
    await File('$dramaDir${Platform.pathSeparator}meta.json')
        .writeAsString('not json');
    await File('$dramaDir${Platform.pathSeparator}e1.mp4')
        .writeAsBytes(<int>[1]);

    final DownloadSnapshot snapshot =
        await DownloadStore(<String>[root.path]).scan();
    expect(snapshot.dramas.first.title, 'd3');
  });

  test('dramaId sama di beberapa root: episode digabung', () async {
    final Directory root2 =
        await Directory.systemTemp.createTemp('apexdl_store2');
    addTearDown(() async {
      try {
        await root2.delete(recursive: true);
      } catch (_) {}
    });
    for (final Directory dir in <Directory>[root, root2]) {
      final String dramaDir =
          '${dir.path}${Platform.pathSeparator}d1';
      await Directory(dramaDir).create(recursive: true);
      await File(
        '$dramaDir${Platform.pathSeparator}meta.json',
      ).writeAsString(jsonEncode(<String, dynamic>{
        'title': '闪婚老公是财阀',
        'coverSeed': <int>[7],
      }));
    }
    await File(
      '${root.path}${Platform.pathSeparator}d1'
      '${Platform.pathSeparator}e1.mp4',
    ).writeAsBytes(<int>[1]);
    await File(
      '${root2.path}${Platform.pathSeparator}d1'
      '${Platform.pathSeparator}e6.mp4',
    ).writeAsBytes(<int>[1, 2]);

    final DownloadSnapshot snapshot = await DownloadStore(
      <String>[root.path, root2.path],
    ).scan();
    expect(snapshot.dramas, hasLength(1));
    expect(snapshot.dramas.first.hasEpisode('e1'), isTrue);
    expect(snapshot.dramas.first.hasEpisode('e6'), isTrue);
  });

  test('Direktori tanpa meta.json tidak masuk indeks (mencegah salah ambil direktori kustom)', () async {
    final String strayDir =
        '${root.path}${Platform.pathSeparator}用户的旅行视频';
    await Directory(strayDir).create(recursive: true);
    await File('$strayDir${Platform.pathSeparator}trip.mp4')
        .writeAsBytes(<int>[1]);

    final DownloadSnapshot snapshot =
        await DownloadStore(<String>[root.path]).scan();
    expect(snapshot.dramas, isEmpty);
  });

  group('Validasi segmen path (ID dari API remote)', () {
    test('isSafeId: hanya alfanumerik dan _ - dianggap legal', () {
      expect(DownloadIds.isSafeId('7345235185234561027'), isTrue);
      expect(DownloadIds.isSafeId('season-two-ep1'), isTrue);
      expect(DownloadIds.isSafeId('e_1'), isTrue);
      for (final String bad in <String>[
        '',
        '..',
        '../x',
        'a/b',
        r'a\b',
        'a.b',
        'a b',
        '第一集',
        'x\u0000',
        'a' * 65,
        // Nama perangkat yang dipertahankan di Windows: path yang dibentuk tidak bisa ditulis ke disk atau menunjuk ke perangkat.
        'CON',
        'nul',
        'COM1',
      ]) {
        expect(DownloadIds.isSafeId(bad), isFalse, reason: bad);
      }
    });

    test('ID dengan pemisah path atau .. tidak bisa menyusun path yang keluar batas', () {
      expect(
        () => DownloadStore.episodePath(root.path, '..', 'e1'),
        throwsArgumentError,
      );
      expect(
        () => DownloadStore.episodePath(root.path, 'd1', '../../e1'),
        throwsArgumentError,
      );
      expect(
        () => DownloadStore.episodePath(root.path, r'..\..\d1', 'e1'),
        throwsArgumentError,
      );
      expect(
        () => DownloadStore.episodePath(root.path, 'd1', ''),
        throwsArgumentError,
      );
      // Nama file di disk mungkin ada spasi, tanda kurung (pengguna mengganti nama), asalkan tidak melintasi batas biarkan saja.
      expect(
        DownloadStore.episodePath(root.path, 'd1', '第01集 (1)'),
        endsWith('${Platform.pathSeparator}第01集 (1).mp4'),
      );
    });

    test('writeMeta menolak ID ilegal, dan tidak meninggalkan apa pun di disk', () async {
      await expectLater(
        DownloadStore.writeMeta(
          root.path,
          '../escape',
          title: 't',
          coverSeed: <int>[],
          episodeId: 'e1',
          episodeNumber: 1,
        ),
        throwsArgumentError,
      );
      await expectLater(
        DownloadStore.writeMeta(
          root.path,
          'd1',
          title: 't',
          coverSeed: <int>[],
          episodeId: '../escape',
          episodeNumber: 1,
        ),
        throwsArgumentError,
      );
      expect(root.listSync(), isEmpty);
      expect(
        Directory('${root.parent.path}${Platform.pathSeparator}escape')
            .existsSync(),
        isFalse,
      );
    });

    test('deleteEpisode menolak nama direktori drama yang bisa keluar batas', () async {
      await expectLater(
        DownloadStore.deleteEpisode(root.path, '..', 'e1'),
        throwsArgumentError,
      );
      await expectLater(
        DownloadStore.deleteEpisode(root.path, 'd1', '../../e1'),
        throwsArgumentError,
      );
    });
  });
}
