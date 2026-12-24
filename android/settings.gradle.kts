// Flutter 官方模板（3.24.5）等价配置：Kotlin DSL 版。
// flutter-plugin-loader 由 Flutter SDK 本地 includeBuild 提供（非远程仓库），
// 故 pluginManagement 里必须有 includeBuild($flutterSdkPath/packages/flutter_tools/gradle)。
// 仓库镜像放在 dependencyResolutionManagement（见下方），避免与 included build 冲突。
pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.PREFER_SETTINGS)
    repositories {
        // 国内镜像优先：腾讯云 Maven 镜像；Flutter 引擎产物（io.flutter:*）走 flutter-io 镜像
        //（插件通过 FLUTTER_STORAGE_BASE_URL 动态加仓，但 PREFER_SETTINGS 下 project 仓被忽略，
        //   故在此显式声明；ios/macOS 不受影响）；google()/mavenCentral() 保留官方兜底。
        maven { url = uri("https://mirrors.cloud.tencent.com/nexus/repository/maven-public/") }
        maven { url = uri("https://storage.flutter-io.cn/download.flutter.io") }
        google()
        mavenCentral()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "8.3.1" apply false
    id("org.jetbrains.kotlin.android") version "1.9.24" apply false
}

include(":app")
