plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
}

// 严格对齐主 App 的 ABI 过滤与签名策略，确保 Android TV 包与手机包共享同一 Rust 内核与发布证书。
val requestedAbiFilters = (project.findProperty("MOVIEPILOT_ABI_FILTERS") as String?)
    ?.split(",")
    ?.map { it.trim() }
    ?.filter { it.isNotEmpty() }
    .orEmpty()
val detectedRustAbis = file("../core-rust-bridge/src/main/jniLibs")
    .listFiles()
    ?.filter { dir -> dir.isDirectory && File(dir, "libmoviepilot_core.so").isFile }
    ?.map { it.name }
    ?.sorted()
    .orEmpty()
val effectiveAbiFilters = when {
    requestedAbiFilters.isNotEmpty() -> requestedAbiFilters
    detectedRustAbis.isNotEmpty() -> detectedRustAbis
    else -> listOf("arm64-v8a")
}

val releaseKeystorePath = System.getenv("ANDROID_KEYSTORE_PATH")?.trim().orEmpty()
val releaseKeystoreFile = releaseKeystorePath.takeIf { it.isNotEmpty() }?.let { file(it) }
val hasReleaseKeystore = releaseKeystoreFile != null && releaseKeystoreFile.isFile

android {
    namespace = "com.moviepilot.tv"
    compileSdk = 36
    buildToolsVersion = "36.0.0"

    defaultConfig {
        applicationId = "com.moviepilot.app.tv"
        minSdk = 28
        targetSdk = 35
        versionCode = (project.findProperty("MOVIEPILOT_VERSION_CODE") as String?)?.toIntOrNull() ?: 2020053
        versionName = (project.findProperty("MOVIEPILOT_VERSION_NAME") as String?) ?: "2.2.0"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"

        ndk {
            abiFilters.addAll(effectiveAbiFilters)
        }
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                storeFile = releaseKeystoreFile
                storePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD").orEmpty()
                keyAlias = System.getenv("ANDROID_KEY_ALIAS").orEmpty()
                keyPassword = System.getenv("ANDROID_KEY_PASSWORD").orEmpty()
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            isMinifyEnabled = false
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
    buildFeatures {
        compose = true
        buildConfig = true
    }
}

dependencies {
    implementation(project(":core-rust-bridge"))
    implementation(project(":design-system"))
    implementation(project(":core-media"))

    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.lifecycle.runtime.ktx)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.activity.compose)
    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.ui.graphics)
    implementation(libs.androidx.compose.material3)
    implementation(libs.androidx.compose.material.icons)
    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.kotlinx.serialization.json)
    implementation(libs.coil.compose)
    implementation(libs.okhttp)
    implementation(libs.zxing.core)
    implementation(libs.media3.common)

    testImplementation(libs.junit)
    androidTestImplementation(platform(libs.androidx.compose.bom))
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
    androidTestImplementation("com.squareup.okhttp3:mockwebserver:${libs.versions.okhttp.get()}")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
}
