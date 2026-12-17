#!/bin/bash
# Builds, tests, and drives ThrustRun in the iOS simulator. Everything lands in build-logs/.
# Usage: scripts/verify.sh ["iPhone 17 Pro"]
set -o pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
LOGS="$ROOT/build-logs"
DERIVED="$LOGS/DerivedData"
mkdir -p "$LOGS"
DEVICE="$1"
if [ -z "$DEVICE" ]; then
  DEVICE=$(xcrun simctl list devices available | grep -E '^ +iPhone' | grep -viE 'plus|max|air|mini|SE' | head -1 | sed -E 's/^ +//; s/ \(.*//')
fi
UDID=$(xcrun simctl list devices available | grep -F "    $DEVICE (" | head -1 | grep -oE '[0-9A-F-]{36}')
echo "Device: $DEVICE $UDID"
[ -n "$UDID" ] || { echo "No simulator found"; exit 1; }

echo "== Core tests (xcodebuild test, macOS) =="
(cd ThrustRunCore && xcodebuild test -scheme ThrustRunCore -destination 'platform=macOS' \
  -derivedDataPath "$DERIVED-core" > "$LOGS/test-core.log" 2>&1)
TEST_STATUS=$?
grep -E "Test run with|error:|recorded an issue" "$LOGS/test-core.log" | tail -8
echo "core test exit: $TEST_STATUS"

echo "== App build (iOS simulator) =="
xcodebuild build -project ThrustRun.xcodeproj -scheme ThrustRun \
  -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$DERIVED" \
  > "$LOGS/build-app.log" 2>&1
BUILD_STATUS=$?
grep -E "warning:|error:" "$LOGS/build-app.log" | grep -v "appintentsmetadataprocessor" | sort -u | head -30
echo "app build exit: $BUILD_STATUS"
[ $BUILD_STATUS -eq 0 ] || exit 1

APP="$DERIVED/Build/Products/Debug-iphonesimulator/ThrustRun.app"
BUNDLE=com.irvbuilds.ThrustRun
xcrun simctl boot "$UDID" 2>/dev/null; xcrun simctl bootstatus "$UDID" -b > /dev/null
xcrun simctl install "$UDID" "$APP"

echo "== Asset check (-checkAssets loads every .usdz and prints size and node axes) =="
rm -f "$LOGS/assets-check.log"
xcrun simctl launch --terminate-running-process --stdout="$LOGS/assets-check.log" --stderr="$LOGS/assets-check.err" "$UDID" $BUNDLE -checkAssets > /dev/null
sleep 5; grep "assets" "$LOGS/assets-check.log"

shot() { xcrun simctl io "$UDID" screenshot "$LOGS/$1.png" > /dev/null 2>&1 && echo "saved $1.png"; }

echo "== Start screen =="
xcrun simctl launch --terminate-running-process "$UDID" $BUNDLE -resetBest > /dev/null
sleep 5; shot 01-start

echo "== Gameplay (autopilot sends the same inputs as swipes) =="
rm -f "$LOGS/run-autoplay.log"
xcrun simctl launch --terminate-running-process --stdout="$LOGS/run-autoplay.log" --stderr="$LOGS/run-autoplay.err" \
  "$UDID" $BUNDLE -autostart -autoplay -logEvents -seed 42 -startTime 14 > /dev/null
sleep 6; shot 02-gameplay
sleep 0.7; shot 03-gameplay
sleep 0.7; shot 04-gameplay
for i in $(seq 1 240); do grep -q "ended" "$LOGS/run-autoplay.log" 2>/dev/null && break; sleep 1; done
sleep 2; shot 05-game-over
L="$LOGS/run-autoplay.log"
echo "events $(grep -c ThrustRun "$L"), dashes $(grep -c dashed "$L"), jumps $(grep -c jumped "$L"), rings $(grep -c ringCollected "$L"), crashes $(grep -c crashed "$L")"
tail -2 "$L"

echo "== No input: hits obstacles and runs out of time =="
rm -f "$LOGS/run-idle.log"
xcrun simctl launch --terminate-running-process --stdout="$LOGS/run-idle.log" --stderr="$LOGS/run-idle.err" \
  "$UDID" $BUNDLE -autostart -logEvents -seed 7 -startTime 8 > /dev/null
for i in $(seq 1 30); do grep -q "ended" "$LOGS/run-idle.log" 2>/dev/null && break; sleep 1; done
sleep 2; shot 06-game-over-idle
echo "idle crashes $(grep -c crashed "$LOGS/run-idle.log")"; tail -1 "$LOGS/run-idle.log"
xcrun simctl spawn "$UDID" log show --last 3m --predicate 'process == "ThrustRun" AND messageType == fault' --style compact > "$LOGS/faults.log" 2>&1
echo "fault lines: $(grep -c ThrustRun "$LOGS/faults.log")"
exit $TEST_STATUS
