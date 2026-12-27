package com.apex.apexduanju

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.OverlayEffect
import androidx.media3.effect.StaticOverlaySettings
import androidx.media3.effect.TextureOverlay
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.ConcurrentHashMap

/**
 * Membakar (burn-in) DUA watermark ke video hasil unduhan, siap upload
 * TikTok (permintaan pengguna):
 * 1. Banner episode "Episode N © RiswanTSM" bergaya (mahkota di atas teks,
 *    garis sayap biru kiri-kanan, teks ber-glow biru neon, garis glow di
 *    bawah) di BAWAH-TENGAH frame (pusat banner ±88,5% dari tepi atas);
 * 2. Watermark TikTok (logo note TikTok + "TikTok" + "@RiswanTSM" putih) di
 *    POJOK KANAN-BAWAH (tepi kanan blok ±97% lebar, pusat ±94,3% tinggi) —
 *    sengaja di bawah kolom tombol TikTok (suka/komentar/bagikan) dan di
 *    atas caption paling bawah supaya keduanya tidak tertutup UI TikTok.
 * Posisi & format SAMA dengan overlay pemutar.
 *
 * Pemutar menampilkan watermark sebagai overlay Flutter — itu hanya lapisan
 * tampilan, TIDAK ikut tersimpan di file. Supaya video yang diunduh (yang
 * diekspor ke galeri) membawa watermark yang sama, file MP4 dirender ulang
 * sekali dengan overlay gambar teks memakai AndroidX Media3 Transformer:
 * - hard-accelerated (MediaCodec encode/decode), tanpa FFmpeg sehingga APK
 *   hanya bertambah beberapa MB, bukan 100+ MB;
 * - audio ikut diteruskan (transcode AAC standar);
 * - dua bitmap kecil (banner episode + blok TikTok), masing-masing
 *   dianchor ke posisinya — hemat memori dibanding bitmap satu frame penuh.
 *
 * PENTING — konvensi anchor Media3: `StaticOverlaySettings` memakai
 * Normalised Device Coordinates, rentang -1..1 dengan y=1 itu ATAS
 * (dokumentasi: "(1,1) top right corner", default (0,0) = tengah). Bug lama:
 * anchor dikirim (0.5, 0) dalam anggapan 0..1 — artinya 75% ke kanan, di
 * TENGAH vertikal frame, sehingga watermark melayang di tengah kanan
 * (keluhan pengguna: "tidak rapih, harusnya di atas"). Anchor yang benar
 * untuk tengah-atas: (0, 1) untuk background DAN overlay.
 *
 * Permintaan bakar yang datang saat masih ada export berjalan TIDAK lagi
 * ditolak (dulu langsung gagal sehingga video berikutnya kehilangan
 * watermark — keluhan pengguna): sekarang dimasukkan ke antrean FIFO dan
 * diproses bergantian, jadi SETIAP video unduhan pasti terbakar watermark
 * sebelum masuk galeri.
 *
 * Hasil ditulis ke file output baru; Dart yang mengelola penggantian file
 * asli / pembersihan sisa ketika proses gagal, sehingga file asli tidak
 * pernah hilang bila encoding bermasalah.
 */
@OptIn(UnstableApi::class)
object WatermarkBurner {
    private const val TAG = "ApexWatermarkBurner"

    /** Bitrate output: mengikuti bitrate input, dipatok di rentang aman. */
    private const val MIN_BITRATE_BPS = 2_000_000
    private const val MAX_BITRATE_BPS = 12_000_000
    private const val DEFAULT_BITRATE_BPS = 4_500_000

    /**
     * Pengawas macet: jumlah poll (interval 300 ms) tanpa kenaikan progres
     * sebelum job aktif dianggap macet dan dibatalkan. 400 × 300 ms = ±2
     * menit TANPA progres — encoder benar-benar hang, bukan render normal
     * (render 20-45 menit umumnya selesai 1-3 menit dengan progres jalan
     * terus). Dihitung per poll, bukan jam dinding, supaya proses yang
     * dibekukan Android di latar (cached app freezing) TIDAK salah dianggap
     * macet: saat beku poller tidak berjalan, hitungan tidak naik.
     */
    private const val STALL_POLLS = 400

