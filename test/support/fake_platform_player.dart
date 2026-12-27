import 'package:media_kit/media_kit.dart';

/// Implementasi palsu native player media_kit: agar halaman putar / feed nyata bisa dipakai di widget test
/// menyelesaikan rantai mulai stream, hentikan, selesai (lingkungan test tidak punya native library media_kit).
///
/// Urutan event mengikuti NativePlayer media_kit 1.2.6:
/// - [stop] meng-nol-kan state dulu, lalu berurutan mengirim playing(false), completed(false),
///   position(0)、duration(0)；
/// - Satu episode selesai: dulu playing(false), baru completed(true).
class FakePlatformPlayer extends PlatformPlayer {
  FakePlatformPlayer() : super(configuration: const PlayerConfiguration());

  /// Durasi satu episode: drama pendek dua menit.
  static const Duration episodeDuration = Duration(minutes: 2);

  /// Panggilan dan peristiwa yang dicatat berdasarkan urutan kejadian, seperti `open:`, `stop`, `episodeEnd`, `dispose`.
  final List<String> calls = <String>[];
  bool disposed = false;

  void emitVideoSize(int width, int height) {
    final params = VideoParams(dw: width, dh: height);
    state = state.copyWith(videoParams: params);
    videoParamsController.add(params);
  }

  /// Maju posisi pemutaran (position stream).
  void tickPosition(Duration position) {
    state = state.copyWith(position: position);
    if (!positionController.isClosed) {
      positionController.add(position);
    }
  }

  /// Episode ini selesai diputar.
  void emitEpisodeEnd() {
    calls.add('episodeEnd');
    state = state.copyWith(playing: false, completed: true);
    if (!playingController.isClosed) {
      playingController.add(false);
    }
    if (!completedController.isClosed) {
      completedController.add(true);
    }
  }

  void _emitPlaying(bool playing) {
    if (!playingController.isClosed) {
      playingController.add(playing);
    }
  }

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    calls.add('open:${(playable as Media).uri}');
    state = state.copyWith(
      playing: play,
      completed: false,
      position: Duration.zero,
      duration: episodeDuration,
    );
    completedController.add(false);
    _emitPlaying(play);
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    state = PlayerState().copyWith(volume: state.volume, rate: state.rate);
    _emitPlaying(false);
    if (!completedController.isClosed) {
      completedController.add(false);
    }
    if (!positionController.isClosed) {
      positionController.add(Duration.zero);
    }
    if (!durationController.isClosed) {
      durationController.add(Duration.zero);
    }
  }

  @override
  Future<void> play() async {
    calls.add('play');
    state = state.copyWith(playing: true);
    _emitPlaying(true);
  }

  @override
  Future<void> pause() async {
    calls.add('pause');
    state = state.copyWith(playing: false);
    _emitPlaying(false);
  }

  @override
  Future<void> playOrPause() async {
    if (state.playing) {
      await pause();
    } else {
      await play();
    }
  }

  @override
  Future<void> seek(Duration duration) async {
    calls.add('seek:$duration');
    state = state.copyWith(position: duration);
  }

  @override
  Future<void> setVolume(double volume) async {
    calls.add('volume:$volume');
    state = state.copyWith(volume: volume);
  }

  @override
  Future<void> setRate(double rate) async {
    calls.add('rate:$rate');
    state = state.copyWith(rate: rate);
  }

  /// Di halaman pemutaran, setel kunci dekripsi dan UA melalui `(platform as dynamic).setProperty`.
  Future<void> setProperty(String name, String value) async {
    calls.add('setProperty:$name');
  }

  @override
  Future<void> dispose() async {
    calls.add('dispose');
    disposed = true;
    return super.dispose();
  }
}
