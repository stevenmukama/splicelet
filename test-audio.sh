#!/bin/zsh
set -eu
cd "${0:A:h}"
device="${1:-iPhone 16e}"
bundle=com.stevenmukama.splicelet.editor
xcrun simctl boot "$device" 2>/dev/null || xcrun simctl bootstatus "$device"
xcodebuild -project Splicelet.xcodeproj -scheme Splicelet -configuration Debug -destination "platform=iOS Simulator,name=$device" -derivedDataPath .sim build
xcrun simctl install "$device" .sim/Build/Products/Debug-iphonesimulator/Splicelet.app
report="$(xcrun simctl get_app_container "$device" "$bundle" data)/Documents/check.txt"
rm -f "$report"
xcrun simctl launch --terminate-running-process "$device" "$bundle" -checkEdit -mixUI -precision
for n in {1..180}; do
  if [[ -f "$report" ]]; then
    result="$(cat "$report")"
    case "$result" in
      PASS*) echo "$result"; exit 0;;
      FAIL*) echo "$result"; exit 1;;
    esac
  fi
  sleep 1
done
echo "Export test timed out"
exit 1
