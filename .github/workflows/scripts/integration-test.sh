#!/bin/bash

set -e

source "$(dirname "$0")/retry.sh"

ACTION=$1
SCOPE=$2

# Android and iOS integration tests are attempted up to four times, and each
# attempt is killed after 15 minutes. This works around emulators/simulators
# that hang (e.g. while installing or launching the app) and dependency
# downloads that fail because of rate limiting. The known hangs are caught much
# sooner by a stall watchdog (see run_with_stall_watchdog below). Keep
# the `timeout-minutes` of the jobs calling this script above the setup time
# plus the time these attempts normally need.
ATTEMPTS=4
ATTEMPT_TIMEOUT=$((15 * 60))

# The test command, run once per attempt.
TEST_COMMAND=(melos exec -c 1 --scope="$SCOPE" --dir-exists="./integration_test" --
  "flutter test ./integration_test/MELOS_PARENT_PACKAGE_NAME_test.dart --dart-define=CI=true")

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
  # Reconnects to the emulator and waits until it has booted and its package
  # manager is up. Without the reconnect, the first `adb install` after the
  # emulator boots sometimes hangs (mostly on API 24).
  reconnect_emulator() {
    adb kill-server || true
    adb start-server || true
    run_with_timeout 300 adb wait-for-device shell \
      'while [ "$(getprop sys.boot_completed)" != "1" ]; do sleep 2; done;
       while ! pm path android 2> /dev/null | grep -q package:; do sleep 2; done' || true
    prepare_emulator
  }
  # Removes the example apps, so that the next attempt installs the app from
  # scratch (an attempt that is killed doesn't uninstall it, and e.g. the
  # package_info_plus test expects the install and update times to be equal).
  uninstall_example_apps() {
    local installed app_id
    installed=$(run_with_timeout 60 adb shell pm list packages 2> /dev/null | tr -d '\r') || true
    for app_id in $(grep -rhoE 'applicationId *=? *"[^"]+"' packages/*/*/example/android/app/build.gradle* \
        | sed -E 's/.*"([^"]+)"/\1/' | sort -u); do
      if echo "$installed" | grep -qx "package:$app_id"; then
        run_with_timeout 60 adb uninstall "$app_id" || true
      fi
    done
  }
  # Between attempts, reboot the emulator: when an install hangs, the next
  # install on the same emulator often hangs too, even after reconnecting.
  # The boot ID tells whether the reboot really happened.
  reboot_emulator() {
    local boot_id new_boot_id i
    reconnect_emulator
    boot_id=$(run_with_timeout 30 adb shell cat /proc/sys/kernel/random/boot_id | tr -d '\r')
    echo "Rebooting the emulator (boot ID $boot_id)"
    run_with_timeout 60 adb reboot || true
    for i in $(seq 1 60); do
      sleep 5
      new_boot_id=$(run_with_timeout 10 adb shell cat /proc/sys/kernel/random/boot_id 2> /dev/null | tr -d '\r')
      [ -n "$new_boot_id" ] && [ "$new_boot_id" != "$boot_id" ] && break
    done
    if [ -z "$new_boot_id" ] || [ "$new_boot_id" == "$boot_id" ]; then
      echo "::warning::The emulator didn't reboot, continuing with a reconnected emulator."
    fi
    reconnect_emulator
  }
  retry_cleanup() {
    reboot_emulator
    uninstall_example_apps
  }
  # Shows what the emulator was doing when an attempt hung.
  retry_on_timeout() {
    echo "::group::Emulator log (last 200 lines)"
    run_with_timeout 30 adb logcat -d 2> /dev/null | tail -n 200 || true
    echo "::endgroup::"
  }
  reconnect_emulator
  # A healthy install takes seconds, so an install with no output for two
  # minutes has hung.
  retry "$ATTEMPTS" "$ATTEMPT_TIMEOUT" run_with_stall_watchdog 120 'Installing build/.*\.apk\.\.\. *$' \
    "${TEST_COMMAND[@]}"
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
  # Between attempts, erase the booted simulator, so that the next attempt
  # starts from a fresh simulator without the app installed.
  retry_cleanup() {
    local udid
    udid=$(xcrun simctl list devices booted | grep -Eo '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}' | head -n 1)
    if [ -n "$udid" ]; then
      run_with_timeout 120 xcrun simctl shutdown "$udid" || true
      run_with_timeout 120 xcrun simctl erase "$udid" || true
      run_with_timeout 120 xcrun simctl boot "$udid" || true
      run_with_timeout 300 xcrun simctl bootstatus "$udid" -b || true
    fi
  }
  # The tests sometimes hang after the app is built, before any test result is
  # printed. The test reporter prints the results only when all tests are done,
  # which normally takes less than two minutes after the build.
  retry "$ATTEMPTS" "$ATTEMPT_TIMEOUT" run_with_stall_watchdog 300 'Xcode build done\.' \
    "${TEST_COMMAND[@]}"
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
