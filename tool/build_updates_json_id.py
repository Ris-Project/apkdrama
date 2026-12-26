#!/usr/bin/env python3
"""Membangun ulang updates.json dengan catatan rilis Bahasa Indonesia.

- Menambahkan entri 1.10.4 (rilis stabil berikutnya).
- Menerjemahkan seluruh catatan versi lama ke Bahasa Indonesia
  (versi lama diringkas secara setia; versi terbaru diterjemahkan penuh).
- Urutan kunci: versi terbaru dulu (mengikuti gaya file aslinya).
"""
import json
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent

NOTES = {
    "1.10.4": {
        "date": "2026-12-26",
        "notes": """## Pembaruan Ini

- **Watermark RiswanTSM kini selalu tampil**: sebelumnya watermark di kanan bawah video hanya muncul saat transisi geser di desktop; kini tampil terus-menerus di semua mode — potret, layar penuh, TV, dan desktop
- **Dialog pembaruan penuh Bahasa Indonesia**: sumber pemeriksaan pembaruan diarahkan ke repo Ris-Project/apkdrama sehingga catatan rilis tidak lagi berbahasa Mandarin/Inggris; judul otomatis seperti "What's Changed" diterjemahkan menjadi "Apa yang Berubah"
- **Catatan rilis di dalam aplikasi lebih bersih**: tautan, gambar, dan badge unduhan tetap dibuang agar catatan mudah dibaca
- **Instalasi menimpa (overwrite)**: favorit dan riwayat tontonan tidak terpengaruh""",
    },
    "1.10.3": {
        "date": "2026-12-24",
        "notes": """## Pembaruan Ini

- **Kanal pembaruan lebih nyaman**: pembukaan pertama memandu memilih kanal "Pra-rilis / Stabil"; setelah itu bisa diganti kapan saja di "Pengaturan → Kanal Pembaruan". Pengguna yang belum pernah memilih manual mengikuti pra-rilis sejak versi ini agar lebih cepat menerima fitur dan perbaikan; yang sudah memilih stabil tidak terpengaruh
- **Mode tampilan lebih mudah diganti**: "Ikuti Sistem + Mode Malam" digabung menjadi tiga pilihan "Ikuti Sistem / Terang / Gelap"; saat mengikuti sistem tetap bisa langsung pindah terang atau gelap
- **Sebagian TV box memutar HD lebih stabil**: di perangkat Amlogic / HiSilicon episode 1080p HEVC bisa jatuh ke soft-decode sehingga CPU melonak dan tersendat; TV box yang masuk daftar otomatis mengaktifkan "Output Video Kompatibel", bisa juga diatur manual di "Pengaturan → Pengaturan Pemutaran"
- **Ganti episode di Android tidak lagi turun ke soft-decode**: auto-next dan peralihan manual memakai hard-decode, pemanasan awal mencakup episode terenkripsi, layar hitam saat ganti episode lebih pendek
- **Ada pintu masuk di layar utama TV**: launcher Android TV / box kini menampilkan ikon aplikasi dan banner; ponsel dan tablet tetap memakai satu paket instalasi yang sama
- **Instalasi menimpa (overwrite)**: favorit dan riwayat tontonan tidak terpengaruh""",
    },
    "1.10.2": {
        "date": "2026-12-22",
        "notes": """## Pembaruan Ini

- **Bilah kontrol pemutar lebih patuh** @jsjllymxbl: di Windows bilah kontrol tidak lagi menempel setelah maksimalkan jendela layar sentuh; menahan kontrol atau menyeret progres tidak memicu sembunyi otomatis, hitungan lanjut setelah dilepas; sentuh sekali memanggil kontrol, sentuh dua kali putar/jeda, klik mouse tetap langsung berpindah; badge buka kunci ikut sembunyi otomatis
- **Menyeret bilah progres tidak lagi crash**: saat menyeret hanya pratinjau posisi, lompat sekali saat dilepas; tarik cepat bolak-balik tidak lagi merobohkan pemutar
- **macOS ganti episode di latar belakang tidak lagi macet** @Fs2qFtoS: jendela tertutup atau pindah latar belakang lalu kembali dan ganti episode, tidak lagi berhenti diam
- **Pencarian TV memakai keyboard lengkap di aplikasi**: papan huruf di kiri, kandidat dan hasil di kanan, klik kandidat langsung mencari; input metode sistem kini juga bisa terpanggil
- **Paket pembaruan sesuai platform**: iOS menerima IPA plus opsi "Pasang via SideStore", Windows diprioritaskan installer, Android memilih paket menurut model perangkat
- **Pengambilan alamat pemutaran memakai tanda tangan bawaan**: tidak lagi bergantung layanan penandatanganan jarak jauh; di pra-rilis mohon fokus uji mulai putar
- **Instalasi menimpa (overwrite)**: favorit dan riwayat tontonan tidak terpengaruh""",
    },
    "1.10.1": {
        "date": "2026-12-19",
        "notes": """## Pembaruan Ini

- **Bilah samping desktop berui kaca cair**: bilah samping mendapat tekstur kaca buram; papan peringkat dan pembaruan terbaru naik menjadi pintu masuk utama
- **Halaman detail mengikuti tema terang/gelap global**: di mode terang halaman detail tidak lagi seluruhnya gelap; petunjuk di bawah bilah samping dihapus
- **Pemutaran Windows lebih hemat daya**: mengaktifkan render perangkat keras D3D11; bila hard-decode tak tersedia otomatis kembali ke soft-decode
- **Perbaikan penandatanganan pengambilan alamat**: versi perbaikan komponen pemutar dipasang, mulai putar lebih stabil
- **Instalasi menimpa (overwrite)**: favorit dan riwayat tontonan tidak terpengaruh""",
    },
    "1.10.0": {
        "date": "2026-12-18",
        "notes": """## Pembaruan Ini

- **Rotasi layar pemutar desktop**: Windows / macOS klik sekali memutar gambar 90° searah jarum jam, cocok untuk monitor berdiri menonton drama potret
- **Kecepatan lebih tinggi** @cqc0101: pilihan kecepatan 4x, 5x, dan 6x; suara tetap normal di kecepatan tinggi di Windows
- **Verifikasi unduhan pembaruan**: paket diverifikasi integritasnya sebelum dipasang; paket rusak tidak akan terpasang
- **Pesan galat otomatis terhapus** @Fs2qFtoS: setelah jaringan pulih dan pemutaran normal, selubung galat yang tersisa hilang sendiri
- **Perbaikan panas berlebih di iOS**: beralih ke render tekstur perangkat keras, pemutaran lebih sejuk
- **Layanan penandatanganan pulih otomatis**: kegagalan singkat hanya memicu circuit breaker sebentar lalu terdeteksi ulang; sesi tidak lagi mati total
- **Instalasi menimpa (overwrite)**: favorit dan riwayat tontonan tidak terpengaruh""",
    },
    "1.9.2": {
        "date": "2026-12-15",
        "notes": """## Pembaruan Ini

- **Pemutaran lanjut otomatis**: saat tersendat 20 detik atau gagal mulai, otomatis ganti alamat cadangan dan ambil ulang alamat, masing-masing sekali
- **Panel filter kategori**: dimuat berdasarkan skenario genre, "Konten sementara tidak tersedia" tidak muncul lagi
- **Pesan hasil filter kosong**: memberi tahu jujur bila tidak ada isi, tidak lagi salah lapor galat jaringan
- **Pilihan tunggal per grup filter**: setiap grup di kiri pilihan tunggal; bilah filter desktop menjadi dropdown kompak
- **Mengingat genre terakhir**: halaman kategori berikutnya tetap berada di skenario terakhir
- **Menunggu episode terbuka di halaman detail**: saat daftar episode belum selesai dimuat, tekan putar akan menunggu, tidak lagi salah lapor "belum tayang"
- **Penghitung waktu habis unduhan**: di-reset per blok data; unduhan lambat tidak lagi dipotong di 30 detik
- **Pembukaan pertama macOS**: paket berisi "Buka-Perdana.command" (buka-perdana.command); klik dua kali untuk menghapus penanda karantina lalu membuka
- **Dialog pembaruan**: markdown mentah seperti badge unduhan dan tautan dibuang, hanya menyisakan catatan
- **Penandatanganan pengambilan alamat**: kembali mengikuti paket bawaan; di pra-rilis mohon fokus uji mulai putar
- **Instalasi menimpa (overwrite)**: favorit dan riwayat tontonan tidak terpengaruh""",
    },
    "1.9.1": {
        "date": "2026-12-10",
        "notes": """## Perbaikan: video macOS / iOS layar hitam

- v1.9.0 keliru memaketkan plugin video sebagai implementasi kosong sehingga layar seluruhnya hitam; versi ini memulihkannya, pemutaran dan danmaku normal
- Menambahkan verifikasi paket rilis agar masalah sejenis tidak kembali masuk ke rilis resmi""",
    },
    "1.9.0": {
        "date": "2026-12-09",
        "notes": """## Pembaruan Ini

- **Dukungan resmi Linux**: pemutaran nyata sudah didukung
- Pemutar lebih halus: kembali dari layar penuh lebih mulus, bilah pilih episode potret, spasi mengalihkan sekali, coba ulang bila gagal ambil alamat
- Desktop: macOS mendapat jendela selalu di atas dan pemutaran jendela kecil
- Kanal pembaruan ganda Stabil / Pra-rilis""",
    },
    "1.8.2": {
        "date": "2026-12-07",
        "notes": """## Pembaruan Ini

**Perbaikan desktop**
- Menghapus bingkai merah fokus TV yang keliru tampil di desktop: semula untuk remote TV, kini dikendalikan sakelar "Mode Remote TV"
- TV / box mengaktifkannya otomatis saat pertama jalan; ponsel dan komputer mati secara bawaan
- Sakelernya ada di "Pengaturan → Tampilan & Umum" maupun "Pengaturan Pemutaran" di halaman pemutar

**Perbaikan tahan untuk kecepatan sementara**
- Saat menahan untuk kecepatan sementara, indikator waktu di atas kini bergerak mengikuti pemutaran nyata, tidak lagi diam di titik awal
- Saat fokus berada di bilah volume, menahan tetap masuk kecepatan sementara dan tidak lagi memompa volume penuh

**Catatan**
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh
- Adaptasi TV mengandalkan deteksi perangkat; sebagian model bisa mengaktifkan manual di Pengaturan
- Paket iOS masih tanpa tanda tangan; pembukaan pertama mengikuti petunjuk di paket""",
    },
    "1.8.1": {
        "date": "2026-12-06",
        "notes": """## Pembaruan Ini

**Unduh episode, tetap bisa ditonton luring**
- Halaman detail: tekan lama satu episode untuk mengunduh, atau centang banyak episode sekaligus; halaman pemutar juga punya pintu masuk unduh (ponsel di "Pengaturan Pemutaran", komputer di bilah atas)
- Setelah selesai, tetap bisa ditonton tanpa jaringan
- Halaman unduhan dikelompokkan per drama dengan progres waktu nyata; bisa diputar luring atau dihapus
- Komputer bisa mengatur folder unduhan di "Pengaturan → Penyimpanan & Cache"
- Sebagian format khusus belum mendukung unduhan dan akan diberi tahu dengan jelas

**Dukungan remote TV** @Xiao4
- Android TV bisa dioperasikan penuh dengan remote: item yang dituju disorot
- Tombol arah untuk halaman dan pilih episode, tombol kembali keluar bertahap
- Perbaikan suara ganda, episode awal terputar dua kali, sisa suara saat ganti drama cepat

**Maraton lebih cepat, menonton lebih stabil** @Baiqibushitouxiang
- Ponsel menyiapkan episode berikutnya lebih awal sehingga peralihan maraton lebih cepat
- Perbaikan suara pratinjau bertumpuk saat berpindah halaman cepat

**Perbaikan kecil desktop**
- Tahan tombol arah → kecepatan sementara, lepas untuk kembali; klik tetap melompat 5 detik

**Kursor tidak lagi mengganggu di layar penuh** @Baiqibushitouxiang
- Saat layar penuh, kursor ikut tersembunyi bersama bilah kontrol dan muncul lagi saat mouse digerakkan

**Catatan**
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh
- Adaptasi TV sudah diuji pada sebagian model; kendala lain silakan kirim lewat "Masukan"
- Paket iOS masih tanpa tanda tangan; pembukaan pertama mengikuti petunjuk di paket""",
    },
    "1.8.0": {
        "date": "2026-12-05",
        "notes": """## Pembaruan Ini

**Lempar (cast) ke TV**
- Halaman pemutar punya pintu masuk cast; dapat melempar ke TV / box DLNA di jaringan lokal
- Saat cast bisa menyeret progres, ganti episode, jeda/lanjut, ganti perangkat; selesai otomatis lanjut dan progres tersimpan ke riwayat
- Saat cast diakhiri, episode dan progres di TV otomatis disambung kembali ke pemutaran lokal
- Episode terproteksi pun bisa: ponsel / komputer meneruskan ke TV sebagai video biasa
- iOS eksperimental: aktifkan di "Pengaturan → Cast ke TV" lalu isi IP TV manual

**Menonton lebih nyaman**
- Halaman detail: nomor episode bisa langsung ditekan untuk masuk pemutar
- Untuk drama multi-musim, area pilih episode memberi tahu cara ganti musim

**Pencarian mengenali musim**
- Sampul hasil pencarian menampilkan badge "Musim N"; penulisan "Musim 2", "Season 2", "S2" dikenali
- Badge jumlah episode di kiri bawah digabung menjadi "Total X musim, N episode"
- Drama berlabel musim di "Kira-kira kamu suka" juga diberi label benar

**Perbaikan lain**
- Perbaikan posisi lompatan sesekali hilang saat ganti kualitas atau sambung kembali cast
- Perbaikan pencarian perangkat TV gagal saat aplikasi proxy aktif

**Catatan**
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh
- Cast pertama di Windows memunculkan izin firewall sistem; pilih izinkan
- Paket iOS masih tanpa tanda tangan; pembukaan pertama mengikuti petunjuk di paket""",
    },
    "1.7.5": {
        "date": "2026-12-04",
        "notes": """## Pembaruan Ini

**Desktop naik kelas**
- Layar lebar: halaman detail jadi dua kolom (info kiri, pilih episode kanan); layar sangat lebar dibatasi lebarnya; musim banyak otomatis menjadi grid yang bisa dibentangkan
- Pusat pengaturan menjadi dua kolom: menu kategori kiri, panel kanan
- Pencarian dan kategori adaptif layar lebar: filter kiri, konten kanan, breakpoint 840px

**Privasi dan masukan**
- Baru "Pengaturan → Privasi": bisa mematikan telemetri anonim dan mengelola opsi privasi
- Pintu masuk masukan (feedback) baru

**Perbaikan sampul**
- Windows tanpa ekstensi HEIF kini memakai dekoder bawaan paket untuk menampilkan sampul HEIC

**Lainnya**
- Alur pengambilan alamat pemutaran dioptimalkan, jumlah permintaan turun sekitar 70%, lebih cepat

**Catatan**
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh
- Paket iOS masih tanpa tanda tangan; pembukaan pertama mengikuti petunjuk di paket""",
    },
    "1.7.4": {
        "date": "2026-12-03",
        "notes": """## Pembaruan Ini

**Pemutaran lebih stabil**
- Perbaikan "memuat sebentar lalu muncul konten gagal diambil": semula konfigurasi belum terbaca saat komponen pemutar diinisialisasi sehingga alamat tak terambil; kini konfigurasi dibaca dulu
- Konfigurasi pengambilan alamat bawaan dibawa dalam paket; walau konfigurasi jaringan gagal diambil, alamat tetap bisa diambil
- Saat layanan pengambilan alamat mati sesaat, otomatis memakai konfigurasi bawaan
- Baru "Pengaturan → Penyimpanan & Cache": lihat jalur pemutaran dan status pengambilan alamat, segarkan konfigurasi runtime, bersihkan cache sampul beserta ukurannya

**Pencarian dan pengalaman pemutaran**
- Halaman pencarian menyimpan riwayat pencarian lokal
- Kecepatan baru: 2.5x dan 3x

**Desktop**
- Aliran rekomendasi mendukung roda mouse dan tombol arah untuk ganti halaman penuh

**Catatan**
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh
- Paket iOS masih tanpa tanda tangan; pembukaan pertama mengikuti petunjuk di paket""",
    },
    "1.7.3": {
        "date": "2026-12-02",
        "notes": """## Perbaikan: buka drama muncul "gagal mengambil alamat pemutaran"

- Beberapa waktu ini pemutaran naik-turun: drama yang tadi bisa diputar, sebentar lagi alamatnya tidak terambil
- Versi ini mengubah cara pengambilan alamat, pulih dan stabil, tidak lagi bergantung pada keberuntungan

**Jalur pemutaran bisa diatur jarak jauh**
- Jalur pengambilan alamat kini bisa diganti tanpa menunggu versi baru: aplikasi membaca konfigurasi runtime dari repositori
- Bila jalur utama dimatikan sementara server, cukup ubah satu baris konfigurasi untuk memindahkan pengguna ke jalur lain
- Bila konfigurasi tidak terbaca, otomatis memakai urutan cadangan bawaan

**Catatan**
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh
- Paket iOS masih tanpa tanda tangan; pembukaan pertama mengikuti petunjuk di paket""",
    },
    "1.7.2": {
        "date": "2026-12-02",
        "notes": """## Pembaruan Ini

**Halaman papan peringkat dibuat ulang dua tingkat**
- Tab dimensi di atas, lalu pilih papan spesifik di menu tingkat kedua; berpindah tidak lagi menghilangkan status
- Adaptasi papan aktor: daftar per aktor, masuk untuk melihat karyanya
- Saat memuat tampil kerangka, bukan halaman kosong

**Pengambilan alamat pemutaran dikendalikan jarak jauh**
- Ganti jalur pemutaran tidak perlu menunggu rilis: aplikasi membaca konfigurasi runtime dari repositori
- Bawaan jalur utama; jalur dimatikan sementara server cukup diganti lewat konfigurasi
- Bila konfigurasi gagal, otomatis memakai urutan cadangan bawaan

**Catatan**
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh
- Paket iOS masih tanpa tanda tangan; pembukaan pertama mengikuti petunjuk di paket""",
    },
    "1.7.1": {
        "date": "2026-12-02",
        "notes": """## Perbaikan: iOS tidak bisa memutar episode

- Komponen pemutar bawaan paket iOS v1.7.0 tidak ikut diperbarui saat antarmuka server berubah, sehingga semua pengambilan alamat menghasilkan respons kosong; semua episode muncul "Konten sementara gagal diambil"
- Penelusuran, halaman detail normal; hanya pemutaran terdampak; Android dan Windows tidak terpengaruh
- Versi ini menyusun ulang komponen pemutar iOS agar sejajar dengan dua platform lain

**Catatan**
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh""",
    },
    "1.7.0": {
        "date": "2026-12-02",
        "notes": """## Fitur Baru

### macOS versi desktop, minimal macOS 13.0
- Pemutaran, pilih episode, danmaku, favorit, riwayat, dan sinkronisasi awan sama seperti versi Windows

### Rekomendasi tidak lagi seragam
- Tab menonton mengingat posisi terakhir; berikutnya lanjut dari drama berikutnya; tanpa catatan, bergilir per tanggal
- "Rekomendasi terkait" di halaman detail bergilir per tema, tema sama diprioritaskan; drama animasi dan film tidak lagi direkomendasikan drama nyata

### Pemutaran lebih tahan gangguan
- Drama yang seluruh kualitasnya gagal dibuka tidak lagi dihukum permanen: coba ambil ulang alamat di tempat
- Pengaturan pemutaran terkumpul di "Pengaturan → Akun & Keamanan → Pengaturan Pemutaran"
- Baru ekspor log diagnostik dari halaman pengaturan untuk membantu mendiagnosis masalah langka

### Sinkronisasi awan lebih aman
- Dua perangkat menyinkron bersamaan divalidasi lewat ETag agar penulisan lebih baru tidak menimpa yang lebih tua secara senyap

## Perbaikan
- Pratinjau di tab menonton kini senyap setelah masuk halaman pemutar; pulih setelah keluar
- Panel "Pilih Episode" tidak lagi menumpuk saat ditekan berulang
- Sebagian nilai dan panah di halaman pengaturan tidak lagi terdorong ke tengah kartu
- Ikon desktop iOS kembali memakai logo aplikasi

**Catatan**
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh
- Paket macOS belum ditandatangani; pembukaan pertama mengikuti petunjuk di paket""",
    },
    "1.6.1": {
        "date": "2026-11-30",
        "notes": """## Perbaikan

**Versi komputer tak terbuka, langsung keluar saat dimulai**
- Semula versi komputer bergantung pada runtime VC++ sistem: mesin bersih menampilkan "MSVCP140.dll tidak ditemukan", sistem dengan runtime lama (sebagian Win11) langsung keluar saat start
- Kini paket rilis membawa runtime versi yang cocok; Windows 10 / 11 langsung jalan tanpa instalasi tambahan
- Versi portabel dan installer keduanya sudah diperbaiki; cukup instal menimpa

## Pembaruan Ini

**Peralihan episode desktop lebih mulus** @Baiqibushitouxiang
- Ganti episode menunggu gambar episode berikutnya benar-benar siap, tidak lagi ada jeda hitam
- Desktop bisa mengunci bilah kontrol; gerakan mouse tidak lagi memunculkan kontrol; setelah terkunci, klik gambar memunculkan badge buka kunci
- "Pracache episode berikutnya" bisa dimatikan untuk menghemat kuota

**Ganti musim maraton dan riwayat tontonan** @Baiqibushitouxiang
- Episode terakhir musim selesai dan auto-next aktif → lanjut ke episode 1 musim berikutnya; bila musim berikutnya belum tayang atau "Berhenti setelah episode ini" aktif, berhenti di musim saat ini
- Membuka halaman detail langsung melompat ke musim/episode terakhir yang benar-benar ditonton
- Progres tontonan hanya bertambah: placeholder saat mulai tidak menimpa posisi yang sudah ditonton

**Pemutaran lanskap**
- Layar penuh lanskap ponsel mendukung geser atas/bawah untuk ganti episode; kontrol tetap tersembunyi setelah ganti
- Lapisan lanskap tidak lagi memenuhi layar; tinggi kotak opsi tetap sehingga tidak melompat

**Halaman Tentang**
- Ikon aplikasi diganti versi latar transparan; mode gelap tidak lagi berlatar kotak
- Pintu masuk "Situs resmi aplikasi" baru

**Catatan**
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh
- Versi 1.6.0 desktop gagal start bukan karena mesin Anda, melainkan paket kekurangan runtime; versi ini memperbaikinya""",
    },
    "1.6.0": {
        "date": "2026-11-30",
        "notes": """## Pembaruan Ini

**Maraton otomatis lebih nyambung** @tinkerbellqwq
- Saat episode selesai dan lanjut otomatis, bilah judul dan progres tidak lagi berkedip
- Desktop ganti episode langsung menampilkan gambar episode berikutnya; jaringan lambat memakai frame terakhir episode sebelumnya
- Desktop mengambil alamat episode berikutnya lebih awal, peralihan lebih cepat
- Bila episode berikutnya lama tak merespons, kontrol dikembalikan, tidak lagi terpaku di gambar episode lama

**Jendela desktop selalu di atas** @ELDment
- Bilah judul mendapat pin; sekali tekan jendela mengapung di atas program lain
- Setelah Win+D, jendela ini tetap terlihat; status pin bertahan setelah keluar layar penuh

**Jendela kecil lebih mudah digeser** @tinkerbellqwq
- Bagian atas jendela kecil bisa digeser, tetap bisa dipindah saat jeda atau tombol menutupi tengah
- Setelah keluar layar penuh, jendela kembali bisa digeser dan diubah ukurannya

**Catatan**
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh
- Paket iOS masih paket uji tanpa tanda tangan; pengguna Android / Windows abaikan""",
    },
    "1.5.9": {
        "date": "2026-11-27",
        "notes": """## Pembaruan Ini

**Sampul termuat lebih cepat**
- Sampul yang pernah dilihat disimpan di perangkat; dibuka lagi dalam sepekan langsung dari lokal
- Jaringan buruk atau luring: sampul yang sudah pernah dimuat tetap tampil
- Sampul versi baru otomatis menggantikan yang lama tanpa berkedip

**Catatan**
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh
- Paket iOS masih paket uji tanpa tanda tangan; pengguna Android / Windows abaikan""",
    },
    "1.5.8": {
        "date": "2026-11-26",
        "notes": """## Baru: Pematian waktu
- Menonton sebelum tidur bisa memasang hitung mundur; waktu habis otomatis berhenti dan keluar dari halaman pemutar; bisa juga memilih "berhenti setelah episode ini selesai"

## Baru: Jendela mengambang Windows
- Desktop bisa mengecilkan pemutar menjadi jendela kecil di sudut; di dalamnya tetap bisa jeda, seret progres, ganti episode

## Gestur pemutar lebih nyaman
- Potret: sentuh gambar langsung putar/jeda
- Lanskap layar penuh: sentuh memanggil/menyembunyikan kontrol, sentuh dua kali putar/jeda
- Lanskap layar penuh punya tombol "Kunci": setelah terkunci sentuhan dan geseran tak berefek, tinggal ikon kunci untuk membuka

## Perbaikan
- Ikon putar di tengah layar saat jeda kadang tak muncul atau lambat hilang; kini langsung mengikuti status pemutaran

**Catatan**
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh
- Paket iOS masih paket uji tanpa tanda tangan; pengguna Android / Windows abaikan""",
    },
    "1.5.7": {
        "date": "2026-11-25",
        "notes": """## Perbaikan: pengambilan alamat pemutaran gagal
- Sebagian drama tidak bisa mengambil alamat; versi ini memperbaiki masalahnya dan memperbarui komponen pemutar

## Perbaikan lain (sejak versi sebelumnya)
- Perbaikan crash langsung saat buka aplikasi di Android 8.0–10 32-bit (termasuk sebagian TV/box Android 9); paket `armeabi-v7a` v1.5.6 terdampak, versi ini diperbaiki
- Saat platform mengirim encoding yang tak bisa didekode, tidak lagi layar hitam senyap: otomatis memilih kualitas yang bisa diputar
- Cache resolusi dan logika ganti episode dioptimalkan; mulai putar lebih cepat

**Catatan**
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh
- Komponen pemutar Android dan Windows diperbarui; paket iOS masih uji tanpa tanda tangan dan versi ini tidak berisi perbaikan iOS""",
    },
    "1.5.6": {
        "date": "2026-11-24",
        "notes": """## Perbaikan: pengambilan alamat pemutaran gagal lagi
- Sebagian drama tetap tidak bisa mengambil alamat; versi ini memperbaikinya
- Menyimpan dan memindahkan jalur cadangan pengambilan alamat: jalur utama mati otomatis pindah ke antarmuka cadangan
- Sebagian episode kualitas rendah mungkin tak bisa didekode; ganti ke 1080p untuk memutar

**Catatan**
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh
- Komponen pemutar Android dan Windows diperbarui; paket iOS masih uji tanpa tanda tangan""",
    },
    "1.5.5": {
        "date": "2026-11-24",
        "notes": """## Perbaikan: buka drama "tidak bisa diputar"
- Sebagian drama tidak bisa mengambil alamat; versi ini memperbaiki masalahnya dan memperbarui komponen pemutar
- Log resolusi kini mencetak encoding tiap kualitas untuk memudahkan diagnosis
- Sebagian episode yang semula gagal didekode kini bisa diputar normal

**Catatan**
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh
- Pembaruan mencakup komponen pemutar Android dan Windows; paket iOS masih uji tanpa tanda tangan""",
    },
    "1.5.4": {
        "date": "2026-11-22",
        "notes": """## Pembaruan Ini

**Pengalaman pencarian**
- Hasil pencarian dipisah "Cocok" dan "Kira-kira kamu suka" agar drama yang tepat tidak terdorong rekomendasi
- Menyaring entri non-drama (posting/UGC) yang memunculkan "konten tidak ada"
- Kartu drama multi-musim langsung menandai "Total N musim"

**Perbaikan rekomendasi halaman detail**
- Rekomendasi drama animasi/film kini sejenis (lebih banyak drama animasi / film), bukan drama nyata
- Judul area rekomendasi sama dengan resmi; area rekomendasi kosong tidak lagi tampil

**Kecepatan muat**
- Data halaman detail diberi cache 10 menit; buka kedua kali langsung tampil
- Detail, musim, dan rekomendasi diminta paralel; tunggu pertama lebih singkat

**Catatan**
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh
- Paket iOS masih paket uji tanpa tanda tangan; pengguna Android / Windows abaikan""",
    },
    "1.5.3": {
        "date": "2026-11-20",
        "notes": """## Perbaikan: buka drama "tidak bisa diputar"
- Sebagian drama tidak bisa mengambil alamat; versi ini memperbaiki masalahnya
- Kegagalan pengambilan alamat kini punya jalur cadangan otomatis

## Perbaikan: ada suara, tak ada gambar
- Saat hard-decode gagal dimulai, otomatis pindah ke soft-decode render sambil menyimpan progres dan status pemutaran
- Perangkat normal tetap memakai hard-decode

## Catatan
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh
- Komponen pemutar iOS versi ini tidak diperbarui; pengguna Android / Windows abaikan""",
    },
    "1.5.2": {
        "date": "2026-11-19",
        "notes": """## Optimasi pengambilan alamat pemutaran
- Cara pengambilan alamat dioptimalkan, mengurangi kasus "tidak bisa mengambil alamat pemutaran"
- Parameter kata kunci asosiasi pencarian disamakan dengan klien

## Catatan
- Paket iOS tanpa tanda tangan ikut disertakan, **belum diuji**; pengguna Android / Windows abaikan""",
    },
    "1.5.1": {
        "date": "2026-11-18",
        "notes": """## Perbaikan: Android sesekali ganti episode "ada suara, tak ada gambar"
- Pramuat episode tetangga tidak lagi membuat pemutar kedua; hanya cache hasil resolusi agar dua jalur mediacodec_embed tidak berebut output video
- Ganti episode tetap memakai alamat praresolusi, mulai putar lebih cepat

## Perbaikan: danmaku tersendat
- Koreksi posisi danmaku kini menyusul mulus dalam 300ms, tidak lagi melompat tiap 0,5 detik
- Lompatan besar seperti menyeret progres tetap langsung sejajar

## Optimasi unduhan pembaruan di jaringan lokal
- Saat cek pembaruan gagal, otomatis membaca updates.json dari cermin (xget / jsDelivr)
- Unduhan menyambung xget; setelah start menguji kecepatan tiga cermin di latar belakang
- Urutan unduhan bawaan: gh-proxy → xget → ghfast → tautan resmi

## Catatan Pembaruan
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh""",
    },
    "1.5.0": {
        "date": "2026-11-18",
        "notes": """## Fitur baru: aliran rekomendasi menonton
- Tab "Menonton" baru di bawah: rekomendasi drama pendek layar penuh, geser atas-bawah, otomatis memutar saat masuk
- Geser atas untuk drama berikutnya; drama berikutnya dipramuat agar peralihan cepat
- Sampai ujung daftar otomatis memuat rekomendasi berikutnya
- "Tonton Semua" masuk halaman pemutar memilih episode; sentuh gambar untuk jeda/lanjut
- Tab "Papan Peringkat" lama menjadi sub-halaman dari trofi kanan atas Beranda atau "Saya → Papan Peringkat"

## Halaman pemutar didesain ulang
- Potret ponsel: panel "episode berikutnya" dan tombol prev/play/next dihilangkan agar gambar bersih
- Geser atas-bawah ganti episode mengikuti jari, mendukung pramuat episode tetangga; geser kiri-kanan tetap mengatur progres
- Kanan menyimpan operasi umum: pilih episode, kecepatan, danmaku, favorit; kualitas, pengaturan danmaku, auto-next, volume masuk panel "Pengaturan"
- Tahan lama tengah layar membuka pengaturan; tahan kiri/kanan tetap 2x sementara
- Saat jeda, ikon putar semi-transparan di tengah; sentuh sekali untuk lanjut
- Layout layar penuh dan desktop tidak berubah

## Halaman detail
- Pilih episode bawaan menampilkan 20 episode pertama; "Bentangkan semua" untuk sisanya
- Bisa langsung "Putar Sekarang" untuk masuk pemutar memilih episode

## Perbaikan
- Perbaikan salah lapor "drama belum tayang" saat menekan "Tonton Semua" pada drama dengan 0 episode
- Perbaikan cadangan sampul dan status muat pada aliran menonton

## Catatan Pembaruan
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh
- Desktop juga mendapat tab Menonton; operasi keyboard/mouse dan layar penuh jendela desktop tetap sama""",
    },
    "1.4.0": {
        "date": "2026-11-17",
        "notes": """## Perbaikan: drama pendek tidak bisa diputar
- Sudah memperbaiki masalah sebagian drama tidak bisa diputar

## Fitur baru: danmaku
- Halaman pemutar mendapat danmaku bergulir; tombol "Danmaku buka/tutup" di kanan mengendalikan dan statusnya diingat
- Danmaku dimuat per segmen posisi; setelah menyeret progres otomatis menyusul

## Catatan Pembaruan
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh""",
    },
    "1.3.0": {
        "date": "2026-11-16",
        "notes": """## Fitur baru: drama multi-musim bisa ganti musim
- Halaman detail: area pilih episode atas punya sakelar "Musim 1 / Musim 2 / Musim 3", daftar episode mengikuti
- Halaman pemutar: panel "Pilih Episode" atas juga bisa ganti musim; menekan musim lain hanya mengubah daftar, memilih episode baru mengubah pemutaran
- Musim yang belum tayang diberi tahu "Musim ini belum tayang", tidak masuk pemutar lalu galat
- Progres dan favorit tiap musim saling terpisah di "Sedang Ditonton" dan "Riwayat"

## Fitur baru: daftar episode lengkap
- Perbaikan halaman detail hanya menampilkan 20 episode: kini bawaan 100 episode, lebihnya bisa "Bentangkan semua N episode"

## Fitur baru: ingatan kecepatan & sinkronisasi awan
- Kecepatan kini pengaturan global: 1.5x di drama mana pun, ganti drama atau restart tetap 1.5x
- Sinkronisasi awan WebDAV menambah item pengaturan (kecepatan, nama panggilan)

## Fitur baru: pencarian berhalaman
- Bawah hasil pencarian ada "Muat lebih banyak"; ganti kata kunci otomatis reset

## Perbaikan: hasil pencarian tanpa sampul
- Semula kartu hasil hanya blok gradien; kini sampul tampil normal

## Perbaikan: episode tak bisa diputar
- Episode yang ditandai server tak bisa diputar kini dicetak abu dengan pesan "Episode ini sementara tidak bisa diputar"

## Perbaikan: gagal mengambil alamat pemutaran
- Gagal ambil alamat otomatis dicoba ulang (1 / 3 / 6 detik)
- Pesan kegagalan menjadi "Konten sementara gagal diambil, coba lagi nanti", bukan lagi "kuota perangkat anonim habis"

## Penyesuaian antarmuka
- Halaman "Saya" di desktop menjadi satu kolom di tengah
- Font Tionghoa disatukan; huruf Tionghoa, Latin, dan angka memakai satu set agar tebalnya nyambung

## Catatan Pembaruan
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh
- Pengguna sinkronisasi WebDAV disarankan memutakhirkan semua perangkat ke versi ini; versi lama saat sinkron bisa menimpa item pengaturan baru""",
    },
    "1.2.4": {
        "date": "2026-11-14",
        "notes": """## Perbaikan: halaman pemutar sesekali "ada suara, tak ada gambar"
- Ganti episode atau tekan coba ulang berkali bisa memicu beberapa resolusi alamat sekaligus; resolusi yang gagal lebih dulu menimpa status gambar yang sudah jalan
- Kini hanya hasil resolusi terakhir yang dipercayai; gambar yang sudah jalan tidak lagi diganti sampul karena galat
- Menekan coba ulang tidak lagi tanpa respons

## Penyesuaian antarmuka
- Halaman pribadi
- Karusel atas Beranda: disembunyikan di desktop, ponsel tetap sama

## Catatan Pembaruan
- Mendukung instalasi menimpa; favorit dan riwayat tontonan tidak terpengaruh""",
    },
    "1.2.3": {
        "date": "2026-11-12",
        "notes": """## Perbaikan: semua drama tidak bisa diputar
- Inti pemutar diperbarui; memperbaiki sejak 10 November tekan putar tanpa reaksi dengan pesan "kuota perangkat anonim habis"
- Tekan putar pertama, ganti episode, ganti drama, dan lanjut setelah tutup aplikasi sudah diverifikasi normal

## Lainnya
- Status perangkat anomali otomatis diinisialisasi ulang, maksimal 2 kali""",
    },
    "1.2.2": {
        "date": "2026-11-10",
        "notes": """## Perbaikan: pembaruan dalam aplikasi gagal memanggil installer
- Android 8.0+ memerlukan izin "pasang aplikasi tak dikenal"; semula sistem membungkam installer sehingga setelah unduhan selesai tak ada reaksi
- Versi ini melengkapi deklarasi izin dan memeriksa izin saat unduhan selesai: belum diizinkan → lompat ke pengaturan sistem, setelah aktifkan kembali ke pembaruan untuk memasang

## Catatan Pembaruan
- Pengguna v1.1.2 / v1.2.0 ke versi ini masih perlu menghapus versi lama dulu (tanda tangan berbeda)
- Sejak v1.2.1 tanda tangan sudah tetap; versi berikutnya semua bisa menimpa langsung""",
    },
    "1.2.1": {
        "date": "2026-11-10",
        "notes": """## Penting: versi ini perlu dipasang ulang manual sekali

CI versi sebelumnya memakai tanda tangan debug sementara sehingga versi baru tidak bisa instal menimpa (sistem bilang "aplikasi tidak terpasang"). Sejak versi ini tanda tangan ditetapkan tetap dan semua versi berikutnya bisa menimpa langsung.

- Pengguna v1.1.2 / v1.2.0: hapus dulu versi lama, lalu pasang versi ini
- Bila pernah mengaktifkan sinkronisasi awan WebDAV, konfigurasi ulang lalu sinkron sekali untuk memulihkan favorit dan riwayat
- Pengguna baru langsung pasang, tanpa langkah tambahan

## Baru: kalender pembaruan terbaru
- "Pembaruan Terbaru" di Beranda masuk kalender lengkap drama baru per tanggal

## Perbaikan
- Android tidak bisa memperbarui dengan instal menimpa (tanda tangan berbeda)""",
    },
    "1.2.0": {
        "date": "2026-11-10",
        "notes": """## Fitur baru: sinkronisasi awan WebDAV
- Favorit dan riwayat tontonan (episode ke berapa, detik ke berapa) bisa disinkronkan ke WebDAV milik Anda sendiri
- Bawaan siap untuk Jianguoyun; kompatibel Nextcloud, Synology, Alist, dan WebDAV umum lain
- Tiga mode: sinkron manual, otomatis harian, otomatis setiap perubahan
- Banyak perangkat digabung menurut waktu menonton terbaru; batal favorit dan hapus riwayat ikut tersinkron
- Pintu masuk: Pengaturan → Sinkronisasi Awan WebDAV; halaman Sedang Ditonton kanan atas ada ikon awan (sinkron sekali tekan) dan ikon pengaturan
- Akun dan kata sandi aplikasi hanya di perangkat; di awan hanya satu watch-sync.json (judul drama, episode, progres)

## Perbaikan pengalaman
- Input akun otomatis memperbaiki simbol lebar penuh (mis. ＠) agar koneksi tidak gagal
- Kegagalan sinkron menampilkan penyebab dan balasan server untuk memudahkan diagnosis

> Akun gratis Jianguoyun dibatasi kuota unggah dan jumlah permintaan; sinkron sering sebaiknya pilih "otomatis harian".""",
    },
    "1.1.2": {
        "date": "2026-11-10",
        "notes": """## Pembaruan Ini

**Perbaikan bilah kontrol halaman pemutar ponsel**
- Perbaikan tombol kanan terpotong di potret ponsel
- Kecepatan, pilih episode, favorit dipindah ke kanan tengah gambar, mudah dijangkau satu tangan
- Baris kontrol bawah tetap: episode sebelumnya, putar/jeda, episode berikutnya, senyap, volume, kualitas, layar penuh
- Tombol bagikan disembunyikan di ponsel agar ruang horizontal tidak sempit

**Perbaikan interaksi ponsel**
- Sentuh gambar langsung putar/jeda
- Tahan lama gambar → 2x sementara, lepas kembali ke kecepatan pilihan Anda
- Petunjuk 2x tetap di atas tengah layar, tidak menutupi gambar
- Geser kiri-kanan tetap menyeret progres; geser atas-bawah ganti episode

**Desktop (Windows)**
- Layout dan operasi tidak berubah: bawah ada kecepatan, kualitas, pilih episode, layar penuh; kanan ada favorit dan bagikan
- Klik mouse, spasi, tombol panah, roda mouse ganti episode tidak terpengaruh
- Desktop tidak mengaktifkan tahan-lama 2x""",
    },
    "1.1.1": {
        "date": "2026-11-08",
        "notes": """## Perbaikan start Android
- Perbaikan layar hitam/putih saat start di Android v1.1.0 (memutakhirkan ke versi ini langsung pulih)

## Perbaikan peringkat papan
- Peringkat rekomendasi tidak lagi muncul 1,1,2,3
- Peringkat pra-pesannya tidak lagi seluruhnya 0

> Pengguna Android v1.1.0 perlu mengunduh APK versi ini manual dan instal menimpa sekali; setelah itu pembaruan dalam aplikasi normal.""",
    },
    "1.1.0": {
        "date": "2026-11-08",
        "notes": """## Platform baru: perdana Windows desktop
- Dukungan asli Windows 10/11 x64, satu kode yang sama dengan Android
- Jendela lebar: bilah navigasi kiri, grid poster banyak kolom, drama potret berjendela
- Keyboard/mouse: klik gambar putar/jeda, roda mouse ganti episode, spasi/panah/M senyap/F layar penuh, seret mouse gulir horizontal
- Tersedia paket portabel zip dan installer

## Pemutaran dan konten
- Drama multi-musim: pilih musim langsung memutar musim itu, episode dimuat penuh (semula drama ratusan episode hanya tampil 20), baris pilih musim bisa digulir""",
    },
}

# urutkan: versi terbaru dulu
def key(ver: str):
    return [int(x) for x in ver.split(".")]

data = {v: NOTES[v] for v in sorted(NOTES, key=key, reverse=True)}
out = ROOT / "updates.json"
out.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
print(f"OK: {out} — {len(data)} entri, semua Bahasa Indonesia")
