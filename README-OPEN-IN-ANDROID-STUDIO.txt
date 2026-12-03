Dr. Vittu OBDII Pro - full project source
1. Install the latest Android Studio (stable). File > Open > select this project folder.
2. Gradle JDK: use the JDK 17 (or newer) that Android Studio bundles (Settings > Build > Gradle > Gradle JDK). Let Gradle sync (needs internet).
3. Versions are in gradle/libs.versions.toml (Android Gradle Plugin 8.13, Kotlin 2.0, Gradle 8.13 wrapper). If Android Studio offers the "AGP Upgrade Assistant", you may accept it.
4. Run on a phone or emulator, or Build > Build APK(s). Unit tests: ./gradlew :app:testDebugUnitTest (Robolectric).
Release signing: sideload key is app/signing/sideload.jks. Play upload key is NOT included.
Play bundle: ./gradlew :app:bundleRelease -Pgated=true (upload key via UPLOAD_* environment variables).
