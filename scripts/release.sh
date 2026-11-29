#!/bin/zsh
# Archives Voce (Release) and uploads it to App Store Connect / TestFlight.
set -e
cd "$(dirname "$0")/.."
xcodegen generate
xcodebuild -project Voce.xcodeproj -scheme Voce -configuration Release -destination 'generic/platform=iOS' \
  -archivePath build/Voce.xcarchive -allowProvisioningUpdates archive
xcodebuild -exportArchive -archivePath build/Voce.xcarchive -exportPath build/export \
  -exportOptionsPlist ExportOptions.plist -allowProvisioningUpdates
