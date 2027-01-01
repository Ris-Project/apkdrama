import 'package:flutter/material.dart';

import '../models/drama.dart';
import '../models/drama_category.dart';
import '../models/membership_plan.dart';
import '../models/watch_record.dart';

/// All data in this file is hard coded on purpose: this phase only builds the
/// static UI shell, no API, no player logic and no persistence.
///
/// Semua teks tampil (judul, kategori, tag, deskripsi, judul episode) memakai
/// Bahasa Indonesia. Kolom `kind` tetap memakai nilai data server (China)
/// karena dipakai sebagai kunci pemfilteran di MockRepository; label
/// tampilannya dipetakan lewat `zhUi`.
const Drama _flashMarriage = Drama(
  id: 'flash-marriage',
  title: 'Suami Kilat Pewaris Konglomerat',
  kind: '短剧',
  category: 'Perkotaan',
  tags: <String>['Romantis', 'Kebangkitan'],
  episodes: 80,
  rating: 9.4,
  viewers: '1,0 jt',
  description: 'Pernikahan kilat yang tak terduga membawa gadis biasa bertemu dengan CEO konglomerat misterius. Dua orang yang semula hanya ingin saling menopang perlahan saling dekat di tengah satu per satu badai, memulai hidup penuh kebahagiaan...',
  coverColors: <Color>[Color(0xFF6E3B36), Color(0xFFB5654A), Color(0xFF2A1310)],
  episodeTitles: <String>['Menikah Kilat', 'Jangan Buang Aku Lagi', 'Rahasia Konglomerat'],
  badge: 'Populer',
);

const Drama _rebirth = Drama(
  id: 'rebirth-comeback',
  title: 'Lahir Kembali: Bangkit dari Nol',
  kind: '短剧',
  category: 'Perkotaan',
  tags: <String>['Kebangkitan', 'Aksi'],
  episodes: 80,
  rating: 9.2,
  viewers: '983 rb',
  description: 'Terlahir kembali dan mengubah arah hidup; kali ini dia akan merebut kembali semua yang pernah hilang.',
  coverColors: <Color>[Color(0xFF2E4A52), Color(0xFF5F8C8B), Color(0xFF15282C)],
  episodeTitles: <String>['Takdir Dimulai Ulang', 'Papan Catur Terbuka', 'Melawan Arus'],
);

const Drama _failedLove = Drama(
  id: 'failed-love',
  title: 'Kita yang Dulu Bercinta',
  kind: '短剧',
  category: 'Perkotaan',
  tags: <String>['Romantis', 'Keluarga'],
  episodes: 82,
  rating: 9.0,
  viewers: '827 rb',
  description: 'Bertemu kembali setelah bertahun-tahun terpisah, mereka baru sadar rasa suka itu tidak pernah hilang.',
  coverColors: <Color>[Color(0xFF6E4468), Color(0xFFB0799A), Color(0xFF34203A)],
  episodeTitles: <String>['Lama Tak Bertemu', 'Berlagak Asing', 'Cinta yang Kembali'],
);

const Drama _princess = Drama(
  id: 'princess-crossing',
  title: 'Terlempar ke Kerajaan: Selir yang Berani',
  kind: '短剧',
  category: 'Kostum',
  tags: <String>['Perjalanan Waktu', 'Romantis'],
  episodes: 78,
  rating: 9.1,
  viewers: '765 rb',
  description: 'Gadis zaman modern tiba-tiba terlempar ke kerajaan kuno dan menjadi selir yang semua orang hindari.',
  coverColors: <Color>[Color(0xFF7A4A2C), Color(0xFFC98B5C), Color(0xFF2A1A12)],
  episodeTitles: <String>['Tiba di Wangfu', 'Tuan Muda Jangan Mengganggu', 'Kali Ini Aku yang Jaga'],
);

const Drama _hiddenIdentity = Drama(
  id: 'hidden-identity',
  title: 'Nyonya, Identitas Rahasiamu Terbongkar',
  kind: '短剧',
  category: 'Perkotaan',
  tags: <String>['Romantis', 'Kebangkitan'],
  episodes: 83,
  rating: 9.3,
  viewers: '882 rb',
  description: 'Menyembunyikan identitas aslinya, dia dinikahi kilat dan dipuja seluruh dunia sebagai nyonya istimewa.',
  coverColors: <Color>[Color(0xFF463A69), Color(0xFF8B7BB5), Color(0xFF221C36)],
  episodeTitles: <String>['Topeng Mulai Terlihat', 'Nyonya Tertangkap Lagi', 'Semua Orang Mengagumi'],
  badge: 'Romantis',
);

const Drama _contractBride = Drama(
  id: 'contract-bride',
  title: 'Pengantin Kontrak Sang CEO',
  kind: '短剧',
  category: 'Perkotaan',
  tags: <String>['Romantis', 'Keluarga'],
  episodes: 90,
  rating: 8.9,
  viewers: '648 rb',
  description: 'Selembar kontrak menyatukan dua orang yang asing satu sama lain.',
  coverColors: <Color>[Color(0xFF7A2F3A), Color(0xFFC15C64), Color(0xFF33141A)],
  episodeTitles: <String>['Kontrak Dimulai', 'Drama Jadi Nyata', 'Cinta Menjadi Nyata'],
);

