import java.io.File
import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile: File = rootProject.file("key.properties")
var resolvedReleaseStoreFile: File? = null
val hasReleaseSigningConfig: Boolean = if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { stream ->
        keystoreProperties.load(stream)
    }
    val storePath = keystoreProperties.getProperty("storeFile")?.trim().orEmpty()
    val storePassword = keystoreProperties.getProperty("storePassword")?.trim().orEmpty()
    val keyAlias = keystoreProperties.getProperty("keyAlias")?.trim().orEmpty()
    val keyPassword = keystoreProperties.getProperty("keyPassword")?.trim().orEmpty()
    if (storePath.isNotEmpty() &&
        storePassword.isNotEmpty() &&
        keyAlias.isNotEmpty() &&
        keyPassword.isNotEmpty()
    ) {
        val candidate = file(storePath).let { localFile ->
            if (localFile.exists()) localFile else rootProject.file(storePath)
        }
        if (candidate.exists()) {
            resolvedReleaseStoreFile = candidate
            true
        } else {
            false
        }
    } else {
        false
    }
} else {
    false
}

android {
    namespace = "com.fulook.fulook"
    // permission_handler_android (^13.0.2) requires compileSdk >= 37.
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.fulook.fulook"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = maxOf(flutter.minSdkVersion, 21)
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseSigningConfig) {
            create("release") {
                storeFile = resolvedReleaseStoreFile
                storePassword = keystoreProperties.getProperty("storePassword")?.trim()
                keyAlias = keystoreProperties.getProperty("keyAlias")?.trim()
                keyPassword = keystoreProperties.getProperty("keyPassword")?.trim()
            }
        }
    }

    buildTypes {
        debug {
            val isSplitPerAbi = project.findProperty("split-per-abi")?.toString()?.toBoolean() == true
            if (!isSplitPerAbi) {
                ndk {
                    abiFilters += listOf("armeabi-v7a", "arm64-v8a", "x86_64")
                }
            }
        }
        release {
            val isSplitPerAbi = project.findProperty("split-per-abi")?.toString()?.toBoolean() == true
            if (!isSplitPerAbi) {
                ndk {
                    abiFilters.clear()
                    abiFilters += listOf("armeabi-v7a", "arm64-v8a")
                }
            }
            // Use release signing when android/key.properties & keystore exist;
            // fail fast in CI and warn locally before falling back to debug signing.
            signingConfig = if (hasReleaseSigningConfig) {
                signingConfigs.getByName("release")
            } else if (System.getenv("CI") == "true") {
                throw GradleException(
                    "Release signing config missing in CI (check android/key.properties & keystore)."
                )
            } else {
                logger.warn(
                    "WARNING: android/key.properties or release keystore missing; falling back to debug signing for local release build."
                )
                signingConfigs.getByName("debug")
            }
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
}

androidComponents {
    onVariants(selector().withBuildType("release")) { variant ->
        val isSplitPerAbi = project.findProperty("split-per-abi")?.toString()?.toBoolean() == true
        if (!isSplitPerAbi) {
            // Strip emulator-only x86/x86_64 native libraries from universal release
            // builds while keeping debug builds runnable on x86_64 emulators.
            variant.packaging.jniLibs.excludes.addAll("**/x86/**", "**/x86_64/**")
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

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    val media3Version = "1.9.2"
    implementation("androidx.media3:media3-transformer:$media3Version")
    implementation("androidx.media3:media3-effect:$media3Version")
    implementation("androidx.media3:media3-common:$media3Version")
    implementation("androidx.camera:camera-view:1.5.3")
    implementation("androidx.camera:camera-camera2:1.5.3")
    implementation("androidx.camera:camera-lifecycle:1.5.3")
    implementation("androidx.window:window:1.5.1")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.8.7")
    implementation("androidx.core:core-location-altitude:1.0.1")
    implementation("com.google.android.play:app-update:2.1.0")
}
