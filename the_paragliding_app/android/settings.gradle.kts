pluginManagement {
    val flutterSdkPath = run {
        val properties = java.util.Properties()
        file("local.properties").inputStream().use { properties.load(it) }
        val flutterSdkPath = properties.getProperty("flutter.sdk")
        require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
        flutterSdkPath
    }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    // Flutter 3.47 supports AGP 9 from 9.0.1 and Gradle 9 from 9.1.0, and
    // warns below those. 9.1.0 is Flutter's own template version.
    id("com.android.application") version "9.1.0" apply false
    id("org.jetbrains.kotlin.android") version "2.4.0" apply false
}

include(":app")

// flutter_inappwebview_android 1.1.3 still asks AGP for proguard-android.txt,
// which AGP 9 removed, so the module fails to configure before anything else
// runs. Point that one module at a patched copy of its own build script until
// a stable release uses proguard-android-optimize.txt. This is a no-op once
// the plugin stops referencing proguard-android.txt.
// Upstream: https://github.com/pichillilorenzo/flutter_inappwebview/issues/2765
findProject(":flutter_inappwebview_android")?.let { plugin ->
    val original = plugin.projectDir.resolve("build.gradle")
    val removedFile = "proguard-android.txt"
    if (original.isFile && original.readText().contains(removedFile)) {
        val patched = File(settingsDir, "build/plugin-patches/flutter_inappwebview_android.gradle")
        patched.parentFile.mkdirs()
        patched.writeText(original.readText().replace(removedFile, "proguard-android-optimize.txt"))
        plugin.buildFileName = plugin.projectDir.toPath().relativize(patched.toPath()).toString()
    }
}
