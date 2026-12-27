import 'package:flutter/material.dart';

/// Status global "putar gambar" desktop halaman putar: 0 = tidak diputar, 1 = searah jarum jam 90°,
/// 3 = berlawanan arah jarum jam 90°. Hanya berlaku sesi saat ini, tidak dipersistensi (dikombinasikan dengan monitor yang diletakkan potret fisik
/// adalah keadaan sementara, remembering malah membuat drama berikutnya bergeser tak jelas).
///
/// Rotasi wajib dibungkus di layer [MaterialApp.builder], menyertakan seluruh subtree App (termasuk root
/// Ikut berputar bersama Navigator), bukan hanya halaman putar: pilih episode / kualitas /
/// Overlay seperti kecepatan semuanya memakai root navigator `showModalBottomSheet`, hanya memutar halaman putar
/// subtree akan melewatkannya, overlay bisa muncul melintang di layar yang diletakkan potret fisik. Halaman putar saat itu
/// memenuhi layar penuh, memutar seluruh subtree secara visual ekuivalen dengan hanya memutar halaman putar.
final ValueNotifier<int> screenRotationTurns = ValueNotifier<int>(0);

/// Teks petunjuk tombol rotasi: menjelaskan "apa yang terjadi pada klik berikutnya".
String screenRotationTooltip(int turns) {
  switch (turns % 4) {
    case 1:
      return 'Putar gambar (berlawanan arah jam)';
    case 3:
      return 'Kembalikan orientasi gambar';
    default:
      return 'Putar gambar (searah jarum jam)';
  }
}

/// Membungkus seluruh App: saat rotasi aktif, memutar subtree [screenRotationTurns] sudut siku,
/// dan mengganti ukuran MediaQuery menjadi yang sudah ditranspos — layout dalam subtree rotasi dengan
/// Konsumen `MediaQuery.sizeOf` (area danmaku, progress bar, zona gestur) harus menurut
/// nilai "layar virtual hasil rotasi", kalau tidak menghitung menurut lebar-tinggi asli jendela akan bergeser salah.
class ScreenRotationScope extends StatelessWidget {
  const ScreenRotationScope({
    super.key,
    required this.child,
    this.rotateInsets = false,
  });

  final Widget child;

  /// Khusus untuk mode layar lebar palsu di Android (issue #160): bahkan padding/viewPadding dari MediaQuery/
  /// viewInsets together at right angles (notch/gesture bar safe area must fall on correct side after rotation),
  /// Dan jangan putar ulang ke lanskap jika sudah dalam mode lanskap - beberapa perangkat mengabaikan kunci potret dan konten
  /// akan kembali ke mode potret, sehingga layout harus mengikuti ukuran jendela aktual. Desktop mempertahankan perilaku asli
  /// (Hanya mengubah ukuran, tidak mempertahankan orientasi jendela), menjaga dampak nol.
  final bool rotateInsets;

  /// Area aman dirotasi berdasarkan empat kuadran siku-siku: saat diputar 90° searah jarum jam, tepi atas pohon turunan jatuh di tepi kanan jendela,
  /// Ujung kanan di tepi bawah jendela, tepi bawah di tepi kiri jendela, tepi kiri di tepi atas jendela, yaitu
  /// Area aman baru = (kiri←atas semula, atas←kanan semula, kanan←bawah semula, bawah←kiri semula);
  /// Rotasi berlawanan jarum jam adalah pemetaan balik. Perhatikan ini rotasi kuaternion bukan pertukaran berpasangan—ponsel mode potret
  /// Area aman kiri-kanan biasanya 0, menukar penulisan di mesin nyatanya tidak terasa, hanya berbeda saat asimetris kiri-kanan
  /// hanya jendela potret (seperti punch hole samping) yang salah posisi.
  static EdgeInsets _rotatedInsets(EdgeInsets insets, int quarter) {
    return switch (quarter) {
      1 => EdgeInsets.only(
        left: insets.top,
        top: insets.right,
        right: insets.bottom,
        bottom: insets.left,
      ),
      _ => EdgeInsets.only(
        left: insets.bottom,
        top: insets.left,
        right: insets.top,
        bottom: insets.right,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: screenRotationTurns,
      builder: (BuildContext context, int turns, Widget? rotated) {
        final Widget content = rotated ?? child;
        final int quarter = turns % 4;
        if (quarter == 0) {
          return content;
        }
        final MediaQueryData data = MediaQuery.of(context);
        final Size size = data.size;
        if (rotateInsets && size.width > size.height) {
          return content;
        }
        return MediaQuery(
          data: data.copyWith(
            size: Size(size.height, size.width),
            padding: rotateInsets
                ? _rotatedInsets(data.padding, quarter)
                : data.padding,
            viewPadding: rotateInsets
                ? _rotatedInsets(data.viewPadding, quarter)
                : data.viewPadding,
            // Papan ketik dan halangan dinamis juga berputar, jika tidak lapisan popup dengan kotak input di mode semi-layar penuh
            // (seperti menambahkan manual cast) akan menghindari berdasarkan sisi error).
            viewInsets: rotateInsets
                ? _rotatedInsets(data.viewInsets, quarter)
                : data.viewInsets,
          ),
          child: RotatedBox(quarterTurns: quarter, child: content),
        );
      },
    );
  }
}
