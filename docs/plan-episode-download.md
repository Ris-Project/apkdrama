# Rencana implementasi: unduhan episode MP4 tunggal (Fase 1)

> Status: kode selesai (branch `feat/episode-download`, belum dikomit); analyze nol issue, seluruh 439 test lulus. Sudah sepenuhnya di-acceptance di perangkat (emulator): tekan lama unduh, dekripsi ke disk, putar offline mode pesawat (termasuk pintu masuk cold start halaman unduhan), buka semua/hapus, tampilan halaman unduhan. To-do: verifikasi artefak file_picker pada packaging Windows.

## Tujuan

- Halaman detail / halaman putar bisa memulai "unduh episode ini", episode yang sudah selesai diunduh bisa diputar offline di halaman unduhan.
- Hasil unduhan adalah **MP4 standar yang sudah didekripsi**, setelah tersimpan di disk pemutar apa pun bisa langsung memutarnya.
- Perencanaan direktori multi-platform + direktori unduhan kustom di halaman setelan.
- Tidak menghubungkan sinkronisasi WebDAV, tidak membuat "unduh satu seri penuh" massal (tidak di fase ini, disiapkan titik ekstensi).

## Struktur Direktori (Final)

Lokasi default (path_provider):

| Platform | Direktori default | Penjelasan |
|---|---|---|
| Android | `<privat eksternal>/files/ApexDrama/downloads` | `getExternalStorageDirectory()`, bebas izin |
| Windows | `Video\ApexDrama\downloads` | direktori video desktop, terlihat mudah dihapus |
| macOS | `~/Movies/ApexDrama/downloads` | sama seperti di atas |

Struktur internal:

```
ApexDrama/downloads/
  └─ <dramaId>/
       ├─ meta.json        # Judul drama, coverColorsSeed, daftar episode(id/judur/urang/durasi)
       └─ <episodeId>.mp4  # Hasil dekripsi selesai; saat diunduh menjadi <episodeId>.mp4.part
```

Direktori kustom: `app_state/download_prefs.dart` (template isomorf cast_prefs), key `download.custom_dir`, kosong = lokasi default. Ganti direktori tidak memindahkan konten lama; meta.json mencatat direktori yang benar-benar dipakai, halaman unduhan memindai beberapa "direktori yang dikenal" dan menggabungkan tampilan direktori dramaId.

## Modul (File baru ≤300 baris)

### 1. `lib/download/download_paths.dart` (Lapisan Path)

- `Future<String> defaultDownloadRoot()`: ambil direktori default menurut platform, buat direktorinya bila belum ada.
- `Future<String> resolveDownloadRoot()`: direktori kustom diprioritaskan, fallback ke default.
- `Future<List<String>> knownDownloadRoots()`: default + kustom (hanya yang ada yang dikembalikan), untuk pemindaian halaman unduhan.

### 2. `lib/download/download_prefs.dart` → `lib/app_state/download_prefs.dart` (Preferensi)

- `cast_prefs.dart` isomorf: `downloadCustomDirProviderNotifier` + `loadDownloadPrefs()` (dipasang sebelum `runApp` di main.dart) + `saveCustomDownloadDir(String)`.

### 3. `lib/services/download/download_media.dart` (Pemilihan Stream, Kriteria Ulang Screen Casting)

- Ekstrak/pakai ulang penentuan "stream yang bisa diunduh" dari `cast_media.dart`: `hls||dash||url.isEmpty||terenkripsi tanpa key` dikecualikan.
- Pemilihan kualitas mengikuti pola pengurutan `pickCastStream` (default ambil kualitas tertinggi yang tersedia; plaintext diprioritaskan di atas terenkripsi tidak perlu — hasil akhir selalu didekripsi, kualitas sama H.264 lebih diprioritaskan untuk dipertahankan).
- Tidak memaksa reuse tipe `CastMedia`, menghasilkan `DownloadMedia` (url/backupUrl/userAgent/contentKeyHex).

### 4. `lib/services/download/download_task.dart` (Mesin Unduh, Inti)

Alur:

1. `resolveForPlayback` resolve alamat (reuse cache `SdkPlaybackRepository`, sama sekali tidak mem-parse ulang).
2. Pilih stream; tanpa stream tersedia lempar `DownloadUnsupported` (UI memberi tahu episode ini HLS, belum didukung).
3. Tarik moov: `loadCencLayout` (cenc_media.dart), RangeFetcher reuse pola `_rangeFetch` milik `cast_proxy.dart` (UA resmi + Range ke sumber; angkat metode privat ini jadi reusable, atau buat baru `lib/services/download/range_source.dart`).
4. **Stream plaintext (tanpa key)**: langsung streaming GET ke disk, verifikasi panjang per blok.
5. **Stream terenkripsi**: unduh per blok sampel → tiap blok `layout.apply(offset, data)` dekripsi → tulis disk. Perhatikan `apply` menulis ulang area moov (encv→avc1 dll), file harus dirakit utuh menurut offset asli; buffer unduhan selaras ke batas sampel, menghindari blok lintas-sampel dekripsi ganda/terlewat.
6. Menulis `.part`, setelah semuanya selesai rename atomik menjadi `.mp4`; residu `.part` terputus dibersihkan saat halaman unduhan memindai (mtime lebih dari 24 jam baru dihapus, mencegah salah hapus tugas yang berjalan).
7. Callback progres: byte terunduh / total byte (disediakan Content-Range).

