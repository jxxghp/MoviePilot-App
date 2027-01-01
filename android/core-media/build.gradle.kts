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
        minSdk = 28
        externalNativeBuild {
            cmake {
                // 原生蓝光引擎使用各发布架构的 libbluray 及 UDF 静态库。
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
    api(libs.media3.common)
    api(libs.media3.session)
    api(libs.media3.exoplayer)
    api(libs.media3.hls)
    api(libs.media3.datasource.okhttp)
    api(libs.media3.ui)
    implementation(libs.media3.ffmpeg.decoder)
    implementation(libs.mpv.libmpv) {
        // 统一使用工程 Kotlin 插件提供的标准库。
        exclude(group = "org.jetbrains.kotlin", module = "kotlin-stdlib")
    }
    testImplementation(libs.junit)
    testImplementation("com.squareup.okhttp3:mockwebserver:4.12.0")
}
