import java.net.URI

plugins {
    id("com.android.library")
    id("org.jetbrains.kotlin.android")
}

val pluginName = "IdolPose"
val pluginPackageName = "com.idoldancebattle.pose"
val godotVersion = "4.8.0.stable"
val poseModel = (findProperty("poseModel") as String?) ?: "full"

android {
    namespace = pluginPackageName
    compileSdk = 35

    buildFeatures {
        buildConfig = true
    }

    defaultConfig {
        minSdk = 24
        manifestPlaceholders["godotPluginName"] = pluginName
        manifestPlaceholders["godotPluginPackageName"] = pluginPackageName
        buildConfigField("String", "GODOT_PLUGIN_NAME", "\"$pluginName\"")
        buildConfigField("String", "POSE_MODEL_ASSET", "\"pose_landmarker_$poseModel.task\"")
        consumerProguardFiles("consumer-rules.pro")
    }

    buildTypes {
        // Test ads in debug builds, real ads only in release builds (IDs in gradle.properties).
        // tools/validate_camera.py (C012) checks the finished AARs and APKs.
        for ((type, prefix) in listOf("debug" to "admobTest", "release" to "admob")) {
            getByName(type) {
                val appId = property("${prefix}AppId") as String
                manifestPlaceholders["admobAppId"] = appId
                buildConfigField("String", "ADMOB_APP_ID", "\"$appId\"")
                buildConfigField("String", "ADMOB_REWARDED_UNIT", "\"${property("${prefix}RewardedUnit")}\"")
            }
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    androidResources {
        // MediaPipe memory-maps the model, so it must not be compressed inside the APK.
        noCompress += "task"
    }
}

dependencies {
    // Provided by the Godot app at runtime.
    compileOnly("org.godotengine:godot:$godotVersion")

    // Keep in sync with DEPENDENCIES in addons/idol_pose/plugin.gd.
    implementation("androidx.core:core:1.13.1")
    implementation("androidx.camera:camera-core:1.4.2")
    implementation("androidx.camera:camera-camera2:1.4.2")
    implementation("androidx.camera:camera-lifecycle:1.4.2")
    implementation("androidx.lifecycle:lifecycle-runtime:2.8.7")
    // Google Play needs 16 KB-aligned native code: MediaPipe 0.10.26+ has it, 0.10.21 didn't.
    // Since 0.10.33 the native library is libmediapipe_tasks_jni.so from tasks-core (a dependency
    // of tasks-vision). After an update, check the exported APK (docs/BUILD_FOR_ANDROID.md).
    // Note: MediaPipe Tasks always sends anonymous usage stats (app id/version, task type,
    // latencies; no images or landmarks) via com.google.android.datatransport, which also adds the
    // INTERNET and ACCESS_NETWORK_STATE permissions. Still the case in 0.10.35, with no switch to
    // turn it off. Disclose it in the privacy policy; see docs/WHAT_YOU_NEED.md.
    implementation("com.google.mediapipe:tasks-vision:0.10.35")
    // Google's ad library (GMA Next-Gen), for the Watch Ads button only. It brings Google's consent
    // library (user-messaging-platform) with it.
    implementation("com.google.android.libraries.ads.mobile.sdk:ads-mobile-sdk:1.7.0")
}

// Download the MediaPipe pose model into the plugin's assets (once).
val downloadPoseModel by tasks.registering {
    val modelFile = file("src/main/assets/pose_landmarker_$poseModel.task")
    val url = "https://storage.googleapis.com/mediapipe-models/pose_landmarker/" +
        "pose_landmarker_$poseModel/float16/latest/pose_landmarker_$poseModel.task"
    outputs.file(modelFile)
    doLast {
        if (!modelFile.exists()) {
            modelFile.parentFile.mkdirs()
            logger.lifecycle("Downloading $url")
            URI(url).toURL().openStream().use { input -> modelFile.outputStream().use { input.copyTo(it) } }
        }
    }
}
tasks.named("preBuild") { dependsOn(downloadPoseModel) }

// Copy the built AARs into the Godot project so the export plugin can find them.
val addonBin = rootProject.file("../addons/idol_pose/bin")
val copyDebugAar by tasks.registering(Copy::class) {
    from(layout.buildDirectory.dir("outputs/aar")) { include("plugin-debug.aar") }
    rename { "$pluginName-debug.aar" }
    into(addonBin)
}
val copyReleaseAar by tasks.registering(Copy::class) {
    from(layout.buildDirectory.dir("outputs/aar")) { include("plugin-release.aar") }
    rename { "$pluginName-release.aar" }
    into(addonBin)
}
tasks.named("assemble").configure { finalizedBy(copyDebugAar, copyReleaseAar) }
