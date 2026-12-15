#!/bin/bash

set -e

source "$(dirname "$0")/retry.sh"

ACTION=$1
SCOPE=$2

# Android and iOS integration tests are attempted at most twice, and each
# attempt is killed after 15 minutes. This works around emulators/simulators
# that hang (e.g. while installing the app) and dependency downloads that fail
# because of rate limiting. Keep the `timeout-minutes` of the jobs calling this
# script above ATTEMPTS * ATTEMPT_TIMEOUT plus the setup time.
ATTEMPTS=2
ATTEMPT_TIMEOUT=$((15 * 60))

if [ "$ACTION" == "android" ]
then
  prepare_emulator() {
    # Google APIs emulator images verify apps installed over adb, which can
    # make `adb install` hang indefinitely (seen on API 24). The test apps
    # don't need it.
    adb shell settings put global verifier_verify_adb_installs 0 || true
    adb shell settings put global package_verifier_enable 0 || true
    # Some tests (e.g. connectivity_plus) expect the emulator to be on Wi-Fi,
    # which isn't always enabled yet when the emulator reports it has booted.
    adb shell svc wifi enable || true
    local i
    for i in $(seq 1 30); do
      adb shell dumpsys wifi 2> /dev/null | grep -q 'Wi-Fi is enabled' && break
      sleep 2
    done
  }
  # Reconnects to the emulator. Without this, the first `adb install` after
  # the emulator boots sometimes hangs (mostly on API 24), while the same
  # install takes seconds after reconnecting.
  reconnect_emulator() {
    adb kill-server || true
    adb start-server || true
    run_with_timeout 300 adb wait-for-device shell \
      'while [ "$(getprop sys.boot_completed)" != "1" ]; do sleep 2; done' || true
    prepare_emulator
  }
  reconnect_emulator
  retry_cleanup() { reconnect_emulator; }
  retry "$ATTEMPTS" "$ATTEMPT_TIMEOUT" melos exec -c 1 --scope="$SCOPE" --dir-exists="./integration_test" -- \
    "flutter test ./integration_test/MELOS_PARENT_PACKAGE_NAME_test.dart --dart-define=CI=true"
fi

if [ "$ACTION" == "linux" ]
then
  sudo apt-get update
  sudo apt-get install ninja-build libgtk-3-dev
  # Testrunner is headless. Required create virtual display for the linux tests to run.
  export DISPLAY=:99
  sudo Xvfb -ac :99 -screen 0 1280x1024x24 > /dev/null 2>&1 &
  melos exec -c 1 --scope="$SCOPE" --dir-exists="./integration_test" -- \
  "flutter test -d linux ./integration_test/MELOS_PARENT_PACKAGE_NAME_test.dart --dart-define=CI=true"
fi

if [ "$ACTION" == "windows" ]
then
  melos.bat exec -c 1 --scope="$SCOPE" --dir-exists="./integration_test" -- \
    "flutter test -d windows ./integration_test/MELOS_PARENT_PACKAGE_NAME_test.dart --dart-define=CI=true"
fi

if [ "$ACTION" == "macos" ]
then
  melos exec -c 1 --scope="$SCOPE" --dir-exists="./integration_test" -- \
    "flutter test -d macos ./integration_test/MELOS_PARENT_PACKAGE_NAME_test.dart --dart-define=CI=true"
fi

if [ "$ACTION" == "ios" ]
then
  # Reboot the booted simulator before the next attempt.
  retry_cleanup() {
    local udid
    udid=$(xcrun simctl list devices booted | grep -Eo '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}' | head -n 1)
    if [ -n "$udid" ]; then
      xcrun simctl shutdown "$udid" || true
      xcrun simctl boot "$udid" || true
      run_with_timeout 300 xcrun simctl bootstatus "$udid" -b || true
    fi
  }
  retry "$ATTEMPTS" "$ATTEMPT_TIMEOUT" melos exec -c 1 --scope="$SCOPE" --dir-exists="./integration_test" -- \
    "flutter test ./integration_test/MELOS_PARENT_PACKAGE_NAME_test.dart --dart-define=CI=true"
fi

if [ "$ACTION" == "web" ]
then
  melos bootstrap --scope="$SCOPE"

  # Start x virtual framebuffer for chrome to run.
  export DISPLAY=:99
  Xvfb $DISPLAY -screen 0 1024x768x16 &
  sleep 5 # Give xvfb some time to start.

  # Start chrome driver.
  chromedriver --port=4444 &

  melos exec -c 1 --scope="$SCOPE" --dir-exists="./integration_test" -- \
    "flutter drive -d chrome --driver ./integration_test/driver.dart --target ./integration_test/MELOS_PARENT_PACKAGE_NAME_web_test.dart --dart-define=CI=true"
fi
