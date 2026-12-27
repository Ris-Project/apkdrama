import Carbon
import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // SDK openhongguu untuk macOS: SDK pubspec tidak memiliki platform macOS, tidak akan dijalankan
    // Plugin terdaftar, jadi di sini mendaftarkan saluran dengan nama yang sama yang diimplementasikan di dalam Runner secara manual.
    OpenhongguoPlugin.register(with: flutterViewController.registrar(forPlugin: "OpenhongguoPlugin"))

    // Pin bilah judul asli macOS: jendela tetap di atas untuk menghindari penutupan saat berhenti memutar, status dimiliki asli.
    WindowPinManager.register(
      with: flutterViewController.registrar(forPlugin: "WindowPinManager"),
      window: self)

    // Pemutaran jendela kecil di macOS: pindahkan Flutter view ke jendela terapak terpisah, sama seperti di Windows
    // MiniPlayerWindow isomorfik, channel apexduanju/mini_player.
    let miniManager = MiniPlayerWindowManager.register(
      with: flutterViewController.registrar(forPlugin: "MiniPlayerWindowManager"),
      window: self,
      controller: flutterViewController)

    // boss key (issue #159): Carbon global hotkey Ctrl+Alt+B, window remains hidden when activated
    // Tekan lagi untuk memulihkan; hide/show bekerja pada window yang terlihat saat ini (prioritas jendela kecil).
    BossKeyManager.register(
      with: flutterViewController.registrar(forPlugin: "BossKeyManager"),
      window: self,
      miniManager: miniManager)

    super.awakeFromNib()
  }
}

/// Pin bilah judul native macOS: setelah dipin jendela tidak tertutup, AppKit tidak men-throttle render,
/// gambar dan suara terus diputar. Sejajar dengan caption pin Windows (caption_pin.cpp):
/// Status dimiliki native, Dart hanya saat keluar halaman putar mengirim lewat kanal `apexduanju/window_pin`
/// `unpin` mengembalikan ke semula, menghindari jendela mengambang selamanya.
class WindowPinManager: NSObject {
  private weak var window: NSWindow?
  private var button: NSButton?
  private var pinned = false

