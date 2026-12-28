import java.util.Base64

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
}

// Client-IDs sind öffentlich. Leere Felder zeigt die App als „noch nicht freigeschaltet".
val clientIds = mapOf(
    "TRAKT_CLIENT_ID" to "XTOVYuVxwbRN2IEl8QXc5WdhKLV1I9Bhac51AcDdVZs",
    "SIMKL_CLIENT_ID" to "c4e66a54c09332768eeb0da1397edd7e757b4fa7739106b7d41c698cf4e45dc7",
    "WETRAKR_CLIENT_ID" to "3d1f20bd421bcd063b0809a239601283",
    "ANILIST_CLIENT_ID" to "61885",
    "MAL_CLIENT_ID" to "",
)

android {
    namespace = "app.pluuu.player"
    compileSdk { version = release(37) { minorApiLevel = 2 } }

    defaultConfig {
        applicationId = "app.pluuu.player"
        minSdk = 23
        targetSdk = 36
        // Android nimmt eine neue Fassung nur an, wenn diese Zahl steigt.
        versionCode = 70
        versionName = "0.7.0"
        clientIds.forEach { (name, value) -> buildConfigField("String", name, "\"$value\"") }
        // Fire TV Sticks rechnen mit 32 Bit, neue Handys mit 64. Die beiden x86-Fassungen brauchen Chromebooks und die Emulatoren.
        ndk.abiFilters += listOf("armeabi-v7a", "arm64-v8a", "x86", "x86_64")
    }

    // Der Schlüssel liegt nie im Repo. In der Cloud kommt er aus den Secrets, ohne ihn entsteht nur eine Testfassung.
    val key = System.getenv("ANDROID_KEY").orEmpty()
    signingConfigs {
        if (key.isNotEmpty()) create("release") {
            storeFile = layout.buildDirectory.file("schluessel.p12").get().asFile.apply {
                parentFile.mkdirs()
                writeBytes(Base64.getMimeDecoder().decode(key))
            }
            storeType = "PKCS12"
            storePassword = System.getenv("ANDROID_KEY_PASSWORD")
            keyAlias = "pluuu"
            keyPassword = System.getenv("ANDROID_KEY_PASSWORD")
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
        }
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    // Dieselbe Schrift wie in der Windows-App.
    sourceSets.getByName("main").assets.directories.add("../../Windows/App/Assets/Schrift")

    packaging.resources.excludes += setOf("META-INF/*.version", "META-INF/{AL2.0,LGPL2.1}", "DebugProbesKt.bin")
    dependenciesInfo.includeInApk = false
}

kotlin {
    jvmToolchain(17)
    compilerOptions.optIn.addAll("kotlinx.serialization.ExperimentalSerializationApi", "androidx.media3.common.util.UnstableApi")
}

dependencies {
    implementation(project(":kit"))
    // Eigener Bau mit LGPL-Einstellungen, siehe Android/Scripts/ffmpeg.sh.
    implementation(fileTree("libs") { include("*.aar") })
    implementation(libs.core)
    implementation(libs.activity)
    implementation(libs.coroutines.android)
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.foundation)
    implementation(libs.compose.material3)
    implementation(libs.media3.exoplayer)
    implementation(libs.media3.hls)
    implementation(libs.media3.okhttp)
    implementation(libs.media3.session)
    implementation(libs.media3.ui)
    implementation(libs.coil.compose)
    implementation(libs.coil.okhttp)
}
