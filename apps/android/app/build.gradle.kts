plugins {
    id("com.android.application")
}

// tools/library.sh makes the libraries, and apps/build.sh the cases with SQLite's answers.
val made = rootDir.resolve("../../build")

android {
    namespace = "sqlite4.check"
    compileSdk = 36
    buildToolsVersion = "36.0.0"
    defaultConfig {
        applicationId = "sqlite4.check"
        minSdk = 24
        targetSdk = 36
        versionCode = 1
        versionName = "0.2"
    }
    sourceSets["main"].jniLibs.directories.add(made.resolve("library/android/jniLibs").path)
    sourceSets["main"].assets.directories.add(made.resolve("apps/cases").path)
}
