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
 * Membakar (burn-in) watermark "RiswanTSM" (kanan-bawah) dan "Wartamax
 * Episode N" (tengah-atas) ke dalam file video hasil unduhan.
 *
 * Pemutar menampilkan watermark sebagai overlay Flutter — itu hanya lapisan
 * tampilan, TIDAK ikut tersimpan di file. Supaya video yang diunduh (yang
 * diekspor ke galeri) membawa SEMUA watermark, file MP4 dirender ulang
 * sekali dengan overlay gambar teks memakai AndroidX Media3 Transformer:
 * - hard-accelerated (MediaCodec encode/decode), tanpa FFmpeg sehingga APK
 *   hanya bertambah beberapa MB, bukan 100+ MB;
 * - audio ikut diteruskan (transcode AAC standar);
 * - "RiswanTSM" dirender sebagai bitmap teks putih tebal + bayangan hitam,
 *   diposisikan kanan-bawah; "Wartamax Episode N" (bila [topText] tidak
 *   kosong) diposisikan tengah-atas — keduanya dengan jarak tepi yang
 *   dihitung dari resolusi video, sehingga terlihat proporsional di semua
 *   kualitas.
 *
 * Hasil ditulis ke file output baru; Dart yang mengelola penggantian file
 * asli / pembersihan sisa ketika proses gagal, sehingga file asli tidak
 * pernah hilang bila encoding bermasalah.
 */
@OptIn(UnstableApi::class)
object WatermarkBurner {
    private const val TAG = "ApexWatermarkBurner"

    /** Jumlah export yang boleh jalan bersamaan (batasi pemakaian encoder HW). */
    private const val MAX_CONCURRENT = 1

    /** Bitrate output: mengikuti bitrate input, dipatok di rentang aman. */
    private const val MIN_BITRATE_BPS = 2_000_000
    private const val MAX_BITRATE_BPS = 12_000_000
    private const val DEFAULT_BITRATE_BPS = 4_500_000

    private class BurnJob(
        val transformer: Transformer,
        val output: File,
        val result: MethodChannel.Result,
        @Volatile var progress: Double = 0.0,
        @Volatile var finished: Boolean = false,
    )

    private val jobs = ConcurrentHashMap<String, BurnJob>()
    private val handler = Handler(Looper.getMainLooper())

