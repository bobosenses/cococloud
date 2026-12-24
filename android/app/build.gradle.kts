import java.util.Properties
import java.io.FileInputStream

// 应用级 Gradle（Kotlin DSL）。applicationId 必须与 share_plus / 微信等
// 目标应用的包名规划一致；如需改包名，请同步修改此处 applicationId、
// android/app/src/main/kotlin 下的目录以及 MainActivity 的 package 声明。
plugins {
    id("com.android.application")
    id("kotlin-android")
    // Flutter 插件加载器（由 settings.gradle.kts 中的
    // dev.flutter.flutter-plugin-loader 提供）。
    id("dev.flutter.flutter-gradle-plugin")
}

// Release 签名：从 android/key.properties 读取（该文件 600 且被 .gitignore 忽略，
// 口令不进仓库）。文件不存在时 release 回退 debug 签名（仅本机验证，勿分发）。
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}

android {
    namespace = "com.example.pan_app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "25.1.8937393" // 插件要求（path_provider/share_plus/shared_preferences 均要 25.x），高于模板默认 23.x

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_1_8
        targetCompatibility = JavaVersion.VERSION_1_8
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_1_8.toString()
    }

    defaultConfig {
        // TODO: 在正式发布前替换为你的应用 ID（如 com.yourteam.panapp），
        // 并同步更新 Kotlin 包目录与 AndroidManifest 中的 applicationId 占位。
        applicationId = "com.example.pan_app"
        // Flutter 3.24+ 模板的 minSdk / targetSdk 均由 flutter 变量提供。
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            // 正式 release 使用 key.properties 中的 keystore 签名（可安装）；
            // key.properties 不存在时回退 debug（仅验证，勿分发）。
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

flutter {
    source = "../.."
}
