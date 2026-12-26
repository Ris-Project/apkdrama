import 'package:flutter/foundation.dart';

import 'drama.dart';

@immutable
class WatchRecord {
  const WatchRecord({
    required this.drama,
    required this.progress,
    this.lastEpisode = 1,
  });

  final Drama drama;

  /// 0.0 - 1.0
  final double progress;

  /// Episode the user stopped at.
  final int lastEpisode;

  String get progressLabel => 'Ditonton ${(progress * 100).round()}%';

  String get episodeLabel => 'Sampai episode $lastEpisode dari ${drama.episodes} episode';

  String get percentLabel => '${(progress * 100).round()}%';
}