    /**
     * Mulai membakar watermark: [input] dirender ulang menjadi [output].
     *
     * Harus dipanggil di main thread (MethodChannel handler). Selesai tanpa
     * melempar: [result] dijawab `true` bila sukses atau `false` bila
     * gagal — Dart memakai file asli bila false. [jobId] membedakan tiap
     * panggilan (dipakai untuk progress dan cancel).
     */
    fun burn(
        context: Context,
        jobId: String,
        input: String,
        output: String,
        text: String,
        topText: String,
        result: MethodChannel.Result,
    ) {
        val inputFile = File(input)
        val outputFile = File(output)
        if (!inputFile.exists() || input == output) {
            Log.e(TAG, "burn batal: input tidak ada atau identik ($input)")
            result.success(false)
            return
        }
        if (runningCount() >= MAX_CONCURRENT) {
            Log.e(TAG, "burn batal: sudah ada export berjalan")
            result.success(false)
            return
        }
        val listener = object : Transformer.Listener {
            override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                val job = jobs.remove(jobId) ?: return
                job.finished = true
                job.progress = 1.0
                Log.i(TAG, "burn selesai: ${job.output.name}")
                job.result.success(true)
            }

            override fun onError(
                composition: Composition,
                exportResult: ExportResult,
                exportException: ExportException,
            ) {
                val job = jobs.remove(jobId) ?: return
                job.finished = true
                Log.e(TAG, "burn gagal: ${job.output.name}", exportException)
                runCatching { job.output.delete() }
                job.result.success(false)
            }
        }
        try {
            // Siapkan bitmap watermark dari resolusi video agar ukuran relatif
            // tetap proporsional di semua kualitas (720p / 1080p / ...).
            // Dua overlay: "RiswanTSM" kanan-bawah + "Wartamax Episode N"
            // tengah-atas (ikut episode yang diunduh, bila topText ada).
            val bitmap = buildWatermarkBitmap(context, input, text)
            val overlays = mutableListOf<TextureOverlay>(
                BitmapOverlay.createStaticBitmapOverlay(
                    bitmap,
                    StaticOverlaySettings.Builder()
                        .setBackgroundFrameAnchor(1f, 1f)
                        .setOverlayFrameAnchor(1f, 1f)
                        .build()
                )
            )
            if (topText.isNotBlank()) {
                overlays.add(
                    BitmapOverlay.createStaticBitmapOverlay(
                        buildWatermarkBitmap(context, input, topText, topCenter = true),
                        StaticOverlaySettings.Builder()
                            .setBackgroundFrameAnchor(0.5f, 0f)
                            .setOverlayFrameAnchor(0.5f, 0f)
                            .build()
                    )
                )
            }
            val bitrate = readBitrateBps(input)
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
                            OverlayEffect(overlays)
                        ),
                    )
                )
                .build()
            val job = BurnJob(transformer, outputFile, result)
            jobs[jobId] = job
            transformer.start(edited, output)
            scheduleProgress(jobId)
        } catch (error: Exception) {
            Log.e(TAG, "burn gagal sebelum mulai", error)
            jobs.remove(jobId)
            runCatching { outputFile.delete() }
            result.success(false)
        }
    }

    /** Progress 0..1 untuk [jobId]; 1.0 bila job sudah tidak ada (selesai). */
    fun progressOf(jobId: String): Double {
        val job = jobs[jobId] ?: return 1.0
        return job.progress
    }

    /** Batalkan export [jobId]; hasil dibuang dan file sisa dihapus. */
    fun cancel(jobId: String) {
        val job = jobs.remove(jobId) ?: return
        job.finished = true
        runCatching { job.transformer.cancel() }
        runCatching { job.output.delete() }
        job.result.success(false)
    }

    /** Batalkan SEMUA export berjalan (dipanggil saat activity ditutup). */
    fun cancelActiveJobs() {
        for (jobId in jobs.keys.toList()) {
            cancel(jobId)
        }
    }

    private fun runningCount(): Int =
        jobs.values.count { !it.finished }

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
                if (!job.finished) {
                    scheduleProgress(jobId)
                }
            },
            300,
        )
    }

    /**
     * Bitmap watermark: teks putih tebal dengan bayangan hitam, transparan di
     * luar teks. Ukuran teks ~5.5% sisi pendek video (jelas terbaca, sesuai
     * permintaan "dibesarkan"); varian [topCenter] memakai ~4.5% supaya
     * tidak menutupi judul di bagian atas; jarak tepi ikut dirender di
     * dalam bitmap sehingga penempatan cukup dengan anchor (kanan-bawah
     * atau tengah-atas).
     */
    private fun buildWatermarkBitmap(
        context: Context,
        input: String,
        text: String,
        topCenter: Boolean = false,
    ): Bitmap {
        val (shortSide, _) = readVideoSize(input)
        val fontSize =
            (shortSide * (if (topCenter) 0.045f else 0.055f)).coerceIn(30f, 140f)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize = fontSize
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            color = Color.WHITE
            letterSpacing = 0.04f
            setShadowLayer(
                fontSize * 0.14f,
                fontSize * 0.03f,
                fontSize * 0.03f,
                Color.argb(200, 0, 0, 0),
            )
        }
        val metrics = paint.fontMetrics
        val padX = fontSize * 0.55f
        val padY = fontSize * 0.32f
        val width = (paint.measureText(text) + padX * 2).toInt().coerceAtLeast(1)
        val height =
            (-metrics.ascent + metrics.descent + padY * 2).toInt().coerceAtLeast(1)
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        Canvas(bitmap).drawText(text, padX, padY - metrics.ascent, paint)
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
