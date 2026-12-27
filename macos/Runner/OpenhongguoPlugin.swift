import FlutterMacOS
import Foundation

/// Implementasi sisi macOS SDK openhongguo, langsung di-compile ke executable Runner.
///
/// `package:openhongguo` sisi Dart hanya mengenali MethodChannel 'dev.openhongguo/flutter'
/// tiga metode di atasnya (createClient / call / releaseClient), tidak peduli siapa di seberang.
/// Sisi Android berupa core.jar + libgojni.so buatan gomobile, sisi iOS berupa
/// OpenhongguoCore.xcframework, sisi Windows plugin C++ yang dimuat lewat LoadLibrary
/// openhongguo.dll. macOS tidak lewat plugin: pubspec fork SDK tidak punya platform macos,
/// Swift di sini langsung mengimplementasikan kanal yang sama, meneruskan panggilan ke static library libopenhongguo.a
/// (produk Go c-archive, lihat tool/build_macos_sdk.sh).
///
/// C ABI (sumber yang sama bindings/windowspoc/main.go dengan openhongguo.dll sisi Windows):
///
///     char *OHGVersion(void);
///     char *OHGCreateClient(const char *profilePath, const char *configJSON);
///     char *OHGCall(int client, const char *method, const char *argsJSON);
///     void  OHGReleaseClient(int client);
///     void  OHGFreeString(char *s);
///
/// Nilai balik semuanya string JSON, dilepas pemanggil dengan OHGFreeString:
/// `{"id":n}` / `{"result":…}` / `{"error":{code,message,retryable,retryAfterMs}}`。
/// Sisi Dart dekode apa adanya, jadi di sini tidak ada penulisan ulang.
///
/// Model thread: OHGCall adalah panggilan sinkron, di dalamnya menutup retryAttempts=3 + deviceResets=2
/// Skenario terburuk (sekitar 5 menit), sama sekali tidak boleh jatuh di main thread; di sini dilempar ke antrean paralel, setelah selesai
/// Menjawab kembali di main thread. createClient / releaseClient tidak mengirim permintaan jaringan, main thread langsung menangani.
final class OpenhongguoPlugin: NSObject, FlutterPlugin {
  private static let channelName = "dev.openhongguo/flutter"

  private let channel: FlutterMethodChannel
  private let lock = NSLock()
  private var clients = Set<Int>()

  /// Antrian pemanggilan: konkuren, setiap OHGCall satu thread, sama dengan sisi Android yang setiap pemanggilan satu thread
  /// goroutine, tingkat konkurensi worker pool berukuran tetap di Windows setara.
  private static let worker = DispatchQueue(
    label: "dev.openhongguo.call", qos: .userInitiated, attributes: .concurrent)

  init(channel: FlutterMethodChannel) {
    self.channel = channel
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: channelName, binaryMessenger: registrar.messenger)
    registrar.addMethodCallDelegate(
      OpenhongguoPlugin(channel: channel), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]

    switch call.method {
    case "createClient":
      result(createClient(args))

    case "call":
      let id = args["client"] as? Int ?? 0
      let method = args["method"] as? String ?? ""
      let argsJSON = args["args"] as? String ?? "[]"
      lock.lock()
      let known = clients.contains(id)
      lock.unlock()
      guard known else {
        result(Self.releasedClientJSON)
        return
      }
      // Sinkronisasi harus di luar thread utama; respons kembali ke thread utama, sama seperti di Android
      // `main.post { result.success(out) }` semantics remain consistent.
      Self.worker.async {
        let out = Self.callSDK(id: id, method: method, argsJSON: argsJSON)
        DispatchQueue.main.async { result(out) }
      }

    case "releaseClient":
      let id = args["client"] as? Int ?? 0
      lock.lock()
      clients.remove(id)
      lock.unlock()
      OHGReleaseClient(Int32(id))
      result(nil)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func createClient(_ args: [String: Any]) -> String {
    let profile = args["profilePath"] as? String ?? Self.defaultProfilePath()
    let config = args["config"] as? String ?? ""
    let out = profile.withCString { path in
      config.withCString { cfg in
        // String yang dikembalikan oleh OHGCreateClient dilepaskan dengan OHGFreeString (di sisi Go C.CString
        // alokasi, tidak boleh dilepaskan oleh Swift free).
        guard let raw = OHGCreateClient(path, cfg) else { return "{}" as String }
        defer { OHGFreeString(raw) }
        return String(cString: raw)
      }
    }
    // Akuntansi: hanya {"id":n} yang terdaftar, bentuk salah ({"error":…}) tidak terdaftar,
    // Pemanggilan berikutnya akan menyebabkan 'client was released'.
    if let id = Self.clientId(from: out) {
      lock.lock()
      clients.insert(id)
      lock.unlock()
    }
    return out
  }

  private static func callSDK(id: Int, method: String, argsJSON: String) -> String {
    method.withCString { m in
      argsJSON.withCString { a in
        guard let raw = OHGCall(Int32(id), m, a) else { return "{}" }
        defer { OHGFreeString(raw) }
        return String(cString: raw)
      }
    }
  }

  /// Ambil nomor klien dari `{"id":3}`. json.Marshal dari Go menghasilkan format ringkas,
  /// tetapi di sini parsing dilakukan dengan longgar untuk menghindari ketergantungan pada urutan field.
  private static func clientId(from json: String) -> Int? {
    if let data = json.data(using: .utf8),
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let id = obj["id"] as? Int
    {
      return id
    }
    return nil
  }

  /// Lokasi default profil perangkat: direktori terpisah di bawah Application Support.
  ///
  /// Menjaga semantik noBackupFilesDir Android - identitas perangkat tidak boleh berpindah bersama backup.
  /// iOS menggunakan applicationSupportDirectory + isExcludedFromBackup yang sama.
  private static func defaultProfilePath() -> String {
    let fm = FileManager.default
    let base =
      (try? fm.url(
        for: .applicationSupportDirectory, in: .userDomainMask,
        appropriateFor: nil, create: true))
      ?? URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Application Support", isDirectory: true)
    let dir = base.appendingPathComponent("openhongguo", isDirectory: true)
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("anonymous.json").path
  }

  /// Kalimat yang sama di Kotlin/C++, sisi Dart dipetakan berdasarkan kode error.
  private static let releasedClientJSON =
    #"{"error":{"code":"INVALID_OPTIONS","message":"openhongguo: client was released","retryable":false,"retryAfterMs":0}}"#
}
