#!/bin/bash
# Puts GoogleService-Info.plist into the app before xcodegen (only the build for the App Store and TestFlight).
# Taken from the GOOGLE_SERVICE_INFO_PLIST secret (the file's contents or base64), otherwise from
# tools/analytics/GoogleService-Info.plist (ignored by git). Without the file the app sends no statistics.
#
# Usage: tools/analytics/add_firebase_config.sh [expected bundle ID]
# A missing or broken file, or one made for another bundle ID, never fails the build: statistics are just off.
# Same script as in our other apps (Hearthmend, Sortelier).
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
DEST="$DIR/../../Kinledger/GoogleService-Info.plist"
EXPECTED_ID="${1:-}"

skip() {
  rm -f "$DEST"
  echo "::warning::$1 Statistics are off in this build."
  exit 0
}

if [ -n "${GOOGLE_SERVICE_INFO_PLIST:-}" ]; then
  if printf '%s' "$GOOGLE_SERVICE_INFO_PLIST" | grep -q "<plist"; then
    printf '%s' "$GOOGLE_SERVICE_INFO_PLIST" > "$DEST"
  elif ! printf '%s' "$GOOGLE_SERVICE_INFO_PLIST" | base64 --decode > "$DEST" 2>/dev/null; then
    skip "The GOOGLE_SERVICE_INFO_PLIST secret is neither a plist nor base64."
  fi
elif [ -f "$DIR/GoogleService-Info.plist" ]; then
  cp "$DIR/GoogleService-Info.plist" "$DEST"
else
  skip "GoogleService-Info.plist not found (the GOOGLE_SERVICE_INFO_PLIST secret is not set)."
fi

# A broken file would crash the app in FirebaseApp.configure(), so check the keys.
for key in BUNDLE_ID GOOGLE_APP_ID API_KEY GCM_SENDER_ID PROJECT_ID; do
  value="$(/usr/libexec/PlistBuddy -c "Print :$key" "$DEST" 2>/dev/null)" \
    || skip "GoogleService-Info.plist has no $key."
  [ -n "$value" ] || skip "GoogleService-Info.plist has an empty $key."
done
GOOGLE_APP_ID="$(/usr/libexec/PlistBuddy -c "Print :GOOGLE_APP_ID" "$DEST")"
# The value is not printed: only its shape for a Firebase iOS app is checked.
[[ "$GOOGLE_APP_ID" =~ ^1:[0-9]+:ios:[0-9a-f]+$ ]] \
  || skip "GOOGLE_APP_ID in GoogleService-Info.plist does not look like a Firebase iOS app (1:<number>:ios:<hex>)."
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c "Print :BUNDLE_ID" "$DEST")"
if [ -n "$EXPECTED_ID" ] && [ "$BUNDLE_ID" != "$EXPECTED_ID" ]; then
  skip "GoogleService-Info.plist is for $BUNDLE_ID, but the app builds as $EXPECTED_ID."
fi
echo "Firebase Analytics is on ($BUNDLE_ID)."
