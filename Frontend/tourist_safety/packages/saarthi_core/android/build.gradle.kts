group = "com.example.saarthi_core"
version = "0.1.0"

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

plugins {
    id("com.android.library")
}

// Configured through the new-DSL type: while android.newDsl=false (gradle.properties) the `android {}`
// accessor resolves to the deprecated legacy type. This form stays valid when that flag goes.
configure<com.android.build.api.dsl.LibraryExtension> {
    namespace = "com.example.saarthi_core"

    compileSdk = 37

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        minSdk = 26
    }

    testOptions {
        unitTests {
            all {
                it.useJUnitPlatform()
                it.outputs.upToDateWhen { false }
                it.testLogging {
                    events("passed", "skipped", "failed", "standardError")
                }
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-play-services:1.11.0")
    implementation("com.google.android.gms:play-services-location:21.4.0")
    implementation("androidx.work:work-runtime-ktx:2.12.0")
    implementation("androidx.exifinterface:exifinterface:1.4.2")
    // Google's own small models, kept by Play services: whose eyes are open, and what is on a photo.
    implementation("com.google.android.gms:play-services-mlkit-face-detection:17.1.0")
    implementation("com.google.android.gms:play-services-mlkit-image-labeling:16.0.8")
    // Runs the small model that tells a dish, a monument and a ticket apart (media/Eyes.kt).
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.32.0")

    testImplementation("org.jetbrains.kotlin:kotlin-test")
    // android.jar only stubs org.json; the real one lets the JSON codecs run on the JVM.
    testImplementation("org.json:json:20250517")
}
