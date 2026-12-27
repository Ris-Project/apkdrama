# Mobile Player Episode Swipe Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Halaman putar potret mobile non-layar-penuh menghapus panel "Episode Berikutnya" dan tombol cast, diganti geser atas-bawah ala TikTok untuk ganti episode, dengan pra-muat dua pemutar pada episode tetangga agar transisi mengikuti jari.

**Architecture:** Mempertahankan Stack layar penuh yang ada dan lapisan kontrol Windows/layar penuh; menambah cabang potret mobile: bawah hanya menyisakan progres + layar penuh, rail kanan tetap menyimpan pilih episode/kecepatan/danmaku/koleksi dan menambah tombol Sheet; tekan lama tengah memunculkan Sheet setelan pemutar, tekan lama kiri/kanan tetap 2x sementara; geser atas-bawah memakai dua slot Video tetap + Transform mengikuti jari, episode saat ini diputar, episode pra-muat dalam kondisi bisu dan pause, setelah lepas dan menempel ditingkatkan ke pemutar pra-muat.

**Tech Stack:** Flutter, media_kit, Riverpod, cache resolve `SdkPlaybackRepository` yang sudah ada.

**Spec:** Keputusan UI/interaksi yang sudah dikonfirmasi pada sesi 2026-11-18 (lihat Global Constraints di bawah).

## Global Constraints

- Desktop Windows mempertahankan layout, shortcut, tombol cast dan pintu share persis seperti sekarang.
- Layar penuh/lanskap mobile mempertahankan layout, tombol cast, dan perilaku tekan lama 2x sementara seperti sekarang.
- Perilaku baru hanya aktif pada `!Platform.isWindows && !_isWideLayout`.
- Tidak menambah dependensi; tidak mem-bypass cache episodeId pada `SdkPlaybackRepository.resolve()`.
- Pra-muat hanya boleh satu episode tetangga, dan hanya dipicu setelah episode saat ini mulai; tidak ada prefetch permanen di luar layar.
- Bila pra-muat gagal atau tekanan dua dekoder terlalu besar, fallback ke sampul/frame pertama, tidak mengganggu pemutaran utama.
- `flutter analyze` nol issue; `flutter test` semua hijau.

## Review Focus

- Audio dua pemutar: pemutar pra-muat harus bisu dan pause, suara baru dibuka setelah naik menjadi episode saat ini, menghindari suara ganda.
- Pra-muat gagal: geser tetap harus bisa memakai transisi sampul, setelah lepas memakai jalur `_boot` yang sudah ada, tidak boleh macet atau layar hitam.
- Zona tekan lama: sepertiga tengah memunculkan Sheet, kiri-kanan 2x sementara; tidak boleh salah memicu putar/jeda.
- Ganti layar penuh: masuk layar penuh melepas pemutar pra-muat, keluar memulihkan prefetch; perilaku layar penuh sama seperti sekarang.
- Slot Video: dua slot `Video` tetap, tidak diserahkan ke PageView untuk direcycle, agar Surface native tidak dibangun ulang dan berkedip hitam.

---

### Tugas 1: Bilah Kontrol Bawah & Panel "Episode Berikutnya" di Mobile

**Files:**
- Modify: `lib/screens/player_screen.dart` (cabang potret pada `build`, `_PlaybackProgress`, `_ActionRail`)
- Test: `test/ui_layout_check_test.dart`

**Interfaces:**
- `_PlaybackProgress` menambah/memakai ulang `compact`: saat `compact == true` hanya merender baris progres + tombol layar penuh di kanan.
- `_ActionRail` menambah `required VoidCallback onMore`; mode compact merender kecepatan, pilih episode, danmaku, koleksi, lainnya.

- [ ] **Step 1:** Hapus seluruh blok `if (!isWide) ... _NextEpisodePanel(...)` di `build`; hapus class `_NextEpisodePanel`, `_AutoPlaySwitch` yang tak terpakai lagi.
- [ ] **Step 2:** `_PlaybackProgress` pada mode `compact` baris kedua hanya menyisakan `Spacer()` + `_GlassSquareButton` layar penuh; non-compact tetap seperti sekarang.
- [ ] **Step 3:** `_ActionRail.compact` menambah tombol `onMore` (`Icons.tune_rounded`, tooltip `Setelan Pemutar`), hapus item "Setelan danmaku" terpisah pada mode compact.
- [ ] **Step 4:** Jalankan `flutter analyze`, diharapkan 0 issue.
- [ ] **Step 5:** Jalankan `flutter test test/ui_layout_check_test.dart`; perbarui test kualitas agar masuk lewat Sheet "Setelan Pemutar".

### Tugas 2: Sheet Pengaturan Putar & Zona Tekan Lama

**Files:**
- Create: `lib/widgets/player_actions_sheet.dart`
- Modify: `lib/screens/player_screen.dart`（`_showPlayerActions`、`onLongPressStart/End/Cancel`）
- Test: `test/ui_layout_check_test.dart`

**Interfaces:**
- `Future<void> showPlayerActionsSheet(BuildContext context, {required bool autoPlay, required ValueChanged<bool> onAutoPlayChanged, required double volume, required bool muted, required ValueChanged<double> onVolumeChanged, required String qualityLabel, required VoidCallback onQuality, required VoidCallback onDanmakuSettings})`
- Baris Sheet: kualitas video, setelan danmaku, toggle autoplay, slider volume.

