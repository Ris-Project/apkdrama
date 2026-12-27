import 'dart:typed_data';

/// AES-128 murni Dart (hanya arah enkripsi).
///
/// Hanya untuk dekripsi CENC screen casting: AES-CTR hanya butuh arah enkripsi menghasilkan keystream. Bitrate drama pendek
/// Biasanya di bawah 1 MB/s, implementasi lookup table cukup, tak perlu menarik dependensi library enkripsi untuk ini.
class Aes128 {
  Aes128(List<int> key) {
    if (key.length != 16) {
      throw ArgumentError('Kunci AES-128 harus 16 byte');
    }
    _expand(key);
  }

  /// 11 Putaran kunci,  setiap putaran 16 byte.
  final Uint8List _roundKeys = Uint8List(176);

  static final Uint8List _sbox = _buildSbox();

  /// Enkripsi blok 16 byte, hasil ditulis ke [out] (bisa objek yang sama dengan [input]).
  void encryptBlock(List<int> input, int inputOffset, Uint8List out) {
    final Uint8List state = Uint8List(16);
    for (int i = 0; i < 16; i++) {
      state[i] = input[inputOffset + i] ^ _roundKeys[i];
    }
    for (int round = 1; round < 10; round++) {
      _transform(state, round);
    }
    final Uint8List box = _sbox;
    for (int i = 0; i < 16; i++) {
      state[i] = box[state[i]];
    }
    _shiftRows(state);
    for (int i = 0; i < 16; i++) {
      out[i] = state[i] ^ _roundKeys[160 + i];
    }
  }

  void _transform(Uint8List state, int round) {
    final Uint8List box = _sbox;
    for (int i = 0; i < 16; i++) {
      state[i] = box[state[i]];
    }
    _shiftRows(state);
    _mixColumns(state);
    final int base = round * 16;
    for (int i = 0; i < 16; i++) {
      state[i] ^= _roundKeys[base + i];
    }
  }

  static void _shiftRows(Uint8List s) {
    int t = s[1];
    s[1] = s[5];
    s[5] = s[9];
    s[9] = s[13];
    s[13] = t;
    t = s[2];
    s[2] = s[10];
    s[10] = t;
    t = s[6];
    s[6] = s[14];
    s[14] = t;
    t = s[15];
    s[15] = s[11];
    s[11] = s[7];
    s[7] = s[3];
    s[3] = t;
  }

  static void _mixColumns(Uint8List s) {
    for (int c = 0; c < 16; c += 4) {
      final int a0 = s[c], a1 = s[c + 1], a2 = s[c + 2], a3 = s[c + 3];
      s[c] = _xtime(a0) ^ (_xtime(a1) ^ a1) ^ a2 ^ a3;
      s[c + 1] = a0 ^ _xtime(a1) ^ (_xtime(a2) ^ a2) ^ a3;
      s[c + 2] = a0 ^ a1 ^ _xtime(a2) ^ (_xtime(a3) ^ a3);
      s[c + 3] = (_xtime(a0) ^ a0) ^ a1 ^ a2 ^ _xtime(a3);
    }
  }

  static int _xtime(int value) =>
      ((value << 1) & 0xff) ^ (value & 0x80 != 0 ? 0x1b : 0);

  void _expand(List<int> key) {
    final Uint8List temp = Uint8List(4);
    final Uint8List rcon = Uint8List(4);
    rcon[0] = 1;
    final Uint8List box = _sbox;
    _roundKeys.setAll(0, key);
    for (int i = 4; i < 44; i++) {
      final int previous = (i - 1) * 4;
      temp.setAll(0, _roundKeys.sublist(previous, previous + 4));
      if (i % 4 == 0) {
        final int first = temp[0];
        temp[0] = box[temp[1]] ^ rcon[0];
        temp[1] = box[temp[2]];
        temp[2] = box[temp[3]];
        temp[3] = box[first];
        // rcon geser ke kiri satu posisi, melebihi batas GF(2^8) akan direduksi.
        rcon[0] = _xtime(rcon[0]);
      }
      final int base = i * 4;
      for (int j = 0; j < 4; j++) {
        _roundKeys[base + j] = _roundKeys[base - 16 + j] ^ temp[j];
      }
    }
  }

  /// Membuat S-box dengan invers GF(2^8) dan transformasi afin untuk menghindari kesalahan menyalin 256 konstanta secara manual.
  static Uint8List _buildSbox() {
    final Uint8List sbox = Uint8List(256);
    sbox[0] = 0x63;
    int p = 1, q = 1;
    do {
      p = p ^ ((p << 1) & 0xff) ^ (p & 0x80 != 0 ? 0x1b : 0);
      q ^= q << 1;
      q ^= q << 2;
      q ^= q << 4;
      q &= 0xff;
      if (q & 0x80 != 0) {
        q ^= 0x09;
      }
      final int x = q ^ _rotl(q, 1) ^ _rotl(q, 2) ^ _rotl(q, 3) ^ _rotl(q, 4);
      sbox[p] = (x ^ 0x63) & 0xff;
    } while (p != 1);
    return sbox;
  }

  static int _rotl(int value, int bits) =>
      ((value << bits) | (value >> (8 - bits))) & 0xff;
}

/// Keystream AES-128-CTR: memakai counter 128-bit big-endian penuh sesuai spesifikasi CENC.
///
/// Stream yang sama boleh dipecah sembarang lalu diproses per segmen, asalkan tiap segmen memberikan posisi awalnya dalam keystream
/// Offset — saat screen casting menarik dari sumber menurut Range batas blok data tidak terkontrol, harus mendukung pemakaian seperti ini.
class AesCtr {
  AesCtr(this._aes);

  final Aes128 _aes;
  final Uint8List _counter = Uint8List(16);
  final Uint8List _keystream = Uint8List(16);

  /// XOR in-place [data[start..end)); [iv] adalah 16-byte inisial sampel untuk segmen ini.
  /// Counter, [keystreamOffset] is the byte offset of this segment in its sample key stream
  /// (Tidak harus kelipatan 16).
  void xor(
    Uint8List data, {
    required Uint8List iv,
    int start = 0,
    int? end,
    int keystreamOffset = 0,
  }) {
    if (iv.length != 16) {
      throw ArgumentError('Counter awal CTR harus 16 byte');
    }
    final int stop = end ?? data.length;
    int position = keystreamOffset;
    int offset = start;
    while (offset < stop) {
      _counter.setAll(0, iv);
      _addCounter(position >> 4);
      _aes.encryptBlock(_counter, 0, _keystream);
      int skip = position & 15;
      while (skip < 16 && offset < stop) {
        data[offset] ^= _keystream[skip];
        skip++;
        offset++;
      }
      position = (position & ~15) + 16;
    }
  }

  void _addCounter(int blocks) {
    int carry = blocks;
    for (int i = 15; i >= 0 && carry != 0; i--) {
      final int sum = _counter[i] + (carry & 0xff);
      _counter[i] = sum & 0xff;
      carry = (carry >> 8) + (sum >> 8);
    }
  }
}
