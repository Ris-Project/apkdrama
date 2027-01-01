package com.apex.apexduanju

import android.app.UiModeManager
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.AudioAttributes
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.Settings
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import android.util.Log
import android.view.inputmethod.InputMethodManager
import android.os.Environment
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.renderer.FlutterRenderer
import io.flutter.plugin.common.MethodChannel
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.File
import java.util.Locale

/**
 * Hanya untuk pembaruan dalam aplikasi: memeriksa status izin "instal aplikasi tidak dikenal" dan melompat ke halaman otorisasi.
 * Instalasi aktual tetap diserahkan ke installer sistem (dipanggil lewat open_filex).
 * Ada kanal lingkungan perangkat juga: membedakan ponsel/tablet Android dengan TV/box (nilai default mode remote TV).
 */
class MainActivity : FlutterActivity() {
    private companion object {
        const val TAG = "ApexMainActivity"
        const val CHANNEL = "apexduanju/install"
        const val DEVICE_CHANNEL = "apexduanju/device"
        const val GALLERY_CHANNEL = "apexduanju/gallery"
        const val WM_CHANNEL = "apexduanju/wm"
        const val TTS_CHANNEL = "apexduanju/tts"
        const val TTS_EVENT_CHANNEL = "apexduanju/tts_events"
        const val LEGACY_STORAGE_REQUEST = 4701
    }

    /** Mesin TTS Android untuk sulih suara Bahasa Indonesia (dibuat malas). */
    private var tts: TextToSpeech? = null

    /** true saat TTS siap dipakai (init sukses). */
    private var ttsReady = false

    /** Kanal balikan: memberi tahu Dart bahwa satu ujaran selesai / gagal. */
    private var ttsEventChannel: MethodChannel? = null

    /** Salinan yang menunggu izin penyimpanan lama selesai. */
    private var pendingLegacySave: PendingLegacySave? = null

