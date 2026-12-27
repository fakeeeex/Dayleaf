#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
d=build/offline-ui
mkdir -p "$d"
sed '/^@main struct Dayleaf/,/^}/d' Dayleaf.swift > "$d/Home.swift"
swiftc -D PREVIEW Tests/EditorCheck.swift Endpoint.swift Core.swift Review.swift Brand.swift "$d/Home.swift" ModelSettings.swift DraftEditor.swift Desk.swift Quick.swift Composer.swift -o "$d/mock"
if nm -u "$d/mock" | grep -E 'SecItem|URLSession|ProcessC|NSURLSession'; then exit 1; fi
"$d/mock"
