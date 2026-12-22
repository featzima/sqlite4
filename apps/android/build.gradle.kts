// The Android plugin compiles Kotlin itself, with this version of it.
buildscript {
    repositories {
        google()
        mavenCentral()
    }
    dependencies {
        classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:2.5.0")
    }
}

plugins {
    id("com.android.application") version "9.5.3" apply false
}

allprojects {
    layout.buildDirectory = rootDir.resolve("../../build/apps/android/$name")
}
