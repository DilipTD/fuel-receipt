plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
}

android {
    namespace = "com.dilip.carobd"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.dilip.carobd"
        minSdk = 24
        targetSdk = 36
        versionCode = 217
        versionName = "5.89.0"
        // Google Play build: gradle bundleRelease -Pgated=true locks the Pro features; the sideload APK stays unlocked
        buildConfigField("boolean", "GATED", (project.findProperty("gated")?.toString() ?: "false"))
    }

    signingConfigs {
        // Fixed key for sideload APKs so every new version installs over the previous one.
        create("sideload") {
            storeFile = file("signing/sideload.jks"); storePassword = "drvittu-sideload"; keyAlias = "sideload"; keyPassword = "drvittu-sideload"
        }
        create("upload") {
            val ks = System.getenv("UPLOAD_KEYSTORE_FILE")
            if (ks != null) { storeFile = file(ks); storePassword = System.getenv("UPLOAD_STORE_PASSWORD"); keyAlias = System.getenv("UPLOAD_KEY_ALIAS"); keyPassword = System.getenv("UPLOAD_KEY_PASSWORD") }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            // APK: fixed sideload key (app/signing/sideload.jks) so updates install over each other. Play bundle: your upload key from the UPLOAD_* secrets.
            val bundling = gradle.startParameter.taskNames.any { it.contains("bundle", ignoreCase = true) }
            signingConfig = if (bundling && System.getenv("UPLOAD_KEYSTORE_FILE") != null) signingConfigs.getByName("upload") else signingConfigs.getByName("sideload")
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
        textReport = true
        textOutput = file("build/lint.txt")
        checkReleaseBuilds = false
    }
}

dependencies {
    // Android Auto (Car App Library) – the only external library
    implementation(libs.androidx.car.app)
    // Google Play Billing (Pro unlock: lifetime + yearly)
    implementation(libs.play.billing)
    // Health Connect (heart rate on Trip Details)
    implementation("androidx.health.connect:connect-client:1.1.0-alpha10")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.8.1")
    // simulation tests (run on CI): Robolectric runs the real app on the JVM against an emulated ELM327 car
    testImplementation(libs.junit)
    testImplementation(libs.robolectric)
    testImplementation(libs.androidx.car.app.testing)
}
