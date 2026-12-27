import 'dart:io';

import 'package:openhongguo/openhongguo.dart';

import '../data/repository/sdk_repositories.dart';
import '../models/catalog.dart';
import '../models/drama.dart';
import '../models/playback.dart';
import 'perf_probe.dart';

/// Pembungkus penghitungan waktu: sukses maupun gagal durasinya ditulis ke log.
Future<T> timed<T>(
  PerfLog out,
  String name,
  Future<T> Function() run,
) async {
  final Stopwatch clock = Stopwatch()..start();
  try {
    return await run();
  } finally {
    clock.stop();
    out.add('$name=${clock.elapsedMilliseconds}');
  }
}

/// Saat penyelesai belakangan jelas lebih lambat dari yang dulu dinilai serial (saat paralel keduanya harusnya berdekatan).
bool looksSerialized(int a, int b) {
  if (a < 0 || b < 0) {
    return false;
  }
  final int min = a < b ? a : b;
  final int max = a < b ? b : a;
  return min > 0 && max > min * 3 ~/ 2;
}

/// Prioritas mengambil koleksi sampul kanal drama pendek; bila tidak didapat fallback ke satu sampul drama yang baru di-resolve.
Future<List<String>> coverUrls(
  OpenhongguoClient client,
  SdkCatalogRepository catalog,
  String seriesId,
) async {
  final List<String> urls = <String>[];
  try {
    final DramaPage page = await catalog.discoverFeed('Drama');
    for (final Drama drama in page.items) {
      if (drama.coverUrl.isNotEmpty) {
        urls.add(drama.coverUrl);
      }
    }
  } catch (_) {
    // Saat saluran belum terhubung, gunakan fallback tunggal di bawah ini.
  }
  if (urls.isEmpty) {
    try {
      final Series series = await client.getSeries(seriesId);
      if (series.coverUrl.isNotEmpty) {
        urls.add(series.coverUrl);
      }
    } catch (_) {
      // Tidak ada cover yang tersedia, lewati tahap cover.
    }
  }
  return urls;
}

Future<bool> fetchBytes(HttpClient http, String url) async {
  final HttpClientRequest request = await http.getUrl(Uri.parse(url));
  final HttpClientResponse response = await request.close();
  await response.drain<void>();
  return response.statusCode == 200;
}

String streamUrl(PlaybackBundle bundle) {
  for (final StreamInfo stream in bundle.streams) {
    if (stream.url.isNotEmpty) {
      return stream.url;
    }
  }
  return '';
}

/// Total waktu CPU kumulatif proses ini (milidetik), selisih dua sampling ÷ wall clock = persentase rata-rata pemakaian core.
Future<int> processCpuMs() async {
  try {
    final ProcessResult result = await Process.run('powershell', <String>[
      '-NoProfile',
      '-Command',
      // $pid akan disisipkan oleh Dart dengan nomor proses asli dan digabungkan ke perintah, PowerShell sudah menerima angka.
      '(Get-Process -Id $pid).TotalProcessorTime.TotalMilliseconds',
    ]);
    // TotalProcessorTime.TotalMilliseconds adalah desimal, langsung menggunakan int.parse akan gagal.
    return double.tryParse((result.stdout as String).trim())?.round() ?? -1;
  } catch (_) {
    return -1;
  }
}