const Drama _eighties = Drama(
  id: 'eighties-space',
  title: 'Kembali ke Tahun 80-an: Ruang Ajaib Pengasuh Anak',
  kind: '短剧',
  category: 'Era',
  tags: <String>['Keluarga', 'Kebangkitan'],
  episodes: 100,
  rating: 9.0,
  viewers: '593 rb',
  description: 'Kembali ke era 80-an dengan ruang ajaib di tangannya, dia memutuskan menjalani hidup dengan riang.',
  coverColors: <Color>[Color(0xFF3A4A38), Color(0xFF7D9A74), Color(0xFF1B261A)],
  episodeTitles: <String>['Kembali ke 80-an', 'Ruang Ajaib Terbangun', 'Hari-Hari Penuh Harapan'],
);

const Drama _changan = Drama(
  id: 'changan-coroner',
  title: 'Pemeriksa Jenazah Wanita Terbaik di Changan',
  kind: '电视剧',
  category: 'Kostum',
  tags: <String>['Misteri', 'Perjalanan Waktu'],
  episodes: 88,
  rating: 9.2,
  viewers: '486 rb',
  description: 'Di Changan era Dinasti Tang, satu mayat tanpa nama memunculkan kasus mengejutkan.',
  coverColors: <Color>[Color(0xFF8A5A2A), Color(0xFFD0A35D), Color(0xFF3A2410)],
  episodeTitles: <String>['Kasus Malam Hujan', 'Arus Bawah Changan', 'Kebenaran Segera Hadir'],
  badge: 'Pujian',
);

const Drama _night = Drama(
  id: 'night-sinking',
  title: 'Tenggelam dalam Malam',
  kind: '电视剧',
  category: 'Perkotaan',
  tags: <String>['Misteri', 'Cinta Pahit'],
  episodes: 72,
  rating: 8.8,
  viewers: '412 rb',
  description: 'Hujan di malam hari mempertemukan kembali dua orang yang menyimpan rahasia.',
  coverColors: <Color>[Color(0xFF2F3F5C), Color(0xFF6A84A8), Color(0xFF16202E)],
  episodeTitles: <String>['Bertemu di Malam Hujan', 'Tepi Rahasia', 'Tak Bisa Berbalik'],
);

const Drama _heartbeat = Drama(
  id: 'heartbeat-signal',
  title: 'Sinyal Detak Jantungnya',
  kind: '电影',
  category: 'Cinta',
  tags: <String>['Romantis', 'Keluarga'],
  episodes: 110,
  rating: 8.7,
  viewers: '364 rb',
  description: 'Di tepi pantai musim panas, dua anak muda saling melewatkan sepanjang masa muda mereka.',
  coverColors: <Color>[Color(0xFF5C2C46), Color(0xFFA05C7A), Color(0xFF2A1320)],
  episodeTitles: <String>['Laut Musim Panas', 'Sinyal Cinta', 'Jawaban yang Terlambat'],
);

const Drama _bodyguard = Drama(
  id: 'female-bodyguard',
  title: 'Pengawal Pribadi Wanitaku',
  kind: '短剧',
  category: 'Aksi',
  tags: <String>['Aksi', 'Perkotaan'],
  episodes: 74,
  rating: 9.1,
  viewers: '705 rb',
  description: 'Pengawal andalan melindungi tuan muda sombong; rutinitas sehari-hari yang kacau balau.',
  coverColors: <Color>[Color(0xFF3B3B44), Color(0xFF80808E), Color(0xFF1A1A20)],
  episodeTitles: <String>['Perlindungan Pribadi', 'Jangan Terlalu Dekat', 'Tuan Muda Jangan Lari'],
);

const Drama _medicalConsort = Drama(
  id: 'medical-consort',
  title: 'Selir Dokter Luar Biasa Jangan Diganggu',
  kind: '短剧',
  category: 'Kostum',
  tags: <String>['Perjalanan Waktu', 'Romantis'],
  episodes: 92,
  rating: 9.2,
  viewers: '589 rb',
  description: 'Dokter hebat zaman modern menjadi selir yang jatuh miskin; jarum ajaibnya menyelamatkan suami sekaligus dirinya sendiri.',
  coverColors: <Color>[Color(0xFF4A2F55), Color(0xFF9A6E93), Color(0xFF20132A)],
  episodeTitles: <String>['Selir, Bangun', 'Menyelamatkan dengan Jarum', 'Selir Sibuk'],
  badge: 'Baru',
);

const List<Drama> mockDramas = <Drama>[
  _flashMarriage,
  _rebirth,
  _failedLove,
  _princess,
  _hiddenIdentity,
  _contractBride,
  _eighties,
  _changan,
  _night,
  _heartbeat,
  _bodyguard,
  _medicalConsort,
];

