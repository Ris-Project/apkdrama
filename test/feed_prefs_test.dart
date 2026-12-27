import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/app_state/feed_prefs.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // Nilai global tersisa antar kasus uji, hapus dulu untuk mensimulasikan cold start.
    feedLastSeriesId = '';
  });

  test('Tanpa catatan membaca balik string kosong', () async {
    await loadFeedPrefs();

    expect(feedLastSeriesId, isEmpty);
  });

  test('Setelah menyimpan dan restart bisa membaca balik drama yang sama', () async {
    await saveFeedLastSeriesId('s1');
    expect(feedLastSeriesId, 's1');

    // Simulasi cold start: setelah memori di-clear, muat ulang.
    feedLastSeriesId = '';
    await loadFeedPrefs();

    expect(feedLastSeriesId, 's1');
  });

  test('id kosong tidak menimpa catatan yang sudah ada', () async {
    await saveFeedLastSeriesId('s1');
    await saveFeedLastSeriesId('');

    expect(feedLastSeriesId, 's1');
  });
}
