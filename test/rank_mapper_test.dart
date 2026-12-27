import 'package:flutter_test/flutter_test.dart';
import 'package:openhongguo/openhongguo.dart';

import 'package:apexduanju/data/rank_mapper.dart';

const _contents = <RankContent>[
  RankContent(
    id: 'all',
    name: '全部',
    boards: <RankBoard>[
      RankBoard(id: 'all_rec', name: 'Peringkat Rekomendasi', selected: true),
      RankBoard(id: 'all_hot', name: 'Peringkat Terpopuler'),
    ],
  ),
  RankContent(
    id: 'human',
    name: '真人剧',
    selected: true,
    boards: <RankBoard>[
      RankBoard(id: 'human_rec', name: 'Peringkat Rekomendasi'),
      RankBoard(id: 'human_hot', name: 'Peringkat Terpopuler', selected: true),
    ],
  ),
];

void main() {
  test('Pemetaan mempertahankan ID berbeda kategori level satu dan papan bernama sama', () {
    final page = rankPageFromRanking(
      const ShortRanking(
        contents: _contents,
        content: 'human',
        board: 'human_hot',
      ),
    );
    expect(page.contentId, 'human');
    expect(page.boardId, 'human_hot');
    expect(page.tabs.map((tab) => tab.contentLabel), [
      'Semua',
      'Semua',
      'Drama Nyata',
      'Drama Nyata',
    ]);
    expect(page.tabs.where((tab) => tab.selected).map((tab) => tab.boardId), [
      'human_hot',
    ]);
    expect(
      page.tabs
          .where((tab) => tab.contentSelected)
          .map((tab) => tab.contentId)
          .toSet(),
      {'human'},
    );
  });

  test('ID respons nyata diprioritaskan di atas penanda selected yang kedaluwarsa', () {
    final page = rankPageFromRanking(
      const ShortRanking(contents: _contents, content: 'all', board: 'all_hot'),
    );
    expect(page.tabs.where((tab) => tab.selected).map((tab) => tab.boardId), [
      'all_hot',
    ]);
    expect(
      page.tabs
          .where((tab) => tab.contentSelected)
          .map((tab) => tab.contentId)
          .toSet(),
      {'all'},
    );
  });

  test('Tanpa ID respons, diterka dari selected dua tingkat dan tidak boleh memilih semua papan satu kategori', () {
    final page = rankPageFromRanking(const ShortRanking(contents: _contents));
    expect(page.tabs.where((tab) => tab.selected).map((tab) => tab.boardId), [
      'human_hot',
    ]);
  });

  test('Entri aktor mempertahankan avatar popularitas info karya tanpa memalsukan Drama', () {
    final page = rankPageFromRanking(
      const ShortRanking(
        items: <RankItem>[
          RankItem(
            actorId: 'actor-1',
            actor: '演员甲',
            position: 1,
            avatarUrl: 'https://example.invalid/avatar.jpg',
            score: '123万人气',
            intro: '作品：《短剧》',
            details: <String>['67部作品'],
          ),
        ],
      ),
    );
    final entry = page.entries.single;
    expect(entry.isActor, isTrue);
    expect(entry.drama, isNull);
    expect(entry.actorId, 'actor-1');
    expect(entry.actor, '演员甲');
    expect(entry.avatarUrl, 'https://example.invalid/avatar.jpg');
    expect(entry.score, '123万人气');
    expect(entry.intro, '作品：《短剧》');
    expect(entry.details, ['67部作品']);
  });

  test('Baris aktor tanpa actorId tetap tidak boleh dianggap drama pendek', () {
    final page = rankPageFromRanking(
      const ShortRanking(
        items: <RankItem>[RankItem(actor: '演员乙', position: 1)],
      ),
    );
    expect(page.entries.single.isActor, isTrue);
    expect(page.entries.single.drama, isNull);
  });

  test('Kategori aktor tanpa papan level dua tetap mempertahankan pintu masuk yang terjangkau', () {
    final page = rankPageFromRanking(
      const ShortRanking(
        content: 'actor',
        contents: <RankContent>[RankContent(id: 'actor', name: 'Aktor')],
      ),
    );
    expect(page.tabs.single.contentLabel, 'Aktor');
    expect(page.tabs.single.contentId, 'actor');
    expect(page.tabs.single.boardId, isEmpty);
    expect(page.tabs.single.contentSelected, isTrue);
  });

  test('Drama pendek normal memakai peringkat halaman dan mempertahankan pemetaan Drama', () {
    final page = rankPageFromRanking(
      const ShortRanking(
        items: <RankItem>[
          RankItem(
            seriesId: 'drama-1',
            title: '短剧甲',
            rank: 99,
            position: 1,
            actor: '演员甲',
          ),
          RankItem(seriesId: 'drama-2', title: '短剧乙', rank: 2),
          RankItem(seriesId: 'drama-3', title: '短剧丙'),
        ],
      ),
    );
    expect(page.entries.map((entry) => entry.rank), [1, 2, 3]);
    expect(page.entries.first.isActor, isFalse);
    expect(page.entries.first.drama?.id, 'drama-1');
    expect(page.entries.first.drama?.title, '短剧甲');
  });
}