    private class BurnJob(
        val transformer: Transformer,
        val output: File,
        val result: MethodChannel.Result,
        @Volatile var progress: Double = 0.0,
        @Volatile var finished: Boolean = false,
        /** Jumlah poll berturut-turut tanpa kenaikan progres. */
        @Volatile var stallPolls: Int = 0,
        /** Nilai progres pada poll terakhir (dasar deteksi kemajuan). */
        @Volatile var lastReportedProgress: Double = -1.0,
    )

    /** Permintaan bakar yang menunggu giliran di antrean. */
    private class BurnRequest(
        val context: Context,
        val jobId: String,
        val input: String,
        val output: String,
        val text: String,
        val result: MethodChannel.Result,
    )

    private val jobs = ConcurrentHashMap<String, BurnJob>()

    /** Antrean FIFO permintaan bakar; diisi bila ada export sedang berjalan. */
    private val queue = ArrayDeque<BurnRequest>()

    /** jobId export yang sedang berjalan; null = tidak ada. */
    @Volatile
    private var activeJobId: String? = null

    private val handler = Handler(Looper.getMainLooper())

    /**
     * Mulai membakar watermark: [input] dirender ulang menjadi [output].
     *
     * [text] adalah SATU baris watermark (mis. "Episode 1 © RiswanTSM") yang
     * dirender sebagai banner episode di BAWAH-TENGAH frame (dengan watermark
     * TikTok di kanan-bawah); kosong → tidak ada
     * watermark untuk dibakar (langsung `false`, pemanggil memakai file
     * asli). Bila masih ada export berjalan, permintaan masuk antrean FIFO
     * dan [result] dijawab begitu giliran tiba dan prosesnya selesai —
     * tidak pernah ditolak. Harus dipanggil di main thread (MethodChannel
     * handler). [jobId] membedakan tiap panggilan (dipakai untuk progress
     * dan cancel).
     */
    fun burn(
        context: Context,
        jobId: String,
        input: String,
        output: String,
        text: String,
        result: MethodChannel.Result,
    ) {
        val inputFile = File(input)
        val outputFile = File(output)
        if (!inputFile.exists() || input == output) {
            Log.e(TAG, "burn batal: input tidak ada atau identik ($input)")
            result.success(false)
            return
        }
        if (text.isBlank()) {
            Log.e(TAG, "burn batal: teks watermark kosong")
            result.success(false)
            return
        }
        val request = BurnRequest(context, jobId, input, output, text, result)
        if (activeJobId != null) {
            // Ada export berjalan: antre, jangan tolak. Result dijawab
            // setelah job ini benar-benar diproses sampai tuntas.
            queue.addLast(request)
            Log.i(TAG, "burn antre (${queue.size} menunggu): ${outputFile.name}")
            return
        }
        startJob(request)
    }

