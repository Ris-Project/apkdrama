import 'package:flutter_test/flutter_test.dart';

import 'package:apexduanju/data/remote/signer_circuit.dart';

/// Circuit breaker layanan tanda tangan: setelah gagal kembali ke tanda tangan bawaan sejenak, saat habis melepas satu probe.
void main() {
  late DateTime now;
  late SignerCircuit circuit;

  setUp(() {
    now = DateTime.utc(2026, 12, 16, 15, 46);
    circuit = SignerCircuit(now: () => now);
  });

  test('Setelah gagal masuk cooldown, saat habis otomatis diloloskan', () {
    expect(circuit.onBuiltin, isFalse);

    final Duration cooldown = circuit.trip();

    expect(const Duration(seconds: 30), cooldown);
    expect(circuit.onBuiltin, isTrue);
    now = now.add(const Duration(seconds: 29));
    expect(circuit.onBuiltin, isTrue);
    now = now.add(const Duration(seconds: 1));
    expect(circuit.onBuiltin, isFalse);
  });

  test('Gagal beruntun cooldown digandakan, maksimum 5 menit', () {
    expect(const Duration(seconds: 30), circuit.trip());
    now = now.add(const Duration(seconds: 31));
    expect(const Duration(seconds: 60), circuit.trip());
    now = now.add(const Duration(seconds: 61));
    expect(const Duration(seconds: 120), circuit.trip());
    now = now.add(const Duration(seconds: 121));
    expect(const Duration(seconds: 240), circuit.trip());
    now = now.add(const Duration(seconds: 241));
    expect(const Duration(seconds: 300), circuit.trip());
    now = now.add(const Duration(seconds: 301));
    expect(const Duration(seconds: 300), circuit.trip());
    expect(6, circuit.failures);
  });

  test('Kegagalan berulang dalam cooldown tidak dihitung dua kali, juga tidak memajukan cooldown', () {
    circuit.trip();
    now = now.add(const Duration(seconds: 5));

    final Duration cooldown = circuit.trip();

    expect(1, circuit.failures);
    expect(const Duration(seconds: 30), cooldown);
    // 31 detik setelah kegagalan pertama: tidak ditunda ke detik ke-35 karena kegagalan kedua.
    now = now.add(const Duration(seconds: 26));
    expect(circuit.onBuiltin, isFalse);
  });

  test('Selama cooldown tanda tangan bawaan ditolak mempersingkat cooldown', () {
    circuit.trip();
    now = now.add(const Duration(seconds: 3));

    circuit.builtinRejected();

    expect(circuit.onBuiltin, isTrue);
    now = now.add(const Duration(seconds: 10));
    expect(circuit.onBuiltin, isFalse);
    expect(1, circuit.failures);
  });

  test('Tanda tangan bawaan ditolak hanya mempersingkat cooldown, tidak memperpanjang', () {
    circuit.builtinRejected();
    expect(circuit.onBuiltin, isFalse);

    circuit.trip();
    now = now.add(const Duration(seconds: 28));

    circuit.builtinRejected();

    // Melewati 30 detik asli: tidak ditunda ke detik ke-38 karena penolakan ini.
    now = now.add(const Duration(seconds: 3));
    expect(circuit.onBuiltin, isFalse);
  });

  test('Setelah probe sukses di-reset', () {
    circuit.trip();
    now = now.add(const Duration(seconds: 31));
    circuit.trip();
    expect(Duration.zero, circuit.sinceFailure);

    circuit.reset();

    expect(0, circuit.failures);
    expect(circuit.onBuiltin, isFalse);
    expect(circuit.sinceFailure, isNull);
  });

  test('Menentukan tahap kegagalan layanan tanda tangan dari teks error SDK', () {
    expect(
      SignerFailurePhase.connect,
      signerFailurePhase(
        'openhongguo: signer unavailable: openhongguo-signer: Post '
        '"https://sign.example/feature-hash": dial tcp 203.0.113.10:443: '
        'connectex: A connection attempt failed because the connected party '
        'did not properly respond',
      ),
    );
    expect(
      SignerFailurePhase.read,
      signerFailurePhase(
        'openhongguo: signer unavailable: openhongguo-signer: Post '
        '"https://sign.example/feature-hash": read tcp '
        '192.0.2.2:51000->203.0.113.10:443: wsarecv: A connection attempt '
        'failed',
      ),
    );
    expect(
      SignerFailurePhase.read,
      signerFailurePhase(
        'openhongguo-signer: context deadline exceeded '
        '(Client.Timeout exceeded while awaiting headers)',
      ),
    );
    expect(
      SignerFailurePhase.http,
      signerFailurePhase('openhongguo-signer: HTTP 429'),
    );
    expect(
      SignerFailurePhase.other,
      signerFailurePhase('openhongguo-signer: no signature returned'),
    );
    expect(SignerFailurePhase.other, signerFailurePhase('signer down'));
  });
}
