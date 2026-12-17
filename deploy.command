#!/bin/zsh
set -eu
cd "${0:A:h}"
device="${1:-iPhone}"
xcodebuild -project Splicelet.xcodeproj -scheme Splicelet -configuration Release -destination 'generic/platform=iOS' -derivedDataPath .build -allowProvisioningUpdates build
xcrun devicectl device install app --device "$device" .build/Build/Products/Release-iphoneos/Splicelet.app
xcrun devicectl device process launch --device "$device" --terminate-existing com.stevenmukama.splicelet.editor
