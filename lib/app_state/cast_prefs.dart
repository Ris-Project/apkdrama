import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/dlna/dlna_device.dart';

/// Toggle "eksperimental: screen cast ke TV" di iOS.
///
/// iOS 14+ mengirim multicast SSDP butuh otorisasi multicast yang disetujui Apple, paket self-signed tidak bisa membawanya, karena itu
/// Di iOS tidak bisa mencari perangkat otomatis, hanya bisa mengisi alamat TV manual. Default mati, dibuka setelah pengguna paham.
final ValueNotifier<bool> iosCastEnabledNotifier = ValueNotifier<bool>(false);

/// TV yang pernah ditambahkan pengguna secara manual (alamat dokumen deskripsi + nama tampilan).
final ValueNotifier<List<SavedCastDevice>> savedCastDevicesNotifier =
    ValueNotifier<List<SavedCastDevice>>(const <SavedCastDevice>[]);

const String _kIosCastEnabledKey = 'cast.iosEnabled.v1';
const String _kSavedDevicesKey = 'cast.savedDevices.v1';

/// Apakah platform saat ini menampilkan pintu masuk screen casting. Android / desktop selalu tersedia; iOS tergantung toggle.
bool castEntryAvailable() {
  if (kIsWeb) {
    return false;
  }
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    return iosCastEnabledNotifier.value;
  }
  return true;
}

/// Saat start memulihkan preferensi screen casting (dipanggil sebelum runApp).
Future<void> loadCastPrefs() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    iosCastEnabledNotifier.value = prefs.getBool(_kIosCastEnabledKey) ?? false;
    final String? raw = prefs.getString(_kSavedDevicesKey);
    savedCastDevicesNotifier.value = raw == null
        ? const <SavedCastDevice>[]
        : decodeSavedDevices(raw);
  } catch (_) {
    // Jika preferensi tidak dapat dibaca, tidak masalah: gunakan nilai default.
  }
}

Future<void> saveIosCastEnabled(bool enabled) async {
  iosCastEnabledNotifier.value = enabled;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kIosCastEnabledKey, enabled);
  } catch (_) {
    // Disk write failure doesn't affect current session state.
  }
}

Future<void> addSavedCastDevice(DlnaDevice device) async {
  final List<SavedCastDevice> next = <SavedCastDevice>[
    for (final SavedCastDevice saved in savedCastDevicesNotifier.value)
      if (saved.location != device.location) saved,
    SavedCastDevice(name: device.name, location: device.location),
  ];
  savedCastDevicesNotifier.value = next;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kSavedDevicesKey, encodeSavedDevices(next));
  } catch (_) {
    // Lupa hanya mempengaruhi startup berikutnya.
  }
}

Future<void> removeSavedCastDevice(Uri location) async {
  final List<SavedCastDevice> next = <SavedCastDevice>[
    for (final SavedCastDevice saved in savedCastDevicesNotifier.value)
      if (saved.location != location) saved,
  ];
  savedCastDevicesNotifier.value = next;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kSavedDevicesKey, encodeSavedDevices(next));
  } catch (_) {
    // Sama seperti di atas.
  }
}

String encodeSavedDevices(List<SavedCastDevice> devices) => jsonEncode(
      <Map<String, String>>[
        for (final SavedCastDevice device in devices)
          <String, String>{'name': device.name, 'location': device.location.toString()},
      ],
    );

List<SavedCastDevice> decodeSavedDevices(String raw) {
  try {
    final Object? decoded = jsonDecode(raw);
    if (decoded is! List) {
      return const <SavedCastDevice>[];
    }
    return <SavedCastDevice>[
      for (final Object? item in decoded)
        if (item is Map && item['location'] is String)
          if (Uri.tryParse(item['location'] as String) case final Uri location)
            if (location.hasScheme && location.host.isNotEmpty)
              SavedCastDevice(
                name: item['name'] is String ? item['name'] as String : location.host,
                location: location,
              ),
    ];
  } catch (_) {
    return const <SavedCastDevice>[];
  }
}

/// TV yang pernah ditambahkan manual.
@immutable
class SavedCastDevice {
  const SavedCastDevice({required this.name, required this.location});

  final String name;
  final Uri location;

  @override
  bool operator ==(Object other) =>
      other is SavedCastDevice && other.location == location;

  @override
  int get hashCode => location.hashCode;
}
