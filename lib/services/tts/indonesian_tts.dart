import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/services.dart';

/// Sulih suara Bahasa Indonesia memakai mesin TTS bawaan Android.
///
/// Dipakai di halaman pemutar: teks terjemahan (Indonesia) diucapkan ketika
/// video mencapai waktunya, sementara volume video diturunkan sementara
/// (ducking) agar suara TTS terdengar jelas. Tanpa server, tanpa kunci API:
/// memakai TextToSpeech yang sudah ada di perangkat.
///
/// Platform lain (desktop / iOS / web) tidak didukung: [speak] langsung
/// mengembalikan false tanpa menyentuh channel.
class IndonesianTts {
  IndonesianTts._();

  static IndonesianTts instance = IndonesianTts._();

  /// Pengujian: ganti dengan fake agar tidak menyentuh MethodChannel.
  @visibleForTesting
  static IndonesianTts forTesting({
    Future<Object?> Function(String method, Map<String, Object?> args)?
        speakHandler,
  }) {
    final IndonesianTts tts = IndonesianTts._();
    if (speakHandler != null) {
      tts._speakForTesting = speakHandler;
    }
    return tts;
  }

  Future<Object?> Function(String method, Map<String, Object?> args)?
      _speakForTesting;

  static const MethodChannel _channel = MethodChannel('apexduanju/tts');
  static const MethodChannel _eventChannel = MethodChannel(
    'apexduanju/tts_events',
  );

  /// Nonaktif permanen setelah platform jelas tidak mendukung (bukan Android
  /// atau channel tidak terdaftar), agar tidak mengulang percobaan sia-sia.
  bool _disabled = false;

  bool _listening = false;

  /// Ujaran yang sedang menunggu balasan native: id → completer.
  final Map<String, Completer<bool>> _pending = <String, Completer<bool>>{};

  int _sequence = 0;

  /// Daftarkan listener event native (idempoten). Dipanggil sebelum speak.
  void _ensureListener() {
    if (_listening) {
      return;
    }
    _listening = true;
    _eventChannel.setMethodCallHandler((MethodCall call) async {
      final String id = call.arguments is String
          ? call.arguments as String
          : '';
      if (id.isEmpty) {
        return;
      }
      if (call.method == 'onDone' || call.method == 'onError') {
        final Completer<bool>? waiter = _pending.remove(id);
        if (waiter != null && !waiter.isCompleted) {
          waiter.complete(call.method == 'onDone');
        }
      }
    });
  }

  /// Cek cepat apakah TTS tersedia di platform ini.
  bool get supported => !kIsWeb && Platform.isAndroid && !_disabled;

  /// Hangatkan mesin TTS lebih awal (dipanggil saat pemutar dibuka) agar
  /// ujaran pertama tidak terlewat karena init asinkron.
  Future<void> warmup() async {
    if (!supported) {
      return;
    }
    _ensureListener();
    try {
      await _channel.invokeMethod<void>('warmup');
    } on MissingPluginException {
      _disabled = true;
    } catch (_) {
      // Gagal warmup tidak fatal; speak berikutnya mencoba lagi.
    }
  }

  /// Ucapkan [text] dalam Bahasa Indonesia. Selesai saat mesin TTS melapor
  /// selesai/gagal; mengembalikan true bila ujaran benar-benar dibacakan.
  /// Selalu selesai tanpa melempar.
  Future<bool> speak(String text) async {
    if (text.trim().isEmpty || !supported) {
      return false;
    }
    _ensureListener();
    final String id = 'tts-$_sequence';
    _sequence++;
    final Completer<bool> waiter = Completer<bool>();
    _pending[id] = waiter;
    try {
      if (_speakForTesting != null) {
        final Object? result =
            await _speakForTesting!('speak', <String, Object?>{
          'text': text,
          'utteranceId': id,
        });
        return result == true;
      }
      final bool? ok =
          await _channel.invokeMethod<bool>('speak', <String, String>{
        'text': text,
        'utteranceId': id,
      });
      if (ok != true) {
        _pending.remove(id);
        return false;
      }
      return await waiter.future;
    } on MissingPluginException {
      _disabled = true;
      _pending.remove(id);
      return false;
    } catch (_) {
      _pending.remove(id);
      return false;
    }
  }

  /// Hentikan ujaran yang sedang berjalan (ganti episode / seek / matikan
  /// fitur). Semua waiter yang belum selesai dianggap gagal agar pemanggil
  /// tidak menggantung.
  Future<void> stop() async {
    final List<Completer<bool>> waiters = _pending.values.toList();
    _pending.clear();
    for (final Completer<bool> waiter in waiters) {
      if (!waiter.isCompleted) {
        waiter.complete(false);
      }
    }
    if (!supported) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (_) {
      // Channel sudah mati / engine belum siap: tidak masalah.
    }
  }
}
