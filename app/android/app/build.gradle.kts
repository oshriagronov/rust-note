import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Flutter passes each --dart-define as a base64-encoded Gradle property.
val play = providers.gradleProperty("dart-defines").orNull.orEmpty()
    .split(",").any { String(Base64.getDecoder().decode(it)) == "RN_PLAY=true" }

android {
    sourceSets.getByName("main") {
        val channel = if (play) "play" else "direct"
        kotlin.srcDir("src/$channel/kotlin")
        res.srcDir("src/$channel/res")
    }
    if (play) {
        // Some plugins ship additional ABIs without a matching Flutter or Rust runtime.
        packaging.jniLibs.excludes.addAll(listOf("**/armeabi-v7a/**", "**/x86/**", "**/x86_64/**"))
        sourceSets.getByName("release").manifest.srcFile("src/play/AndroidManifest.xml")
    }

    namespace = "org.rustnote.rust_note"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "org.rustnote.rust_note"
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

    buildTypes {
        release {
            // Keep Play bundles unsigned until the separate upload signing step.
            if (!play) signingConfig = signingConfigs.getByName("debug")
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
