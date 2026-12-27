import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Info pribadi lokal: tanpa sistem akun, nickname dan user ID semuanya disimpan di mesin
/// (SharedPreferences), dipersistensi antar sesi. Pola konsisten dengan appearance.dart:
/// ValueNotifier global + dimuat saat start + menulis langsung memberi tahu.
class UserProfile {
  const UserProfile({required this.nickname, required this.userId});

  final String nickname;
  final String userId;

  /// Huruf pertama dari nama panggilan di avatar; jika nama kosong, kembali ke 'drama'.
  String get avatarChar {
    final Runes runes = nickname.trim().runes;
    if (runes.isEmpty) {
      return 'Drama';
    }
    return String.fromCharCode(runes.first);
  }
}

/// Status profil global, header halaman "Saya" membaca [value] langsung.
final ValueNotifier<UserProfile> profileNotifier =
    ValueNotifier<UserProfile>(
      const UserProfile(nickname: _defaultNickname, userId: ''),
    );

const String _kNicknameKey = 'profile.nickname.v1';
const String _kUserIdKey = 'profile.userId.v1';
const String _defaultNickname = 'Sahabat Drama';

/// Saat start memulihkan profil lokal; saat pertama dipakai menghasilkan user ID 8 digit dan menyimpannya (sebelum runApp
/// dipanggil). Saat SharedPreferences tidak tersedia (widget test, plugin belum terdaftar)
/// degradasi ke nilai default in-memory, perilaku interface konsisten.
Future<void> loadProfile() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    String userId = prefs.getString(_kUserIdKey) ?? '';
    if (userId.isEmpty) {
      userId = ((DateTime.now().millisecondsSinceEpoch ~/ 1000) %
              100000000)
          .toString()
          .padLeft(8, '0');
      await prefs.setString(_kUserIdKey, userId);
    }
    final String nickname = prefs.getString(_kNicknameKey) ?? '';
    profileNotifier.value = UserProfile(
      nickname: nickname.isEmpty ? _defaultNickname : nickname,
      userId: userId,
    );
  } catch (_) {
    // MissingPluginException: downgrade di lingkungan uji, memastikan halaman 'Saya' masih memiliki data untuk ditampilkan.
    if (profileNotifier.value.userId.isEmpty) {
      profileNotifier.value = const UserProfile(
        nickname: _defaultNickname,
        userId: '00000001',
      );
    }
  }
}

/// Menyimpan nickname (string kosong diabaikan); in-memory langsung efektif, penulisan disk mengikuti secara asinkron.
Future<void> saveNickname(String nickname) async {
  final String trimmed = nickname.trim();
  if (trimmed.isEmpty || trimmed == profileNotifier.value.nickname) {
    return;
  }
  profileNotifier.value = UserProfile(
    nickname: trimmed,
    userId: profileNotifier.value.userId,
  );
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kNicknameKey, trimmed);
  } catch (_) {
    // Disk write failure doesn't block UI: in-memory state updated, returning to old nickname after restart is acceptable.
  }
}
