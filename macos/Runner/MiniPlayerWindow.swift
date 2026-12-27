import Cocoa
import FlutterMacOS

/// Pemutar jendela kecil macOS: memindahkan view Flutter yang sama (satu engine, satu jalur pemutar) ke sebuah
/// jendela kecil mengambang independen, sejajar dengan MiniPlayerWindow Windows (windows/runner/
/// isomorf dengan flutter_window.cpp) — jendela utama disembunyikan, jendela kecil mengambil alih render, keluar jendela kecil view dipindah kembali,
/// Jendela utama pulih. Engine dan status pemutar tetap di FlutterViewController asli, sisi Dart hanya
/// Ganti ke layout jendela kecil halaman putar (bentuk _miniPlayer di player_screen), tidak butuh apa pun
/// Sinkronisasi status antar jendela.
///
/// Metode kanal `apexduanju/mini_player` semantiknya konsisten dengan Windows:
/// `enter(bool portrait)` / `exit` / `setOrientation(bool portrait)` /
/// `setAspectRatio(double aspect)` / `drag`. Kegagalan seragam kembali ke kode error `window`,
/// Ditangkap Dart lalu rollback `_miniPlayer`.
///
/// Satu perbedaan struktur dengan Windows: layar penuh Windows hanyalah jendela tanpa bingkai, jendela utama membawa
/// Cukup sembunyikan di keadaan layar penuh; layar penuh native macOS adalah Space terpisah (window_manager lewat
/// `toggleFullScreen`), memindahkan view sambil layar penuh akan bertabrakan dengan animasi penyusutan Space. Jadi di sini
/// Sebelum masuk jendela kecil keluar layar penuh dulu, tunggu transisi selesai baru pindah view; `_isFullscreen` milik Dart sepanjang waktu
/// tidak berubah, saat keluar jendela kecil Dart mengembalikan layar penuh lewat window_manager — tampak seperti Windows
/// "jendela utama tetap layar penuh sepanjang waktu" konsisten.
class MiniPlayerWindowManager: NSObject, NSWindowDelegate {
  private weak var mainWindow: NSWindow?

  /// Referensi kuat: ketika controller tidak lagi terpasang pada contentViewController window manapun,
  /// Pemegang tunggal adalah di sini, melepaskan sama dengan menghancurkan mesin.
  private var flutterController: FlutterViewController?

  private var miniWindow: NSWindow?

  /// Apakah jendela kecil saat ini dalam mode potret; ukuran jendela kecil yang telah diubah ukurannya oleh pengguna dicatat secara terpisah untuk mode potret dan lanskap (dengan Windows
  /// `sizes_[2]` kesepakatan indeks yang sama, sisi panjang awal 480, rasio dibatasi oleh rasio aspek video).
  private var portrait = false
  private var sizes: [NSSize] = [
    NSSize(width: 480, height: 270),
    NSSize(width: 270, height: 480),
  ]

  /// Rasio aspek video (lebar / tinggi); 0 berarti belum diterima, akan menggunakan rasio default mode potret/lanskap sebagai fallback.
  private var aspectRatio: CGFloat = 0

  /// Permintaan setOrientation selama ditarik/diperkecil ditunda, diterapkan setelah selesai.
  /// (Isomorfik dengan pending_orientation_ Windows). Saat masuk jendela kecil dari fullscreen, native keluar terlebih dahulu
  /// Mode layar penuh (lihat komentar kelas), keluar dari jendela kecil kembali ke mode jendela, pemulihan mode layar penuh dilakukan oleh Dart setelah exit mengembalikan
  /// Melalui window_manager——exit tetap sinkron, hindari konflik dengan dispose di dalam
  /// `_restoreWindowsWindow` bertabrakan selama transisi layar penuh.
  private var pendingOrientation: Bool?

  /// Jendela kecil saat ini (digunakan saat jendela terlihat disembunyikan oleh BossKey, lihat BossKeyManager).
  var currentMiniWindow: NSWindow? { miniWindow }

