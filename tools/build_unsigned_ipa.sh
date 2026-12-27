#!/bin/bash
set -euo pipefail

# Run on macOS with an Xcode installation that includes the iOS 27 SDK.
# No Apple account or signing certificate is needed for this step.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT="$ROOT/demo/SpringBoardInjector.xcodeproj"
APP_NAME="SpringBoardInjector"
IPA_PATH="${1:-$ROOT/build/$APP_NAME-unsigned.ipa}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/sb-injector.XXXXXX")"
DERIVED_DATA="$WORK/DerivedData"
PAYLOAD="$WORK/Payload"

cleanup() {
    rm -rf "$WORK"
}
trap cleanup EXIT

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "ERROR: Xcode builds require macOS." >&2
    exit 1
fi
if ! command -v xcodebuild >/dev/null 2>&1; then
    echo "ERROR: Install Xcode and its command-line tools first." >&2
    exit 1
fi

echo "[1/4] Building $APP_NAME for iOS without code signing..."
xcodebuild \
    -project "$PROJECT" \
    -scheme Demo \
    -configuration Release \
    -sdk iphoneos \
    -destination generic/platform=iOS \
    -derivedDataPath "$DERIVED_DATA" \
    ARCHS=arm64e \
    ONLY_ACTIVE_ARCH=YES \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" \
    DEVELOPMENT_TEAM="" \
    PROVISIONING_PROFILE_SPECIFIER="" \
    build

APP="$DERIVED_DATA/Build/Products/Release-iphoneos/$APP_NAME.app"
if [[ ! -d "$APP" ]]; then
    echo "ERROR: Build did not produce $APP" >&2
    exit 1
fi

echo "[2/4] Verifying the compiled application..."
EXECUTABLE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Info.plist")
if [[ "$EXECUTABLE" != "$APP_NAME" || ! -f "$APP/$EXECUTABLE" ]]; then
    echo "ERROR: The application executable is missing or misnamed." >&2
    exit 1
fi
if ! file "$APP/$EXECUTABLE" | grep -q 'Mach-O'; then
    echo "ERROR: The application executable is not a Mach-O binary." >&2
    exit 1
fi

echo "Building bundled CTFProbe as Inject.dylib..."
xcrun --sdk iphoneos clang \
    -arch arm64e \
    -isysroot "$(xcrun --sdk iphoneos --show-sdk-path)" \
    -miphoneos-version-min=27.0 \
    -dynamiclib -fobjc-arc \
    -framework Foundation \
    -install_name @executable_path/Inject.dylib \
    "$ROOT/research/CTFProbe.dylib.m" \
    -o "$APP/Inject.dylib"
file "$APP/Inject.dylib" | grep -q 'Mach-O'

echo "[3/4] Creating unsigned Payload..."
mkdir -p "$PAYLOAD"
ditto "$APP" "$PAYLOAD/$APP_NAME.app"
chmod 755 "$PAYLOAD/$APP_NAME.app/$EXECUTABLE"
if [[ -d "$PAYLOAD/$APP_NAME.app/_CodeSignature" ]]; then
    echo "ERROR: Unexpected code signature found in unsigned build." >&2
    exit 1
fi

echo "[4/4] Writing $IPA_PATH"
mkdir -p "$(dirname "$IPA_PATH")"
rm -f "$IPA_PATH"
(
    cd "$WORK"
    # Unlike `ditto -c -k Payload`, zip retains the required Payload/ prefix.
    zip -qry "$IPA_PATH" Payload
)
unzip -Z1 "$IPA_PATH" | grep -q '^Payload/'
unzip -Z1 "$IPA_PATH" | grep -q "^Payload/$APP_NAME.app/$EXECUTABLE$"

echo "Done: $IPA_PATH"
echo "This IPA is unsigned. Sign it with your preferred sideloading tool."
