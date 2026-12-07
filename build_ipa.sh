#!/usr/bin/env bash
set -euo pipefail

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "Installing xcodegen via Homebrew..."
  brew install xcodegen
fi

xcodegen generate

xcodebuild \
  -project TikTokRepostCleaner.xcodeproj \
  -scheme TikTokRepostCleaner \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  clean build

rm -rf build/ipa TikTokRepostCleaner.ipa
mkdir -p build/ipa/Payload
cp -R build/DerivedData/Build/Products/Release-iphoneos/TikTokRepostCleaner.app build/ipa/Payload/
(cd build/ipa && zip -qry ../../TikTokRepostCleaner.ipa Payload)

echo "Built: $(pwd)/TikTokRepostCleaner.ipa"
