plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.huami.awe"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.huami.awe"
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

    }

    buildTypes {
        release {
            // 体验包沿用 debug 签名，可直接安装真机测试
            signingConfig = signingConfigs.getByName("debug")
            // 关闭 R8 压缩：webview_flutter / video_player / path_provider 依赖反射注册，
            // 无 proguard 规则时开启 minify 会被裁掉导致登录失败或播放崩溃
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

flutter {
    source = "../.."
}
