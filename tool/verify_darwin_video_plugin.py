#!/usr/bin/env python3
"""Memastikan media_kit_video dalam paket rilis Darwin adalah implementasi nyata, bukan stub kosong.

Latar: bila manifest SPM media_kit_video menilai libs dengan "keberadaan direktori saudara",
Di layout git path dependency dinilai gagal, hanya mengompilasi stub — plugin tidak mendaftarkan channel,
Gejalanya video macOS / iOS hitam total sementara audio dan danmaku normal. Perbedaan stub dengan implementasi nyata pada artefak
Kriterianya stabil: implementasi nyata akan me-link media_kit_video.framework, di dalam framework ada
VideoOutputManager.Create; stub hanya register kosong, keduanya tidak punya.

Hanya membaca byte entri zip, tidak ke disk, tidak mengeksekusi kode dalam paket.

Pemakaian:
  python3 tool/verify_darwin_video_plugin.py macos dist/*-macos-universal.zip
  python3 tool/verify_darwin_video_plugin.py ios out/*.ipa
"""

from __future__ import annotations

import argparse
import sys
import zipfile
from pathlib import Path

CHANNEL_METHOD = b"VideoOutputManager.Create"
FRAMEWORK_LINK = b"@rpath/media_kit_video.framework"


def find(names: list[str], suffix: str) -> list[str]:
    return [name for name in names if name.endswith(suffix)]


def contains(archive: zipfile.ZipFile, names: list[str], marker: bytes) -> bool:
    # media_kit_video di root framework adalah symbolic link (puluhan byte), biner sebenarnya ada di
    # Di bawah Versions/A, tekan salah satu saja sudah cukup.
    return any(marker in archive.read(name) for name in names)


def check_macos(archive: zipfile.ZipFile) -> list[str]:
    names = archive.namelist()
    problems: list[str] = []

    frameworks = [
        name
        for name in names
        if "media_kit_video.framework/" in name and name.endswith("/media_kit_video")
    ]
    if not frameworks:
        problems.append("Kurang Contents/Frameworks/media_kit_video.framework (mungkin stub)")
    elif not contains(archive, frameworks, CHANNEL_METHOD):
        problems.append("Tidak ada VideoOutputManager.Create di dalam media_kit_video framework")

    executables = find(names, "/Contents/MacOS/apexduanju")
    if not executables:
        problems.append("Tidak ditemukan Contents/MacOS/apexduanju")
    elif not contains(archive, executables, FRAMEWORK_LINK):
        problems.append("Program utama tidak terhubung ke media_kit_video.framework (mungkin stub)")

    return problems


def check_ios(archive: zipfile.ZipFile) -> list[str]:
    runners = find(archive.namelist(), "Payload/Runner.app/Runner")
    if not runners:
        return ["Tidak ditemukan Payload/Runner.app/Runner"]

    if not (
        contains(archive, runners, FRAMEWORK_LINK)
        or contains(archive, runners, CHANNEL_METHOD)
    ):
        return ["Runner tidak terhubung ke media_kit_video.framework (mungkin stub)"]
    return []


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("kind", choices=("macos", "ios"))
    parser.add_argument("artifact", type=Path)
    args = parser.parse_args()

    if not args.artifact.is_file():
        print(f"GAGAL: Hasil tidak ada: {args.artifact}")
        return 1

    with zipfile.ZipFile(args.artifact) as archive:
        problems = (
            check_macos(archive) if args.kind == "macos" else check_ios(archive)
        )

    if problems:
        for problem in problems:
            print(f"FAIL: {problem}")
        return 1

    print(f"OK: {args.artifact} dari media_kit_video adalah implementasi nyata")
    return 0


if __name__ == "__main__":
    sys.exit(main())