  @discardableResult
  static func register(
    with registrar: FlutterPluginRegistrar,
    window: NSWindow,
    controller: FlutterViewController
  ) -> MiniPlayerWindowManager {
    let manager = MiniPlayerWindowManager()
    manager.mainWindow = window
    manager.flutterController = controller
    let channel = FlutterMethodChannel(
      name: "apexduanju/mini_player",
      binaryMessenger: registrar.messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "enter":
        guard let portrait = call.arguments as? Bool else {
          result(FlutterMethodNotImplemented)
          return
        }
        manager.enter(portrait: portrait) { ok in
          if ok {
            result(nil)
          } else {
            result(FlutterError(
              code: "window",
              message: "Could not enter mini player",
              details: nil))
          }
        }
      case "exit":
        if manager.exitMini() {
          result(nil)
        } else {
          result(FlutterError(
            code: "window",
            message: "Could not exit mini player",
            details: nil))
        }
      case "setOrientation":
        guard let portrait = call.arguments as? Bool else {
          result(FlutterMethodNotImplemented)
          return
        }
        if manager.setOrientation(portrait: portrait) {
          result(nil)
        } else {
          result(FlutterError(
            code: "window",
            message: "Could not change mini player mode",
            details: nil))
        }
      case "setAspectRatio":
        guard let aspect = call.arguments as? Double,
              aspect.isFinite, aspect > 0 else {
          result(FlutterMethodNotImplemented)
          return
        }
        if manager.setAspectRatio(CGFloat(aspect)) {
          result(nil)
        } else {
          result(FlutterError(
            code: "window",
            message: "Could not change mini player aspect ratio",
            details: nil))
        }
      case "drag":
        manager.startDrag()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    return manager
  }

  // MARK: - Masuk / Keluar

  private func enter(portrait: Bool, completion: @escaping (Bool) -> Void) {
    if miniWindow != nil {
      completion(true)  // Sudah di jendela kecil: dianggap sukses seperti Enter() di Windows
      return
    }
    guard let main = mainWindow, let controller = flutterController else {
      completion(false)
      return
    }
    self.portrait = effectivePortrait(portrait)
    if main.styleMask.contains(.fullScreen) {
      main.toggleFullScreen(nil)
      // Transisi sekitar 0.4s, fallback timeout 2s: lebih baik kembali ke keadaan window terbuka di ukuran kecil daripada
      // Dart enter terjebak di unresponsive (Dart memegang _windowBusy, tidak akan reentrant selama itu).
      waitFor(
        NSWindow.didExitFullScreenNotification, of: main,
        timeout: 2.0
      ) { [weak self] in
        self?.swapToMini(controller: controller, completion: completion)
      }
      return
    }
    swapToMini(controller: controller, completion: completion)
  }

  private func swapToMini(
    controller: FlutterViewController,
    completion: @escaping (Bool) -> Void
  ) {
    guard let main = mainWindow, miniWindow == nil else {
      completion(false)
      return
    }
    let frame = miniFrame(portrait: portrait, current: nil)
    let mini = NSWindow(
      contentRect: frame,
      styleMask: [.borderless, .resizable],
      backing: .buffered,
      defer: false)
    mini.isReleasedWhenClosed = false
    // Semua Space berada di lapisan paling atas, sesuai dengan WS_EX_TOPMOST di Windows: dapat
    // Space mengikuti pengguna, juga menghindari AppKit membatasi rendering setelah tertutup, yang menyebabkan gambar statis dan suara berhenti.
    mini.level = .floating
    mini.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    mini.isMovable = false
    mini.isMovableByWindowBackground = false
    applyAspect(to: mini)
    mini.backgroundColor = .black
    mini.isRestorable = false
    mini.tabbingMode = .disallowed
    mini.delegate = self
    // Controller dipasang ke jendela kecil: tampilannya menjadi contentView dari jendela kecil, sementara controller tetap di
    // merusak rantai respons jendela kecil (hanya event keyboard yang bisa masuk ke engine). Jendela utama harus di-unbind dulu--
    // flutter/flutter#186703: FlutterViewController yang dipasang ke jendela akan menyebabkan loop,
    // Harus dilepas sebelum dipindahkan.
    main.contentViewController = nil
    mini.contentViewController = controller
    miniWindow = mini
    // Saat menetapkan contentViewController, AppKit akan menulis ulang ukuran jendela sesuai tampilan kontroler lama
    // frame (saat masuk pertama kali tampilan masih berukuran jendela utama), menyebabkan ukuran jendela kecil terlalu besar saat pertama dibuka dan
    // Meluas ke kanan bawah di luar layar; setelah pemasangan selesai, ukuran dan posisi akan dikembalikan ke frame target yang telah dihitung sebelumnya.
    mini.setFrame(frame, display: false)
    main.orderOut(nil)
    mini.makeKeyAndOrderFront(nil)
    completion(true)
  }

  private func exitMini() -> Bool {
    guard let mini = miniWindow, let main = mainWindow, let controller = flutterController else {
      return true  // Tidak buka jendela kecil: dianggap sukses seperti Exit() di Windows
    }
    let active = mini.isKeyWindow
    mini.contentViewController = nil
    main.contentViewController = controller
    if active {
      main.makeKeyAndOrderFront(nil)
    } else {
      // Fokus pengguna di aplikasi lain: letakkan kembali jendela utama tapi jangan rebut fokus (sesuai dengan Windows
      // SW_SHOWNA）。
      main.orderFront(nil)
    }
    mini.orderOut(nil)
    miniWindow = nil
    pendingOrientation = nil
    return true
  }

  // MARK: - Ukuran / Drag

  private func setOrientation(portrait: Bool) -> Bool {
    let target = effectivePortrait(portrait)
    self.portrait = target
    guard let mini = miniWindow else { return true }
    if mini.inLiveResize || mini.isMiniaturized {
      pendingOrientation = target
      return true
    }
    pendingOrientation = nil
    mini.setFrame(miniFrame(portrait: target, current: mini.frame), display: true)
    return true
  }

  /// Perbarui rasio aspek video dan atur ulang ukuran jendela mini sesuai rasio baru secara langsung.
  private func setAspectRatio(_ aspect: CGFloat) -> Bool {
    guard aspect.isFinite, aspect > 0 else { return false }
    aspectRatio = aspect
    let target = aspect < 1
    self.portrait = target
    guard let mini = miniWindow else { return true }
    applyAspect(to: mini)
    if mini.inLiveResize || mini.isMiniaturized {
      pendingOrientation = target
      return true
    }
    pendingOrientation = nil
    mini.setFrame(miniFrame(portrait: target, current: mini.frame), display: true)
    return true
  }

  private func effectiveAspect(portrait: Bool) -> CGFloat {
    aspectRatio > 0 ? aspectRatio : (portrait ? 9.0 / 16.0 : 16.0 / 9.0)
  }

  private func effectivePortrait(_ portrait: Bool) -> Bool {
    aspectRatio > 0 ? aspectRatio < 1 : portrait
  }

  private func applyAspect(to window: NSWindow) {
    let aspect = effectiveAspect(portrait: portrait)
    // AppKit native constraint menskalakan real-time untuk mempertahankan rasio konten, tidak perlu callback setiap frame.
    window.contentAspectRatio = NSSize(width: aspect, height: 1)
    window.minSize = minSizeForAspect(aspect)
  }

  private func aspectSize(aspect: CGFloat, longEdge: CGFloat) -> NSSize {
    if aspect >= 1 {
      return NSSize(
        width: longEdge,
        height: max(1, (longEdge / aspect).rounded()))
    }
    return NSSize(
      width: max(1, (longEdge * aspect).rounded()),
      height: longEdge)
  }

  private func minSizeForAspect(_ aspect: CGFloat) -> NSSize {
    let shortEdge: CGFloat = 180
    let longEdge = aspect >= 1
      ? (shortEdge * aspect).rounded()
      : (shortEdge / aspect).rounded()
    return aspectSize(aspect: aspect, longEdge: longEdge)
  }

  private func startDrag() {
    guard let mini = miniWindow, let event = NSApp.currentEvent else { return }
    // Masuk ke loop mobile sistem, jendela mengikuti mouse hingga dilepas——sesuai Windows
    // SC_MOVE | HTCAPTION. Selama ini thread utama berjalan di event loop, baru kembali setelah lepas.
    mini.performDrag(with: event)
  }

  /// Kot target jendela kecil. Posisi: jika sudah di layar, tetap di tempat (ditarik kembali ke area terlihat); pertama masuk jendela kecil ditempatkan
  /// Sudut kanan bawah area kerja, sesuai dengan Windows Place(); visibleFrame sudah dikurangi bilah menu
  /// Sama dengan Dock, ekuivalen dengan rcWork di Windows.
  private func miniFrame(portrait: Bool, current: NSRect?) -> NSRect {
    let screen = miniWindow?.screen ?? mainWindow?.screen ?? NSScreen.main
    guard let visible = screen?.visibleFrame else {
      return current ?? NSRect(x: 0, y: 0, width: 480, height: 270)
    }
    let margin: CGFloat = 16
    let aspect = effectiveAspect(portrait: portrait)
    let base = sizes[portrait ? 1 : 0]
    let maxW = max(1, visible.width - margin * 2)
    let maxH = max(1, visible.height - margin * 2)
    let longEdge = portrait ? base.height : base.width
    let edge = min(
      longEdge,
      aspect >= 1 ? min(maxW, maxH * aspect) : min(maxH, maxW / aspect))
    let size = aspectSize(aspect: aspect, longEdge: max(1, edge))
    let width = size.width
    let height = size.height
    if let current = current {
      return NSRect(
        x: max(visible.minX, min(current.minX, visible.maxX - width)),
        y: max(visible.minY, min(current.minY, visible.maxY - height)),
        width: width,
        height: height)
    }
    return NSRect(
      x: visible.maxX - width - margin,
      y: visible.minY + margin,
      width: width,
      height: height)
  }

  // MARK: - NSWindowDelegate

  func windowDidEndLiveResize(_ notification: Notification) {
    guard let mini = miniWindow, mini === notification.object as? NSWindow else { return }
    sizes[portrait ? 1 : 0] = mini.frame.size
    applyPendingOrientation()
  }

  func windowDidDeminiaturize(_ notification: Notification) {
    guard let mini = miniWindow, mini === notification.object as? NSWindow else { return }
    applyPendingOrientation()
  }

  private func applyPendingOrientation() {
    guard let pending = pendingOrientation else { return }
    pendingOrientation = nil
    setOrientation(portrait: pending)
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    // Jendela kecil tidak memiliki tombol tutup, ini adalah fallback untuk Cmd-W: tampilan masih ada di jendela kecil, menutupnya benar-benar akan
    // Flutter view dihapus bersamaan, hanya bisa menggunakan Dart exit (tombol kembali ke jendela pemutaran / Esc).
    // Berbeda dengan WM_CLOSE di Windows yang meneruskan ke jendela utama—itu adalah path keluar aplikasi; macOS
    // Cmd-Q tidak melewati sini, tidak terpengaruh.
    return false
  }

  // MARK: - Alat

  /// Tunggu notifikasi atau timeout, yang pertama mencapai akan memicu [then] (keduanya kembali ke thread utama, dan hanya sekali).
  private func waitFor(
    _ name: Notification.Name,
    of object: AnyObject,
    timeout: TimeInterval,
    then: @escaping () -> Void
  ) {
    var done = false
    var observer: NSObjectProtocol?
    observer = NotificationCenter.default.addObserver(
      forName: name, object: object, queue: .main
    ) { _ in
      guard !done else { return }
      done = true
      if let observer = observer {
        NotificationCenter.default.removeObserver(observer)
      }
      then()
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
      guard !done else { return }
      done = true
      if let observer = observer {
        NotificationCenter.default.removeObserver(observer)
      }
      then()
    }
  }
}
