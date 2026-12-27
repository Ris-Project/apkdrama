import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/app_state/search_history.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // Notifikasi global tersisa antar kasus uji, hapus dulu untuk mensimulasikan cold start.
    searchHistory.value = const <String>[];
  });

  test('Tanpa catatan membaca balik daftar kosong', () async {
    await loadSearchHistory();

    expect(searchHistory.value, isEmpty);
  });

  test('Setelah mencatat dan restart bisa membaca balik, dan terbaru di paling depan', () async {
    await recordSearchKeyword('总裁');
    await recordSearchKeyword('闪婚');

    expect(searchHistory.value, <String>['闪婚', '总裁']);

    // Simulasi cold start: setelah memori di-clear, muat ulang.
    searchHistory.value = const <String>[];
    await loadSearchHistory();

    expect(searchHistory.value, <String>['闪婚', '总裁']);
  });

  test('Pencarian ulang dedup dan naik ke paling depan, tidak menghasilkan entri kedua', () async {
    await recordSearchKeyword('总裁');
    await recordSearchKeyword('闪婚');
    await recordSearchKeyword('总裁');

    expect(searchHistory.value, <String>['总裁', '闪婚']);
  });

  test('Huruf besar-kecil dihitung kata yang sama, mempertahankan bentuk kata terbaru', () async {
    await recordSearchKeyword('HOLD 住');
    await recordSearchKeyword('别的');
    await recordSearchKeyword('hold 住');

    expect(searchHistory.value, <String>['hold 住', '别的']);
  });

  test('Melewati batas atas menghapus yang terlama', () async {
    for (int i = 1; i <= kSearchHistoryLimit + 2; i++) {
      await recordSearchKeyword('词$i');
    }

    expect(searchHistory.value, hasLength(kSearchHistoryLimit));
    expect(searchHistory.value.first, '词${kSearchHistoryLimit + 2}');
    expect(searchHistory.value.contains('词1'), isFalse);
    expect(searchHistory.value.contains('词2'), isFalse);
  });

  test('Kata kosong dan spasi murni tidak dicatat', () async {
    await recordSearchKeyword('');
    await recordSearchKeyword('   ');

    expect(searchHistory.value, isEmpty);
  });

  test('Kepala antrean sama tidak menulis ulang disk, panjang tidak berubah', () async {
    await recordSearchKeyword('总裁');
    await recordSearchKeyword('总裁');

    expect(searchHistory.value, <String>['总裁']);
  });

  test('Hapus satu entri maupun bersihkan semuanya keduanya tersimpan', () async {
    await recordSearchKeyword('总裁');
    await recordSearchKeyword('闪婚');

    await removeSearchKeyword('总裁');
    expect(searchHistory.value, <String>['闪婚']);

    await clearSearchHistory();
    expect(searchHistory.value, isEmpty);

    searchHistory.value = <String>['脏数据'];
    await loadSearchHistory();
    expect(searchHistory.value, isEmpty);
  });
}