    /** Parameter penyalinan galeri yang tertunda menunggu izin. */
    private class PendingLegacySave(
        val path: String,
        val displayName: String,
        val album: String,
        val result: MethodChannel.Result,
    )

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "canRequestPackageInstalls" -> result.success(canRequestPackageInstalls())
                    "openInstallSettings" -> result.success(openInstallSettings())
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DEVICE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isTv" -> result.success(isTvEnvironment())
                    "showKeyboard" -> result.success(showKeyboard())
                    "supportedAbis" -> result.success(Build.SUPPORTED_ABIS.toList())
                    "isSurfaceCompatDevice" -> result.success(isSurfaceCompatDevice())
                    "setForceSurfaceTexture" -> {
                        setForceSurfaceProducerGlTextures(
                            call.argument<Boolean>("enabled") == true,
                        )
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, GALLERY_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveVideo" -> {
                        val path = call.argument<String>("path")
                        val displayName = call.argument<String>("displayName")
                        val album = call.argument<String>("album")
                        if (path.isNullOrEmpty() || displayName.isNullOrEmpty()) {
                            result.error("args", "path & displayName wajib ada", null)
                        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            saveVideoToGallery(
                                path,
                                displayName,
                                album ?: "ApexDrama",
                                result,
                            )
                        } else {
                            // Android 9 ke bawah: tulis ke folder Movies publik
                            // + MediaScanner; izin WRITE_EXTERNAL_STORAGE diminta
                            // di sini bila belum ada, salinan lanjut otomatis.
                            saveVideoToGalleryLegacy(
                                path,
                                displayName,
                                album ?: "ApexDrama",
                                result,
                            )
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        // Bakar watermark banner "Episode N © RiswanTSM" di bagian tengah
        // video unduhan (Media3 Transformer). wmBurn: input→output dirender
        // ulang dengan overlay, selesai asinkron; permintaan saat ada export
        // berjalan masuk antrean, tidak ditolak. wmProgress: 0..1;
        // wmCancel: batalkan export yang sedang jalan / masih antre.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, WM_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "wmBurn" -> {
                        val input = call.argument<String>("input")
                        val output = call.argument<String>("output")
                        // SATU baris watermark (mis. "Episode 1 © RiswanTSM");
                        // dirender sebagai banner di BAGIAN TENGAH frame.
                        // Kosong = dibatalkan (pemanggil memakai file asli).
                        val text = call.argument<String>("text") ?: ""
                        val jobId = call.argument<String>("jobId") ?: output ?: ""
                        if (input.isNullOrEmpty() || output.isNullOrEmpty()) {
                            result.error("args", "input & output wajib ada", null)
                        } else {
                            WatermarkBurner.burn(
                                applicationContext,
                                jobId,
                                input,
                                output,
                                text,
                                result,
                            )
                        }
                    }
                    "wmProgress" -> {
                        val jobId = call.argument<String>("jobId") ?: ""
                        result.success(WatermarkBurner.progressOf(jobId))
                    }
                    "wmCancel" -> {
                        val jobId = call.argument<String>("jobId") ?: ""
                        WatermarkBurner.cancel(jobId)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        ttsEventChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            TTS_EVENT_CHANNEL,
        )
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, TTS_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "warmup" -> {
                        initTtsIfNeeded()
                        result.success(ttsReady)
                    }
                    "isReady" -> {
                        initTtsIfNeeded()
                        result.success(ttsReady)
                    }
                    "speak" -> {
                        val text = call.argument<String>("text")
                        val utteranceId = call.argument<String>("utteranceId")
                        if (text.isNullOrEmpty() || utteranceId.isNullOrEmpty()) {
                            result.error("args", "text & utteranceId wajib ada", null)
                        } else {
                            result.success(speakIndonesian(text, utteranceId))
                        }
                    }
                    "stop" -> {
                        runCatching { tts?.stop() }
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * Buat mesin TTS sekali saja dan arahkan ke suara Bahasa Indonesia yang
     * paling alami. Init TTS asinkron; sampai callback masuk, speak()
     * mengembalikan false dan Dart cukup melewati ujaran itu (cue berikutnya
     * mencoba lagi).
     */
    private fun initTtsIfNeeded() {
        if (tts != null) {
            return
        }
        tts = TextToSpeech(applicationContext) { status ->
            ttsReady = status == TextToSpeech.SUCCESS
            if (ttsReady) {
                tts?.setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build(),
                )
                // Laju dan nada normal (1.0): jangan dipipihkan atau
                // dipercepat, supaya ujaran terdengar alami dan tidak kaku
                // seperti robot.
                tts?.setSpeechRate(1.0f)
                tts?.setPitch(1.0f)
                ttsReady = applyIndonesianVoice()
                tts?.setOnUtteranceProgressListener(
                    object : UtteranceProgressListener() {
                        override fun onStart(utteranceId: String?) {}

                        override fun onDone(utteranceId: String?) {
                            if (utteranceId != null) {
                                postTtsEvent("onDone", utteranceId)
                            }
                        }

                        @Deprecated("Deprecated in Java")
                        override fun onError(utteranceId: String?) {
                            if (utteranceId != null) {
                                postTtsEvent("onError", utteranceId)
                            }
                        }

                        override fun onError(utteranceId: String?, errorCode: Int) {
                            if (utteranceId != null) {
                                postTtsEvent("onError", utteranceId)
                            }
                        }
                    },
                )
                Log.i(
                    TAG,
                    "TTS Indonesia siap=$ttsReady suara=${tts?.voice?.name}",
                )
            }
            postTtsEvent("ready", ttsReady)
        }
    }

    /** true bila [result] berarti bahasa berhasil dipasang ke mesin. */
    private fun isLanguageOk(result: Int?): Boolean =
        result != TextToSpeech.LANG_MISSING_DATA &&
            result != TextToSpeech.LANG_NOT_SUPPORTED

    /** true bila [voice] memakai data jaringan (umumnya paling alami). */
    private fun isNetworkVoice(voice: Voice): Boolean =
        voice.isNetworkConnectionRequired ||
            voice.name.contains("network", ignoreCase = true)

    /**
     * Pilih suara Indonesia terbaik yang tersedia di mesin.
     *
     * Urutan pilihan: kualitas suara tertinggi dulu; bila kualitas seri,
     * suara jaringan (mis. "id-id-x-...-network" milik Google) ditang—suara
     * jaringan jauh lebih alami daripada suara perangkat yang terdengar
     * kaku seperti AI. Bahasa dipasang dulu lewat locale-nya, lalu suara
     * spesifik disematkan di atasnya.
     *
     * Fallback berurutan: daftar suara → rantai locale (id-ID → id →
     * in-ID → in, kode ISO lama) → bahasa Indonesia apa pun yang tersedia.
     * Kembalikan false bila tidak ada suara Indonesia sama sekali: mesin
     * dinyatakan tidak siap, lebih baik tanpa sulih suara daripada teks
     * Indonesia dibacakan suara bahasa lain yang terdengar seperti robot
     * rusak.
     */
    private fun applyIndonesianVoice(): Boolean {
        val engine = tts ?: return false
        val candidates = (engine.voices ?: emptySet<Voice>())
            .filter { v -> v.locale.language == "id" || v.locale.language == "in" }
            .sortedWith(
                compareByDescending<Voice> { it.quality }
                    .thenByDescending { isNetworkVoice(it) },
            )
        for (voice in candidates) {
            val ok = runCatching {
                if (!isLanguageOk(engine.setLanguage(voice.locale))) {
                    return@runCatching false
                }
                engine.voice = voice
                engine.voice?.name == voice.name
            }.getOrDefault(false)
            if (ok) {
                return true
            }
        }
        val locales = listOf(
            Locale("id", "ID"),
            Locale("id"),
            Locale("in", "ID"),
            Locale("in"),
        )
        for (locale in locales) {
            if (isLanguageOk(engine.setLanguage(locale))) {
                return true
            }
        }
        engine.availableLanguages?.firstOrNull { locale ->
            locale.language == "id" || locale.language == "in"
        }?.let { locale ->
            return isLanguageOk(engine.setLanguage(locale))
        }
        return false
    }

    /** Ucapkan [text]; QUEUE_FLUSH menggantikan ujaran yang sedang berjalan. */
    private fun speakIndonesian(text: String, utteranceId: String): Boolean {
        initTtsIfNeeded()
        if (!ttsReady) {
            return false
        }
        val status = tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, utteranceId)
        return status == TextToSpeech.SUCCESS
    }

