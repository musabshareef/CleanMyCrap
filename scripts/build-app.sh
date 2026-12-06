#!/bin/zsh
# Builds build/Clean My Crap.app (universal: Apple silicon + Intel).
#   --open           launch it afterwards
#   --install        sign with your Developer ID and replace the copy in /Applications.
#                    The Sniff button in Control Center only works that way: macOS looks its action up by
#                    bundle ID, finds the installed app, and wants a real signature. (Widgets work either way.)
#   SIGN_IDENTITY    codesign identity; defaults to ad-hoc ("-") for local builds
set -euo pipefail
cd "$(dirname "$0")/.."

OPEN= INSTALL=
for ARG in "$@"; do
  case $ARG in
    --open) OPEN=1 ;;
    --install) INSTALL=1 ;;
    *) echo "Unknown option: $ARG" >&2; exit 1 ;;
  esac
done

ARCHS=(--arch arm64 --arch x86_64)
swift build -c release $ARCHS
BINDIR="$(swift build -c release $ARCHS --show-bin-path)"

APP="build/Clean My Crap.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers" "$APP/Contents/Frameworks"
cp "$BINDIR/CleanMyCrap" "$APP/Contents/MacOS/CleanMyCrap"
# The `crap` command-line tool rides along; the app's menu links it into /usr/local/bin.
cp "$BINDIR/crap" "$APP/Contents/Helpers/crap"
# Sparkle (in-app updates). ditto keeps the framework's internal symlinks intact.
ditto "$BINDIR/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# The widgets: an app extension, with the app's version stamped on it (they have to match).
APPEX="$APP/Contents/PlugIns/CrapWidgets.appex"
mkdir -p "$APPEX/Contents/MacOS"
cp "$BINDIR/CrapWidgets" "$APPEX/Contents/MacOS/CrapWidgets"
cp Resources/Widgets-Info.plist "$APPEX/Contents/Info.plist"
for KEY in CFBundleShortVersionString CFBundleVersion; do
  /usr/libexec/PlistBuddy -c "Set :$KEY $(/usr/libexec/PlistBuddy -c "Print :$KEY" Resources/Info.plist)" "$APPEX/Contents/Info.plist"
done
# The control's icon (a custom symbol made from the app icon).
mkdir -p "$APPEX/Contents/Resources"
xcrun actool Resources/Widgets.xcassets --compile "$APPEX/Contents/Resources" --platform macosx \
  --minimum-deployment-target 26.0 --output-partial-info-plist build/widgets-partial.plist >/dev/null
[[ -f "$APPEX/Contents/Resources/Assets.car" ]] || { echo "Widget assets didn't compile." >&2; exit 1; }

# App Intents metadata: what tells macOS about the Sniff button in Control Center (and Shortcuts).
# Xcode does this as a build step; SwiftPM doesn't, so we run the same tool on what the compiler left behind.
intents_metadata() {  # <target> <bundle>
  local OBJ="$BINDIR/../../Intermediates.noindex/CleanMyCrap.build/Release/$1-p.build/Objects-normal/arm64"
  local LIST="build/$1-constvalues.txt"
  ls "$OBJ"/*.swiftconstvalues > "$LIST"
  mkdir -p "$2/Contents/Resources"
  xcrun appintentsmetadataprocessor --force --output "$2/Contents/Resources" \
    --toolchain-dir "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain" --sdk-root "$(xcrun --show-sdk-path)" \
    --xcode-version "$(xcodebuild -version | awk '/Build version/ {print $3}')" \
    --module-name "$1" --platform-family macOS --deployment-target 26.0 --target-triple arm64-apple-macos26.0 \
    --source-file-list "$OBJ/$1.SwiftFileList" --swift-const-vals-list "$LIST" 2>/dev/null
  grep -q SniffIntent "$2/Contents/Resources/Metadata.appintents/extract.actionsdata" \
    || { echo "No App Intents metadata for $1: the Sniff control won't show up." >&2; exit 1; }
}
intents_metadata CleanMyCrap "$APP"
intents_metadata CrapWidgets "$APPEX"

# Compile the Icon Composer icon (Resources/AppIcon.icon) into Assets.car + a legacy .icns.
xcrun actool Resources/AppIcon.icon --compile "$APP/Contents/Resources" \
  --app-icon AppIcon --platform macosx --minimum-deployment-target 26.0 --target-device mac \
  --output-partial-info-plist build/icon-partial.plist >/dev/null

IDENTITY="${SIGN_IDENTITY:--}"
if [[ -n $INSTALL && $IDENTITY == - ]]; then
  IDENTITY="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)"
  [[ -n $IDENTITY ]] || { echo "--install needs a Developer ID Application certificate (or set SIGN_IDENTITY)." >&2; exit 1; }
fi
# Sign inside-out: nested code first, then the bundle that seals it.
# Hardened runtime + secure timestamp are required for notarization (skipped for ad-hoc local builds).
if [[ $IDENTITY == - ]]; then FLAGS=(--force --sign -); else FLAGS=(--force --options runtime --timestamp --sign "$IDENTITY"); fi
SP="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
# Sparkle's own order (https://sparkle-project.org/documentation/sandboxing/#code-signing).
codesign $FLAGS "$SP/XPCServices/Installer.xpc"
codesign $FLAGS --preserve-metadata=entitlements "$SP/XPCServices/Downloader.xpc"
codesign $FLAGS "$SP/Autoupdate"
codesign $FLAGS "$SP/Updater.app"
codesign $FLAGS "$APP/Contents/Frameworks/Sparkle.framework"
codesign $FLAGS --entitlements Resources/CleanMyCrap.entitlements --identifier com.cleanmycrap.crap "$APP/Contents/Helpers/crap"
codesign $FLAGS --entitlements Resources/Widgets.entitlements "$APPEX"
codesign $FLAGS --entitlements Resources/CleanMyCrap.entitlements "$APP"
echo "Built $APP"

if [[ -n $INSTALL ]]; then
  INSTALLED="/Applications/Clean My Crap.app"
  LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  # Quit the app and its widget process, or macOS keeps running the old code.
  pkill -x CleanMyCrap || true
  pkill -x CrapWidgets || true
  rm -rf "$INSTALLED"
  ditto "$APP" "$INSTALLED"
  # One copy only, so the bundle ID can't resolve to the one in build/.
  $LSREGISTER -u "$PWD/$APP" >/dev/null 2>&1 || true
  $LSREGISTER -f "$INSTALLED"
  echo "Installed $INSTALLED (signed with: $IDENTITY)"
  APP="$INSTALLED"
fi

[[ -n $OPEN ]] && open "$APP"
exit 0
