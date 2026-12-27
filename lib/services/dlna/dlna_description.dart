import 'dlna_device.dart';

/// Mem-parse dokumen deskripsi perangkat UPnP, mengambil nama tampilan dan AVTransport / RenderingControl
/// Alamat kontrol.
///
/// Tidak menarik dependensi XML: struktur dokumen tetap, hanya perlu beberapa field; diekstrak per blok `<service>`,
/// Sekaligus kompatibel dengan prefix namespace (`<u:serviceType>`). Dokumen deskripsi bisa berencoding non-
/// encoding UTF-8 (umum di TV lama); bila nama tak terbaca fallback ke hostname, tidak mengganggu kontrol.
DlnaDevice? parseDeviceDescription(String xml, Uri location) {
  if (xml.trim().isEmpty) {
    return null;
  }
  final String name = _firstTag(xml, 'friendlyName');
  final List<_ServiceBlock> services = _serviceBlocks(xml);
  final String? avTransport = _controlUrl(services, 'AVTransport:1');
  if (avTransport == null) {
    return null;
  }
  final String? rendering = _controlUrl(services, 'RenderingControl:1');
  return DlnaDevice(
    name: _readable(name) ? _unescape(name) : location.host,
    location: location,
    avTransportUrl: location.resolve(avTransport),
    renderingControlUrl:
        rendering == null ? null : location.resolve(rendering),
    modelName: _unescape(_firstTag(xml, 'modelName')),
    manufacturer: _unescape(_firstTag(xml, 'manufacturer')),
  );
}

class _ServiceBlock {
  const _ServiceBlock(this.type, this.controlUrl);

  final String type;
  final String controlUrl;
}

List<_ServiceBlock> _serviceBlocks(String xml) {
  final RegExp block = RegExp(
    r'<(?:\w+:)?service\b[^>]*>(.*?)</(?:\w+:)?service>',
    caseSensitive: false,
    dotAll: true,
  );
  return <_ServiceBlock>[
    for (final RegExpMatch match in block.allMatches(xml))
      _ServiceBlock(
        _firstTag(match.group(1) ?? '', 'serviceType'),
        _firstTag(match.group(1) ?? '', 'controlURL'),
      ),
  ];
}

String? _controlUrl(List<_ServiceBlock> services, String suffix) {
  for (final _ServiceBlock service in services) {
    if (service.type.contains(suffix) && service.controlUrl.isNotEmpty) {
      return _unescape(service.controlUrl);
    }
  }
  return null;
}

/// Mengambil isi teks tag pertama (mengabaikan prefix namespace).
String _firstTag(String xml, String tag) {
  final RegExp regExp = RegExp(
    '<(?:\\w+:)?$tag\\b[^>]*>(.*?)</(?:\\w+:)?$tag>',
    caseSensitive: false,
    dotAll: true,
  );
  return (regExp.firstMatch(xml)?.group(1) ?? '').trim();
}

String _unescape(String value) {
  if (!value.contains('&')) {
    return value;
  }
  return value
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&#39;', "'")
      .replaceAll('&amp;', '&');
}

/// Nama hasil dekode toleran dengan pengganti karakter tidak terbaca (kemungkinan besar bukan UTF-8), tidak ditampilkan.
bool _readable(String name) => name.isNotEmpty && !name.contains('\uFFFD');
