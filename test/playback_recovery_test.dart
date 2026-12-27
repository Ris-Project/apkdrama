import 'package:flutter_test/flutter_test.dart';
import 'package:apexduanju/models/playback.dart';
import 'package:apexduanju/player/playback_recovery.dart';

StreamInfo _stream({String backup = ''}) => StreamInfo(
      definition: '720p',
      url: 'https://cdn.example/main.m3u8',
      backupUrl: backup,
    );

void main() {
  late PlaybackRecovery recovery;

  setUp(() => recovery = PlaybackRecovery());

  test('Ada alamat cadangan: dulu backup, lalu refresh, terakhir stop', () {
    final StreamInfo stream = _stream(backup: 'https://cdn.example/b.m3u8');
    expect(recovery.next(stream), PlaybackRecoveryAction.backup);
    expect(recovery.next(stream), PlaybackRecoveryAction.refresh);
    expect(recovery.next(stream), PlaybackRecoveryAction.stop);
  });

  test('Tanpa alamat cadangan langsung refresh', () {
    final StreamInfo stream = _stream();
    expect(recovery.next(stream), PlaybackRecoveryAction.refresh);
    expect(recovery.next(stream), PlaybackRecoveryAction.stop);
  });

  test('Alamat cadangan hanya dicoba sekali', () {
    final StreamInfo stream = _stream(backup: 'https://cdn.example/b.m3u8');
    recovery.next(stream);
    recovery.next(stream);
    recovery.next(stream);
    recovery.reset();
    expect(recovery.next(stream), PlaybackRecoveryAction.backup);
  });

  test('Setelah reset mulai lagi dari backup', () {
    final StreamInfo stream = _stream(backup: 'https://cdn.example/b.m3u8');
    expect(recovery.next(stream), PlaybackRecoveryAction.backup);
    recovery.reset();
    expect(recovery.next(stream), PlaybackRecoveryAction.backup);
  });
}
