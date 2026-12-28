#!/bin/bash
# Build an isolated local DMG or a signed and notarized distribution candidate.
set -euo pipefail
cd "$(dirname "$0")/.."

case "${1:-}" in
    --local)
        identity=-
        suffix=-local
        flags=()
        ;;
    --release)
        : "${SUMI_SIGNING_IDENTITY:?Provide a Developer ID Application certificate name}"
        : "${SUMI_TEAM_ID:?Provide the signing team identifier}"
        : "${SUMI_NOTARY_PROFILE:?Provide a notarytool Keychain profile name}"
        if [[ $SUMI_SIGNING_IDENTITY != "Developer ID Application: "* ]]; then
            echo "Use a Developer ID Application certificate." >&2
            exit 1
        fi
        if [[ -n $(git status --porcelain) ]]; then
            echo "Use a clean checkout for a release." >&2
            exit 1
        fi
        identity=$SUMI_SIGNING_IDENTITY
        suffix=
        flags=("DEVELOPMENT_TEAM=$SUMI_TEAM_ID" "OTHER_CODE_SIGN_FLAGS=--timestamp")
        ;;
    *)
        echo "Usage: bash Scripts/package.sh --local | --release" >&2
        exit 2
        ;;
esac

if [[ $(uname -s) != Darwin ]]; then
    echo "Packaging requires macOS and Xcode." >&2
    exit 1
fi

mkdir -p .build/releases
work=$(mktemp -d "$PWD/.build/package.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
revision=$(git rev-parse --short=12 HEAD)
xcodegen generate
xcodebuild -quiet -scheme Sumi -project Sumi.xcodeproj -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$work/build" \
    -archivePath "$work/Sumi.xcarchive" CODE_SIGN_STYLE=Manual \
    "CODE_SIGN_IDENTITY=$identity" ENABLE_HARDENED_RUNTIME=YES \
    CODE_SIGN_ENTITLEMENTS=Scripts/Sumi.entitlements \
    ${flags[@]+"${flags[@]}"} archive

stage="$work/stage"
mkdir "$stage"
app="$stage/Sumi.app"
ditto "$work/Sumi.xcarchive/Products/Applications/Sumi.app" "$app"
codesign --verify --deep --strict "$app"
version=$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")
name="Sumi-$version-$revision$suffix.dmg"
image="$work/$name"
if [[ -e .build/releases/$name ]]; then
    echo "A candidate already exists. Move it before creating another." >&2
    exit 1
fi

notarize() {
    xcrun notarytool submit "$1" --keychain-profile "$SUMI_NOTARY_PROFILE" --wait
    xcrun stapler staple "$2"
    xcrun stapler validate "$2"
}

if [[ $1 == --release ]]; then
    codesign -dv --verbose=4 "$app" 2>&1 | grep 'flags=.*runtime'
    ditto -c -k --keepParent "$app" "$work/Sumi.zip"
    notarize "$work/Sumi.zip" "$app"
    spctl --assess --type execute --verbose "$app"
fi

ln -s /Applications "$stage/Applications"
hdiutil create -quiet -volname Sumi -srcfolder "$stage" -format UDZO "$image"
if [[ $1 == --release ]]; then
    codesign --timestamp --sign "$identity" "$image"
    notarize "$image" "$image"
    codesign --verify --strict "$image"
    spctl --assess --type open --context context:primary-signature --verbose "$image"
fi
hdiutil verify "$image"
(cd "$work" && shasum -a 256 "$name" > "$name.sha256")
mv "$image" "$image.sha256" .build/releases/
echo "Candidate: .build/releases/$name"
