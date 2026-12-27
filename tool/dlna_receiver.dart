// Penerima media DLNA minimal, hanya untuk uji bersama rantai screen casting di perangkat nyata.
//
// Menjalankan: dart run tool/dlna_receiver.dart
// Lalu di halaman putar App tekan "Screen Cast", pilih nama perangkat mesin ini. Script akan mencetak yang diterima
// SetAVTransportURI / Play / Seek / Stop, dan saat Play benar-benar menarik header video
// 256KB, memverifikasi proxy penerus di sisi pengirim bisa dijangkau, mendukung Range, dan keluarannya sudah tanpa penanda enkripsi
// MP4 biasa (lihat probeStream).
//
// Tidak melakukan rendering video: hanya memverifikasi rantai tiga tahap "discovery → kontrol → tarik stream" tersambung.
// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'dlna_receiver_util.dart';

const String _avTransport = 'urn:schemas-upnp-org:service:AVTransport:1';
const String _rendering =
    'urn:schemas-upnp-org:service:RenderingControl:1';
const String _rendererType =
    'urn:schemas-upnp-org:device:MediaRenderer:1';

Future<void> main(List<String> args) async {
  final String name = argValue(args, '--name') ?? 'ApexDrama Test Renderer (PC)';
  final bool verbose = args.contains('--verbose');
  final String? host = await lanAddress();
  if (host == null) {
    stderr.writeln('Tidak menemukan alamat IPv4 LAN, silakan sambung Wi-Fi / jaringan kabel dulu.');
    exitCode = 1;
    return;
  }
  final _Receiver receiver = _Receiver(
    name: name,
    host: host,
    verbose: verbose,
  );
  try {
    await receiver.start();
  } catch (error) {
    stderr.writeln('Gagal memulai: $error');
    exitCode = 1;
    return;
  }
  // HTTP / UDP listener akan menjaga event loop; setelah fungsi utama kembali, layanan berlanjut, keluar dengan Ctrl+C.
  print('Tekan Ctrl+C untuk keluar.');
}

class _Receiver {
  _Receiver({
    required this.name,
    required this.host,
    required this.verbose,
  });

  final String name;
  final String host;

  /// Cetak semua pesan SSDP (termasuk router NOTIFY), default hanya mencetak permintaan pencarian.
  final bool verbose;

  HttpServer? _http;
  RawDatagramSocket? _ssdp;
  String _uri = '';
  String _state = 'STOPPED';
  Duration _base = Duration.zero;
  final Stopwatch _clock = Stopwatch();

  Duration get _position => _base + _clock.elapsed;

