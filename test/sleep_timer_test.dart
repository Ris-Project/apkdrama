import 'package:apexduanju/player/sleep_timer.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_clock.dart';

/// Logika penghitungan timer dan penentuan tujuan setelah episode ini selesai.
///
/// Waktu [SleepTimer] berasal dari `now` yang di-inject, di sini dimajukan manual dengan [FakeClock];
/// Tick periodik adalah `Timer` nyata, digerakkan fake clock milik flutter_test — testWidgets
/// Di lingkungan `tester.pump(durasi)` memajukan FakeAsync dan memicu timer yang jatuh tempo dalam durasi itu.
void main() {
  late FakeClock clock;
  late int fired;

  setUp(() {
    clock = FakeClock();
    fired = 0;
  });

  SleepTimer create() => SleepTimer(now: clock.now, onElapsed: () => fired++);

  /// Jam dinding berjalan seiring jam palsu, dan memicu tick yang jatuh tempo selama periode ini.
  Future<void> elapse(WidgetTester tester, Duration by) async {
    clock.advance(by);
    await tester.pump(by);
  }

  /// Jam dinding hanya berjalan [by], tepat memicu tick sekali: untuk membuat tick tidak sinkron dengan jam dinding
  /// (Timer akan tertunda saat aplikasi berjalan di background).
  Future<void> tickAfter(WidgetTester tester, Duration by) async {
    clock.advance(by);
    await tester.pump(SleepTimer.tickInterval);
  }

  testWidgets(
    'countdown remaining follows the wall clock, not the tick count',
    (WidgetTester tester) async {
      final SleepTimer timer = create();
      timer.startCountdown(const Duration(minutes: 15));
      expect(timer.state.value?.remaining, const Duration(minutes: 15));

      // Jam dinding berjalan 100 detik, tapi hanya 90 tick terjadi: waktu sisa harus dihitung berdasarkan waktu nyata.
      clock.advance(const Duration(seconds: 100));
      await tester.pump(const Duration(seconds: 90));

      expect(
        timer.state.value?.remaining,
        const Duration(minutes: 13, seconds: 20),
      );
      expect(timer.state.value?.total, const Duration(minutes: 15));
      timer.dispose();
    },
  );

  testWidgets(
    'countdown fires exactly once when a tick finds the deadline passed',
    (WidgetTester tester) async {
      final SleepTimer timer = create();
      timer.startCountdown(const Duration(minutes: 15));
      await elapse(tester, const Duration(minutes: 14, seconds: 59));
      expect(fired, 0);

      // Tepat di saat itu tidak ada tick: Saat tick berikutnya tiba, harus mengecek jam dinding untuk menentukan waktu selesai.
      await tickAfter(tester, const Duration(seconds: 4));
      expect(fired, 1);
      expect(timer.state.value, isNull);

      // Setelah tick berikutnya tidak akan ada callback lagi.
      await elapse(tester, const Duration(minutes: 5));
      expect(fired, 1);
      timer.dispose();
    },
  );

  testWidgets('cancel disarms the countdown', (WidgetTester tester) async {
    final SleepTimer timer = create();
    timer.startCountdown(const Duration(minutes: 15));
    timer.cancel();
    expect(timer.state.value, isNull);

    await elapse(tester, const Duration(minutes: 16));
    expect(fired, 0);
    timer.dispose();
  });

  testWidgets('restarting a countdown replaces the previous deadline', (
    WidgetTester tester,
  ) async {
    final SleepTimer timer = create();
    timer.startCountdown(const Duration(minutes: 15));
    await elapse(tester, const Duration(minutes: 10));

    timer.startCountdown(const Duration(minutes: 30));
    expect(timer.state.value?.remaining, const Duration(minutes: 30));

    // Timer 15 menit lama tidak bisa dipicu, timer 30 menit baru yang bisa dipicu.
    await elapse(tester, const Duration(minutes: 5, seconds: 1));
    expect(fired, 0);
    await elapse(tester, const Duration(minutes: 24, seconds: 58));
    expect(fired, 0);
    await elapse(tester, const Duration(seconds: 1));
    expect(fired, 1);
    timer.dispose();
  });

  testWidgets('remaining time rounds up so the label never shows 00:00 early', (
    WidgetTester tester,
  ) async {
    final SleepTimer timer = create();
    timer.startCountdown(const Duration(minutes: 15));

    // Baru lewat 0.5 detik: sisa 14:59.5, masukan harus terus menampilkan 15:00 bukan loncat ke 14:59.
    await tickAfter(tester, const Duration(milliseconds: 500));
    expect(timer.state.value?.remaining, const Duration(minutes: 15));

    // Hanya tersisa 0.5 detik: tampilkan 00:01, bukan menampilkan 00:00 lebih dulu.
    await tickAfter(tester, const Duration(minutes: 14, seconds: 59));
    expect(timer.state.value?.remaining, const Duration(seconds: 1));
    expect(fired, 0);

    await tickAfter(tester, const Duration(milliseconds: 500));
    expect(fired, 1);
    timer.dispose();
  });

  testWidgets('a sliver under one second still counts as 00:01', (
    WidgetTester tester,
  ) async {
    final SleepTimer timer = create();
    timer.startCountdown(const Duration(minutes: 15));

    // tick jatuh dalam 1ms terakhir sebelum deadline: pemotongan per milidetik akan dihitung sebagai 0, menampilkan 00:00 lebih cepat. 
    await tickAfter(
      tester,
      const Duration(
        minutes: 14,
        seconds: 59,
        milliseconds: 999,
        microseconds: 500,
      ),
    );
    expect(timer.state.value?.remaining, const Duration(seconds: 1));
    expect(fired, 0);
    timer.dispose();
  });

  testWidgets('the same displayed second does not notify listeners again', (
    WidgetTester tester,
  ) async {
    final SleepTimer timer = create();
    int notifications = 0;
    timer.state.addListener(() => notifications++);

    timer.startCountdown(const Duration(minutes: 15));
    expect(notifications, 1);

    // Setelah 2 tick masih berhenti di 15:00: input tidak boleh membangun ulang untuk detik yang sama dua kali.
    await tickAfter(tester, const Duration(milliseconds: 400));
    await tickAfter(tester, const Duration(milliseconds: 400));
    expect(timer.state.value?.remaining, const Duration(minutes: 15));
    expect(notifications, 1);

    // Notifikasi dikirim saat tick ketiga melewati batas detik penuh.
    await tickAfter(tester, const Duration(milliseconds: 400));
    expect(
      timer.state.value?.remaining,
      const Duration(minutes: 14, seconds: 59),
    );
    expect(notifications, 2);
    timer.dispose();
  });

  testWidgets(
    'episode-end mode never fires on time and flags the episode end',
    (WidgetTester tester) async {
      final SleepTimer timer = create();
      timer.armUntilEpisodeEnd();

      expect(timer.stopsAtEpisodeEnd, isTrue);
      expect(timer.state.value?.mode, SleepTimerMode.episodeEnd);

      await elapse(tester, const Duration(hours: 3));
      expect(fired, 0);
      expect(timer.stopsAtEpisodeEnd, isTrue);

      timer.cancel();
      expect(timer.stopsAtEpisodeEnd, isFalse);
      expect(timer.state.value, isNull);
      timer.dispose();
    },
  );

  testWidgets('switching between modes keeps only the latest one armed', (
    WidgetTester tester,
  ) async {
    final SleepTimer timer = create();
    timer.startCountdown(const Duration(minutes: 15));
    await elapse(tester, const Duration(minutes: 1));

    // Setelah diubah menjadi 'setelah episode ini selesai', timer mundur seharusnya tidak mematikan pemutar.
    timer.armUntilEpisodeEnd();
    await elapse(tester, const Duration(minutes: 20));
    expect(fired, 0);
    expect(timer.stopsAtEpisodeEnd, isTrue);

    // Ubah kembali ke hitung mundur, 'setelah episode ini selesai' menjadi tidak berfungsi.
    timer.startCountdown(const Duration(minutes: 30));
    expect(timer.stopsAtEpisodeEnd, isFalse);
    await elapse(tester, const Duration(minutes: 29, seconds: 59));
    expect(fired, 0);
    await elapse(tester, const Duration(seconds: 1));
    expect(fired, 1);
    timer.dispose();
  });

  testWidgets('dispose stops the ticker and the elapsed callback', (
    WidgetTester tester,
  ) async {
    final SleepTimer timer = create();
    timer.startCountdown(const Duration(minutes: 15));
    timer.dispose();

    await elapse(tester, const Duration(minutes: 16));
    expect(fired, 0);
  });

  testWidgets('a non-positive duration fires immediately', (
    WidgetTester tester,
  ) async {
    final SleepTimer timer = create();
    timer.startCountdown(Duration.zero);
    expect(fired, 1);
    expect(timer.state.value, isNull);

    await elapse(tester, const Duration(minutes: 30));
    expect(fired, 1);
    timer.dispose();
  });

  test('episode end action prefers the sleep timer over auto play', () {
    expect(
      episodeEndAction(autoPlay: true, sleepTimerStopsAtEpisodeEnd: true),
      EpisodeEndAction.closeForSleepTimer,
    );
    expect(
      episodeEndAction(autoPlay: false, sleepTimerStopsAtEpisodeEnd: true),
      EpisodeEndAction.closeForSleepTimer,
    );
    expect(
      episodeEndAction(autoPlay: true, sleepTimerStopsAtEpisodeEnd: false),
      EpisodeEndAction.advance,
    );
    expect(
      episodeEndAction(autoPlay: false, sleepTimerStopsAtEpisodeEnd: false),
      EpisodeEndAction.none,
    );
  });
}
