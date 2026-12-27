import 'package:flutter_test/flutter_test.dart';

import 'package:apexduanju/data/recommend_rotation.dart';

void main() {
  group('Rotasi rekomendasi', () {
    test('Seed sama dipanggil berulang menghasilkan urutan sama', () {
      final List<String> pool = <String>['a', 'b', 'c', 'd', 'e'];

      expect(rotateFrom(pool, 's1'), rotateFrom(pool, 's1'));
    });

    test('Rotasi tidak kehilangan entri dan tidak menduplikasi, hanya mengganti titik awal', () {
      final List<String> pool = <String>['a', 'b', 'c', 'd', 'e'];

      final List<String> rotated = rotateFrom(pool, 's1');

      expect(rotated, hasLength(pool.length));
      expect(rotated.toSet(), pool.toSet());
      expect(rotated, isNot(equals(pool)));
    });

    test('Seed berbeda biasanya menghasilkan titik awal berbeda', () {
      final List<String> pool = <String>[
        for (int i = 0; i < 30; i++) 'item-$i',
      ];

      expect(rotateFrom(pool, 's1'), isNot(equals(rotateFrom(pool, 's2'))));
    });

    test('Pool kosong mengembalikan daftar kosong, tanpa melempar error', () {
      expect(rotateFrom(<String>[], 's1'), isEmpty);
    });

    test('Hash stabil konsisten antar panggilan, dan non-negatif', () {
      expect(stableHash('s1'), stableHash('s1'));
      expect(stableHash('s1'), isNonNegative);
      expect(stableHash(''), isNonNegative);
      expect(stableHash('短剧-123'), isNonNegative);
    });
  });

  group('Lanjut memutar feed nonton drama', () {
    const List<String> pool = <String>['a', 'b', 'c', 'd'];

    test('Ada titik ingatan: mulai dari drama setelahnya', () {
      expect(
        resumeFrom(pool, lastIndex: 1, fallbackSeed: 'x'),
        <String>['c', 'd', 'a', 'b'],
      );
    });

    test('Titik ingatan di entri terakhir: seluruh halaman mulai dari awal (melingkar)', () {
      expect(
        resumeFrom(pool, lastIndex: 3, fallbackSeed: 'x'),
        <String>['a', 'b', 'c', 'd'],
      );
    });

    test('Tanpa titik ingatan berputar menurut seed, bukan mempertahankan urutan asli', () {
      final List<String> ordered = resumeFrom(
        <String>['a', 'b', 'c', 'd', 'e', 'f'],
        lastIndex: -1,
        fallbackSeed: 'feed-2026-12-1',
      );

      expect(ordered.toSet(), <String>{'a', 'b', 'c', 'd', 'e', 'f'});
      expect(ordered, isNot(equals(<String>['a', 'b', 'c', 'd', 'e', 'f'])));
    });

    test('Titik ingatan keluar batas kembali ke rotasi menurut seed', () {
      expect(
        resumeFrom(pool, lastIndex: 9, fallbackSeed: 'x'),
        rotateFrom(pool, 'x'),
      );
    });

    test('Kurang dari dua entri dikembalikan apa adanya', () {
      expect(
        resumeFrom(<String>['a'], lastIndex: 0, fallbackSeed: 'x'),
        <String>['a'],
      );
      expect(resumeFrom(<String>[], lastIndex: 0, fallbackSeed: 'x'), isEmpty);
    });
  });
}
