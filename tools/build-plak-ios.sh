#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
configuration="${PLAK_CONFIGURATION:-Release}"
case "$configuration" in
  Debug|Release) ;;
  *) echo "Unsupported Xcode configuration: $configuration" >&2; exit 2 ;;
esac
swiftc iosApp/iosApp/SpotifyPlaylist.swift iosApp/iosApp/OfflineAudio.swift tools/PlaylistImportCheck.swift -o "${TMPDIR:-/tmp}/plak-import-check"
"${TMPDIR:-/tmp}/plak-import-check"
build="$root/build/plak-ios"
dependency="$build/ComposeNativeWebview"
rev=b11ac748de1219f9432338c067a2c5dafef3072a
mkdir -p "$build"

if [[ ! -d "$dependency/.git" ]]; then
  git clone --filter=blob:none --no-checkout https://github.com/KRTirtho/ComposeNativeWebview.git "$dependency"
fi
git -C "$dependency" checkout --detach "$rev"
(
  cd "$dependency"
  bash gradlew :webview-compose:publishKotlinMultiplatformPublicationToMavenLocal \
    :webview-compose:publishIosArm64PublicationToMavenLocal
)

chmod +x gradlew
pod install --project-directory=iosApp
xcodebuild -workspace iosApp/iosApp.xcworkspace -scheme iosApp -configuration "$configuration" \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$build/derived" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" build

product="$build/derived/Build/Products/$configuration-iphoneos/Spotube.app"
plist="$product/Info.plist"
test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleDisplayName' "$plist")" = "Plak"
test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$plist")" = "app.plak.personal"
executable=$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$plist")
lipo "$product/$executable" -verify_arch arm64
stage=$(mktemp -d "$build/package.XXXXXXXX")
mkdir "$stage/Payload"
ditto "$product" "$stage/Payload/Spotube.app"
( cd "$stage" && zip -qry Plak-iPhone.ipa Payload )
unzip -tq "$stage/Plak-iPhone.ipa"
mv "$stage/Plak-iPhone.ipa" "$build/Plak-iPhone.ipa"