    /** Jalankan [request] sekarang (pemanggil memastikan tidak ada job aktif). */
    private fun startJob(request: BurnRequest) {
        activeJobId = request.jobId
        val context = request.context
        val inputFile = File(request.input)
        val outputFile = File(request.output)
        val listener = object : Transformer.Listener {
            override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                val job = jobs.remove(request.jobId) ?: return
                job.finished = true
                job.progress = 1.0
                Log.i(TAG, "burn selesai: ${job.output.name}")
                job.result.success(true)
                finishActiveAndStartNext()
            }

            override fun onError(
                composition: Composition,
                exportResult: ExportResult,
                exportException: ExportException,
            ) {
                val job = jobs.remove(request.jobId) ?: return
                job.finished = true
                Log.e(TAG, "burn gagal: ${job.output.name}", exportException)
                runCatching { job.output.delete() }
                job.result.success(false)
                finishActiveAndStartNext()
            }
        }
        try {
            // Dua watermark: banner episode (bawah-tengah) + blok TikTok
            // (kanan-bawah). Anchor memakai NDC (-1..1, y=1 = ATAS — lihat
            // doc kelas): y = 1 - 2×fraksi_dari_tepi_atas.
            // - Banner: overlay (0,0) = pusat bitmap; background y di pusat
            //   banner (88,5% dari atas → -0,77).
            // - TikTok: overlay (1,0) = kanan-tengah bitmap; background
            //   (0,94 = 97% lebar, -0,886 = 94,3% tinggi).
            val (bannerBitmap, tiktokBitmap) =
                buildWatermarkBitmaps(request.input, request.text)
            val bannerAnchorY = 1f - 2f * BANNER_CENTER_Y_FRACTION
            val tiktokAnchorX = -1f + 2f * TIKTOK_RIGHT_FRACTION
            val tiktokAnchorY = 1f - 2f * TIKTOK_CENTER_Y_FRACTION
            val bannerOverlay = BitmapOverlay.createStaticBitmapOverlay(
                bannerBitmap,
                StaticOverlaySettings.Builder()
                    .setBackgroundFrameAnchor(0f, bannerAnchorY)
                    .setOverlayFrameAnchor(0f, 0f)
                    .build()
            )
            val tiktokOverlay = BitmapOverlay.createStaticBitmapOverlay(
                tiktokBitmap,
                StaticOverlaySettings.Builder()
                    .setBackgroundFrameAnchor(tiktokAnchorX, tiktokAnchorY)
                    .setOverlayFrameAnchor(1f, 0f)
                    .build()
            )
            val bitrate = readBitrateBps(request.input)
            val outputDir = outputFile.parentFile
            if (outputDir != null && !outputDir.exists()) {
                outputDir.mkdirs()
            }
            // Transformer menolak menulis ke file yang sudah ada.
            if (outputFile.exists()) {
                outputFile.delete()
            }
            val transformer = Transformer.Builder(context)
                .setVideoMimeType(MimeTypes.VIDEO_H264)
                .setLooper(Looper.getMainLooper())
                .setEncoderFactory(
                    DefaultEncoderFactory.Builder(context)
                        .setRequestedVideoEncoderSettings(
                            VideoEncoderSettings.Builder()
                                .setBitrate(bitrate)
                                .build()
                        )
                        .build()
                )
                .addListener(listener)
                .build()
            val edited = EditedMediaItem.Builder(
                MediaItem.fromUri(Uri.fromFile(inputFile))
            )
                .setEffects(
                    Effects(
                        /* audioProcessors= */ emptyList(),
                        /* videoEffects= */ listOf(
                            OverlayEffect(
                                listOf<TextureOverlay>(bannerOverlay, tiktokOverlay)
                            )
                        ),
                    )
                )
                .build()
            val job = BurnJob(transformer, outputFile, request.result)
            jobs[request.jobId] = job
            transformer.start(edited, request.output)
            scheduleProgress(request.jobId)
        } catch (error: Exception) {
            Log.e(TAG, "burn gagal sebelum mulai", error)
            jobs.remove(request.jobId)
            runCatching { outputFile.delete() }
            request.result.success(false)
            finishActiveAndStartNext()
        }
    }

    /** Lepas status job aktif lalu lanjut ke antrean berikutnya (jika ada). */
    private fun finishActiveAndStartNext() {
        activeJobId = null
        val next = queue.removeFirstOrNull() ?: return
        handler.post { startJob(next) }
    }

    /**
     * Progress 0..1 untuk [jobId]: 1.0 bila job sudah selesai, 0.0 bila
     * masih menunggu di antrean (belum diproses).
     */
    fun progressOf(jobId: String): Double {
        if (queue.any { it.jobId == jobId }) {
            return 0.0
        }
        val job = jobs[jobId] ?: return 1.0
        return job.progress
    }

    /**
     * Batalkan export [jobId]: hasil dibuang dan file sisa dihapus. Bisa
     * membatalkan job yang sedang berjalan maupun yang masih antre.
     */
    fun cancel(jobId: String) {
        val queued = queue.firstOrNull { it.jobId == jobId }
        if (queued != null) {
            queue.remove(queued)
            runCatching { File(queued.output).delete() }
            queued.result.success(false)
            return
        }
        if (activeJobId != jobId) {
            return
        }
        val job = jobs.remove(jobId) ?: return
        job.finished = true
        runCatching { job.transformer.cancel() }
        runCatching { job.output.delete() }
        job.result.success(false)
        finishActiveAndStartNext()
    }

    /**
     * Batalkan SEMUA export (berjalan + antrean) — dipanggil saat activity
     * ditutup.
     */
    fun cancelActiveJobs() {
        while (queue.isNotEmpty()) {
            val queued = queue.removeFirst()
            runCatching { File(queued.output).delete() }
            queued.result.success(false)
        }
        val active = activeJobId ?: return
        cancel(active)
    }

    private fun scheduleProgress(jobId: String) {
        handler.postDelayed(
            {
                val job = jobs[jobId] ?: return@postDelayed
                try {
                    val holder = ProgressHolder()
                    val state = job.transformer.getProgress(holder)
                    if (state == Transformer.PROGRESS_STATE_AVAILABLE) {
                        job.progress = (holder.progress.coerceIn(0, 100)) / 100.0
                    }
                } catch (_: Exception) {
                    // getProgress hanya dibaca untuk UI; biarkan 0 bila gagal.
                }
                // Pengawas macet: progres yang tidak naik ±2 menit berarti
                // encoder hang (dulu: job macet menahan antrean dan ekspor
                // galeri episode berikutnya bergantung tanpa batas waktu —
                // galeri tampak kosong padahal notifikasi unduhan sudah
                // menyala). Dibatalkan → Dart memakai file asli, antrean
                // lanjut, video tetap masuk galeri.
                if (!job.finished) {
                    val moved = job.progress > job.lastReportedProgress
                    if (moved) {
                        job.lastReportedProgress = job.progress
                        job.stallPolls = 0
                    } else {
                        job.stallPolls++
                        if (job.stallPolls > STALL_POLLS) {
                            Log.e(
                                TAG,
                                "burn macet (${job.output.name}): tanpa progres " +
                                    "${(STALL_POLLS * 300) / 1000} detik → dibatalkan",
                            )
                            cancel(jobId)
                            return@postDelayed
                        }
                    }
                    scheduleProgress(jobId)
                }
            },
            300,
        )
    }

    /** Proporsi banner (kali ukuran font) — senada overlay pemutar. */
    private const val WING_W_F = 1.78f
    private const val WING_H_F = 0.61f
    private const val WING_GAP_F = 0.28f
    private const val CROWN_W_F = 1.22f
    private const val CROWN_H_F = 0.94f
    private const val CROWN_GAP_F = 0.17f
    private const val GLOW_GAP_F = 0.17f
    private const val GLOW_THICK_F = 0.11f
    private const val SPACE_F = 0.30f

    /** Simbol hak cipta pemisah nomor episode dan merek. */
    private const val WATERMARK_SEPARATOR = '©'

    /** Posisi vertikal PUSAT banner episode: 88,5% dari tepi atas frame
     *  (bawah-tengah, seperti gambar referensi TikTok). */
    private const val BANNER_CENTER_Y_FRACTION = 0.885f

    /** Watermark TikTok: tepi kanan blok di 97% lebar frame, pusat blok di
     *  94,3% tinggi (pojok kanan-bawah — di bawah kolom tombol TikTok yang
     *  berakhir ±91% tinggi, di atas caption paling bawah). */
    private const val TIKTOK_RIGHT_FRACTION = 0.97f
    private const val TIKTOK_CENTER_Y_FRACTION = 0.943f

    /** Handle TikTok di bawah logo (senada akun upload). */
    private const val TIKTOK_HANDLE = "@RiswanTSM"

    /** Warna biru NEON merek "RiswanTSM" — lebih tajam dari sebelumnya
     *  agar menonjol saat video diunggah ke TikTok (permintaan pengguna). */
    private val BRAND_BLUE: Int = 0xFF40E5FF.toInt()
    private val NEON_EDGE: Int = 0xFF0FB0E8.toInt()
    private val NEON_WING: Int = 0xFF4FE9FF.toInt()
    private val NEON_GLOW: Int = 0xFF3EE1FF.toInt()

    /**
     * Kedua bitmap watermark (SAMA PERSIS dengan overlay pemutar):
     * 1. banner episode bergaya — kotak pas di sekeliling banner, dianchor
     *    pusat ke bawah-tengah frame oleh pemanggil;
     * 2. blok watermark TikTok — dianchor kanan-tengah ke pojok kanan-bawah.
     * Gaya & posisi identik dengan `_watermarkBanner` dan `_tiktokWatermark`
     * di pemutar (lib/screens/player_screen.dart).
     */
    private fun buildWatermarkBitmaps(input: String, text: String): Pair<Bitmap, Bitmap> {
        val (frameW, frameH) = readVideoSize(input)
        return Pair(
            buildBannerBitmap(frameW, frameH, text),
            buildTiktokBitmap(frameW, frameH),
        )
    }

    /**
     * Bitmap banner episode: mahkota neon di atas teks, teks dua warna
     * ber-outline gelap dengan GLOW BIRU NEON ("Episode N ©" putih + merek
     * "RiswanTSM" biru neon), sayap di kiri-kanan, dan garis glow bercahaya
     * di bawah; transparan di luar banner. Ukuran teks ~4.8% sisi pendek
     * video; lebar banner dipatok ≤ 88% lebar frame (gambar referensi).
     */
    private fun buildBannerBitmap(frameW: Int, frameH: Int, text: String): Bitmap {
        val shortSide = minOf(frameW, frameH)
        var fontSize = (shortSide * 0.048f).coerceIn(24f, 130f)
        // Font paling tebal di Android: sans-serif-black; bila tidak ada,
        // sistem otomatis jatuh ke default (tanpa crash). Nama lokal sengaja
        // bukan "typeface" supaya tidak menabrak properti Paint di apply.
        val blackTypeface = Typeface.create("sans-serif-black", Typeface.NORMAL)

        // Pecah baris jadi bagian awal ("Episode N ©") + merek ("RiswanTSM")
        // yang diberi warna biru muda — pemisahan gagal aman: semua putih.
        val sepIndex = text.lastIndexOf(WATERMARK_SEPARATOR)
        val head = if (sepIndex >= 0) text.substring(0, sepIndex + 1) else text
        val brand = if (sepIndex >= 0) text.substring(sepIndex + 1).trim() else ""

        // Ukuran teks awal untuk menghitung lebar banner; bila lebih lebar
        // dari 88% lebar frame (banner bawah-tengah ala gambar referensi
        // TikTok), semua ukuran diskala menyusut (semua ukuran banner
        // proporsional terhadap fontSize, jadi cukup satu faktor).
        val measure =
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                textSize = fontSize
                typeface = blackTypeface
                letterSpacing = 0.06f
            }
        val headW0 = measure.measureText(head)
        val brandW0 = if (brand.isEmpty()) 0f else measure.measureText(brand)
        val spaceW0 = if (brand.isEmpty()) 0f else fontSize * SPACE_F
        val rowW0 = headW0 + spaceW0 + brandW0 + 2f * (WING_W_F + WING_GAP_F) * fontSize
        fontSize *= minOf(1f, frameW * 0.88f / rowW0)

        val fillWhite =
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                textSize = fontSize
                typeface = blackTypeface
                color = Color.WHITE
                letterSpacing = 0.06f
                // Glow neon: halo biru terang lebar di sekeliling inti teks
                // supaya banner menonjol di latar video apa pun (permintaan
                // "warna biru neon agar lebih menonjol").
                setShadowLayer(
                    fontSize * 0.34f,
                    0f,
                    0f,
                    Color.argb(200, 40, 215, 255),
                )
            }
        val fillBrand = Paint(fillWhite).apply { color = BRAND_BLUE }
        val outline =
            Paint(fillWhite).apply {
                style = Paint.Style.STROKE
                color = Color.argb(228, 0, 16, 40)
                strokeWidth = fontSize * 0.15f
                strokeJoin = Paint.Join.ROUND
                strokeCap = Paint.Cap.ROUND
                clearShadowLayer()
            }

        val metrics = fillWhite.fontMetrics
        val textH = -metrics.ascent + metrics.descent
        val headW = fillWhite.measureText(head)
        val brandW = if (brand.isEmpty()) 0f else fillBrand.measureText(brand)
        val spaceW = if (brand.isEmpty()) 0f else fontSize * SPACE_F
        val textW = headW + spaceW + brandW
        val wingW = fontSize * WING_W_F
        val wingH = fontSize * WING_H_F
        val wingGap = fontSize * WING_GAP_F
        val rowW = textW + 2f * (wingGap + wingW)
        val crownW = fontSize * CROWN_W_F
        val crownH = fontSize * CROWN_H_F
        val crownGap = fontSize * CROWN_GAP_F
        val glowGap = fontSize * GLOW_GAP_F
        val glowThick = fontSize * GLOW_THICK_F
        val glowBlur = fontSize * 0.5f
        val bannerH = crownH + crownGap + textH + glowGap + glowThick

        // Bitmap kotak pas di sekeliling banner; pad hanya untuk glow agar
        // bayangan neon tidak terpotong. Pemanggil menanchor pusat bitmap ke
        // BANNER_CENTER_Y_FRACTION dari tepi atas frame.
        val padTop = fontSize * 0.35f
        val padX = fontSize * 0.8f + glowBlur
        val padBottom = fontSize * 0.75f
        val width = (rowW + padX * 2f).toInt().coerceAtLeast(1)
        val height = (padTop + bannerH + padBottom).toInt().coerceAtLeast(1)
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val cx = width / 2f

        // --- Mahkota biru di atas teks ------------------------------------
        drawCrown(canvas, cx, padTop, crownW, crownH)

        // --- Baris teks dua warna + sayap biru kiri-kanan ------------------
        val rowTop = padTop + crownH + crownGap
        val baseline = rowTop - metrics.ascent
        val rowCenterY = rowTop + textH / 2f
        val tx = cx - textW / 2f

        drawWing(canvas, tx - wingGap - wingW, rowCenterY - wingH / 2f, wingW, wingH, true)
        drawWing(canvas, tx + textW + wingGap, rowCenterY - wingH / 2f, wingW, wingH, false)

        // Outline gelap dulu (di bawah), lalu isi dua warna di atasnya.
        canvas.drawText(head, tx, baseline, outline)
        if (brand.isNotEmpty()) {
            canvas.drawText(brand, tx + headW + spaceW, baseline, outline)
        }
        canvas.drawText(head, tx, baseline, fillWhite)
        if (brand.isNotEmpty()) {
            canvas.drawText(brand, tx + headW + spaceW, baseline, fillBrand)
        }

        // --- Garis glow biru bercahaya di bawah banner ---------------------
        val glowY = rowTop + textH + glowGap + glowThick / 2f
        val glowX0 = cx - rowW / 2f + glowThick
        val glowX1 = cx + rowW / 2f - glowThick
        val glowShader =
            LinearGradient(
                cx - rowW / 2f, glowY, cx + rowW / 2f, glowY,
                intArrayOf(
                    0x003EE1FF.toInt(),
                    NEON_GLOW,
                    0xFFDFFAFF.toInt(),
                    0xFFFFFFFF.toInt(),
                    NEON_GLOW,
                    0x003EE1FF.toInt(),
                ),
                floatArrayOf(0f, 0.32f, 0.46f, 0.5f, 0.68f, 1f),
                Shader.TileMode.CLAMP,
            )
        // Lapisan glow (kabur) — Canvas bitmap adalah canvas software,
        // jadi setShadowLayer bekerja untuk semua bentuk, bukan hanya teks.
        val glowPaint =
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                shader = glowShader
                style = Paint.Style.STROKE
                strokeWidth = glowThick
                strokeCap = Paint.Cap.ROUND
                setShadowLayer(glowBlur, 0f, 0f, Color.argb(150, 62, 225, 255))
            }
        canvas.drawLine(glowX0, glowY, glowX1, glowY, glowPaint)
        // Garis inti terang di atas glow.
        val corePaint =
            Paint(glowPaint).apply {
                clearShadowLayer()
                strokeWidth = glowThick * 0.55f
            }
        canvas.drawLine(glowX0, glowY, glowX1, glowY, corePaint)
        // Bintang kecil bercahaya tepat di tengah garis.
        canvas.drawCircle(
            cx, glowY, glowThick * 0.9f,
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.argb(185, 170, 240, 255)
                setShadowLayer(fontSize * 0.3f, 0f, 0f, Color.argb(160, 60, 220, 255))
            },
        )
        canvas.drawCircle(
            cx, glowY, glowThick * 0.5f,
            Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE },
        )
        return bitmap
    }

    /**
     * Bitmap watermark TikTok: logo note TikTok (3 lapis cyan-merah-putih)
     * + teks "TikTok" putih tebal di baris atas, handle "@RiswanTSM" putih
     * rata kanan di baris bawah — meniru watermark bawaan TikTok agar
     * terlihat natural di feed (permintaan "TikTok @RiswanTSM di bagian
     * kanan bawah"). Ukuran mengikuti sisi pendek video.
     */
    private fun buildTiktokBitmap(frameW: Int, frameH: Int): Bitmap {
        val shortSide = minOf(frameW, frameH)
        val logoFs = (shortSide * 0.026f).coerceIn(13f, 72f)
        val handleFs = logoFs * 0.76f
        val logoPaint =
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                textSize = logoFs
                typeface = Typeface.create("sans-serif-black", Typeface.NORMAL)
                color = Color.WHITE
                letterSpacing = 0.02f
                setShadowLayer(
                    logoFs * 0.22f,
                    logoFs * 0.05f,
                    logoFs * 0.08f,
                    Color.argb(190, 0, 0, 0),
                )
            }
        val handlePaint =
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                textSize = handleFs
                typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
                color = Color.WHITE
                letterSpacing = 0.02f
                setShadowLayer(
                    handleFs * 0.22f,
                    handleFs * 0.05f,
                    handleFs * 0.08f,
                    Color.argb(190, 0, 0, 0),
                )
            }

        val noteW = logoFs * 1.18f
        val noteH = noteW * 0.9f
        val gap = logoFs * 0.22f
        val logoText = "TikTok"
        val logoTextW = logoPaint.measureText(logoText)
        val handleW = handlePaint.measureText(TIKTOK_HANDLE)
        val logoMetrics = logoPaint.fontMetrics
        val handleMetrics = handlePaint.fontMetrics
        val logoRowH = -logoMetrics.ascent + logoMetrics.descent
        val handleRowH = -handleMetrics.ascent + handleMetrics.descent
        val rowGap = logoFs * 0.14f
        val blockW = maxOf(noteW + gap + logoTextW, handleW)
        val blockH = logoRowH + rowGap + handleRowH
        val pad = logoFs * 0.5f
        val width = (blockW + pad * 2f).toInt().coerceAtLeast(1)
        val height = (blockH + pad * 2f).toInt().coerceAtLeast(1)
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val rightEdge = width - pad

        // Baris logo: note TikTok + teks "TikTok" (rata kanan).
        val logoTop = pad
        val logoBaseline = logoTop - logoMetrics.ascent
        val noteLeft = rightEdge - blockW
        val noteTop = logoTop + (logoRowH - noteH) / 2f
        drawTiktokNote(canvas, noteLeft, noteTop, noteW, noteH)
        canvas.drawText(logoText, noteLeft + noteW + gap, logoBaseline, logoPaint)

        // Baris handle "@RiswanTSM" rata kanan di bawahnya.
        val handleBaseline = logoTop + logoRowH + rowGap - handleMetrics.ascent
        canvas.drawText(TIKTOK_HANDLE, rightEdge - handleW, handleBaseline, handlePaint)
        return bitmap
    }

    /**
     * Logo note TikTok: batang vertikal + kait melengkung ke kanan +
     * lingkaran di pangkal, digambar 3 lapis — offset cyan ke kiri-atas,
     * offset merah ke kanan-bawah, inti putih di tengah (ciri khas logo
     * TikTok). Digambar dalam kotak kertas 100 x 100.
     */
    private fun drawTiktokNote(canvas: Canvas, left: Float, top: Float, w: Float, h: Float) {
        fun fx(u: Float) = left + u / 100f * w
        fun fy(v: Float) = top + v / 100f * h
        val stem =
            Path().apply {
                moveTo(fx(44f), fy(14f))
                lineTo(fx(44f), fy(66f))
            }
        val hook =
            Path().apply {
                moveTo(fx(44f), fy(14f))
                quadTo(fx(76f), fy(4f), fx(80f), fy(34f))
            }
        val circleX = fx(30f)
        val circleY = fy(78f)
        val circleR = w * 0.15f
        val strokeW = w * 0.16f
        fun layer(color: Int, dx: Float, dy: Float) {
            canvas.save()
            canvas.translate(dx, dy)
            val stroke =
                Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    this.color = color
                    style = Paint.Style.STROKE
                    strokeWidth = strokeW
                    strokeCap = Paint.Cap.ROUND
                    strokeJoin = Paint.Join.ROUND
                }
            canvas.drawPath(stem, stroke)
            canvas.drawPath(hook, stroke)
            canvas.drawCircle(
                circleX, circleY, circleR,
                Paint(stroke).apply { style = Paint.Style.FILL },
            )
            canvas.restore()
        }

        // Cyan ke kiri-atas, merah ke kanan-bawah, inti putih di tengah.
        layer(0xFF25F4EE.toInt(), -w * 0.055f, -w * 0.055f)
        layer(0xFFFE2C55.toInt(), w * 0.055f, w * 0.055f)
        layer(Color.WHITE, 0f, 0f)
    }

    /**
     * Mahkota biru gradien dengan garis tepi biru — badan tiga puncak +
     * alas + tiga bulatan di ujung puncak, digambar dalam kotak di atas
     * teks banner (koordinat sama dengan `_WatermarkCrownPainter` di
     * pemutar: kotak kertas 100 x 78).
     */
    private fun drawCrown(canvas: Canvas, cx: Float, top: Float, w: Float, h: Float) {
        val left = cx - w / 2f
        fun fx(u: Float) = left + u / 100f * w
        fun fy(v: Float) = top + v / 78f * h
        val fill =
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                shader = LinearGradient(
                    0f, top, 0f, top + h,
                    intArrayOf(0xFFD9F9FF.toInt(), 0xFF2FD9FF.toInt()),
                    null,
                    Shader.TileMode.CLAMP,
                )
            }
        val edge =
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.STROKE
                strokeWidth = h * 0.06f
                strokeJoin = Paint.Join.ROUND
                color = NEON_EDGE
            }
        val body =
            Path().apply {
                moveTo(fx(12f), fy(62f))
                lineTo(fx(12f), fy(24f))
                lineTo(fx(31f), fy(40f))
                lineTo(fx(50f), fy(12f))
                lineTo(fx(69f), fy(40f))
                lineTo(fx(88f), fy(24f))
                lineTo(fx(88f), fy(62f))
                close()
            }
        canvas.drawPath(body, fill)
        canvas.drawPath(body, edge)
        val base = RectF(fx(6f), fy(65f), fx(94f), fy(75f))
        canvas.drawRoundRect(base, h * 0.06f, h * 0.06f, fill)
        canvas.drawRoundRect(base, h * 0.06f, h * 0.06f, edge)
        // Tiga bulatan di ujung puncak mahkota.
        val tips = listOf(Triple(12f, 24f, 6f), Triple(50f, 12f, 6.5f), Triple(88f, 24f, 6f))
        for ((u, v, r) in tips) {
            canvas.drawCircle(fx(u), fy(v), r / 100f * w, fill)
            canvas.drawCircle(fx(u), fy(v), r / 100f * w, edge)
        }
    }

    /**
     * Sayap biru di sisi banner: dua garis menyempit ke arah luar (seperti
     * garis kecepatan) yang memudar ke ujung luar — koordinat sama dengan
     * `_WatermarkWingPainter` di pemutar. [leftSide] = true untuk sayap
     * kiri (ujung luar di kiri), false untuk sayap kanan (cermin).
     */
    private fun drawWing(
        canvas: Canvas,
        left: Float,
        top: Float,
        w: Float,
        h: Float,
        leftSide: Boolean,
    ) {
        val outer = if (leftSide) left else left + w
        val inner = if (leftSide) left + w else left
        fun fy(v: Float) = top + v * h
        val wing =
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                shader = LinearGradient(
                    outer, top, inner, top,
                    intArrayOf(0x004FE9FF.toInt(), NEON_WING),
                    null,
                    Shader.TileMode.CLAMP,
                )
            }
        val atas =
            Path().apply {
                moveTo(inner, fy(0.18f))
                lineTo(outer + (inner - outer) * 0.2f, fy(0.42f))
                lineTo(inner, fy(0.48f))
                close()
            }
        val bawah =
            Path().apply {
                moveTo(inner, fy(0.56f))
                lineTo(outer, fy(0.82f))
                lineTo(inner, fy(0.92f))
                close()
            }
        canvas.drawPath(atas, wing)
        canvas.drawPath(bawah, wing)
    }

    /**
     * Baca resolusi frame video sesuai orientasi tampil (lebar, tinggi) —
     * dipakai untuk memposisikan pusat banner dan membatasi lebarnya;
     * fallback 1080x1920 (potret) bila metadata tidak terbaca.
     */
    private fun readVideoSize(input: String): Pair<Int, Int> {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(input)
            val width = retriever
                .extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)
                ?.toIntOrNull() ?: 1080
            val height = retriever
                .extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
                ?.toIntOrNull() ?: 1920
            val rotation = retriever
                .extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)
                ?.toIntOrNull() ?: 0
            return if (rotation == 90 || rotation == 270) {
                Pair(height, width)
            } else {
                Pair(width, height)
            }
        } catch (_: Exception) {
            return Pair(1080, 1920)
        } finally {
            runCatching { retriever.release() }
        }
    }

    /** Bitrate video input (bps) untuk menjaga kualitas hasil transcode. */
    private fun readBitrateBps(input: String): Int {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(input)
            val bitrate = retriever
                .extractMetadata(MediaMetadataRetriever.METADATA_KEY_BITRATE)
                ?.toFloatOrNull() ?: return DEFAULT_BITRATE_BPS
            return bitrate
                .toInt()
                .coerceIn(MIN_BITRATE_BPS, MAX_BITRATE_BPS)
        } catch (_: Exception) {
            return DEFAULT_BITRATE_BPS
        } finally {
            runCatching { retriever.release() }
        }
    }
}
