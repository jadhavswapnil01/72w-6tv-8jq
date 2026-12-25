// android/app/build.gradle.kts
import java.util.Properties

val localProps = Properties().apply {
    val f = rootProject.file("local.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}
// Release signing: android/key.properties (storeFile, storePassword, keyAlias, keyPassword) written by CI or by the
// owner. Without it the release build is signed with the debug key, as local builds always were.
val keyProps = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}
fun secret(name: String): String = System.getenv(name) ?: localProps.getProperty(name) ?: ""

// "Saarthi Test": a copy that is installed beside the real app and believes a made-up position, for trying whole
// trips without going there: SAARTHI_TRIAL=1 flutter run (never a release). It needs its own app id in
// google-services.json and in the Maps key's list of allowed apps.
val trial = System.getenv("SAARTHI_TRIAL") == "1"

plugins {
    id("com.android.application")
    // Kotlin is built in (AGP 9). The Flutter Gradle Plugin must come after the Android plugin.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

dependencies {
    implementation(platform("com.google.firebase:firebase-bom:35.2.0"))
    implementation("com.google.firebase:firebase-messaging")

    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
}

// Configured through the new-DSL type: while android.newDsl=false (gradle.properties) the `android {}`
// accessor resolves to the deprecated legacy type. This form stays valid when that flag goes.
configure<com.android.build.api.dsl.ApplicationExtension> {
    // CRITICAL FIX: Fixed namespace to match manifest
    namespace = "com.example.untitled4"
    compileSdk = 37
    ndkVersion = "28.2.13676358"

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }


    defaultConfig {
        // CRITICAL FIX: Ensure applicationId matches namespace and manifest
        applicationId = "com.example.untitled4"
        // https only unless a build type says otherwise (debug does); the profile build inherits this.
        manifestPlaceholders["usesCleartextTraffic"] = "false"
        minSdk = 26 // Saarthi: API 26+ (LiteRT-LM needs 30+, MediaPipe path below that)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        
        // CRITICAL FIX: Optimize for LLM performance
                ndk {
            // llama.cpp / LiteRT-LM ship no armeabi-v7a; x86_64 for emulators
            abiFilters += listOf("arm64-v8a", "x86_64")
        }
        
        vectorDrawables {
            useSupportLibrary = true
        }

        manifestPlaceholders["MAPS_API_KEY"] = secret("MAPS_API_KEY")
        manifestPlaceholders["appLabel"] = "Saarthi"
        resValue("string", "saarthi_app_id", applicationId!!)
    }
    
    // CRITICAL FIX: Enhanced packaging options for native libraries
    packaging {
        jniLibs {
            useLegacyPackaging = true
            // ✅ Handle MediaPipe libraries
            pickFirsts += listOf(
                "**/libc++_shared.so",
                "**/libjsc.so",
                "**/libmediapipe_jni.so",  // MediaPipe
                "**/libopencv_java4.so",    // OpenCV
                "**/libtensorflowlite_jni.so", // TensorFlow Lite
            )
        }
        resources {
            excludes += listOf(
                "/META-INF/{AL2.0,LGPL2.1}",
                "META-INF/DEPENDENCIES",
                "META-INF/LICENSE",
                "META-INF/LICENSE.txt",
                "META-INF/license.txt",
                "META-INF/NOTICE",
                "META-INF/NOTICE.txt",
                "META-INF/notice.txt",
                "META-INF/ASL2.0"
            )
        }
    }

    buildFeatures {
        resValues = true
    }

    signingConfigs {
        if (keyProps.getProperty("storeFile") != null) {
            create("release") {
                storeFile = rootProject.file(keyProps.getProperty("storeFile"))
                storePassword = keyProps.getProperty("storePassword")
                keyAlias = keyProps.getProperty("keyAlias")
                keyPassword = keyProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
            manifestPlaceholders["usesCleartextTraffic"] = "false"
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
        debug {
            isDebuggable = true
            manifestPlaceholders["usesCleartextTraffic"] = "true"
            isMinifyEnabled = false
        }
        if (trial) configureEach {
            if (name != "release") {
                applicationIdSuffix = ".trial"
                manifestPlaceholders["appLabel"] = "Saarthi Test"
                resValue("string", "saarthi_app_id", "com.example.untitled4.trial")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

// What no phone can use stays out of the release: x86_64 is only there for emulators (a release has no Flutter engine for it), and
// the models need a 64-bit phone.
androidComponents {
    onVariants(selector().withBuildType("release")) {
        it.packaging.jniLibs.excludes.addAll("lib/x86_64/**", "lib/armeabi-v7a/libonnxruntime*.so")
    }
}

flutter {
    source = "../.."
}

gradle.taskGraph.whenReady {
    if (allTasks.any { it.name.contains("Release", ignoreCase = true) } && secret("MAPS_API_KEY").isEmpty()) {
        throw GradleException("MAPS_API_KEY is not set (android/local.properties or environment; in CI the MAPS_API_KEY secret).")
    }
}