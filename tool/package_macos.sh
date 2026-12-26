#!/usr/bin/env bash
#
# 打 macOS 分发包：zip 内含 ApexDrama.app（universal），未签名分发。
#
# 为什么不用 Developer ID 签名 + 公证：
#   Apple Developer Program 是年费制（$99/年），本项目走免费分发。代价是
#   用户首次打开会被 Gatekeeper 拦下，必须手动清隔离标记或去「系统设置 →
#   隐私与安全性 → 仍要打开」。脚本会把这段说明写进 zip 里的使用说明。
#
# 产物：dist/ApexDrama-<版本>-macos-universal.zip
#   —— 文件名必须含 `macos`，update_service 按它挑当前平台的资产。
#
# 用法：
#   tool/package_macos.sh              # 先编 SDK 静态库再打包
#   SKIP_SDK=1 tool/package_macos.sh   # 复用已有的 macos/Frameworks/*.a
#
# 需要：Flutter（含 Xcode）、Go、Xcode 命令行工具。

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

APP_NAME="ApexDrama"
BUNDLE="apexduanju.app"

if [ "${SKIP_SDK:-0}" != "1" ]; then
  ./tool/build_macos_sdk.sh
elif [ ! -f macos/Frameworks/libopenhongguo.a ]; then
  echo "错误：SKIP_SDK=1 但 macos/Frameworks/libopenhongguo.a 不存在" >&2
  exit 1
fi

VERSION="$(sed -n 's/^version: *//p' pubspec.yaml | head -1 | cut -d+ -f1)"
if [ -z "$VERSION" ]; then
  echo "错误：读不到 pubspec.yaml 的 version" >&2
  exit 1
fi
echo "==> 版本 $VERSION"

# DT_TOOLCHAIN_DIR → TOOLCHAIN_DIR 的兼容性替换在 macos/Podfile 的
# post_install 里做。xcconfig 是 pod install 期间生成的，而 pod install
# 由下面的 flutter build 触发；放在这里会早于生成时机，干净检出时补丁
# 跑空、构建直接失败。

echo "==> flutter build macos --release"
flutter build macos --release

APP="build/macos/Build/Products/Release/$BUNDLE"
if [ ! -d "$APP" ]; then
  echo "错误：找不到 $APP" >&2
  exit 1
fi

# universal 校验：x86_64 + arm64 都要在，否则半分发一半机器跑不起来。
ARCHS="$(lipo -archs "$APP/Contents/MacOS/apexduanju")"
echo "==> Runner 架构：$ARCHS"
case "$ARCHS" in
  *x86_64*arm64* | *arm64*x86_64*) ;;
  *)
    echo "错误：Runner 不是 universal（当前 ${ARCHS}），检查 ONLY_ACTIVE_ARCH / ARCHS" >&2
    exit 1
    ;;
esac

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

# zip 里要放 .app、Buka-Perdana.command 和 Cara-Pakai.txt 三个顶层条目，且都从压缩包根开始，
# 所以把它们放进一个空目录、整目录打包（ditto 只接受单一 source）。
PAYLOAD="$STAGE/payload"
mkdir -p "$PAYLOAD"

cp -R "$APP" "$PAYLOAD/$APP_NAME.app"

# ad-hoc 签名：免费分发只能到这一步。签名覆盖整个 .app，内含的 Go 静态库
# 代码已经在主可执行文件里，不需要单独签。
echo "==> ad-hoc 签名"
codesign --force --deep --sign - "$PAYLOAD/$APP_NAME.app"

cat > "$PAYLOAD/Buka-Perdana.command" <<'OPEN'
#!/bin/bash
# Klik dua kali untuk menghapus penanda karantina hasil unduhan lalu
# membuka aplikasi, tanpa perlu mengetik perintah xattr manual.
# Menangani ApexDrama.app di folder yang sama maupun di "Applications".
set -u
DIR="$(cd "$(dirname "$0")" && pwd)"
SELF="$DIR/$(basename "$0")"
for candidate in "$DIR/ApexDrama.app" "/Applications/ApexDrama.app"; do
  if [ -d "$candidate" ]; then
    xattr -dr com.apple.quarantine "$candidate" 2>/dev/null || true
    echo "Penanda karantina dibersihkan: $candidate"
  fi
done
xattr -dr com.apple.quarantine "$SELF" 2>/dev/null || true
if [ -d "$DIR/ApexDrama.app" ]; then
  open "$DIR/ApexDrama.app"
else
  echo "Tidak ada ApexDrama.app di folder ini; aplikasi di /Applications sudah diproses."
fi
OPEN
chmod +x "$PAYLOAD/Buka-Perdana.command"

cat > "$PAYLOAD/Cara-Pakai.txt" <<'README'
ApexDrama (macOS)

Pemasangan
1. Setelah diekstrak, letakkan ApexDrama.app dan "Buka-Perdana.command" di folder yang sama.
2. Klik dua kali "Buka-Perdana.command"; ia otomatis membersihkan penanda karantina
   dan membuka aplikasi. Setelah itu klik dua kali ApexDrama.app seperti aplikasi biasa.
   ApexDrama.app yang sudah dipindah ke "Applications" juga ikut diproses.

Bila klik dua kali .command diblokir sistem: klik kanan → Buka → klik "Open".
Bisa juga manual lewat "Terminal" dengan satu perintah:
    xattr -dr com.apple.quarantine /Applications/ApexDrama.app

Kebutuhan sistem
macOS 13.0 atau lebih baru (Apple Silicon maupun Intel).

Catatan
Aplikasi ini adalah klien pihak ketiga tidak resmi, hanya untuk pembelajaran
 dan penelitian, mohon tidak digunakan untuk tujuan komersial.
README

OUT_DIR="$REPO_ROOT/dist"
mkdir -p "$OUT_DIR"
ZIP="$OUT_DIR/ApexDrama-$VERSION-macos-universal.zip"
rm -f "$ZIP"

echo "==> 打包 $ZIP"
# ditto 保留资源分支与符号链接，zip 解出来才能正常双击。
# -c 打包、-k 用 zip 格式；源是 payload 目录，压缩包内即为
# ApexDrama.app/ 与 使用说明.txt/ 两个顶层条目。
ditto -c -k --sequesterRsrc "$PAYLOAD" "$ZIP"

echo
echo "完成：$ZIP"
ls -lh "$ZIP"
echo
echo "上传到 Release 时文件名必须保持 ApexDrama-$VERSION-macos-universal.zip，"
echo "应用内更新按名称里的 macos 挑选资产。"
