import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The release key. The file is git-ignored and holds storeFile, storePassword, keyAlias and keyPassword.
val keyFile = rootProject.file("key.properties")
val keyProperties = Properties().apply { if (keyFile.exists()) keyFile.inputStream().use { load(it) } }

fun keyProperty(name: String): String =
    keyProperties.getProperty(name)?.takeIf { it.isNotBlank() } ?: error("$name is missing in ${keyFile.path}")

android {
    namespace = "com.simplytools.simplyphoto"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.simplytools.simplyphoto"
        minSdk = 29
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // The decoder for old MPEG-1 videos. See docs/dependencies.md.
    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    sourceSets.getByName("profile").res.srcDir("src/debug/res")

    signingConfigs {
        if (keyFile.exists()) {
            create("release") {
                storeFile = file(keyProperty("storeFile"))
                storePassword = keyProperty("storePassword")
                keyAlias = keyProperty("keyAlias")
                keyPassword = keyProperty("keyPassword")
            }
        }
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
        }
        // A test build too, so that it stands beside the released app and leaves its library alone.
        getByName("profile") {
            applicationIdSuffix = ".debug"
        }
        release {
            // Without key.properties, as in the CI, the debug key is used. Such a build is not for publishing.
            signingConfig = signingConfigs.getByName(if (keyFile.exists()) "release" else "debug")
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
    // Runs the image model of the auto-tagging. See docs/dependencies.md.
    implementation("com.google.ai.edge.litert:litert:2.5.0")
    // Plays AVI videos. The version video_player brings anyway: raise both together.
    implementation("androidx.media3:media3-exoplayer:1.9.2")
}
