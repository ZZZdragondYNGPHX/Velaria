plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "app.velaria.velaria"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "app.velaria.velaria"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        ndk {
            // Match the Flutter engines and Rust cores shipped by this app.
            abiFilters.clear()
            abiFilters.addAll(setOf("arm64-v8a", "x86_64"))
        }
    }

    sourceSets.getByName("main") {
        System.getenv("VELARIA_ANDROID_JNI_LIBS")?.let { jniLibs.srcDir(it) }
        System.getenv("VELARIA_ANDROID_ASSETS")?.let { assets.srcDir(it) }
    }

    signingConfigs.getByName("debug") {
        System.getenv("VELARIA_ANDROID_DEBUG_KEYSTORE")?.let { storeFile = file(it) }
    }

    buildTypes {
        release {
            // Installable test build. sign-android-release.sh signs a separate distribution copy.
            signingConfig = signingConfigs.getByName("debug")
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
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
    implementation("androidx.core:core:1.17.0")
    // Flutter's test plugin exposes these to the debug app. Keep instrumentation
    // on the same versions as the app's consistent dependency resolution.
    debugImplementation("androidx.test:runner:1.6.2")
    debugImplementation("androidx.test:rules:1.6.1")
    androidTestImplementation("androidx.test:runner:1.6.2")
    androidTestImplementation("androidx.test:rules:1.6.1")
}
