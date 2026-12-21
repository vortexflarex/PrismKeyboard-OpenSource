#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "This step requires a Mac with Xcode. The included GitHub Actions workflow can supply a Mac runner."
  exit 1
fi
python3 Scripts/create-project.py
swift test
xcodebuild -project PrismKeyboard.xcodeproj -scheme Prism -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY='' build
python3 Scripts/prepare-resign.py build/DerivedData/Build/Products/Release-iphoneos/Prism.app
python3 Scripts/package-ipa.py build/DerivedData/Build/Products/Release-iphoneos/Prism.app build/Prism-unsigned.ipa
python3 Scripts/check-ipa.py build/Prism-unsigned.ipa
echo "Created build/Prism-unsigned.ipa. Sign the app AND its keyboard extension with matching App Groups permissions before installation."
