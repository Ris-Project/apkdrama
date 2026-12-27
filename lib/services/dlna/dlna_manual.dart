import 'dlna_device.dart';
import 'dlna_discovery.dart';

/// Menambah TV manual: untuk platform yang tidak bisa pencarian multicast (paket self-signed iOS tidak punya otorisasi multicast).
///
/// Pengguna mengisi IP TV atau alamat dokumen deskripsi; hanya tahu IP, mencoba satu per satu alamat publik tiap brand,
/// path dokumen deskripsi, siapa yang lebih dulu memberikan dokumen dengan AVTransport dipakai itu.
class ManualDeviceProbe {
  const ManualDeviceProbe({this.fetch});

  /// Hanya untuk pengujian suntikan; secara default mengunduh dokumen deskripsi yang sebenarnya.
  final Future<DlnaDevice?> Function(Uri location)? fetch;

  static const List<String> _paths = <String>[
    '/xml/description.xml',
    '/description.xml',
    '/dd.xml',
    '/device_description.xml',
    '/upnpdev/desc',
    '/dms/description.xml',
    '/desc/root.xml',
    '/upnpdesc.xml',
    '/dev/desc.xml',
    '/BasicDeviceDescription.xml',
  ];

  /// [input] bisa berupa `192.168.1.5`, `192.168.1.5:8080` atau URL dokumen deskriptif lengkap.
  Future<DlnaDevice?> probe(String input) async {
    final String text = input.trim();
    if (text.isEmpty) {
      return null;
    }
    if (text.contains('://')) {
      final Uri? uri = Uri.tryParse(text);
      return uri == null ? null : _fetch(uri);
    }
    final String host = text.replaceAll(RegExp(r'^https?://'), '');
    final String authority = host.contains(':') ? host : '$host:80';
    final List<Future<DlnaDevice?>> attempts = <Future<DlnaDevice?>>[
      for (final String path in _paths)
        _fetch(Uri.parse('http://$authority$path')),
    ];
    final List<DlnaDevice?> results = await Future.wait(attempts);
    for (final DlnaDevice? device in results) {
      if (device != null) {
        return device;
      }
    }
    return null;
  }

  Future<DlnaDevice?> _fetch(Uri location) async {
    final DlnaDevice? device = await (fetch ?? fetchDeviceDescription)(location);
    return device?.copyWith(manual: true);
  }
}