  static func register(with registrar: FlutterPluginRegistrar, window: NSWindow) {
    let manager = WindowPinManager()
    manager.window = window
    let channel = FlutterMethodChannel(
      name: "apexduanju/window_pin",
      binaryMessenger: registrar.messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "unpin":
        manager.setPinned(false)
        result(nil)
      case "isPinned":
        result(manager.pinned)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    manager.installAccessory()
    // Fullscreen native adalah Space terpisah, setelah keluar floating level mungkin hilang, perlu dikembalikan.
    NotificationCenter.default.addObserver(
      manager,
      selector: #selector(handleExitFullScreen),
      name: NSWindow.didExitFullScreenNotification,
      object: window)
  }

  private func installAccessory() {
    guard let window = window, let icon = Self.icon(pinned: false) else { return }
    let button = NSButton(image: icon, target: self, action: #selector(toggle))
    button.isBordered = false
    icon.size = NSSize(width: 16, height: 16)
    let accessory = NSTitlebarAccessoryViewController()
    accessory.view = button
    // Letakkan di ujung kanan judul, sesuai dengan posisinya di Windows caption.
    accessory.layoutAttribute = .trailing
    window.addTitlebarAccessoryViewController(accessory)
    self.button = button
    applyState()
  }

  @objc private func toggle() {
    setPinned(!pinned)
  }

  private func setPinned(_ value: Bool) {
    guard pinned != value else { return }
    pinned = value
    window?.level = value ? NSWindow.Level.floating : .normal
    applyState()
  }

  private func applyState() {
    guard let button = button else { return }
    button.image = Self.icon(pinned: pinned)
    button.toolTip = pinned ? "Lepas pin" : "Pin jendela"
  }

  private static func icon(pinned: Bool) -> NSImage? {
    NSImage(
      systemSymbolName: pinned ? "pin.fill" : "pin",
      accessibilityDescription: pinned ? "Lepas pin" : "Pin jendela")
  }

  @objc private func handleExitFullScreen(_ notification: Notification) {
    if pinned { window?.level = NSWindow.Level.floating }
  }
}

/// Boss key (issue #159): implementasi macOS sejajar dengan RegisterHotKey Windows.
/// RegisterEventHotKey Carbon adalah global hot key level sistem, jendela tersembunyi / aplikasi ini tidak
/// Saat foreground ditekan pun callback tetap sampai sini, lalu lewat kanal memberi tahu Dart ganti pause/lanjut.
/// hide/show bekerja pada jendela yang sedang terlihat: ada jendela kecil berarti jendela kecil, jika tidak jendela utama —
/// Hanya menyembunyikan jendela utama, jendela kecil tertinggal di desktop, boss key jadi bocor.
class BossKeyManager: NSObject {
  private weak var window: NSWindow?
  private weak var miniManager: MiniPlayerWindowManager?
  private var channel: FlutterMethodChannel?
  private var hotKeyRef: EventHotKeyRef?

  // Callback peristiwa Carbon adalah pointer fungsi C, tidak menangkap konteks, hanya bisa dikembalikan melalui refcon
  // instance manager; manager disimpan oleh referensi statis kuat (dibandingkan dengan WindowPinManager yang
  // register penutupan untuk mempertahankan instance sama di sini—penutupan di sini tidak terlibat dalam distribusi event).
  private static var activeManager: BossKeyManager?
  private static var handlerInstalled = false

  private static let hotKeyHandler: EventHandlerProc = { _, event, userData in
    guard let userData = userData,
          let event = event,
          GetEventKind(event) == kEventHotKeyPressed
    else { return noErr }
    let manager = Unmanaged<BossKeyManager>.fromOpaque(userData).takeUnretainedValue()
    manager.channel?.invokeMethod("bossKeyPressed", arguments: nil)
    return noErr
  }

  static func register(
    with registrar: FlutterPluginRegistrar,
    window: NSWindow,
    miniManager: MiniPlayerWindowManager
  ) {
    let manager = BossKeyManager()
    manager.window = window
    manager.miniManager = miniManager
    let channel = FlutterMethodChannel(
      name: "apexduanju/boss_key",
      binaryMessenger: registrar.messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "register":
        // Dart mengirim {keyId, control, alt, shift, meta} (dapat disesuaikan di pengaturan
        // Kombinasi, lihat boss_key_prefs.dart); tanpa parameter fallback ke default Ctrl+Alt+B.
        let args = call.arguments as? [String: Any] ?? [:]
        let keyId = (args["keyId"] as? NSNumber)?.int64Value ?? 0x62
        var modifiers: UInt32 = 0
        if (args["control"] as? NSNumber)?.boolValue == true {
          modifiers |= UInt32(controlKey)
        }
        if (args["alt"] as? NSNumber)?.boolValue == true {
          modifiers |= UInt32(optionKey)
        }
        if (args["shift"] as? NSNumber)?.boolValue == true {
          modifiers |= UInt32(shiftKey)
        }
        if (args["meta"] as? NSNumber)?.boolValue == true {
          modifiers |= UInt32(cmdKey)
        }
        if args.isEmpty { modifiers = UInt32(controlKey | optionKey) }
        result(manager.registerHotKey(keyId: keyId, modifiers: modifiers))
      case "unregister":
        manager.unregisterHotKey()
        result(nil)
      case "hide":
        manager.setVisible(false)
        result(nil)
      case "show":
        manager.setVisible(true)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    manager.channel = channel
    activeManager = manager
  }

  private func visibleWindow() -> NSWindow? {
    miniManager?.currentMiniWindow ?? window
  }

  private func setVisible(_ visible: Bool) {
    guard let target = visibleWindow() else { return }
    if visible {
      target.orderFront(nil)
      window?.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    } else {
      target.orderOut(nil)
    }
  }

  /// Flutter logical key keyId (huruf=ASCII kecil, angka=ASCII, F1–F12=
  /// 0x100000801..80C,  lihat boss_key_prefs.dart) → Kode virtual macOS.
  private func virtualKeyCode(forKeyId keyId: Int64) -> UInt32? {
    switch keyId {
    case 0x61: return 0 // a
    case 0x73: return 1 // s
    case 0x64: return 2 // d
    case 0x66: return 3 // f
    case 0x68: return 4 // h
    case 0x67: return 5 // g
    case 0x7A: return 6 // z
    case 0x78: return 7 // x
    case 0x63: return 8 // c
    case 0x76: return 9 // v
    case 0x62: return 11 // b
    case 0x71: return 12 // q
    case 0x77: return 13 // w
    case 0x65: return 14 // e
    case 0x72: return 15 // r
    case 0x79: return 16 // y
    case 0x74: return 17 // t
    case 0x31: return 18 // 1
    case 0x32: return 19 // 2
    case 0x33: return 20 // 3
    case 0x34: return 21 // 4
    case 0x36: return 22 // 6
    case 0x35: return 23 // 5
    case 0x39: return 25 // 9
    case 0x37: return 26 // 7
    case 0x38: return 28 // 8
    case 0x30: return 29 // 0
    case 0x6F: return 31 // o
    case 0x75: return 32 // u
    case 0x69: return 34 // i
    case 0x70: return 35 // p
    case 0x6C: return 37 // l
    case 0x6A: return 38 // j
    case 0x6B: return 40 // k
    case 0x6E: return 45 // n
    case 0x6D: return 46 // m
    case 0x100000801: return 122 // F1
    case 0x100000802: return 120 // F2
    case 0x100000803: return 99 // F3
    case 0x100000804: return 118 // F4
    case 0x100000805: return 96 // F5
    case 0x100000806: return 97 // F6
    case 0x100000807: return 98 // F7
    case 0x100000808: return 100 // F8
    case 0x100000809: return 101 // F9
    case 0x10000080A: return 109 // F10
    case 0x10000080B: return 103 // F11
    case 0x10000080C: return 111 // F12
    default: return nil
    }
  }

  private func registerHotKey(keyId: Int64, modifiers: UInt32) -> Bool {
    guard let keyCode = virtualKeyCode(forKeyId: keyId) else { return false }
    // Sauk kombinasi, daftar lama harus dicancel terlebih dahulu (mendaftar kombinasi yang sama tidak masalah, untuk menghindari UnknownErr).
    unregisterHotKey()
    if !Self.handlerInstalled {
      var eventType = EventTypeSpec(
        eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
      let status = InstallEventHandler(
        GetApplicationEventTarget(), Self.hotKeyHandler, 1, &eventType,
        Unmanaged.passUnretained(self).toOpaque(), nil)
      if status != noErr { return false }
      Self.handlerInstalled = true
    }
    // Tanda tangan 'APEX' + id 1.
    let hotKeyId = EventHotKeyID(signature: OSType(0x4150_4558), id: 1)
    var ref: EventHotKeyRef?
    let status = RegisterEventHotKey(
      keyCode, modifiers, hotKeyId,
      GetApplicationEventTarget(), UInt32(0), &ref)
    guard status == noErr, let ref = ref else { return false }
    hotKeyRef = ref
    return true
  }

  private func unregisterHotKey() {
    if let ref = hotKeyRef {
      UnregisterEventHotKey(ref)
      hotKeyRef = nil
    }
  }
}