- [ ] **Step 1:** Buat `player_actions_sheet.dart` baru, `AppTokens.immersiveSurface` gelap, sudut bawah membulat, SafeArea.
- [ ] **Step 2:** `player_screen.dart` menambah `_showPlayerActions()`, mengirim `_autoPlay/_volume/_muted/_currentStream` saat ini.
- [ ] **Step 3:** `onLongPressStart`: saat non-Windows dan non-`isWide`, sepertiga tengah → `_showPlayerActions()`, sepertiga kiri/kanan → `_startHoldSpeed()`; `isWide`/Windows tetap seperti sekarang.
- [ ] **Step 4:** `onLongPressEnd/Cancel` hanya menghentikan kecepatan sementara saat `_holdSpeedActive`.
- [ ] **Step 5:** Jalankan `flutter analyze` dan `flutter test test/ui_layout_check_test.dart`.

### Tugas 3: Pramuat Episode Berdekatan di Pemutar Ganda

**Files:**
- Modify: `lib/screens/player_screen.dart`

**Interfaces:**
- Field baru: `Player? _preloadPlayer`, `VideoController? _preloadController`, `int? _preloadEpisode`, `PlaybackBundle? _preloadBundle`, `StreamInfo? _preloadStream`, `bool _preloading`.
- `Future<void> _preloadNext()`: hanya mobile non-layar-penuh dan bukan episode terakhir; resolve episode berikutnya, pilih stream sesuai kualitas saat ini, buat Player/VideoController kedua, setelah open lakukan pause + setVolume(0).
- `Future<void> _promotePreload()`: simpan progres ke disk, lepaskan pemutar lama, naikkan field pra-muat menjadi saat ini, pulihkan volume/kecepatan/putar, segarkan danmaku, lalu `_preloadNext()` lagi.
- `void _disposePreload()`: melepas pemutar pra-muat dan mengosongkan field.

- [ ] **Step 1:** Ekstrak `_createPlayerAndController()` untuk reuse `videoOutputConfiguration(defaultVideoOutputMode())` dan listener log.
- [ ] **Step 2:** Setelah `_boot` sukses panggil `_preloadNext()`; pada `dispose`, masuk layar penuh, ganti musim, ganti kualitas panggil `_disposePreload()`.
- [ ] **Step 3:** Implementasi `_preloadNext()`, memakai `_pickStream(bundle, _currentStream)` memilih stream kualitas sama; pengecualian apa pun mengosongkan field pra-muat, tidak dilempar ke UI.
- [ ] **Step 4:** Implementasi `_promotePreload()`, pastikan pemutar lama `stop()` lalu `dispose()`, pemutar baru diset `_muted ? 0 : _volume * 100`, `_rate`, `play()`.
- [ ] **Step 5:** Jalankan `flutter analyze`, diharapkan 0 issue.

### Tugas 4: Animasi Geser Atas/Bawah untuk Ganti Episode

**Files:**
- Modify: `lib/screens/player_screen.dart`

**Interfaces:**
- `_PlayerScreenState with SingleTickerProviderStateMixin`；`late final AnimationController _swipeController`。
- `double _swipeDy = 0`, `int _swipeDirection = 0` (+1 episode berikutnya, -1 episode sebelumnya, 0 diam).
- `_onVerticalDragStart/Update/End`；`_animateSwipe(double target, {VoidCallback? onComplete})`。

- [ ] **Step 1:** Bungkus layer `Video`/danmaku saat ini dengan `Transform.translate(offset: Offset(0, _swipeDy))`.
- [ ] **Step 2:** Tambah layer episode tetangga: saat `_swipeDirection == 1` pakai `Video` dari `_preloadController`, jika tidak pakai `PosterArtwork` episode tujuan; offset = `_swipeDirection * screenHeight + _swipeDy`.
- [ ] **Step 3:** `GestureDetector` menambah `onVerticalDragStart/Update/End`; ganti episode vertikal lewat `onPointerUp` lama hanya aktif saat `isWide || Platform.isWindows`.
- [ ] **Step 4:** Ambang lepas 28% tinggi layar atau kecepatan 800px/s; menempel 240ms `easeOutCubic`, memantul 220ms; episode berikutnya prioritas `_promotePreload()`, tanpa pra-muat pakai `_playNext()`; episode sebelumnya `_playPrevious()`.
- [ ] **Step 5:** Control bar atas/bawah tetap diam, tidak ikut bergeser bersama video; saat menggeser nomor episode tidak diubah lebih dulu, diperbarui setelah menempel.
- [ ] **Step 6:** Jalankan `flutter analyze` dan `flutter test`.

### Tugas 5: Validasi & Penyelesaian

- [ ] **Step 1:** `flutter analyze` → 0 issue。
- [ ] **Step 2:** `flutter test` → semua hijau.
- [ ] **Step 3:** `flutter test test/ui_layout_check_test.dart` → semua hijau, perbarui test case pintu kualitas yang terpengaruh.
- [ ] **Step 4:** Uji tangan di emulator Android: geser atas-bawah ganti episode, pra-muat, fallback sampul, tekan lama per zona, Sheet, masuk-keluar layar penuh.
- [ ] **Step 5:** Uji tangan Windows: layout, tombol cast, shortcut, pintu share sama seperti sebelum perubahan.
- [ ] **Step 6:** Commit: `feat(player): geser atas-bawah ganti episode dan panel setelan pemutar di mobile`.
