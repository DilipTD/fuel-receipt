#!/bin/bash
# Creates DrVittuOBD.xcodeproj (no Homebrew needed) and opens it in Xcode.
cd "$(dirname "$0")" || exit 1

# Signing team: asked once, remembered in ~/.drvittu_team (Xcode → Settings → Accounts → your team's "Team ID", 10 characters).
TEAMFILE="$HOME/.drvittu_team"
if [ -z "$DRVITTU_TEAM" ] && [ -f "$TEAMFILE" ]; then DRVITTU_TEAM="$(cat "$TEAMFILE")"; fi
if [ -z "$DRVITTU_TEAM" ]; then
  echo "Enter your Apple Team ID (10 characters, e.g. AB12CD34EF)."
  echo "Find it in Xcode → Settings → Accounts → select your Apple ID → Team, or at developer.apple.com → Membership."
  read -r -p "Team ID (press Enter to skip and choose it in Xcode): " DRVITTU_TEAM
  [ -n "$DRVITTU_TEAM" ] && echo "$DRVITTU_TEAM" > "$TEAMFILE"
fi
export DRVITTU_TEAM

if ! command -v xcodegen >/dev/null 2>&1; then
  if [ ! -x .xg/xcodegen/bin/xcodegen ]; then
    echo "Downloading XcodeGen..."
    rm -rf .xg && mkdir .xg
    curl -fL https://github.com/yonaskolb/XcodeGen/releases/latest/download/xcodegen.zip -o .xg/xg.zip || { echo "Download failed – check the internet connection"; exit 1; }
    unzip -q .xg/xg.zip -d .xg
    chmod +x .xg/xcodegen/bin/xcodegen
  fi
  XG="$(pwd)/.xg/xcodegen/bin/xcodegen"
else
  XG=xcodegen
fi
# close the old project first so Xcode does not keep stale files
osascript -e 'tell application "Xcode" to close (every workspace document whose name is "DrVittuOBD.xcodeproj")' >/dev/null 2>&1
rm -rf DrVittuOBD.xcodeproj
"$XG" generate && open DrVittuOBD.xcodeproj
