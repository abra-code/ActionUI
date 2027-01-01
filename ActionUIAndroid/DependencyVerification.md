# Dependency verification of the Android build

`gradle/verification-metadata.xml` lists the SHA-256 checksum of every library and build plug-in the Android build downloads. Gradle compares each file with the list and stops the build at a file that is missing from it or differs. A changed file under a known name and version, in a repository or in the local cache, then fails the build where before it was used without a word.

## What it covers

- Every module of `ActionUIAndroid`, and the add-on libraries built in from the checkouts beside ActionUI (`actionui.siblingBuilds`, see `settings.gradle.kts`), for debug and release builds, unit tests, device tests and lint.
- The build plug-ins (Android Gradle plug-in, Kotlin, Compose compiler and the toolchain resolver).

It does not cover:

- The Gradle distribution. The wrapper checks that one against `distributionSha256Sum` in `gradle/wrapper/gradle-wrapper.properties`.
- The Android SDK, the NDK and CMake, which do not come from a Maven repository.
- A JDK that Gradle downloads by itself (`gradle/gradle-daemon-jvm.properties`) when the machine does not have the version the build asks for.
- A build that includes `ActionUIAndroid` from elsewhere, as the apps in `Examples` do. Gradle reads the list of the build it was started in, so such a build is checked only when it has a list of its own.
- Source and documentation archives (`-sources.jar`, `-javadoc.jar`). The list trusts them by name, because only an IDE downloads them and it asks for many more than a build does.

## After a version change

A new or raised version in `gradle/libs.versions.toml`, in a module's `build.gradle.kts`, or in one of the add-on libraries needs new entries. Until then the build stops with "Dependency verification failed" and names each file.

1. Look at what changed and why, as the new checksums are trusted from this moment on.
2. Let Gradle add the entries. The tasks are split over three runs because one run with all of them needs more memory than the build's default:

   ```
   ./gradlew -Dorg.gradle.jvmargs=-Xmx6g -Pactionui.siblingBuilds=all --write-verification-metadata sha256 assembleDebug testDebugUnitTest
   ./gradlew -Dorg.gradle.jvmargs=-Xmx6g -Pactionui.siblingBuilds=all --write-verification-metadata sha256 assembleRelease
   ./gradlew -Dorg.gradle.jvmargs=-Xmx6g -Pactionui.siblingBuilds=all --write-verification-metadata sha256 assembleDebugAndroidTest lintDebug
   ```

   The last run may end with lint's own findings. The entries are written all the same.
3. Gradle adds entries and keeps the old ones. To drop entries of versions no longer used, delete the file first and run the three commands, then put back the `trusted-artifacts` element with its two `trust` lines inside `configuration`, and do step 4 whether or not the version of `aapt2` changed.
4. One file differs by system: `aapt2` of the group `com.android.tools.build` comes as `-osx.jar`, `-linux.jar` and `-windows.jar`, and Gradle lists only the one of the machine it runs on. When the version of `aapt2` changed, add the other two by hand beside it, with the checksum of each file from Google's Maven repository:

   ```
   curl -sS -f -L https://dl.google.com/dl/android/maven2/com/android/tools/build/aapt2/<version>/aapt2-<version>-linux.jar | shasum -a 256
   ```

   The same command for the file of this machine must print the checksum Gradle wrote. Without these entries the build passes on the machine that wrote the list and stops on the others.
5. Build without the option, to see that the list is complete, and read the difference of the file before it is committed: it should name only what step 1 found.

## When a build stops

"Dependency verification failed" with a file that nobody changed is a reason to stop and look: compare the checksum with the one the project of the library publishes, and with a fresh download on another machine. Do not answer it by writing the list again.
