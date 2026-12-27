//
// OpenhongguoBridge.h
//
// Bridging header macOS Runner: mengekspos C ABI static library Go c-archive libopenhongguo.a
// Diekspos ke Swift (lewat SWIFT_OBJC_BRIDGING_HEADER).
//
// 5 fungsi ini diekspor oleh bindings/windowspoc/main.go milik SDK, dengan sisi Windows
// tabel ekspor openhongguo.dll persis sama, di darwin langsung reuse sumber Go yang sama.
// Static library dibuat oleh tool/build_macos_sdk.sh ke macos/Frameworks/.
//
// Semua fungsi yang mengembalikan char *, hasilnya dilepas penelepon dengan OHGFreeString (sisi Go memakai
// alokasi C.CString, tidak boleh di-free oleh Swift).
//

#ifndef OPENHONGGUO_BRIDGE_H_
#define OPENHONGGUO_BRIDGE_H_

#ifdef __cplusplus
extern "C" {
#endif

/// String versi, bentuknya openhongguo-windows-poc/0.1 (go1.27.4, darwin/arm64).
char *OHGVersion(void);

/// Membuat client, mengembalikan {"id":n} atau {"error":{...}}.
char *OHGCreateClient(const char *profilePath, const char *configJSON);

/// Memanggil satu metode SDK secara sinkron, mengembalikan {"result":...} atau {"error":{...}}.
char *OHGCall(int client, const char *method, const char *argsJSON);

/// Melepas client.
void OHGReleaseClient(int client);

/// Melepaskan string yang dikembalikan fungsi-fungsi di atas.
void OHGFreeString(char *s);

#ifdef __cplusplus
}
#endif

#endif  // OPENHONGGUO_BRIDGE_H_
