"""Membangun isi Release: mempertahankan Apa yang Berubah / Full Changelog
hasil otomatis GitHub, ditambah segmen penjelasan singkat dan badge unduhan
multi-platform di bagian bawah. Input isi saat ini (stdin), output isi baru
(stdout).

Pemakaian:
  python3 tool/build_release_notes.py <versi> < isi-lama.md > isi-baru.md
      Pra-rilis: sisipkan "## Versi Pra-rilis" sebelum Full Changelog.
  python3 tool/build_release_notes.py <versi> --summary-file notes.md < isi-lama.md > isi-baru.md
      Promosi stabil: sisipkan notes.md (dengan judul "## Pembaruan Ini") sebelum Apa yang Berubah.

Idempoten: segmen penjelasan dan unduhan lama dibuang dulu lalu disisipkan
ulang, eksekusi berulang hasilnya sama.
"""
import argparse
import sys

BASE = 'https://github.com/Ris-Project/apkdrama/releases/download/v'
DROPPED = (
    '## Pembaruan Ini', '## Pembaruan Ini', '## Versi Pra-rilis', '## Versi Pra-rilis',
    '## Unduhan Multi-Platform', '## Unduhan Multi-Platform',
    '## iOS', '## macOS', '## Linux',
)
PRE_NOTE = [
    '## Versi Pra-rilis', '',
    'Ini adalah versi pra-rilis berisi perubahan terbaru dan mungkin masih',
    'menyimpan masalah yang belum ditemukan; silakan dicoba dan lapor.',
    'Catatan versi resmi mengikuti pembaruan halaman ini.',
]


def download_section(ver):
    def badge(label, file, url):
        return '[![' + label + '](' + url + ')](' + BASE + ver + '/' + file + ')'

    items = [
        badge('Android arm64', 'ApexDrama-v' + ver + '-arm64-v8a.apk',
              'https://img.shields.io/badge/Android-arm64%20v8a-3DDC84?style=for-the-badge&logo=android&logoColor=white'),
        badge('Android armv7', 'ApexDrama-v' + ver + '-armeabi-v7a.apk',
              'https://img.shields.io/badge/Android-armeabi%20v7a-3DDC84?style=for-the-badge&logo=android&logoColor=white'),
        badge('Pemasang Windows', 'ApexDrama-' + ver + '-windows-x64-setup.exe',
              'https://img.shields.io/badge/Windows-setup.exe-0078D6?style=for-the-badge&logo=windows&logoColor=white'),
        badge('Windows Portabel', 'ApexDrama-' + ver + '-windows-x64.zip',
              'https://img.shields.io/badge/Windows-zip-0078D6?style=for-the-badge&logo=windows&logoColor=white'),
        badge('macOS', 'ApexDrama-' + ver + '-macos-universal.zip',
              'https://img.shields.io/badge/macOS-universal-000000?style=for-the-badge&logo=apple&logoColor=white'),
        badge('iOS', 'ApexDrama-' + ver + '_ios_unsigned.ipa',
              'https://img.shields.io/badge/iOS-unsigned%20IPA-555555?style=for-the-badge&logo=apple&logoColor=white'),
        badge('Linux', 'ApexDrama-' + ver + '-linux-x64.tar.gz',
              'https://img.shields.io/badge/Linux-x64-FCC624?style=for-the-badge&logo=linux&logoColor=black'),
    ]
    return ['## Unduhan Multi-Platform', '', ' '.join(items)]


def strip_sections(lines):
    out, skipping = [], False
    for line in lines:
        if line.startswith('## '):
            skipping = line.strip() in DROPPED
            if skipping:
                continue
        if skipping:
            continue
        out.append(line)
    while out and not out[-1].strip():
        out.pop()
    return out


def insert_before(out, marker, block):
    for i, line in enumerate(out):
        if line.strip() == marker:
            return out[:i] + block + [''] + out[i:]
    return out + [''] + block


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('version')
    ap.add_argument('--summary-file')
    ap.add_argument('--body-file', help='baca isi dari file (bawaan stdin); menghindari masalah encoding pipa di Windows PS')
    ap.add_argument('--output-file', help='tulis ke file (bawaan stdout)')
    args = ap.parse_args()
    if args.body_file:
        with open(args.body_file, encoding='utf-8') as f:
            raw = f.read()
    else:
        raw = sys.stdin.read()
    out = strip_sections(raw.split('\n'))
    if args.summary_file:
        with open(args.summary_file, encoding='utf-8') as f:
            summary = f.read().strip().split('\n')
        out = insert_before(out, "## What's Changed", summary)
    else:
        out = insert_before(out, '**Full Changelog**', PRE_NOTE)
    out += ['', ''] + download_section(args.version)
    result = '\n'.join(out) + '\n'
    if args.output_file:
        with open(args.output_file, 'w', encoding='utf-8', newline='\n') as f:
            f.write(result)
    else:
        sys.stdout.write(result)


if __name__ == '__main__':
    main()
