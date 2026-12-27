# Script promosi pra-rilis Release menjadi resmi.
#
# Penggunaan: powershell -ExecutionPolicy Bypass -File tool\promote_release.ps1 -Version 1.8.3
#
# Prasyarat: updates.json sudah memiliki entri versi di tingkat atas (notes tidak kosong). Entri yang hilang akan
# Menolak—versi resmi tanpa entri tidak akan pernah melewati pemeriksaan pembaruan saluran stabil, ini adalah gerbang pengamanan untuk mencegah rilis yang terlewat.
#
# Lakukan tiga hal:
#   1. Verifikasi entri updates.json dan ekstrak notes;
#   2. Baca ulang isi Release, sisipkan "Pembaruan Ini" dengan tool/build_release_notes.py dan
#      badge unduhan (biarkan What's Changed / Full Changelog yang dibuat otomatis GitHub);
#   3. gh release edit untuk menghapus penanda prerelease, tandai latest, tulis kembali isi.
# Bundle tidak berubah, tag tetap, tidak dibangun ulang: pengguna pra-rilis sudah menginstal versi yang sama, beralih ke rilis resmi tanpa perasaan.
param(
    [Parameter(Mandatory = $true)]
    [string]$Version
)

$ErrorActionPreference = 'Stop'

if ($Version -notmatch '^\d+\.\d+\.\d+$') {
    Write-Error "Nomor versi harus dalam format x.y.z, yang sekarang adalah $Version"
    exit 1
}

# 1. Verifikasi entri updates.json.
$repoRoot = Split-Path -Parent $PSScriptRoot
$manifestPath = Join-Path $repoRoot 'updates.json'
if (-not (Test-Path $manifestPath)) {
    Write-Error "Tidak dapat menemukan updates.json (seharusnya ada di akar repositori)"
    exit 1
}
$manifest = Get-Content $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
$entry = $manifest.$Version
if ($null -eq $entry -or [string]::IsNullOrWhiteSpace([string]$entry.notes)) {
    Write-Error "Tidak ada entri untuk $Version di updates.json (atau notes kosong). Silakan tambahkan entri dulu sebelum rilis resmi, jika tidak pengguna saluran stabil tidak akan menerima versi ini."
    exit 1
}

# 2. Ekstrak catatan ke file sementara, menunggu gh mengonsumsi.
$notesFile = Join-Path $env:TEMP "promote-$Version-notes.md"
$bodyFile = Join-Path $env:TEMP "promote-$Version-body.md"
$finalNotesFile = Join-Path $env:TEMP "promote-$Version-final.md"
[IO.File]::WriteAllText($notesFile, [string]$entry.notes, (New-Object System.Text.UTF8Encoding($false)))

# gh harus dijalankan di repositori ini, jika tidak akan mencari repositori dari git remote direktori saat ini: jika dipanggil di tempat lain
# Mengoperasikan repositori yang salah, atau langsung melaporkan "not a git repository". Gunakan $repoRoot untuk menetapkannya (dengan
# package_windows.ps1 menggunakan metode yang sama), tidak hardcode nama repo, sehingga juga bisa digunakan untuk fork.
Push-Location $repoRoot
try {
    # Di bawah Windows PowerShell 5.1, dengan $ErrorActionPreference='Stop', perintah bawaan
    # Menulis stderr (bahkan jika 2>$null) akan melempar NativeCommandError yang menghentikan skrip. Pemanggilan gh
    # Semua dijalankan di lokal Continue, keberhasilan hanya tergantung $LASTEXITCODE.
    $ErrorActionPreference = 'Continue'
    gh release view "v$Version" --json isPrerelease | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-Error "Tidak ditemukan Release v$Version, pastikan rilis telah dibuat sesuai proses prarilis"
        exit 1
    }
    $release = gh release view "v$Version" --json isPrerelease | ConvertFrom-Json
    if ($release.isPrerelease -ne $true) {
        Write-Error "v$Version bukan versi prarilis (isPrerelease=false), tidak perlu diubah menjadi rilis; untuk menimpa isi rilis, gunakan gh release edit secara langsung"
        exit 1
    }

    # Baca kembali konten saat ini, gunakan skrip bersama untuk menyisipkan 'Pembaruan Ini' dan logo unduhan (idempoten, simpan
    # What's Changed / Full Changelog yang di-generate otomatis oleh GitHub).
    # PS 5.1 > redirect menulis UTF-16LE (BOM 0xff 0xfe), Python membaca sebagai UTF-8
    # Akan crash; terima ke variabel lalu WriteAllText dengan UTF-8 tanpa BOM.
    $body = gh release view "v$Version" --json body -q .body
    if ($LASTEXITCODE -ne 0) {
        Write-Error "Gagal membaca isi Release (exit $LASTEXITCODE)"
        exit 1
    }
    [IO.File]::WriteAllText($bodyFile, ($body -join "`n"), (New-Object System.Text.UTF8Encoding($false)))
    # PowerShell 5.1 tidak mendukung < input redirect, pipe ke Chinese terpengaruh oleh $OutputEncoding
    # (default ASCII) dampaknya: ganti agar Python langsung membaca/tulis file UTF-8, skrip hanya lewatkan path.
    # Di Windows adalah python (bukan python3, lihat PATH).
    python (Join-Path $repoRoot 'tool/build_release_notes.py') $Version `
        --summary-file $notesFile --body-file $bodyFile --output-file $finalNotesFile
    if ($LASTEXITCODE -ne 0) {
        Write-Error "Gagal membuat isi Release (exit $LASTEXITCODE)"
        exit 1
    }

    Write-Host "Rilis resmi v$Version: hapus tanda prerelease, tandai sebagai latest, tulis kembali ke body…"
    gh release edit "v$Version" `
        --title "ApexDrama v$Version" `
        --prerelease=false `
        --latest `
        --notes-file $finalNotesFile

    if ($LASTEXITCODE -ne 0) {
        Write-Error "gh release edit gagal (exit $LASTEXITCODE)"
        exit 1
    }
    Write-Host "v$Version telah resmi dirilis. Pengguna pra-rilis tidak terdampak (versi ini sudah terbaru), pengguna stabil akan menerima notifikasi pembaruan."
} finally {
    Pop-Location
    Remove-Item $notesFile, $bodyFile, $finalNotesFile -ErrorAction SilentlyContinue
}