    /** Kirim event TTS ke Dart (callback TTS bukan main thread, jadi dipost). */
    private fun postTtsEvent(method: String, argument: Any) {
        Handler(Looper.getMainLooper()).post {
            ttsEventChannel?.invokeMethod(method, argument)
        }
    }

    override fun onDestroy() {
        runCatching {
            tts?.stop()
            tts?.shutdown()
        }
        tts = null
        ttsReady = false
        // Export watermark yang masih jalan saat activity ditutup: batalkan
        // agar tidak menulis file di belakang proses yang sekarat.
        // (jobId tidak dilacak di sini — cancel semua via job aktif.)
        runCatching { WatermarkBurner.cancelActiveJobs() }
        super.onDestroy()
    }

    /**
     * Penentuan lingkungan TV: Leanback adalah fitur deklarasi perangkat Android TV yang bersertifikat; TV box merek lain
     * Saat belum terverifikasi, fallback dari UiModeManager untuk TELEVISION. Keduanya di-OR.
     */
    private fun isTvEnvironment(): Boolean =
        packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
            (getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager)
                ?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION

    /**
     * Daftar kompatibilitas output video (issue #150): pada perangkat di daftar, OMX decoder vendor
     * Flutter default ImageReader Surface gagal mengalokasikan output buffer (error -1010),
     * Player fallback ke soft decode atau gagal saat memulai; setelah menggunakan cabang SurfaceTexture normal. Hanya ada
     * Untuk catatan riwayat pengujiannya perangkat dengan masalah serupa, tambahkan perangkat baru di sini sebutkan dasarnya:
     * - oneday/MIBOX4 (Mi Box S generasi pertama, issue #150 dilaporkan secara lokal oleh tester);
     * - sabrina（Chromecast with Google TV 4K，Amlogic awesome2，
     *   flutter/flutter#155355; Model perangkat ini tidak memiliki nilai MODEL yang pasti secara publik,
     *   Kode DEVICE itu sendiri unik, jadi hanya cocok berdasarkan DEVICE saja);
     * - NOH-AN01 / ALN-AL00 (Huawei Mate 40 Pro / Mate 60 Pro, Hisilicon
     *   Penyandi menolak negosiasi buffer ImageReader/AHB surface,
     *   flutter/flutter#188560、#195782）。
     * Diletakkan di native side agar Dart side bisa mendeteksi tanpa detail platform.
     */
    private fun isSurfaceCompatDevice(): Boolean =
        (Build.DEVICE == "oneday" && Build.MODEL == "MIBOX4") ||
            Build.DEVICE == "sabrina" ||
            Build.MODEL == "NOH-AN01" ||
            Build.MODEL == "ALN-AL00"

