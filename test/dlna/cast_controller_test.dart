import 'package:apexduanju/services/dlna/cast_controller.dart';
import 'package:apexduanju/services/dlna/cast_media.dart';
import 'package:apexduanju/services/dlna/cast_proxy.dart';
import 'dart:async';

import 'package:apexduanju/services/dlna/cast_queue.dart';
import 'package:apexduanju/services/dlna/dlna_control.dart';
import 'package:apexduanju/services/dlna/dlna_description.dart';
import 'package:apexduanju/services/dlna/dlna_device.dart';
import 'package:apexduanju/services/dlna/dlna_manual.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeTransport implements CastTransport {
  final List<String> calls = <String>[];
  String state = 'PLAYING';

  /// Jika tidak null, play() akan menunggu hingga selesai, digunakan untuk mensimulasikan "sedang terhubung".
  Completer<void>? gate;

  /// Jika tidak null, transportState() akan menunggu hingga selesai, mensimulasikan "perangkat lambat merespons".
  Completer<void>? stateGate;

  /// Masing-masing biarkan stop() / pause() menunggu hingga selesai; setelah jeda selesai, lempar kesalahan.
  Completer<void>? stopGate;
  Completer<void>? pauseGate;

  /// play() berikutnya dilempar error, untuk mensimulasikan kegagalan start.
  bool failNextPlay = false;
  Duration current = Duration.zero;
  int stateChecks = 0;

  @override
  Future<void> setAvTransportUri({required String uri, required String title, String mime = 'video/mp4'}) async {
    calls.add('setUri:$title');
  }

  @override
  Future<void> play() async {
    calls.add('play');
    if (failNextPlay) {
      failNextPlay = false;
      throw const DlnaException('设备拒绝播放');
    }
    await gate?.future;
  }

  @override
  Future<void> pause() async {
    state = 'PAUSED_PLAYBACK';
    calls.add('pause');
    if (pauseGate != null) {
      await pauseGate!.future;
      pauseGate = null;
      throw const DlnaException('暂停指令超时');
    }
  }

  @override
  Future<void> stop() async {
    state = 'STOPPED';
    calls.add('stop');
    await stopGate?.future;
  }

  @override
  Future<void> seek(Duration position) async {
    current = position;
    calls.add('seek:${position.inSeconds}');
  }

  @override
  Future<String> transportState() async {
    stateChecks++;
    await stateGate?.future;
    return state;
  }

  @override
  Future<Duration?> position() async => current;

  @override
  void close() => calls.add('close');
}

class _StubProxy extends CastProxyServer {
  @override
  Future<String> start({
    required CastMedia media,
    required String userAgent,
    String? towardHost,
  }) async => 'http://127.0.0.1:9999/cast/t.${media.extension}';

  @override
  Future<void> stop() async {}
}

