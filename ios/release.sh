#!/bin/bash
# Builds Lilac for TestFlight. "./release.sh" only makes the .ipa; "./release.sh upload" also sends it to App Store Connect.
set -euo pipefail
cd "$(dirname "$0")"
now=$(date +%s) out=$(mktemp -d) dest=export
[ "${1:-}" = upload ] && dest=upload
xcodegen generate --quiet
xcodebuild -quiet -project Lilac.xcodeproj -scheme Lilac -destination 'generic/platform=iOS' -archivePath "$out/Lilac.xcarchive" \
  -allowProvisioningUpdates LILAC_BUILD_TIME="$now" CURRENT_PROJECT_VERSION="$now" archive
# Everyone who has the app can read what's inside it, so no key and no personal data may be in there.
app="$out/Lilac.xcarchive/Products/Applications/Lilac.app"
[ -d "$app" ] || { echo "No app in the archive."; exit 1; }
if LC_ALL=C grep -raqE '(^|[^A-Za-z0-9])sk-[A-Za-z0-9_-]{20,}' "$app"; then echo "Stopped: something that looks like an API key is inside the app."; exit 1; fi
for f in import/*; do
  [ -e "$f" ] || continue
  if [ -n "$(find "$app" -name "$(basename "$f")")" ]; then echo "Stopped: $(basename "$f") is inside the app."; exit 1; fi
done
cat > "$out/options.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>method</key><string>app-store-connect</string><key>destination</key><string>$dest</string><key>teamID</key><string>6GGYBKRVHK</string></dict></plist>
P
xcodebuild -quiet -exportArchive -archivePath "$out/Lilac.xcarchive" -exportPath "$out" -exportOptionsPlist "$out/options.plist" -allowProvisioningUpdates
echo "Done ($dest): $out"
