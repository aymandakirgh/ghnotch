#!/bin/bash
# Local app build without Xcode: compiles every gh-notch/**/*.swift with swiftc
# into build/gh-notch.app (Debug flags, ad-hoc signed). The bundle id gets a
# ".dev" suffix so it never collides with a released install's prefs/TCC grants.
# Info.plist is derived from project.yml. Usage: tools/build-local.sh
set -euo pipefail
cd "$(dirname "$0")/.."

# shellcheck source=lib/sdk.sh
source tools/lib/sdk.sh
APP="build/gh-notch.app"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# --- Info.plist from project.yml -------------------------------------------
ruby -ryaml -rjson -e '
  y = YAML.load_file("project.yml")
  target = y.fetch("targets").fetch("gh-notch")
  vars = y.fetch("settings").fetch("base").merge(target.fetch("settings").fetch("base"))
  vars["PRODUCT_BUNDLE_IDENTIFIER"] += ".dev"
  vars.merge!("EXECUTABLE_NAME" => "gh-notch", "PRODUCT_NAME" => "gh-notch", "DEVELOPMENT_LANGUAGE" => "en")
  props = target.fetch("info").fetch("properties").dup
  props.merge!(
    "CFBundleExecutable" => "$(EXECUTABLE_NAME)",
    "CFBundleIdentifier" => "$(PRODUCT_BUNDLE_IDENTIFIER)",
    "CFBundleName" => "$(PRODUCT_NAME)",
    "CFBundlePackageType" => "APPL",
    "CFBundleInfoDictionaryVersion" => "6.0",
    "CFBundleDevelopmentRegion" => "$(DEVELOPMENT_LANGUAGE)"
  )
  props.each do |k, v|
    next unless v.is_a?(String)
    props[k] = v.gsub(/\$\((\w+)\)/) { vars.fetch($1) { abort "unresolved $(#{$1}) in #{k}" } }
  end
  puts JSON.generate(props)
' > "$TMP/info.json"
plutil -convert xml1 -o "$APP/Contents/Info.plist" "$TMP/info.json"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

# --- Icon (best effort) ------------------------------------------------------
ICONSET_SRC="gh-notch/Resources/Assets.xcassets/AppIcon.appiconset"
if [ -d "$ICONSET_SRC" ]; then
  mkdir -p "$TMP/AppIcon.iconset"
  cp "$ICONSET_SRC"/icon_*.png "$TMP/AppIcon.iconset/" 2>/dev/null || true
  if iconutil -c icns "$TMP/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns" 2>/dev/null; then
    plutil -insert CFBundleIconFile -string AppIcon "$APP/Contents/Info.plist"
  fi
fi

# --- Compile ---------------------------------------------------------------
# Sources are mirrored with #Preview blocks stripped (no PreviewsMacros plugin in CLT).
tools/mirror-sources.sh "$TMP/src"
OUT="$PWD/$APP/Contents/MacOS/gh-notch"
cd "$TMP/src"
# -swift-version 5 matches project.yml's SWIFT_VERSION.
# shellcheck disable=SC2046
xcrun swiftc \
  -sdk "$SDK" \
  -target arm64-apple-macos14.0 \
  -parse-as-library \
  -swift-version 5 \
  -Onone -g -D DEBUG \
  -module-name gh_notch \
  -o "$OUT" \
  $(find gh-notch -name '*.swift' | sort)

# --- Now playing adapter (best effort) ----------------------------------------
# Skipped builds still work: the app falls back to the AppleScript source.
cd - >/dev/null
tools/build-adapter.sh
ADAPTER_DEST="$APP/Contents/Resources/MediaRemoteAdapter"
if [ -d build/adapter/MediaRemoteAdapter.framework ] && [ -f build/adapter/mediaremote-adapter.pl ]; then
  mkdir -p "$ADAPTER_DEST"
  ditto build/adapter/MediaRemoteAdapter.framework "$ADAPTER_DEST/MediaRemoteAdapter.framework"
  cp build/adapter/mediaremote-adapter.pl "$ADAPTER_DEST/mediaremote-adapter.pl"
  # Inner code first: the app signature seals whatever is already inside Resources.
  codesign -s - --force "$ADAPTER_DEST/MediaRemoteAdapter.framework"
fi
# BSD-3 clause 2: the notice travels with the binary, and Credits.rtf feeds the About panel.
cp THIRD-PARTY-NOTICES.md "$APP/Contents/Resources/THIRD-PARTY-NOTICES.md"
tools/make-credits.sh THIRD-PARTY-NOTICES.md "$APP/Contents/Resources/Credits.rtf"

# --- Sign (ad hoc) -----------------------------------------------------------
ENT="gh-notch/Resources/gh-notch.entitlements"
if [ -f "$ENT" ]; then
  codesign -s - --force --entitlements "$ENT" "$APP"
else
  codesign -s - --force "$APP"
fi
codesign --verify "$APP"

echo "built $APP ($(find gh-notch -name '*.swift' | wc -l | tr -d ' ') files)"
