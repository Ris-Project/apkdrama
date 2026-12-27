import java.io.FileInputStream
import java.io.InputStreamReader
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Konfigurasi tanda tangan rilis: android/key.properties (tidak masuk repo).
// File ini dibuat oleh CI setelah memulihkan keystore dari Secrets; di lokal diletakkan sendiri oleh developer.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    // Harus dibaca sebagai UTF-8: path keystore bisa berisi karakter Cina, Properties default ISO-8859-1 akan menyebabkan encoding error.
    keystoreProperties.load(
        InputStreamReader(FileInputStream(keystorePropertiesFile), Charsets.UTF_8)
    )
}

android {
    namespace = "com.apex.apexduanju"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // Wajib untuk flutter_local_notifications (java.time di API < 26):
        // core library desugaring menyediakan implementasinya saat build.
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.apex.apexduanju"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // Jika ada android/key.properties gunakan tanda tangan release tetap; tidak ada kembali ke debug
            // Hanya untuk pengembangan lokal (CI rilis akan secara eksplisit verifikasi keystore, tidak akan fallback).
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

// Pustaka desugaring: versi 2.x wajib untuk compileSdk 34+ (AGP akan
// memvalidasi kecocokan versi ini saat build release).
dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    // Bakar watermark "RiswanTSM" ke video unduhan (WatermarkBurner.kt):
    // Transformer merender ulang MP4 dengan overlay bitmap, hardware-
    // accelerated via MediaCodec — tanpa FFmpeg, APK hanya bertambah kecil.
    implementation("androidx.media3:media3-transformer:1.10.2")
    implementation("androidx.media3:media3-effect:1.10.2")
}
