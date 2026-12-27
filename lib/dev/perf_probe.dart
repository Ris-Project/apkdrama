import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'perf_probe_bench.dart';

/// Probe baseline performa: hanya di-compile ke alur startup bila `--dart-define=PERF_PROBE=true`.
///
/// Menggantikan UI normal, menjalankan script tetap sejenak lalu menulis hasilnya baris demi baris ke `%TEMP%\apex-perf.log`
/// dan keluar, jadi tidak berebut antrean dengan permintaan milik beranda/halaman kategori sendiri. Hal yang dihitung:
///
/// 1. **Apakah bridging SDK menserialisasi panggilan paralel** — kirim dua panggilan bersamaan, lihat yang selesai belakangan
///    apakah ≈ jumlah keduanya (serial) atau ≈ yang lebih lambat (paralel);
/// 2. **Waktu nyata agregasi halaman detail, resolve alamat, frame pertama**;
/// 3. **Soft render vs render GPU** untuk frame pertama dan pemakaian CPU selama pemutaran;
/// 4. **Unduhan sampul paralel** (murni dart:io, untuk menentukan apakah masalah ada di layer jaringan).
///
/// Jatah resolve terbatas, seluruh script hanya mem-parse satu episode.
const bool kPerfProbeEnabled = bool.fromEnvironment('PERF_PROBE');

/// Host probe: langsung menggantikan UI normal di [runApp].
class PerfProbeHost extends StatefulWidget {
  const PerfProbeHost({super.key});

  @override
  State<PerfProbeHost> createState() => _PerfProbeHostState();
}

class _PerfProbeHostState extends State<PerfProbeHost> {
  /// Render output yang saat ini terpasang di antarmuka. Pengukuran bingkai pertama harus benar-benar memasang [Video]:
  /// media_kit harus menunggu tekstur di-layout baru maju ke keluar layar, hanya saat membuat controller baru di sisi Dart
  /// `Player.open` akan terus menunggu file-loaded.
  VideoController? _controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_run()));
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 480,
            height: 270,
            child: _controller == null
                ? const Text('perf probe running')
                : Video(controller: _controller!),
          ),
        ),
      ),
    );
  }

  void _mount(VideoController? controller) {
    if (!mounted) {
      return;
    }
    setState(() => _controller = controller);
  }

  Future<void> _run() async {
    final PerfLog log = PerfLog();
    final Stopwatch total = Stopwatch()..start();
    log.add('generated_at=${DateTime.now().toIso8601String()}');
    log.add(
      'platform=${Platform.operatingSystem} ${Platform.version.split(' ').first}',
    );
    try {
      await runPerfBench(log, _mount);
    } catch (error, stack) {
      log.add('fatal=${oneLine(error)}');
      debugPrint('[perf] fatal $error\n$stack');
    }
    total.stop();
    log.add('total_ms=${total.elapsedMilliseconds}');
    exit(0);
  }
}

/// Log performa ditulis per baris ke disk: tiap item selesai langsung tulis file dan log, saat satu tahap macet
/// Dari baris terakhir juga bisa terlihat macet di mana.
class PerfLog {
  PerfLog() {
    try {
      File(_logPath).writeAsStringSync('# ApexDrama perf probe\n');
    } catch (error) {
      debugPrint('[perf] open log failed: $error');
    }
  }

  static String get _logPath =>
      '${Directory.systemTemp.path}${Platform.pathSeparator}apex-perf.log';

  final List<String> lines = <String>[];

  void add(String line) {
    lines.add(line);
    debugPrint('[perf] $line');
    try {
      File(_logPath).writeAsStringSync('$line\n', mode: FileMode.append);
    } catch (error) {
      debugPrint('[perf] append failed: $error');
    }
  }
}

/// Pengecualian dipipihkan satu baris, mudah ditulis ke log.
String oneLine(Object error) => error.toString().replaceAll('\n', ' | ');
