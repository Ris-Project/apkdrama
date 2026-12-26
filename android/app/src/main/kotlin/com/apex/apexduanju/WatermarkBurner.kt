package com.apex.apexduanju

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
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
 * Membakar (burn-in) watermark SATU baris "Episode N RiswanTSM" — teks
 * tebal bergaya (outline hitam + isi putih) — tepat di TENGAH ATAS gambar
 * video hasil unduhan, posisi & format SAMA dengan overlay pemutar
 * (permintaan pengguna: di atas pas tengah-tengah, rapih, sama di APK dan
 * di galeri).
 *
 * Pemutar menampilkan watermark sebagai overlay Flutter — itu hanya lapisan
 * tampilan, TIDAK ikut tersimpan di file. Supaya video yang diunduh (yang
 * diekspor ke galeri) membawa watermark yang sama, file MP4 dirender ulang
 * sekali dengan overlay gambar teks memakai AndroidX Media3 Transformer:
 * - hard-accelerated (MediaCodec encode/decode), tanpa FFmpeg sehingga APK
 *   hanya bertambah beberapa MB, bukan 100+ MB;
 * - audio ikut diteruskan (transcode AAC standar);
 * - satu bitmap berisi satu baris teks bergaya, diposisikan tengah-atas.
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
     * [text] adalah SATU baris watermark (mis. "Episode 1 RiswanTSM") yang
     * dirender di TENGAH ATAS frame; kosong → tidak ada watermark untuk
     * dibakar (langsung `false`, pemanggil memakai file asli). Bila masih
     * ada export berjalan, permintaan masuk antrean FIFO dan [result]
     * dijawab begitu giliran tiba dan prosesnya selesai — tidak pernah
     * ditolak. Harus dipanggil di main thread (MethodChannel handler).
     * [jobId] membedakan tiap panggilan (dipakai untuk progress dan cancel).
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
            // Satu baris watermark "Episode N RiswanTSM" — teks bergaya,
            // TENGAH ATAS frame.
            //
            // Anchor memakai NDC (-1..1, y=1 = ATAS — lihat doc kelas):
            // background (0,1) = tengah-atas frame; overlay (0,1) = tengah-
            // atas bitmap. Jadi tepi atas bitmap pas di tepi atas frame dan
            // jarak dari tepi atas dikontrol oleh padY di dalam bitmap.
            val bitmap = buildWatermarkBitmap(request.input, request.text)
            val overlay = BitmapOverlay.createStaticBitmapOverlay(
                bitmap,
                StaticOverlaySettings.Builder()
                    .setBackgroundFrameAnchor(0f, 1f)
                    .setOverlayFrameAnchor(0f, 1f)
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
                            OverlayEffect(listOf<TextureOverlay>(overlay))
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

    /**
     * Bitmap watermark bergaya (senada dengan overlay pemutar): teks putih
     * tebal dengan OUTLINE hitam + bayangan, transparan di luar teks.
     * Ukuran teks ~5.5% sisi pendek video (jelas terbaca, sesuai permintaan
     * "dibesarkan"); jarak tepi atas ikut dirender di dalam bitmap (padY)
     * sehingga penempatan cukup dengan anchor tengah-atas NDC (0, 1).
     */
    private fun buildWatermarkBitmap(input: String, text: String): Bitmap {
        val (shortSide, _) = readVideoSize(input)
        val fontSize = (shortSide * 0.055f).coerceIn(26f, 150f)
        // Font paling tebal di Android: sans-serif-black; bila tidak ada,
        // sistem otomatis jatuh ke default (tanpa crash). Nama lokal sengaja
        // bukan "typeface" supaya tidak menabrak properti Paint di apply.
        val blackTypeface = Typeface.create("sans-serif-black", Typeface.NORMAL)
        val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize = fontSize
            typeface = blackTypeface
            color = Color.WHITE
            letterSpacing = 0.06f
            setShadowLayer(
                fontSize * 0.14f,
                fontSize * 0.03f,
                fontSize * 0.03f,
                Color.argb(180, 0, 0, 0),
            )
        }
        val outline = Paint(fill).apply {
            style = Paint.Style.STROKE
            color = Color.argb(215, 0, 0, 0)
            strokeWidth = fontSize * 0.14f
            strokeJoin = Paint.Join.ROUND
            strokeCap = Paint.Cap.ROUND
            clearShadowLayer()
        }
        val metrics = fill.fontMetrics
        val padX = fontSize * 0.55f
        val padY = fontSize * 0.45f
        val width = (fill.measureText(text) + padX * 2).toInt().coerceAtLeast(1)
        val height =
            (-metrics.ascent + metrics.descent + padY * 2).toInt().coerceAtLeast(1)
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val baseline = padY - metrics.ascent
        // Outline hitam dulu (di bawah), lalu isi putih di atasnya.
        canvas.drawText(text, padX, baseline, outline)
        canvas.drawText(text, padX, baseline, fill)
        return bitmap
    }

    /** Baca resolusi video; fallback 1080x1920 bila metadata tidak terbaca. */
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
            return Pair(minOf(width, height), maxOf(width, height))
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
