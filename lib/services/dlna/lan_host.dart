import 'dart:io';
import 'dart:typed_data';

/// IPv4 LAN lokal yang bisa dijangkau TV.
///
/// Prioritas menanyakan alamat keluar mesin ke tabel routing dengan "mengirim satu paket UDP ke arah TV" — banyak NIC
/// (VPN, NIC virtual, kabel + nirkabel) menebak menurut nama NIC akan salah subnet. Saat tak terjawab fallback
/// Memindai NIC dengan alamat privat.
Future<String?> resolveLanHost(String? towardHost) async {
  final InternetAddress? target = towardHost == null
      ? null
      : InternetAddress.tryParse(towardHost);
  if (target != null) {
    final String? probed = await _probeLocalAddress(target);
    if (probed != null) {
      return probed;
    }
  }
  return _scanInterfaces();
}

Future<String?> _probeLocalAddress(InternetAddress target) async {
  RawDatagramSocket? socket;
  try {
    socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    // Paket kosong dikirim ke port buang (9); tidak apa-alamat tujuan tidak terjangkau, kueri routing selesai saat pengiriman paket.
    socket.send(Uint8List(0), target, 9);
    final InternetAddress local = socket.address;
    final bool usable =
        local.address != '0.0.0.0' &&
        !local.isLoopback &&
        !local.address.startsWith('169.254.');
    return usable ? local.address : null;
  } catch (_) {
    return null;
  } finally {
    socket?.close();
  }
}

Future<String?> _scanInterfaces() async {
  final List<NetworkInterface> interfaces;
  try {
    interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
      includeLinkLocal: false,
    );
  } catch (_) {
    return null;
  }
  String? fallback;
  for (final NetworkInterface interface in interfaces) {
    final bool wireless = _wirelessNames.any(
      (String name) => interface.name.toLowerCase().contains(name),
    );
    for (final InternetAddress address in interface.addresses) {
      if (!_isPrivateIPv4(address.address)) {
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

const List<String> _wirelessNames = <String>['wlan', 'wifi', 'wi-fi', 'en0'];

/// Hanya menerima alamat privat RFC1918; alamat publik TV juga tidak bisa menjangkau.
bool _isPrivateIPv4(String address) {
  final List<int> parts = address
      .split('.')
      .map((String part) => int.tryParse(part) ?? -1)
      .toList();
  if (parts.length != 4 || parts.any((int part) => part < 0 || part > 255)) {
    return false;
  }
  if (parts[0] == 10) {
    return true;
  }
  if (parts[0] == 192 && parts[1] == 168) {
    return true;
  }
  return parts[0] == 172 && parts[1] >= 16 && parts[1] <= 31;
}
