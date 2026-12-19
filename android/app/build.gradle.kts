import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// 发布签名从 android/key.properties 读取；该文件和 .jks 都不进版本库。
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
val hasReleaseKeystore = keystorePropertiesFile.exists()
if (hasReleaseKeystore) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

// 正式发布默认只打 arm64-v8a；显式 --target-platform android-x64 时给模拟器出 x64 包。
val requestedPlatforms = (project.findProperty("target-platform") as String?)
    ?.split(",")?.map { it.trim() }?.filter { it.isNotEmpty() } ?: emptyList()
val targetAbi =
    if (requestedPlatforms.isNotEmpty() && requestedPlatforms.all { it == "android-x64" }) {
        "x86_64"
    } else {
        "arm64-v8a"
    }

android {
    namespace = "com.joker.nongda"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.joker.nongda"
        // flutter_secure_storage 的 EncryptedSharedPreferences 要求 API 23+，
        // Flutter 自带的默认值已高于此，这里显式钉住避免将来漂移。
        minSdk = maxOf(flutter.minSdkVersion, 23)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        ndk {
            // 只保留 targetAbi 一个 ABI。不写这句时，依赖里自带的
            // libdartjni.so 会把其他 ABI 目录也塞进 APK，
            // 而这些目录缺 libflutter.so、libapp.so，形成"声明多个 ABI、
            // 只有 1 个完整"的矛盾包，部分安装器会据此判定 APK 损坏。
            abiFilters += listOf(targetAbi)
        }
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig =
                if (hasReleaseKeystore) {
                    signingConfigs.getByName("release")
                } else {
                    // 缺少 key.properties 时退回 debug 签名，保证本机仍能出包。
                    signingConfigs.getByName("debug")
                }
        }
    }

    // 依赖 AAR 里残留的非目标 ABI 目录只有 libdartjni.so，缺引擎库，
    // 整包剔除，保证 APK 只声明 targetAbi 并保持体积小、安装稳定。
    packaging {
        jniLibs {
            excludes += listOf("lib/armeabi-v7a/**", "lib/x86_64/**", "lib/arm64-v8a/**")
                .filter { it != "lib/$targetAbi/**" }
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