    /**
     * Set switch global SurfaceProducer Flutter engine: saat true instance yang dibuat setelahnya
     * SurfaceProducer menggunakan cabang SurfaceTexture (instance yang sudah dibuat tidak terkena dampak).
     * Harus direferensikan langsung saat kompilasi, tidak bisa menggunakan refleksi: pada build R8 kelas engine dan
     * Semua field diubah nama (issue #150 pengujian ulang kedua: nama kelas menjadi `e`, field menjadi `i`,
     * tidak bisa ditemukan field dengan refleksi nama aslinya dan exceptionnya diabaikan), dengan referensi langsung compiler akan
     * binding, upstream diubah nama maka build gagal langsung bukan gagal diam-diam.
     */
    private fun setForceSurfaceProducerGlTextures(enabled: Boolean) {
        FlutterRenderer.debugForceSurfaceProducerGlTextures = enabled
        Log.i(TAG, "forceSurfaceProducerGlTextures=$enabled")
    }

    /**
     * Paksa panggilan keyboard sistem (untuk TV, issue #135): di TV kotak input hanya fokus tapi keyboard tidak muncul,
     * Harus menggunakan SHOW_FORCED pada tampilan fokus saat ini untuk memaksa tampilan. Kembalikan apakah berhasil ditampilkan.
     * Catatan: Harus dipanggil di main thread, callback MethodChannel sudah di main thread.
     */
    private fun showKeyboard(): Boolean {
        val view = currentFocus ?: window?.decorView?.rootView ?: return false
        val imm = getSystemService(Context.INPUT_METHOD_SERVICE)
            as? InputMethodManager ?: return false
        return imm.showSoftInput(view, InputMethodManager.SHOW_FORCED)
    }

