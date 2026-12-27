import 'package:flutter/foundation.dart';

/// Satu perangkat media renderer pendukung DLNA di LAN (biasanya smart TV / box).
@immutable
class DlnaDevice {
  const DlnaDevice({
    required this.name,
    required this.location,
    required this.avTransportUrl,
    this.renderingControlUrl,
    this.modelName = '',
    this.manufacturer = '',
    this.manual = false,
  });

  /// Nama tampil perangkat (friendlyName dalam deskripsi UPnP).
  final String name;

  /// Alamat dokumen deskripsi perangkat (LOCATION dalam respons SSDP, atau alamat yang diisi saat ditambahkan secara manual).
  final Uri location;

  /// Alamat kontrol AVTransport: putar / jeda / hentari / loncat dikirim ke sini.
  final Uri avTransportUrl;

  /// Alamat kontrol RenderingControl; null jika perangkat tidak dideklarasikan.
  final Uri? renderingControlUrl;

  final String modelName;
  final String manufacturer;

  /// Apakah ditambahkan secara manual oleh pengguna (platform seperti iOS yang tidak dapat melakukan pencarian multicast).
  final bool manual;

  /// Subjudul daftar: Prioritas model, lalu produsen, tidak ditampilkan jika keduanya kosong.
  String get subtitle {
    if (modelName.isNotEmpty) {
      return manufacturer.isEmpty ? modelName : '$manufacturer · $modelName';
    }
    return manufacturer;
  }

  /// Identifikasi stabil: perangkat dengan alamat dokumen yang dianggap sama dianggap sebagai satu perangkat.
  String get id => location.toString();

  DlnaDevice copyWith({bool manual = false, String name = ''}) => DlnaDevice(
        name: name.isEmpty ? this.name : name,
        location: location,
        avTransportUrl: avTransportUrl,
        renderingControlUrl: renderingControlUrl,
        modelName: modelName,
        manufacturer: manufacturer,
        manual: manual,
      );

  @override
  bool operator ==(Object other) =>
      other is DlnaDevice && other.location == location;

  @override
  int get hashCode => location.hashCode;
}
