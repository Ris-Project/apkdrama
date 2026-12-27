/// Di tahap mana kegagalan layanan tanda tangan terjadi. Nilainya langsung menjadi nama yang masuk log diagnostik, mengubah nama mengubah cara membaca log historis.
enum SignerFailurePhase {
  /// TCP tidak terhubung: timeout dial, koneksi ditolak, atau domain tidak dapat diresolusi.
  connect,

  /// Terhubung tetapi tidak ada respons dari sisi lain: Timeout membaca, timeout seluruh permintaan.
  read,

  /// Layanan penandatanganan atau gateway di depannya mengembalikan kode status error.
  http,

  /// Lainnya: tidak ada tanda tangan di respons, tidak bisa di-parse, dll.
  other,
}

final RegExp _httpStatus = RegExp(r'openhongguo-signer: http (\d{3})');

/// Mengenali tahap kegagalan layanan tanda tangan dari teks error SDK.
///
/// SDK untuk kegagalan layanan tanda tangan hanya memberi satu `SIGNER_UNAVAILABLE`, sebabnya seluruhnya ada di teks
/// (lihat fork `sdk/remote_signer.go`). Di sini hanya untuk klasifikasi, teks asli tidak masuk log.
SignerFailurePhase signerFailurePhase(String message) {
  final String text = message.toLowerCase();
  if (_httpStatus.hasMatch(text)) {
    return SignerFailurePhase.http;
  }
  if (text.contains('dial tcp') ||
      text.contains('no such host') ||
      text.contains('connection refused')) {
    return SignerFailurePhase.connect;
  }
  if (text.contains('read tcp') ||
      text.contains('write tcp') ||
      text.contains('wsarecv') ||
      text.contains('client.timeout') ||
      text.contains('deadline exceeded')) {
    return SignerFailurePhase.read;
  }
  return SignerFailurePhase.other;
}

/// Circuit breaker layanan tanda tangan.
///
/// Setelah panggilan layanan tanda tangan gagal kembali ke tanda tangan bawaan sejenak (cooldown), resolve pertama setelah habis kembali ke
/// Mencoba layanan tanda tangan sekali lagi: sukses di-nol-kan, gagal cooldown digandakan. Selama cooldown bila tanda tangan bawaan
/// Juga ditolak server, menunggu lebih lama tidak ada gunanya, cooldown dipersingkat ke [rejectedDwell], agar berikutnya
/// resolve alamat secepatnya membalik untuk probe.
///
/// Sebelum 2026-12-16: "gagal sekali, seluruh proses tidak bisa kembali ke layanan tanda tangan": layanan tanda tangan hanya goyah
/// sekali (satu kali timeout koneksi), sementara tanda tangan bawaan sedang digerbangi, setelah itu seluruh sesi resolve gagal,
/// tampak sebagai episode 1 bisa dilihat, mulai episode 2 terus berputar.
class SignerCircuit {
  SignerCircuit({
    DateTime Function()? now,
    this.baseCooldown = defaultCooldown,
    this.maxCooldown = defaultMaxCooldown,
    this.rejectedDwell = defaultRejectedDwell,
  }) : _now = now ?? DateTime.now;

  static const Duration defaultCooldown = Duration(seconds: 30);
  static const Duration defaultMaxCooldown = Duration(minutes: 5);

  /// Berapa lama masih diberikan setelah tanda tangan bawaan juga ditolak untuk putaran percobaan ini (penundaan alamat adalah 1s / 3s / 6s).
  static const Duration defaultRejectedDwell = Duration(seconds: 10);

  final DateTime Function() _now;
  final Duration baseCooldown;
  final Duration maxCooldown;
  final Duration rejectedDwell;

  DateTime? _cooldownUntil;
  DateTime? _failedAt;
  int _failures = 0;

  /// Apakah saat ini harus menggunakan tanda tangan bawaan (dalam mode pendinginan).
  bool get onBuiltin {
    final DateTime? until = _cooldownUntil;
    return until != null && _now().isBefore(until);
  }

  /// Jumlah kegagalan beruntun; Diatur ulang ke nol setelah deteksi berhasil.
  int get failures => _failures;

  /// Waktu berlalu setelah kegagalan layanan tanda tangan terakhir; belum pernah gagal adalah null.
  Duration? get sinceFailure {
    final DateTime? failedAt = _failedAt;
    return failedAt == null ? null : _now().difference(failedAt);
  }

  /// Gagal memanggil layanan penandatanganan, kembalikan durasi pendinginan kali ini.
  ///
  /// Gagal berulang selama pendinginan (beberapa permintaan gagal bersamaan) tidak dihitung ulang, dan pendinginan tidak diperpanjang.
  Duration trip() {
    final DateTime now = _now();
    if (!onBuiltin) {
      _failures++;
      _cooldownUntil = now.add(cooldownFor(_failures));
    }
    _failedAt = now;
    return cooldownFor(_failures);
  }

  /// Durasi cooldown yang sesuai untuk kegagalan beruntun ke-[failures].
  Duration cooldownFor(int failures) {
    Duration cooldown = baseCooldown;
    for (int i = 1; i < failures && cooldown < maxCooldown; i++) {
      cooldown *= 2;
    }
    return cooldown > maxCooldown ? maxCooldown : cooldown;
  }

  /// Tanda tangan bawaan juga ditolak oleh server: kurangi waktu pendinggi ke [rejectedDwell], hanya perpendek tidak diperpanjang.
  void builtinRejected() {
    final DateTime? until = _cooldownUntil;
    if (until == null || !onBuiltin) {
      return;
    }
    final DateTime sooner = _now().add(rejectedDwell);
    if (sooner.isBefore(until)) {
      _cooldownUntil = sooner;
    }
  }

  /// Deteksi berhasil: kembali ke layanan penandatanganan, hitungan gagal diatur ulang ke nol.
  void reset() {
    _failures = 0;
    _cooldownUntil = null;
    _failedAt = null;
  }
}
