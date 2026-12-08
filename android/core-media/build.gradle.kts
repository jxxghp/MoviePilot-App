plugins {
    alias(libs.plugins.android.library)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
}

android {
    namespace = "com.moviepilot.media"
    compileSdk = 36
    buildToolsVersion = "36.0.0"
    defaultConfig {
        minSdk = 29
        externalNativeBuild {
            cmake {
                // 原生蓝光引擎：arm64 用预编译 libbluray，其它 ABI 构建空壳。
                arguments += listOf("-DANDROID_TOOLCHAIN=clang")
            }
        }
    }
    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    buildFeatures { compose = true }
}

dependencies {
    api(project(":design-system"))
    api(project(":core-rust-bridge"))
    api(libs.coil.compose)
    api(libs.media3.exoplayer)
    api(libs.media3.exoplayer.hls)
    api(libs.media3.exoplayer.dash)
    api(libs.media3.datasource.okhttp)
    api(libs.media3.ui)
    api(libs.media3.session)
    implementation(libs.media3.ffmpeg.decoder)
    implementation(libs.mpv.libmpv)
    testImplementation(libs.junit)
    testImplementation("com.squareup.okhttp3:mockwebserver:4.12.0")
}
