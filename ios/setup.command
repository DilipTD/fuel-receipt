#!/bin/bash
# Creates DrVittuOBD.xcodeproj (no Homebrew needed) and opens it in Xcode.
cd "$(dirname "$0")" || exit 1
if ! command -v xcodegen >/dev/null 2>&1; then
  echo "Downloading XcodeGen..."
  rm -rf .xg && mkdir .xg
  curl -fL https://github.com/yonaskolb/XcodeGen/releases/latest/download/xcodegen.zip -o .xg/xg.zip || { echo "Download failed – check the internet connection"; exit 1; }
  unzip -q .xg/xg.zip -d .xg
  XG="$(pwd)/.xg/xcodegen/bin/xcodegen"
  chmod +x "$XG"
else
  XG=xcodegen
fi
"$XG" generate && open DrVittuOBD.xcodeproj