Dependency injection: `RangeFetcher` dan HTTP client diparameterisasi, test inject CDN palsu lokal (mengikuti pola loopback HttpServer `test/dlna/cast_proxy_test.dart`).

### 5. `lib/services/download/download_store.dart` (Indeks Lokal)

- Setiap direktori root dipindai menurut dramaId: baca `meta.json` + enumerasi `.mp4`.
- `DownloadSnapshot` dalam memori: `List<DownloadedDrama>` (termasuk keberadaan tiap episode, ukuran file, waktu selesai). SharedPreferences menyimpan "daftar tugas unduhan" (dramaId/episodeId yang berjalan + offset breakpoint), agar tugas tidak hilang saat App dibunuh (fase ini belum membuat resume breakpoint, dibunuh berarti unduh ulang, daftar hanya untuk memulihkan status UI).

### 6. `lib/providers/download_providers.dart` (Status Riverpod)

- `downloadStoreProvider` (FutureProvider, test bisa override untuk meng-inject direktori in-memory).
- `DownloadController extends AsyncNotifier`: `enqueue(episode)` / `cancel(episodeId)` / `remove(episodeId)`; batas paralel 2, antrean FIFO; progres diekspos ke UI lewat `ValueNotifier<double>` (menghindari rebuild seluruh tree).
- Setelah unduhan selesai `ref.invalidate(downloadStoreProvider)`.

### 7. Modifikasi UI

- `screens/downloads_screen.dart`: shell Mock diganti daftar nyata (tab sudah diunduh = dikelompokkan per dramaId; tab sedang mengunduh = antrean + progress bar + jeda/batal). Keadaan kosong tetap memakai `EmptyState`.
- Halaman detail / halaman putar mendapat tombol pintu masuk unduhan: episode yang sudah terunduh menampilkan "Sudah terunduh", yang berjalan menampilkan progres. Pemutaran offline langsung memakai widget `Video` dengan `file://` lokal (pemutar mendukung path lokal; titik verifikasi).
- `settings_screen.dart`: grup setelan unduhan menambah entri "Direktori unduhan" (pilih lewat file_picker) + toggle unduh per episode boleh menyusul.

### 8. Dependensi

- `pubspec.yaml`: tambah dependensi `file_picker` (hanya untuk memilih direktori di desktop/Android; perhatikan di sebagian perangkat Android pemilihan direktori file_picker butuh SAF, pada fase pertama Android boleh menyembunyikan item setelan ini — direktori kustom hanya untuk desktop, Android tetap di direktori privat, menghindari Scoped Storage).

## Rencana Tes

- Unit: `download_media_test.dart` (pemilihan stream mengecualikan HLS/DASH); `download_task_test.dart` (CDN palsu loopback: unduhan plaintext langsung / perbandingan sebelum-sesudah dekripsi MP4 kecil cenc, memakai ulang `test/dlna/cenc_test_support.dart`); atomisitas rename `.part`.
- Widget: `download_ui_test.dart` (daftar/progres halaman unduh, entri direktori halaman setelan), `ProviderScope(overrides:)` meng-inject repository palsu + direktori in-memory.
- Regresi: `flutter analyze` nol issue + `flutter test` semua hijau + `ui_layout_check_test.dart`.
- Acceptance di perangkat nyata (belakangan): emulator Android unduh terenkripsi → matikan jaringan → putar offline.

## Risiko

- `CencLayout.apply` menulis ulang di tempat, salah penyelarasan batas sampel menghasilkan file rusak — test wajib mencakup kesetaraan "unduhan terpecah ≠ unduhan satu blok".
- Ambil direktori "Video" di desktop Windows bergantung pada known folder milik `path_provider`; bila tidak tersedia fallback ke `Documents\ApexDrama\downloads`.
- Dependensi baru file_picker di Windows perlu diverifikasi ukuran artefak packaging dan kompatibilitas CI.
- Estimasi perubahan >400 baris, ikuti aturan repo: lewat PR.

## Urutan Implementasi

1. download_prefs + download_paths (termasuk pemasangan di main.dart)
2. download_media pemilihan stream + unit test
3. download_task engine + unit test CDN palsu (file kecil cenc)
4. download_store + download_providers
5. UI: halaman unduhan → pintu masuk detail/putar → entri direktori halaman setelan
6. Dependensi file_picker + penyatuan perbedaan platform
7. Verifikasi penuh + PR (`Closes #<issue>`, bila membuat issue)
