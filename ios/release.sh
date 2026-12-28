#!/bin/bash
# Builds Lilac for TestFlight. "./release.sh" only makes the .ipa; "./release.sh upload" also sends it to App Store Connect.
set -euo pipefail
cd "$(dirname "$0")"
now=$(date +%s) out=$(mktemp -d) dest=export
[ "${1:-}" = upload ] && dest=upload
key=$(sed -n 's/^DEEPSEEK_KEY *= *//p' Secrets.xcconfig 2>/dev/null | tr -d ' ')
[ -n "$key" ] || { echo "Stopped: put the DeepSeek key in ios/Secrets.xcconfig first (see Secrets.example.xcconfig)."; exit 1; }
[ -f private/home-foods.json ] || { echo "Stopped: ios/private/home-foods.json is missing."; exit 1; }
xcodegen generate --quiet
xcodebuild -quiet -project Lilac.xcodeproj -scheme Lilac -destination 'generic/platform=iOS' -archivePath "$out/Lilac.xcarchive" \
  -allowProvisioningUpdates LILAC_BUILD_TIME="$now" CURRENT_PROJECT_VERSION="$now" archive
# Everyone who has the app can read what's inside it. The DeepSeek key is there on purpose, once, in Info.plist;
# no other key and no measurements may be.
app="$out/Lilac.xcarchive/Products/Applications/Lilac.app"
[ -d "$app" ] || { echo "No app in the archive."; exit 1; }
[ "$(/usr/libexec/PlistBuddy -c 'Print LilacDeepSeekKey' "$app/Info.plist")" = "$key" ] || { echo "Stopped: the DeepSeek key didn't reach the app."; exit 1; }
# Info.plist is read as text: in its binary form the byte after the key can look like one more letter of it.
others=$({ find "$app" -type f ! -path "$app/Info.plist" -exec cat {} +; echo; plutil -convert xml1 -o - "$app/Info.plist"; } \
  | LC_ALL=C grep -aoE 'sk-[A-Za-z0-9_-]{20,}' | grep -cvxF -- "$key" || true)
[ "$others" = 0 ] || { echo "Stopped: something that looks like another API key is inside the app."; exit 1; }
for f in import/*; do
  [ -e "$f" ] || continue
  if [ -n "$(find "$app" -name "$(basename "$f")")" ]; then echo "Stopped: $(basename "$f") is inside the app."; exit 1; fi
done
cat > "$out/options.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>method</key><string>app-store-connect</string><key>destination</key><string>$dest</string><key>teamID</key><string>6GGYBKRVHK</string></dict></plist>
P
xcodebuild -quiet -exportArchive -archivePath "$out/Lilac.xcarchive" -exportPath "$out" -exportOptionsPlist "$out/options.plist" -allowProvisioningUpdates
echo "Done ($dest): $out"
