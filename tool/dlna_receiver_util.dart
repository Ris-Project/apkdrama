// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Membaca argumen command line `--name value`.
String? argValue(List<String> args, String name) {
  final int index = args.indexOf(name);
  return index >= 0 && index + 1 < args.length ? args[index + 1] : null;
}

/// Mem-parse header SSDP / HTTP (tidak sensitif huruf besar-kecil).
String? dlnaHeader(String text, String name) {
  final RegExpMatch? match = RegExp(
    '^${RegExp.escape(name)}:\\s*(.+?)\\s*\$',
    caseSensitive: false,
    multiLine: true,
  ).firstMatch(text);
  return match?.group(1);
}

/// Mengambil isi teks tag pertama bernama sama dari SOAP / XML (kompatibel prefix namespace).
String dlnaTag(String xml, String tag) {
  final RegExpMatch? match = RegExp(
    '<(?:\\w+:)?$tag[^>]*>(.*?)</(?:\\w+:)?$tag>',
    caseSensitive: false,
    dotAll: true,
  ).firstMatch(xml);
  return unescapeXml(match?.group(1)?.trim() ?? '');
}

String escapeXml(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

String unescapeXml(String value) => value
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&amp;', '&');

String formatDlnaTime(Duration value) {
  final int total = value.inSeconds.clamp(0, 359999);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(total ~/ 3600)}:${two((total % 3600) ~/ 60)}:'
      '${two(total % 60)}';
}

Duration? parseDlnaTime(String value) {
  final List<String> chunks = value.trim().split(':');
  if (chunks.length < 2 || chunks.length > 3) {
    return null;
  }
  int seconds = 0;
  for (final String chunk in chunks) {
    final int? part = int.tryParse(chunk);
    if (part == null || part < 0) {
      return null;
    }
    seconds = seconds * 60 + part;
  }
  return Duration(seconds: seconds);
}

/// Benar-benar mengambil sepotong stream dari alamat forward sisi pengirim, mensimulasikan TV membaca header file.
///
/// Menarik 256KB pertama: memverifikasi keterjangkauan dan Range, dan memeriksa deklarasi enkripsi `moov` dalam potongan ini
/// Sudah dihapus (`encv` / `enca` / `sinf` / `senc` semuanya tidak boleh muncul) — muncul berarti
/// Sisi pengirim tidak lewat cabang dekripsi, TV menerima MP4 terenkripsi yang tidak bisa didekode.
Future<void> probeStream(String url) async {
  if (url.isEmpty) {
    return;
  }
  String direct(Uri _) => 'DIRECT';
  final HttpClient client = HttpClient()
    // Alamat LAN tidak menggunakan sistem / proxy lingkungan (kalau tidak, akan mendapatkan 502 dari proxy).
    ..findProxy = direct
    ..connectionTimeout = const Duration(seconds: 6);
  try {
    const int probeBytes = 256 * 1024;
    final HttpClientRequest request = await client.getUrl(Uri.parse(url));
    request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-${probeBytes - 1}');
    final HttpClientResponse response = await request.close();
    final BytesBuilder buffer = await response.fold<BytesBuilder>(
      BytesBuilder(copy: false),
      (BytesBuilder buffer, List<int> chunk) => buffer..add(chunk),
    );
    final Uint8List head = buffer.takeBytes();
    final String range = response.headers.value('content-range') ?? '-';
    print(
      '[Verifikasi stream] ${response.statusCode} '
      '${response.headers.contentType} ${head.length}B range=$range',
    );
    if (response.statusCode != 200 && response.statusCode != 206) {
      print('[Verifikasi stream] Status tidak normal, periksa forward sisi pengirim / CDN');
      return;
    }
    final String text = latin1.decode(head);
    final List<String> leftovers = <String>[
      for (final String marker in <String>['encv', 'enca', 'sinf', 'senc'])
        if (text.contains(marker)) marker,
    ];
    if (leftovers.isEmpty) {
      print('[Verifikasi stream] Header sudah tanpa penanda enkripsi: sisi TV bisa mem-parse sebagai MP4 biasa');
    } else {
      print('[Verifikasi stream] Header masih ada penanda enkripsi $leftovers: sisi pengirim tidak mendekripsi jalur stream ini');
    }
  } catch (error) {
    print('[Verifikasi stream] Gagal: $error');
  } finally {
    client.close(force: true);
  }
}

/// Memilih satu IPv4 LAN yang terjangkau TV / ponsel, prioritas NIC nirkabel.
Future<String?> lanAddress() async {
  final List<NetworkInterface> interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
    includeLoopback: false,
    includeLinkLocal: false,
  );
  String? fallback;
  for (final NetworkInterface interface in interfaces) {
    final bool wireless = <String>['wlan', 'wifi', 'wi-fi', 'en0'].any(
      (String item) => interface.name.toLowerCase().contains(item),
    );
    for (final InternetAddress address in interface.addresses) {
      if (!_isPrivate(address.address)) {
        continue;
      }
      if (wireless) {
        return address.address;
      }
      fallback ??= address.address;
    }
  }
  return fallback;
}

bool _isPrivate(String address) {
  final List<int> parts = address
      .split('.')
      .map((String part) => int.tryParse(part) ?? -1)
      .toList();
  if (parts.length != 4 || parts.any((int part) => part < 0)) {
    return false;
  }
  return parts[0] == 10 ||
      (parts[0] == 192 && parts[1] == 168) ||
      (parts[0] == 172 && parts[1] >= 16 && parts[1] <= 31);
}
