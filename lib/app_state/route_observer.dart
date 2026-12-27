import 'package:flutter/widgets.dart';

/// Pengamat route global.
///
/// Flutter tidak berhenti hanya karena halaman saat ini tertutup route lain — video yang sedang diputar terus
/// bersuara, terus menguras kuota. Halaman yang butuh "pause saat tertutup, lanjut saat kembali ke foreground" mengimplementasikan
/// [RouteAware], dan berlangganan instance ini.
final RouteObserver<ModalRoute<void>> routeObserver =
    RouteObserver<ModalRoute<void>>();
