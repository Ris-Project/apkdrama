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
 * 仅用于应用内更新：查询「安装未知应用」授权状态并跳转授权页。
 * 实际安装仍交给系统安装器（open_filex 拉起）。
 * 另有设备环境通道：区分安卓手机 / 平板与电视 / 盒子（电视遥控模式默认值）。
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
        // Bakar watermark SEJAJAR satu baris "Wartamax Episode N • RiswanTSM"
        // ke video unduhan (Media3 Transformer). wmBurn: input→output dirender
        // ulang dengan overlay, selesai asinkron; permintaan saat ada export
        // berjalan masuk antrean, tidak ditolak. wmProgress: 0..1;
        // wmCancel: batalkan export yang sedang jalan / masih antre.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, WM_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "wmBurn" -> {
                        val input = call.argument<String>("input")
                        val output = call.argument<String>("output")
                        val text = call.argument<String>("text") ?: "RiswanTSM"
                        // Teks episode "Wartamax Episode N" (ikut episode yang
                        // diunduh); digabung SEJAJAR dengan text jadi satu
                        // baris tengah-atas. Kosong = hanya text yang dirender.
                        val topText = call.argument<String>("topText") ?: ""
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
                                topText,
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
     * Buat mesin TTS sekali saja dan arahkan ke Bahasa Indonesia. Init TTS
     * asinkron; sampai callback masuk, speak() mengembalikan false dan Dart
     * cukup melewati ujaran itu (cue berikutnya mencoba lagi).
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
                val result = tts?.setLanguage(Locale("id", "ID"))
                if (
                    result == TextToSpeech.LANG_MISSING_DATA ||
                    result == TextToSpeech.LANG_NOT_SUPPORTED
                ) {
                    // Data suara Indonesia belum terpasang: pakai bahasa
                    // default perangkat daripada gagal total.
                    tts?.language = Locale.getDefault()
                }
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
            }
            postTtsEvent("ready", ttsReady)
        }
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
     * 电视类环境判定：Leanback 是 Android TV 认证设备的声明特性；杂牌盒子
     * 没过认证时，UiModeManager 报的 TELEVISION 兜底。两者取 OR。
     */
    private fun isTvEnvironment(): Boolean =
        packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
            (getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager)
                ?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION

    /**
     * 视频输出兼容名单（issue #150）：名单机型的厂商 OMX 解码器向
     * Flutter 默认的 ImageReader Surface 分配输出缓冲失败（报 -1010），
     * 播放器回退软解或起播失败；走 SurfaceTexture 分支后正常。只放有
     * 同类故障实测记录的机型，新增机型在此追加并注明依据：
     * - oneday/MIBOX4（Mi Box S 一代，issue #150 本地报告者实测）；
     * - sabrina（Chromecast with Google TV 4K，Amlogic awesome2，
     *   flutter/flutter#155355；该机型无公开确切的 MODEL 值，
     *   DEVICE 代号本身唯一，故只按 DEVICE 匹配）；
     * - NOH-AN01 / ALN-AL00（华为 Mate 40 Pro / Mate 60 Pro，海思
     *   解码器对 ImageReader/AHB 表面协商缓冲被拒，
     *   flutter/flutter#188560、#195782）。
     * 放在原生侧是让 Dart 侧探测保持无平台细节。
     */
    private fun isSurfaceCompatDevice(): Boolean =
        (Build.DEVICE == "oneday" && Build.MODEL == "MIBOX4") ||
            Build.DEVICE == "sabrina" ||
            Build.MODEL == "NOH-AN01" ||
            Build.MODEL == "ALN-AL00"

    /**
     * 置位 Flutter 引擎的 SurfaceProducer 全局开关：true 时此后创建的
     * SurfaceProducer 走 SurfaceTexture 分支（已创建的实例不受影响）。
     * 必须编译期直引、不能用反射：release 构建经 R8 混淆后引擎类与
     * 字段都被改名（issue #150 二轮复测实证：类名变 `e`、字段变 `i`，
     * 按原名反射找不到字段且异常被吞），直引则由编译器在构建期
     * 绑定、上游改名时构建直接失败而非静默失效。
     */
    private fun setForceSurfaceProducerGlTextures(enabled: Boolean) {
        FlutterRenderer.debugForceSurfaceProducerGlTextures = enabled
        Log.i(TAG, "forceSurfaceProducerGlTextures=$enabled")
    }

    /**
     * 强制调起系统软键盘（电视端，issue #135）：电视上输入框只聚焦不弹键盘，
     * 必须对当前焦点视图用 SHOW_FORCED 强行显示。返回是否成功显示。
     * 注意：必须在主线程调用，MethodChannel 回调本来就在主线程。
     */
    private fun showKeyboard(): Boolean {
        val view = currentFocus ?: window?.decorView?.rootView ?: return false
        val imm = getSystemService(Context.INPUT_METHOD_SERVICE)
            as? InputMethodManager ?: return false
        return imm.showSoftInput(view, InputMethodManager.SHOW_FORCED)
    }

    /** Android 8.0 以下无按应用授权，一律视为已授权。 */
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

    /** 打开本应用的「安装未知应用」设置页；无法打开返回 false。 */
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
