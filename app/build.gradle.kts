plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.dilip.carobd"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.dilip.carobd"
        minSdk = 24
        targetSdk = 36
        versionCode = 64
        versionName = "4.37.3"
        // Google Play build: gradle bundleRelease -Pgated=true locks the Pro features; the sideload APK stays unlocked
        buildConfigField("boolean", "GATED", (project.findProperty("gated")?.toString() ?: "false"))
    }

    signingConfigs {
        // Fixed key for sideload APKs so every new version installs over the previous one.
        create("sideload") {
            storeFile = file("signing/sideload.jks"); storePassword = "drvittu-sideload"; keyAlias = "sideload"; keyPassword = "drvittu-sideload"
        }
        // Fixed key for sideload APKs (from the SIDELOAD_* secrets) so every new version installs over the previous one.
        create("sideload") {
            val ks = System.getenv("SIDELOAD_KEYSTORE_FILE")
            if (ks != null) { storeFile = file(ks); storePassword = System.getenv("SIDELOAD_STORE_PASSWORD"); keyAlias = System.getenv("SIDELOAD_KEY_ALIAS"); keyPassword = System.getenv("SIDELOAD_KEY_PASSWORD") }
        }
        create("upload") {
            val ks = System.getenv("UPLOAD_KEYSTORE_FILE")
            if (ks != null) { storeFile = file(ks); storePassword = System.getenv("UPLOAD_STORE_PASSWORD"); keyAlias = System.getenv("UPLOAD_KEY_ALIAS"); keyPassword = System.getenv("UPLOAD_KEY_PASSWORD") }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            // Signed with the debug key so the release APK installs directly.
            // APK: debug key (sideload). Play bundle: your upload key from the UPLOAD_* secrets.
            val bundling = gradle.startParameter.taskNames.any { it.contains("bundle", ignoreCase = true) }
            signingConfig = if (bundling && System.getenv("UPLOAD_KEYSTORE_FILE") != null) signingConfigs.getByName("upload") else if (System.getenv("SIDELOAD_KEYSTORE_FILE") != null) signingConfigs.getByName("sideload") else signingConfigs.getByName("sideload")
        }
    }

    buildFeatures { buildConfig = true }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
    testOptions {
        unitTests {
            isIncludeAndroidResources = true
            all {
                it.maxHeapSize = "3g"
                it.systemProperty("robolectric.logging.enabled", "false")
                it.testLogging { events("failed", "skipped"); showStandardStreams = false }
            }
        }
    }
    lint {
        abortOnError = false
        checkReleaseBuilds = false
    }
}

dependencies {
    // Android Auto (Car App Library) – the only external library
    implementation("androidx.car.app:app:1.4.0")
    // Google Play Billing (Pro unlock: lifetime + yearly)
    implementation("com.android.billingclient:billing:7.1.1")
    // simulation tests (run on CI): Robolectric runs the real app on the JVM against an emulated ELM327 car
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.12.2")
}