/// Banner carousel on the home tab.
const List<Drama> mockFeatured = <Drama>[_flashMarriage, _rebirth, _princess];

final Drama mockHero = mockFeatured.first;

const List<Drama> mockRecentUpdates = <Drama>[
  _medicalConsort,
  _hiddenIdentity,
  _changan,
  _rebirth,
  _heartbeat,
  _eighties,
];

/// Ikuti Drama → Koleksi.
const List<Drama> mockFavorites = <Drama>[
  _rebirth,
  _failedLove,
  _princess,
  _hiddenIdentity,
  _changan,
  _medicalConsort,
];

const DramaCategory _cityCategory = DramaCategory(
  name: 'Perkotaan',
  displayCount: 236,
  coverColors: <Color>[Color(0xFF3B2B32), Color(0xFF8C5A5F), Color(0xFF181015)],
  matchTags: <String>['Perkotaan'],
);

/// Browse categories pada tab Kategori.
const List<DramaCategory> mockCategories = <DramaCategory>[
  _cityCategory,
  DramaCategory(
    name: 'Kostum',
    displayCount: 198,
    coverColors: <Color>[
      Color(0xFF4A3820),
      Color(0xFFB08A55),
      Color(0xFF1D150C),
    ],
  ),
  DramaCategory(
    name: 'Roman Modern',
    displayCount: 215,
    coverColors: <Color>[
      Color(0xFF4C2F3D),
      Color(0xFFA87386),
      Color(0xFF1F1218),
    ],
    matchTags: <String>['Romantis', 'Cinta'],
  ),
  DramaCategory(
    name: 'Misteri',
    displayCount: 127,
    coverColors: <Color>[
      Color(0xFF23313D),
      Color(0xFF5C7182),
      Color(0xFF111820),
    ],
    matchTags: <String>['Misteri'],
  ),
  DramaCategory(
    name: 'Aksi',
    displayCount: 143,
    coverColors: <Color>[
      Color(0xFF3A2A2A),
      Color(0xFF8E5B4C),
      Color(0xFF191010),
    ],
    matchTags: <String>['Aksi'],
  ),
  DramaCategory(
    name: 'Keluarga',
    displayCount: 109,
    coverColors: <Color>[
      Color(0xFF3F3B28),
      Color(0xFF8F8A5E),
      Color(0xFF1A1910),
    ],
    matchTags: <String>['Keluarga'],
  ),
  DramaCategory(
    name: 'Kebangkitan',
    displayCount: 186,
    coverColors: <Color>[
      Color(0xFF283B3A),
      Color(0xFF5E8B84),
      Color(0xFF101A19),
    ],
    matchTags: <String>['Kebangkitan'],
  ),
  DramaCategory(
    name: 'Romantis',
    displayCount: 254,
    coverColors: <Color>[
      Color(0xFF5A2E3F),
      Color(0xFFC47E95),
      Color(0xFF25101A),
    ],
    matchTags: <String>['Romantis'],
  ),
  DramaCategory(
    name: 'Perjalanan Waktu',
    displayCount: 96,
    coverColors: <Color>[
      Color(0xFF2F2A4C),
      Color(0xFF7469A8),
      Color(0xFF14122A),
    ],
    matchTags: <String>['Perjalanan Waktu'],
  ),
  DramaCategory(
    name: 'Era',
    displayCount: 78,
    coverColors: <Color>[
      Color(0xFF343A28),
      Color(0xFF7C8A5A),
      Color(0xFF161A10),
    ],
    matchTags: <String>['Era'],
  ),
  DramaCategory(
    name: 'Cinta',
    displayCount: 132,
    coverColors: <Color>[
      Color(0xFF4C2430),
      Color(0xFFA85B6C),
      Color(0xFF1F0D12),
    ],
    matchTags: <String>['Cinta'],
  ),
];

/// Categories selected by the top filter chips before "Lainnya" is expanded.
const int mockCategoryFilterCount = 8;

const List<WatchRecord> mockWatchHistory = <WatchRecord>[
  WatchRecord(drama: _flashMarriage, progress: 0.15, lastEpisode: 12),
  WatchRecord(drama: _rebirth, progress: 0.46, lastEpisode: 37),
  WatchRecord(drama: _princess, progress: 0.32, lastEpisode: 25),
];

/// Kartu "Lanjutkan" di bagian atas tab Ikuti Drama.
const WatchRecord mockContinueWatching = WatchRecord(
  drama: _flashMarriage,
  progress: 0.15,
  lastEpisode: 12,
);

const List<MembershipPlan> mockMembershipPlans = <MembershipPlan>[
  MembershipPlan(
    name: 'Paket Bulanan',
    price: '18',
    originalPrice: '30',
    period: 'Berlangganan Bulanan',
    recommended: true,
  ),
  MembershipPlan(name: 'Paket Musiman', price: '48', originalPrice: '90', period: 'Berlangganan Musiman'),
  MembershipPlan(
    name: 'Paket Tahunan',
    price: '168',
    originalPrice: '380',
    period: 'Berlangganan Tahunan',
  ),
];
