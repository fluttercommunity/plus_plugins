#!/bin/bash
# Prepares a Linux runner for building the Android example apps.

set -e

source "$(dirname "$0")/retry.sh"

# Maven Central rate-limits GitHub-hosted runners (HTTP 429) for minutes at a
# time, longer than any retry can wait out. Resolve Maven Central artifacts from
# Google's mirror of it instead, in every build, including the Flutter Gradle
# plugin's included build. The Gradle Plugin Portal looks up artifacts it
# doesn't host on Maven Central, so the mirror is also put first for plugin
# resolution. A build that declares no plugin repositories (like the Flutter
# Gradle plugin's own build) gets the Plugin Portal back after the mirror, as
# Gradle would otherwise use it by default.
mkdir -p "$HOME/.gradle/init.d"
cat > "$HOME/.gradle/init.d/maven-central-mirror.gradle" <<'GRADLE'
def mirror = 'https://maven-central.storage-download.googleapis.com/maven2/'
def useMirror = { repositories ->
  repositories.configureEach { repository ->
    if (repository instanceof MavenArtifactRepository &&
        repository.url.toString().startsWith('https://repo.maven.apache.org/maven2')) {
      repository.url = mirror
    }
  }
}
beforeSettings { settings ->
  settings.pluginManagement.repositories {
    maven {
      name = 'MavenCentralMirror'
      url = mirror
    }
  }
  useMirror(settings.pluginManagement.repositories)
  useMirror(settings.buildscript.repositories)
  useMirror(settings.dependencyResolutionManagement.repositories)
}
settingsEvaluated { settings ->
  def pluginRepositories = settings.pluginManagement.repositories
  if (pluginRepositories.size() == 1 && pluginRepositories[0].name == 'MavenCentralMirror') {
    pluginRepositories.gradlePluginPortal()
  }
}
allprojects { project ->
  useMirror(project.buildscript.repositories)
  useMirror(project.repositories)
}
GRADLE

# Install the NDK and compile SDK the Flutter Gradle plugin uses up front, with
# retries, instead of letting Gradle download them in the middle of the build
# (where a single bad download fails the whole job).
FLUTTER_SDK=${FLUTTER_ROOT:-$(cd "$(dirname "$(command -v flutter)")/.." && pwd -P)}
FLUTTER_EXTENSION="$FLUTTER_SDK/packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt"
NDK_VERSION=$(sed -n 's/.*val ndkVersion: String = "\([^"]*\)".*/\1/p' "$FLUTTER_EXTENSION" 2> /dev/null | head -n 1)
COMPILE_SDK=$(sed -n 's/.*val compileSdkVersion: Int = \([0-9]*\).*/\1/p' "$FLUTTER_EXTENSION" 2> /dev/null | head -n 1)

SDK_PACKAGES=()
[ -n "$NDK_VERSION" ] && SDK_PACKAGES+=("ndk;$NDK_VERSION")
[ -n "$COMPILE_SDK" ] && SDK_PACKAGES+=("platforms;android-$COMPILE_SDK")
if [ ${#SDK_PACKAGES[@]} -eq 0 ]; then
  echo "::warning::Could not read the NDK/compile SDK version from $FLUTTER_EXTENSION."
fi
# Further packages given as arguments, e.g. the emulator and its system image,
# which reactivecircus/android-emulator-runner would otherwise download without
# retrying.
SDK_PACKAGES+=("$@")
if [ ${#SDK_PACKAGES[@]} -eq 0 ]; then
  exit 0
fi

SDKMANAGER="${ANDROID_HOME:-$ANDROID_SDK_ROOT}/cmdline-tools/latest/bin/sdkmanager"
SDKMANAGER_LOG="${RUNNER_TEMP:-/tmp}/sdkmanager.log"

install_sdk_packages() {
  if ! "$SDKMANAGER" --install "$@" > "$SDKMANAGER_LOG" 2>&1; then
    tail -n 30 "$SDKMANAGER_LOG"
    return 1
  fi
}

yes | "$SDKMANAGER" --licenses > /dev/null || true
echo "Installing Android SDK packages: ${SDK_PACKAGES[*]}"
retry 3 600 install_sdk_packages "${SDK_PACKAGES[@]}"