  Future<void> start() async {
    final HttpServer http = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    _http = http;
    http.listen((HttpRequest request) => unawaited(_handleHttp(request)));

    final RawDatagramSocket ssdp = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      1900,
      reuseAddress: true,
    );
    _ssdp = ssdp;
    // Multi NIC (VMware / VirtualBox / kabel + nirkabel): tanpa menentukan NIC hanya akan menambahkan
    // Interface multicast default, M-SEARCH yang dikirimkan dari ponsel melalui Wi-Fi tidak akan diterima. Tambahkan satu per satu per kartu jaringan.
    final List<NetworkInterface> interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
      includeLinkLocal: false,
    );
    for (final NetworkInterface interface in interfaces) {
      try {
        ssdp.joinMulticast(
          InternetAddress('239.255.255.250'),
          interface,
        );
        final String addresses = interface.addresses
            .map((InternetAddress item) => item.address)
            .join(', ');
        print('[SSDP] Gabung multicast ${interface.name} ($addresses)');
      } catch (error) {
        print('[SSDP] Gagal gabung multicast ${interface.name}: $error');
      }
    }
    ssdp.listen((RawSocketEvent event) {
      if (event == RawSocketEvent.read) {
        _handleSsdp(ssdp.receive());
      }
    });

    print('Penerima uji DLNA sudah berjalan');
    print('  Nama perangkat: $name');
    print('  Deskripsi:  http://$host:${http.port}/desc.xml');
    print('  Ponsel dan komputer harus di Wi-Fi yang sama; pada dialog firewall Windows pilih "Izinkan".');
  }

  Future<void> stop() async {
    await _http?.close(force: true);
    _ssdp?.close();
    _http = null;
    _ssdp = null;
  }

  void _handleSsdp(Datagram? datagram) {
    if (datagram == null) {
      return;
    }
    final String request = utf8.decode(
      datagram.data,
      allowMalformed: true,
    );
    final bool search = request.startsWith('M-SEARCH');
    if (verbose || search) {
      final String firstLine = request.split('\r\n').first;
      print(
        '[SSDP] UDP <- ${datagram.address.address}:${datagram.port} $firstLine',
      );
    }
    if (!search) {
      return;
    }
    final String target = dlnaHeader(request, 'st') ?? '';
    if (!target.contains('MediaRenderer') && target != 'ssdp:all') {
      return;
    }
    final String response =
        'HTTP/1.1 200 OK\r\n'
        'CACHE-CONTROL: max-age=1800\r\n'
        'EXT:\r\n'
        'LOCATION: http://$host:${_http!.port}/desc.xml\r\n'
        'SERVER: Dart/1.0 UPnP/1.1 ApexDramaTest/1.0\r\n'
        'ST: $_rendererType\r\n'
        'USN: uuid:apex-drama-test::$target\r\n'
        '\r\n';
    _ssdp?.send(utf8.encode(response), datagram.address, datagram.port);
    print('[SSDP] Sudah merespons permintaan pencarian dari ${datagram.address.address}');
  }

  Future<void> _handleHttp(HttpRequest request) async {
    switch (request.uri.path) {
      case '/desc.xml':
        await _xml(request.response, _description());
      case '/ctl/avt':
        await _soap(request, _avTransport);
      case '/ctl/rc':
        await _soap(request, _rendering);
      case '/ping':
        request.response.write('pong');
        await request.response.close();
      default:
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
    }
  }

  Future<void> _soap(HttpRequest request, String service) async {
    final String action = (request.headers.value('soapaction') ?? '')
        .split('#')
        .last
        .replaceAll('"', '')
        .trim();
    final String body = await utf8.decoder.bind(request).join();
    await _xml(request.response, _response(service, action, body));
  }

  String _response(String service, String action, String body) {
    final String inner;
    switch (action) {
      case 'SetAVTransportURI':
        _uri = dlnaTag(body, 'CurrentURI');
        _base = Duration.zero;
        _clock
          ..stop()
          ..reset();
        _state = 'STOPPED';
        print('[Kontrol] SetAVTransportURI uri=$_uri');
        inner = '';
      case 'Play':
        _state = 'PLAYING';
        _clock.start();
        print('[Kontrol] Play');
        unawaited(probeStream(_uri));
        inner = '';
      case 'Pause':
        _base = _position;
        _clock
          ..stop()
          ..reset();
        _state = 'PAUSED_PLAYBACK';
        print('[Kontrol] Pause @ ${formatDlnaTime(_base)}');
        inner = '';
      case 'Stop':
        _state = 'STOPPED';
        _base = Duration.zero;
        _clock
          ..stop()
          ..reset();
        print('[Kontrol] Stop');
        inner = '';
      case 'Seek':
        _base = parseDlnaTime(dlnaTag(body, 'Target')) ?? Duration.zero;
        _clock
          ..stop()
          ..reset();
        if (_state == 'PLAYING') {
          _clock.start();
        }
        print('[Kontrol] Seek -> ${formatDlnaTime(_base)}');
        inner = '';
      case 'GetTransportInfo':
        inner =
            '<CurrentTransportState>$_state</CurrentTransportState>'
            '<CurrentTransportStatus>OK</CurrentTransportStatus>'
            '<CurrentSpeed>1</CurrentSpeed>';
      case 'GetPositionInfo':
        inner =
            '<Track>1</Track>'
            '<TrackDuration>00:10:00</TrackDuration>'
            '<TrackMetaData></TrackMetaData>'
            '<TrackURI>${escapeXml(_uri)}</TrackURI>'
            '<RelTime>${formatDlnaTime(_position)}</RelTime>'
            '<AbsTime>${formatDlnaTime(_position)}</AbsTime>'
            '<RelCount>2147483647</RelCount><AbsCount>2147483647</AbsCount>';
      case 'GetVolume':
        inner = '<CurrentVolume>50</CurrentVolume>';
      default:
        inner = '';
    }
    return '<?xml version="1.0" encoding="utf-8"?>'
        '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
        's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
        '<s:Body><u:${action}Response xmlns:u="$service">$inner'
        '</u:${action}Response></s:Body></s:Envelope>';
  }

  String _description() {
    return '<?xml version="1.0" encoding="utf-8"?>'
        '<root xmlns="urn:schemas-upnp-org:device-1-0">'
        '<specVersion><major>1</major><minor>0</minor></specVersion>'
        '<device>'
        '<deviceType>$_rendererType</deviceType>'
        '<friendlyName>${escapeXml(name)}</friendlyName>'
        '<manufacturer>ApexDrama</manufacturer>'
        '<modelName>Dart Test Renderer</modelName>'
        '<UDN>uuid:apex-drama-test</UDN>'
        '<serviceList>'
        '<service><serviceType>$_avTransport</serviceType>'
        '<serviceId>urn:upnp-org:serviceId:AVTransport</serviceId>'
        '<controlURL>/ctl/avt</controlURL></service>'
        '<service><serviceType>$_rendering</serviceType>'
        '<serviceId>urn:upnp-org:serviceId:RenderingControl</serviceId>'
        '<controlURL>/ctl/rc</controlURL></service>'
        '</serviceList></device></root>';
  }

  Future<void> _xml(HttpResponse response, String body) async {
    response.headers.contentType = ContentType(
      'text',
      'xml',
      charset: 'utf-8',
    );
    response.write(body);
    await response.close();
  }
}
