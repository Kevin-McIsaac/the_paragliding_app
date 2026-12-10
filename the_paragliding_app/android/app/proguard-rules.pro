# Project-specific R8 keep rules.
#
# android/app/build.gradle.kts passes this file to proguardFiles, and AGP 9
# fails the release build when a configured ProGuard file is missing. The app
# has not needed extra keep rules so far, so this file is intentionally empty.
