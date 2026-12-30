#!/bin/zsh
set -eu
cd "$(dirname "$0")"
sdk="$(xcode-select -p)/SDKs/MacOSX26.sdk"
if [[ -d "$sdk" ]]; then export SDKROOT="$sdk"; fi
target="$(uname -m)-apple-macosx14.0"
mkdir -p build
if [[ "${1:-}" == test ]]; then
    swiftc -D CHECK -target "$target" Endpoint.swift Core.swift Review.swift NotificationOwner.swift Alerts.swift AI.swift CodexSession.swift Tests/Check.swift -o build/check
    build/check
    exit
fi
app="build/叶笺.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
swiftc -O -target "$target" Endpoint.swift Core.swift Review.swift NotificationOwner.swift Alerts.swift Brand.swift AI.swift CodexSession.swift ModelSettings.swift DraftEditor.swift Desk.swift Quick.swift Composer.swift Dayleaf.swift -o "$app/Contents/MacOS/Dayleaf"
(cd build && mkdir -p Dayleaf.iconset && swiftc -target "$target" ../Brand.swift ../Icon.swift -o GenerateIcon && ./GenerateIcon && iconutil -c icns Dayleaf.iconset -o 叶笺.app/Contents/Resources/DayleafLeaf.icns)
icon="$app/Contents/Resources/$(plutil -extract CFBundleIconFile raw "$app/Contents/Info.plist")"
checkdir=$(mktemp -d)
trap 'rm -rf "$checkdir"' EXIT
iconutil -c iconset "$icon" -o "$checkdir/verified.iconset"
build/GenerateIcon "$checkdir/verified.iconset"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