    /** Tidak ada izin aplikasi untuk Android 8.0 ke bawah, semuanya dianggap diizinkan. */
    private fun canRequestPackageInstalls(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            packageManager.canRequestPackageInstalls()

    /**
     * Salin file video lokal ke galeri sistem lewat MediaStore
     * (koleksi Movies, Android 10+). Tanpa izin tambahan: item media
     * dimiliki aplikasi penulisnya. Berjalan di thread belakang agar
     * penyalinan file besar tidak memblokir UI thread.
     */
    private fun saveVideoToGallery(
        path: String,
        displayName: String,
        album: String,
        result: MethodChannel.Result,
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            // Android 9 ke bawah perlu WRITE_EXTERNAL_STORAGE: lewati saja.
            result.success(false)
            return
        }
        Thread {
            var pendingUri: Uri? = null
            val ok = try {
                val resolver = contentResolver
                val safeAlbum = album.replace(Regex("[/\\\\]"), "_")
                val values = ContentValues().apply {
                    put(MediaStore.Video.Media.DISPLAY_NAME, displayName)
                    put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                    put(
                        MediaStore.Video.Media.RELATIVE_PATH,
                        "Movies/$safeAlbum",
                    )
                    put(MediaStore.Video.Media.IS_PENDING, 1)
                }
                val collection = MediaStore.Video.Media
                    .getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                val uri: Uri = resolver.insert(collection, values)
                    ?: throw IllegalStateException("insert MediaStore gagal")
                pendingUri = uri
                resolver.openOutputStream(uri)?.use { out ->
                    FileInputStream(path).use { input -> input.copyTo(out) }
                } ?: throw IllegalStateException("output stream null")
                values.clear()
                values.put(MediaStore.Video.Media.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
                pendingUri = null
                true
            } catch (error: Exception) {
                Log.e(TAG, "saveVideoToGallery gagal", error)
                false
            }
            // Gagal di tengah jalan: buang entri pending supaya galeri tidak
            // menampilkan video rusak berukuran 0 byte.
            if (!ok) {
                pendingUri?.let { runCatching { contentResolver.delete(it, null, null) } }
            }
            Handler(Looper.getMainLooper()).post { result.success(ok) }
        }.start()
    }

    /**
     * Hasil dialog izin penyimpanan lama: lanjutkan salinan yang menunggu.
     */
    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == LEGACY_STORAGE_REQUEST) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            Log.i(TAG, "legacy storage granted=$granted")
            val save = pendingLegacySave
            pendingLegacySave = null
            if (save != null) {
                if (granted) {
                    copyLegacyVideo(save.path, save.displayName, save.album, save.result)
                } else {
                    save.result.success(false)
                }
            }
        }
    }

    /**
     * Jalur Android 9 ke bawah: butuh izin penyimpanan lama. Bila belum
     * diizinkan, minta dulu — setelah user menjawab, penyalinan dilanjutkan
     * otomatis (balikan method call tetap diselesaikan sekali).
     */
    private fun saveVideoToGalleryLegacy(
        path: String,
        displayName: String,
        album: String,
        result: MethodChannel.Result,
    ) {
        if (!hasLegacyWritePermission()) {
            // Jangan menumpuk dua dialog: selesaikan yang pertama dengan false.
            pendingLegacySave?.result?.success(false)
            pendingLegacySave = PendingLegacySave(path, displayName, album, result)
            requestPermissions(
                arrayOf(android.Manifest.permission.WRITE_EXTERNAL_STORAGE),
                LEGACY_STORAGE_REQUEST,
            )
            return
        }
        copyLegacyVideo(path, displayName, album, result)
    }

    /**
     * Izin WRITE_EXTERNAL_STORAGE hanya relevan untuk Android 9-; API 23+
     * lewat checkSelfPermission, API 21-22 otomatis diberikan saat instalasi.
     */
    private fun hasLegacyWritePermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            return true
        }
        return checkSelfPermission(android.Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
            PackageManager.PERMISSION_GRANTED
    }

    /** Salin file ke folder Movies publik + pindai MediaScanner. */
    private fun copyLegacyVideo(
        path: String,
        displayName: String,
        album: String,
        result: MethodChannel.Result,
    ) {
        Thread {
            val ok = try {
                val moviesDir =
                    Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MOVIES)
                val safeAlbum = album.replace(Regex("[/\\\\]"), "_")
                val albumDir = File(moviesDir, "ApexDrama/$safeAlbum")
                if (!albumDir.exists() && !albumDir.mkdirs()) {
                    throw IllegalStateException("mkdirs gagal: ${albumDir.path}")
                }
                val outFile = uniqueLegacyFile(albumDir, displayName)
                FileInputStream(path).use { input ->
                    FileOutputStream(outFile).use { output -> input.copyTo(output) }
                }
                MediaScannerConnection.scanFile(
                    applicationContext,
                    arrayOf(outFile.absolutePath),
                    arrayOf("video/mp4"),
                    null,
                )
                true
            } catch (error: Exception) {
                Log.e(TAG, "saveVideoToGalleryLegacy gagal", error)
                false
            }
            Handler(Looper.getMainLooper()).post { result.success(ok) }
        }.start()
    }

    /**
     * Nama unik di folder galeri: kalau sudah ada file sama, tambah akhiran
     * " (1)", " (2)" dst. supaya episode berikutnya tidak menimpa.
     */
    private fun uniqueLegacyFile(dir: File, displayName: String): File {
        var candidate = File(dir, displayName)
        if (!candidate.exists()) {
            return candidate
        }
        val base = displayName.removeSuffix(".mp4")
        for (index in 1..999) {
            candidate = File(dir, "$base ($index).mp4")
            if (!candidate.exists()) {
                return candidate
            }
        }
        return File(dir, "$base-${System.currentTimeMillis()}.mp4")
    }

    /** Buka halaman pengaturan 'Instal Aplikasi Tidak Dikenal' untuk aplikasi ini; jika tidak dapat dibuka, kembalikan false. */
    private fun openInstallSettings(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return false
        }
        return try {
            startActivity(
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName"),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            true
        } catch (_: Exception) {
            false
        }
    }
}