void main() {
  final DlnaDevice device = DlnaDevice(
    name: '客厅电视',
    location: Uri.parse('http://192.168.1.9:8080/desc.xml'),
    avTransportUrl: Uri.parse('http://192.168.1.9:8080/av'),
  );

  group('CastController', () {
    test('Dulu Play menunggu perangkat melaporkan PLAYING baru Seek, selesai auto-maraton episode berikutnya dan melaporkan progres', () async {
      final _FakeTransport transport = _FakeTransport();
      final List<CastProgress> reported = <CastProgress>[];
      final List<int> loaded = <int>[];
      final CastController controller = CastController(
        proxy: _StubProxy(),
        transportFactory: (_) => transport,
        pollInterval: const Duration(milliseconds: 20),
      );
      addTearDown(controller.dispose);

      await controller.start(
        device: device,
        queue: CastQueue(
          episodeCount: 2,
          load: (int ep, {bool fresh = false}) async {
            loaded.add(ep);
            return CastMedia(
              upstream: Uri.parse('http://example.invalid/$ep.mp4'),
              duration: const Duration(seconds: 60),
            );
          },
          title: (int ep) => '测试剧 第$ep集',
          onProgress: reported.add,
        ),
        episode: 1,
        userAgent: 'UA',
        startAt: const Duration(seconds: 25),
      );

      expect(controller.phase, CastPhase.casting);
      expect(
        transport.calls.take(3),
        orderedEquals(<String>['setUri:测试剧 第1集', 'play', 'seek:25']),
      );

      // Simulasikan hingga akhir episode lalu TV terhenti → harus otomatis ke episode 2.
      await Future<void>.delayed(const Duration(milliseconds: 40));
      transport
        ..current = const Duration(seconds: 58)
        ..state = 'STOPPED';
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(loaded, <int>[1, 2]);
      expect(controller.episode, 2);
      expect(reported.any((CastProgress p) => p.episode == 1 && p.completed), isTrue);

      final stopped = await controller.stop();
      expect(stopped.episode, 2);
      expect(controller.phase, CastPhase.idle);
    });
  });

  group('CastController berhenti dan retry', () {
    test('Mengakhiri screen cast di tengah koneksi: mengirim Stop ke perangkat, setelahnya tidak lagi menyusulkan putar / seek', () async {
      final _FakeTransport transport = _FakeTransport();
      final CastController controller = CastController(
        proxy: _StubProxy(),
        transportFactory: (_) => transport,
      );
      transport.gate = Completer<void>();
      final Future<void> starting = controller.start(
        device: device,
        userAgent: 'UA',
        episode: 1,
        startAt: const Duration(seconds: 30),
        queue: CastQueue(
          episodeCount: 1,
          load: (int _, {bool fresh = false}) async => CastMedia(
            upstream: Uri.parse('http://example.invalid/1.mp4'),
          ),
          title: (int _) => '第1集',
          onProgress: (_) {},
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(transport.calls, contains('play'));
      await controller.stop();
      expect(transport.calls, contains('stop'));
      // play() yang ditunda baru kembali: tidak bisa lagi Seek atau masuk ke status pemutaran.
      transport.gate!.complete();
      await starting;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(transport.calls.where((String c) => c.startsWith('seek')), isEmpty);
      expect(controller.phase, CastPhase.idle);
    });

    test('Retry setelah gagal memaksa resolve ulang; saat error, dispose tetap mengirim Stop ke perangkat', () async {
      final _FakeTransport transport = _FakeTransport();
      final List<bool> freshFlags = <bool>[];
      final CastController controller = CastController(
        proxy: _StubProxy(),
        transportFactory: (_) => transport,
      );
      transport.failNextPlay = true;
      await controller.start(
        device: device,
        userAgent: 'UA',
        episode: 1,
        queue: CastQueue(
          episodeCount: 1,
          load: (int _, {bool fresh = false}) async {
            freshFlags.add(fresh);
            return CastMedia(upstream: Uri.parse('http://example.invalid/1.mp4'));
          },
          title: (int _) => '第1集',
          onProgress: (_) {},
        ),
      );
      expect(controller.phase, CastPhase.error);
      expect(freshFlags, <bool>[false]);

      await controller.retry();
      expect(freshFlags, <bool>[false, true]);
      controller.dispose();
      expect(transport.calls.last, isNot('close'));
      expect(transport.calls, contains('stop'));
    });
  });

  group('CastController berhenti dan polling yang datang terlambat', () {
    test('Permintaan query perangkat kembali terlambat: setelah berakhir tidak boleh terpicu maraton olehnya', () async {
      final _FakeTransport transport = _FakeTransport();
      final List<int> loaded = <int>[];
      final CastController controller = CastController(
        proxy: _StubProxy(),
        transportFactory: (_) => transport,
        pollInterval: const Duration(milliseconds: 20),
      );
      addTearDown(controller.dispose);
      await controller.start(
        device: device,
        userAgent: 'UA',
        episode: 1,
        duration: const Duration(seconds: 60),
        queue: CastQueue(
          episodeCount: 3,
          load: (int ep, {bool fresh = false}) async {
            loaded.add(ep);
            return CastMedia(upstream: Uri.parse('http://example.invalid/$ep.mp4'));
          },
          title: (int ep) => '第$ep集',
          onProgress: (_) {},
        ),
      );
      // Sudah diputar normal (_played benar), query berikutnya dilampirkan ke sesi perangkat.
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(transport.calls.where((String c) => c == 'play').length, 1);
      transport.stateGate = Completer<void>();
      await Future<void>.delayed(const Duration(milliseconds: 60));

      transport
        ..state = 'STOPPED'
        ..current = const Duration(seconds: 59);
      final Future<void> stopping = controller.stop();
      // stop akan membaca posisi / kirim Stop (tidak menjalankan query yang di-tasksuspend).
      await stopping;
      // Polling yang ditunda baru kembali sekarang, membawa 'selesai': seluruhnya harus dibatalkan.
      transport.stateGate!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(loaded, <int>[1]);
      expect(controller.phase, CastPhase.idle);
      expect(transport.calls.where((String c) => c.contains('SetUri') || c == 'play').length,
          lessThanOrEqualTo(2));
    });
  });

  group('Jendela berhenti CastController dan perintah kontrol yang datang terlambat', () {
    Future<CastController> casting(
      _FakeTransport transport,
      List<int> loaded,
    ) async {
      final CastController controller = CastController(
        proxy: _StubProxy(),
        transportFactory: (_) => transport,
        pollInterval: const Duration(milliseconds: 20),
      );
      addTearDown(controller.dispose);
      await controller.start(
        device: device,
        userAgent: 'UA',
        episode: 1,
        duration: const Duration(seconds: 60),
        queue: CastQueue(
          episodeCount: 3,
          load: (int ep, {bool fresh = false}) async {
            loaded.add(ep);
            return CastMedia(upstream: Uri.parse('http://example.invalid/$ep.mp4'));
          },
          title: (int ep) => '第$ep集',
          onProgress: (_) {},
        ),
      );
      return controller;
    }

    test('Saat berhenti masih menunggu perangkat menjawab, ketuk episode berikutnya tidak efektif; berhenti berulang reuse sesi yang sama', () async {
      final _FakeTransport transport = _FakeTransport();
      final List<int> loaded = <int>[];
      final CastController controller = await casting(transport, loaded);
      transport.stopGate = Completer<void>();
      final Future<({int episode, Duration position})> first = controller.stop();
      final Future<({int episode, Duration position})> second = controller.stop();
      expect(identical(first, second), isTrue);
      await controller.next();
      await controller.reload();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(loaded, <int>[1], reason: 'Selama berhenti tidak boleh memulai episode baru');
      expect(transport.calls.where((String c) => c == 'stop').length, 1);
      transport.stopGate!.complete();
      await first;
      expect(controller.phase, CastPhase.idle);
      expect(controller.canNext, isFalse);
    });

    test('Permintaan pause yang menggantung dari episode sebelumnya datang terlambat dan gagal, tidak boleh membuat episode baru jadi error', () async {
      final _FakeTransport transport = _FakeTransport();
      final List<int> loaded = <int>[];
      final CastController controller = await casting(transport, loaded);
      transport.pauseGate = Completer<void>();
      final Future<void> pausing = controller.pause();
      await controller.next();
      expect(controller.episode, 2);
      transport.pauseGate!.complete();
      await pausing;
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(controller.phase, CastPhase.casting);
      expect(controller.errorMessage, isEmpty);
    });

    test('Sumber putus di tengah membuat perangkat berhenti: berubah ke keadaan error, retry resolve ulang dari posisi semula', () async {
      final _FakeTransport transport = _FakeTransport();
      final List<int> loaded = <int>[];
      final List<bool> freshFlags = <bool>[];
      final _StubProxy proxy = _StubProxy();
      final CastController controller = CastController(
        proxy: proxy,
        transportFactory: (_) => transport,
        pollInterval: const Duration(milliseconds: 20),
      );
      addTearDown(controller.dispose);
      await controller.start(
        device: device,
        userAgent: 'UA',
        episode: 1,
        duration: const Duration(seconds: 60),
        queue: CastQueue(
          episodeCount: 3,
          load: (int ep, {bool fresh = false}) async {
            loaded.add(ep);
            freshFlags.add(fresh);
            return CastMedia(upstream: Uri.parse('http://example.invalid/$ep.mp4'));
          },
          title: (int ep) => '第$ep集',
          onProgress: (_) {},
        ),
      );
      proxy.lastError = 'Alamat video kedaluwarsa, akhiri cast lalu mulai ulang';
      await Future<void>.delayed(const Duration(milliseconds: 80));
      transport
        ..state = 'STOPPED'
        ..current = const Duration(seconds: 30);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(controller.phase, CastPhase.error, reason: 'Berhenti sebelum selesai + error menarik dari sumber = stream putus');
      expect(controller.errorMessage, contains('kedaluwarsa'));
      expect(controller.position, const Duration(seconds: 30));

      await controller.retry();
      expect(freshFlags.last, isTrue);
      expect(controller.phase, CastPhase.casting);
      expect(transport.calls.last, isNot('stop'));
    });
  });

  group('Penilaian selesai CastController', () {
    test('Perangkat terus melaporkan memutar tapi progres melewati durasi, tetap dinilai selesai dan maraton', () async {
      final _FakeTransport transport = _FakeTransport();
      final List<CastProgress> reported = <CastProgress>[];
      final CastController controller = CastController(
        proxy: _StubProxy(),
        transportFactory: (_) => transport,
        pollInterval: const Duration(milliseconds: 20),
      );
      addTearDown(controller.dispose);
      await controller.start(
        device: device,
        queue: CastQueue(
          episodeCount: 2,
          load: (int ep, {bool fresh = false}) async => CastMedia(
            upstream: Uri.parse('http://example.invalid/$ep.mp4'),
            duration: const Duration(seconds: 60),
          ),
          title: (int ep) => '第$ep集',
          onProgress: reported.add,
        ),
        episode: 1,
        userAgent: 'UA',
      );
      transport.current = const Duration(seconds: 58);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(controller.episode, 1, reason: 'Kurang 2 detik ke akhir video tidak dinilai selesai lebih awal');

      transport.current = const Duration(seconds: 62);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(controller.episode, 2);
      expect(reported.any((CastProgress p) => p.episode == 1 && p.completed), isTrue);
    });
  });

  group('Parse deskripsi dan probe manual', () {
    test('Dokumen deskripsi bernamespace mem-parse AVTransport dan nama ramah', () {
      const String xml = '''
<root xmlns="urn:schemas-upnp-org:device-1-0">
  <device>
    <friendlyName>卧室电视</friendlyName>
    <serviceList>
      <service>
        <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
        <controlURL>/upnp/control/av</controlURL>
      </service>
    </serviceList>
  </device>
</root>''';
      final DlnaDevice? parsed = parseDeviceDescription(
        xml,
        Uri.parse('http://192.168.1.9:8080/desc.xml'),
      );
      expect(parsed?.name, '卧室电视');
      expect(parsed?.avTransportUrl, Uri.parse('http://192.168.1.9:8080/upnp/control/av'));
    });

    test('Hanya isi IP mem-probe path umum, mengembalikan perangkat pertama yang didukung', () async {
      final List<Uri> tried = <Uri>[];
      final ManualDeviceProbe probe = ManualDeviceProbe(
        fetch: (Uri location) async {
          tried.add(location);
          return location.path == '/dd.xml' ? device : null;
        },
      );
      final DlnaDevice? found = await probe.probe('192.168.1.9:8080');
      expect(found?.name, '客厅电视');
      expect(found?.manual, isTrue);
      expect(tried.length, greaterThan(1));
    });
  });
}
