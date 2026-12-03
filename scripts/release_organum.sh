#!/bin/bash
set -euo pipefail

# ==============================================================================
# Organum Release, Signing, Notarization & Distribution Script
# Builds Organum.app (arm64 or universal), injects GA4 MP secret at package time,
# signs with Developer ID + Hardened Runtime, packages styled DMG & ZIP,
# notarizes & staples via Apple Notary Service, and emits latest.json + organum.rb.
# ==============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$PROJECT_ROOT"

APP_NAME="Organum"
APP_BUNDLE="${APP_NAME}.app"
EXECUTABLE_NAME="Organum"
APP_BUNDLE_ID="app.mooziac.mac"
APP_VERSION="1.4.2"
APP_BUILD="42"
APP_MIN_OS="13.0"
APP_COPYRIGHT="© 2026 Alexey Egelskiy. MIT License (derived from Mooziac)."

SIGN_IDENTITY_DEFAULT="Developer ID Application: Oleksii Yehelskyi (QG9X3T2SAB)"
NOTARY_AUTH_KEY="${NOTARY_AUTH_KEY:-$HOME/.private_keys/AuthKey_X5SJQ3X247.p8}"
NOTARY_KEY_ID="${NOTARY_KEY_ID:-X5SJQ3X247}"
NOTARY_ISSUER_ID="${NOTARY_ISSUER_ID:-0635b165-8df6-4c3e-a41b-db9da323cbf1}"
GA4_MEASUREMENT_ID="G-1GQK716KT2"

ARCH_MODE="arm64"
SKIP_NOTARIZE=false
FORCE_ADHOC=false
INSTALL_LOCALLY=false
LAUNCH_AFTER_BUILD=false
KILL_EXISTING=false
BUNDLE_YTDLP=false
HEADLESS=false
CUSTOM_RELEASE_NOTES=""

usage() {
    cat <<EOF
Usage: $(basename "$0") [options]
  --version <ver>         CFBundleShortVersionString (default: $APP_VERSION)
  --build <num>           CFBundleVersion integer (default: $APP_BUILD)
  --arm64                 Build Apple Silicon (arm64) binary (default)
  --universal             Build Universal 2 (arm64 + x86_64) binary
  --release-notes <text>  Release notes for latest.json
  --skip-notarize         Skip xcrun notarytool submission and stapling
  --ad-hoc                Sign ad-hoc instead of Developer ID Application
  --headless              Skip Finder AppleScript DMG window opening
  --install               Install built Organum.app into /Applications (or ~/Applications)
  --kill                  Terminate running Organum processes before installing
  --launch                Open installed Organum.app after build (only with --install)
  --bundle-ytdlp          Bundle local yt-dlp binary into Contents/Resources if present
  -h, --help              Show this help
EOF
}

while [[ "$#" -gt 0 ]]; do
    case "$1" in
        --version) APP_VERSION="$2"; shift 2 ;;
        --build) APP_BUILD="$2"; shift 2 ;;
        --arm64) ARCH_MODE="arm64"; shift ;;
        --universal) ARCH_MODE="universal"; shift ;;
        --release-notes) CUSTOM_RELEASE_NOTES="$2"; shift 2 ;;
        --skip-notarize) SKIP_NOTARIZE=true; shift ;;
        --ad-hoc) FORCE_ADHOC=true; SKIP_NOTARIZE=true; shift ;;
        --headless) HEADLESS=true; shift ;;
        --install) INSTALL_LOCALLY=true; shift ;;
        --kill) KILL_EXISTING=true; shift ;;
        --launch) LAUNCH_AFTER_BUILD=true; shift ;;
        --bundle-ytdlp) BUNDLE_YTDLP=true; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
    esac
done

if [ -z "$CUSTOM_RELEASE_NOTES" ]; then
    CUSTOM_RELEASE_NOTES="Organum v${APP_VERSION}: Native 20-language UI, cloud auto-updates (organum.33rd.pro), privacy-first GA4 telemetry, and Developer ID notarization."
fi

DIST_DIR="$PROJECT_ROOT/dist"
STAGING_DIR="$DIST_DIR/staging"
DMG_STAGING_DIR="$DIST_DIR/dmg_root"
TEMP_DMG="$DIST_DIR/${APP_NAME}_temp.dmg"
FINAL_DMG="$DIST_DIR/${APP_NAME}.dmg"
FINAL_ZIP="$DIST_DIR/${APP_NAME}.zip"
TARGET_APP="$STAGING_DIR/$APP_BUNDLE"
ENTITLEMENTS_FILE="$PROJECT_ROOT/Mooziac.entitlements"
VOLUME_NAME="$APP_NAME"

if [ -w "/Applications" ]; then
    LOCAL_APP_DEST="/Applications/$APP_BUNDLE"
else
    LOCAL_APP_DEST="$HOME/Applications/$APP_BUNDLE"
fi

resolve_ga4_secret() {
    if [ -n "${ORGANUM_GA4_SECRET:-}" ]; then
        printf '%s' "$ORGANUM_GA4_SECRET"
        return 0
    fi
    if [ -f "$HOME/.config/organum/ga4_secret" ]; then
        tr -d '\r\n' < "$HOME/.config/organum/ga4_secret"
        return 0
    fi
    local py_bin="$HOME/.gemini/antigravity/scratch/google-mcp/venv/bin/python"
    local sa_json="$HOME/.config/claude-seo/service_account.json"
    if [ -x "$py_bin" ] && [ -f "$sa_json" ]; then
        "$py_bin" -c '
import json, urllib.request
from google.oauth2 import service_account
from google.auth.transport.requests import Request
creds = service_account.Credentials.from_service_account_file(
    "'"$sa_json"'",
    scopes=["https://www.googleapis.com/auth/analytics.edit"]
)
creds.refresh(Request())
req = urllib.request.Request(
    "https://analyticsadmin.googleapis.com/v1beta/properties/567074806/dataStreams/16472093431/measurementProtocolSecrets",
    headers={"Authorization": f"Bearer {creds.token}"}
)
with urllib.request.urlopen(req, timeout=10) as resp:
    data = json.loads(resp.read().decode())
secrets = data.get("measurementProtocolSecrets", [])
if secrets:
    print(secrets[0].get("secretValue", ""), end="")
' 2>/dev/null || true
        return 0
    fi
    return 0
}

echo "=================================================="
echo "  Organum Release Pipeline"
echo "  Version: $APP_VERSION (Build $APP_BUILD) | Arch: $ARCH_MODE"
echo "=================================================="

if [ "$KILL_EXISTING" = true ]; then
    echo "[1/8] Stopping running Organum instances..."
    killall "Organum" 2>/dev/null || true
    killall "Mooziac" 2>/dev/null || true
    sleep 0.5
else
    echo "[1/8] Preparing build workspace..."
fi

rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR" "$STAGING_DIR" "$DMG_STAGING_DIR"

echo "[2/8] Compiling release binary ($ARCH_MODE)..."
ARM_SCRATCH="$PROJECT_ROOT/.build/release-arm64"
INTEL_SCRATCH="$PROJECT_ROOT/.build/release-x86_64"
BIN_PATH=""

swift build --triple arm64-apple-macosx -c release --product Mooziac --scratch-path "$ARM_SCRATCH"
ARM_BIN_DIR="$(swift build --triple arm64-apple-macosx -c release --product Mooziac --scratch-path "$ARM_SCRATCH" --show-bin-path)"
ARM_BIN="$ARM_BIN_DIR/Mooziac"
if [ ! -f "$ARM_BIN" ]; then
    echo "Error: arm64 binary not found at $ARM_BIN" >&2
    exit 1
fi

if [ "$ARCH_MODE" = "universal" ]; then
    swift build --triple x86_64-apple-macosx -c release --product Mooziac --scratch-path "$INTEL_SCRATCH"
    INTEL_BIN_DIR="$(swift build --triple x86_64-apple-macosx -c release --product Mooziac --scratch-path "$INTEL_SCRATCH" --show-bin-path)"
    INTEL_BIN="$INTEL_BIN_DIR/Mooziac"
    if [ ! -f "$INTEL_BIN" ]; then
        echo "Error: x86_64 binary not found at $INTEL_BIN" >&2
        exit 1
    fi
    UNIVERSAL_BIN="$DIST_DIR/${APP_NAME}_universal"
    lipo -create -output "$UNIVERSAL_BIN" "$ARM_BIN" "$INTEL_BIN"
    lipo "$UNIVERSAL_BIN" -verify_arch arm64
    lipo "$UNIVERSAL_BIN" -verify_arch x86_64
    BIN_PATH="$UNIVERSAL_BIN"
else
    BIN_PATH="$ARM_BIN"
fi

echo "    Binary architectures:"
lipo -info "$BIN_PATH"

echo "[3/8] Assembling $APP_BUNDLE & preserving Resources/..."
CONTENTS_DIR="$TARGET_APP/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/$EXECUTABLE_NAME"
chmod 755 "$MACOS_DIR/$EXECUTABLE_NAME"

# Preserve all runtime assets from Resources/
for asset in \
    AppIcon.icns \
    AppIcon.png \
    MOOZIAC_transparent.png \
    launch_transparent.png \
    MOOZIAC.png \
    MenuBarIcon.png \
    MenuBarIcon@2x.png \
    trackpad.html \
    macbook_panel.jpg \
    dmg_background.png; do
    if [ -f "$PROJECT_ROOT/Resources/$asset" ]; then
        cp "$PROJECT_ROOT/Resources/$asset" "$RESOURCES_DIR/$asset"
    fi
done

if [ -d "$PROJECT_ROOT/Resources/Extensions" ]; then
    echo "    Bundling Web Extensions (uBlockOriginLite)..."
    cp -R "$PROJECT_ROOT/Resources/Extensions" "$RESOURCES_DIR/"
    # Ensure non-Mach-O extension files (e.g. .js) do not carry stray executable bits
    find "$RESOURCES_DIR/Extensions" -type f -exec chmod 644 {} +
fi

if [ "$BUNDLE_YTDLP" = true ]; then
    if [ -f "/opt/homebrew/bin/yt-dlp" ]; then
        cp "/opt/homebrew/bin/yt-dlp" "$RESOURCES_DIR/yt-dlp"
        chmod 755 "$RESOURCES_DIR/yt-dlp"
    elif [ -f "/usr/local/bin/yt-dlp" ]; then
        cp "/usr/local/bin/yt-dlp" "$RESOURCES_DIR/yt-dlp"
        chmod 755 "$RESOURCES_DIR/yt-dlp"
    fi
fi

GA4_SECRET="$(resolve_ga4_secret)"
if [ -n "$GA4_SECRET" ]; then
    echo "    Injecting OrganumGA4Secret into Info.plist at package time..."
else
    echo "    Warning: OrganumGA4Secret not found (set ORGANUM_GA4_SECRET or ~/.config/organum/ga4_secret). Telemetry secret omitted."
fi

cat <<EOF > "$CONTENTS_DIR/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>$EXECUTABLE_NAME</string>
    <key>CFBundleIdentifier</key>
    <string>$APP_BUNDLE_ID</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon.icns</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$APP_VERSION</string>
    <key>CFBundleVersion</key>
    <string>$APP_BUILD</string>
    <key>CFBundleGetInfoString</key>
    <string>$APP_NAME $APP_VERSION, $APP_COPYRIGHT</string>
    <key>NSHumanReadableCopyright</key>
    <string>$APP_COPYRIGHT</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.music</string>
    <key>LSMinimumSystemVersion</key>
    <string>$APP_MIN_OS</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppSleepDisabled</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>OrganumGA4MeasurementID</key>
    <string>$GA4_MEASUREMENT_ID</string>
    <key>LastFMAPIKey</key>
    <string>${MOOZIAC_LASTFM_API_KEY:-""}</string>
    <key>LastFMSharedSecret</key>
    <string>${MOOZIAC_LASTFM_SECRET:-""}</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>$APP_BUNDLE_ID</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>organum</string>
                <string>mooziac</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
EOF

if [ -n "$GA4_SECRET" ]; then
    /usr/libexec/PlistBuddy -c "Add :OrganumGA4Secret string $GA4_SECRET" "$CONTENTS_DIR/Info.plist"
fi

echo "[4/8] Stripping debug symbols & signing inside-out..."
strip -x -S "$MACOS_DIR/$EXECUTABLE_NAME"

SIGN_IDENTITY=""
if [ "$FORCE_ADHOC" = false ]; then
    if security find-identity -v -p codesigning 2>/dev/null | grep -Fq "$SIGN_IDENTITY_DEFAULT"; then
        SIGN_IDENTITY="$SIGN_IDENTITY_DEFAULT"
    else
        SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F '"' '/Developer ID Application/ {print $2; exit}')"
    fi
fi

ENTITLEMENTS_ARGS=()
if [ -f "$ENTITLEMENTS_FILE" ]; then
    ENTITLEMENTS_ARGS=(--entitlements "$ENTITLEMENTS_FILE")
fi

# Strip Finder/quarantine metadata before signing
xattr -cr "$TARGET_APP" 2>/dev/null || true

if [ -n "$SIGN_IDENTITY" ]; then
    SIGN_STATUS="Developer ID ($SIGN_IDENTITY)"
    echo "    Signing with: $SIGN_IDENTITY"

    # Inside-out: sign any nested Mach-O binaries or frameworks first
    while IFS= read -r -d '' nested; do
        if file -b "$nested" | grep -q "Mach-O"; then
            codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$nested"
        fi
    done < <(find "$CONTENTS_DIR" -mindepth 2 -type f ! -path "$MACOS_DIR/$EXECUTABLE_NAME" -print0)

    codesign --force --options runtime --timestamp "${ENTITLEMENTS_ARGS[@]}" \
        --sign "$SIGN_IDENTITY" --identifier "$APP_BUNDLE_ID" "$TARGET_APP"
else
    SIGN_STATUS="Ad-hoc (Hardened Runtime)"
    echo "    Developer ID certificate unavailable or --ad-hoc specified; ad-hoc signing..."
    codesign --force --options runtime "${ENTITLEMENTS_ARGS[@]}" \
        --sign - --identifier "$APP_BUNDLE_ID" "$TARGET_APP"
fi

codesign --verify --deep --strict --verbose=2 "$TARGET_APP"

echo "[5/8] Creating styled Organum.dmg..."
cp -R "$TARGET_APP" "$DMG_STAGING_DIR/$APP_BUNDLE"
ln -s /Applications "$DMG_STAGING_DIR/Applications"

mkdir -p "$DMG_STAGING_DIR/.background"
if [ -f "$PROJECT_ROOT/Resources/dmg_background.png" ]; then
    cp "$PROJECT_ROOT/Resources/dmg_background.png" "$DMG_STAGING_DIR/.background/dmg_background.png"
fi
if [ -f "$PROJECT_ROOT/Resources/AppIcon.icns" ]; then
    cp "$PROJECT_ROOT/Resources/AppIcon.icns" "$DMG_STAGING_DIR/.VolumeIcon.icns"
fi

rm -f "$TEMP_DMG" "$FINAL_DMG"
hdiutil detach "/Volumes/$VOLUME_NAME" -force 2>/dev/null || true
hdiutil create -srcfolder "$DMG_STAGING_DIR" -volname "$VOLUME_NAME" \
    -fs HFS+ -fsargs "-c c=64,a=16,e=16" -format UDRW -size 180m "$TEMP_DMG" > /dev/null

DEVICE="$(hdiutil attach -readwrite -noverify -noautoopen "$TEMP_DMG" | grep -E '/Volumes/' | awk '{print $1}' | head -n 1)"
sleep 1

if [ "$HEADLESS" = false ] && pgrep -x "Finder" >/dev/null 2>&1; then
    echo "    Applying Finder DMG layout..."
    osascript <<EOF || true
tell application "Finder"
    tell disk "$VOLUME_NAME"
        open
        delay 1
        set current view of container window to icon view
        try
            set toolbar visible of container window to false
        end try
        try
            set statusbar visible of container window to false
        end try
        try
            set pathbar visible of container window to false
        end try
        set the bounds of container window to {360, 140, 1040, 652}

        set theViewOptions to the icon view options of container window
        set arrangement of theViewOptions to not arranged
        set icon size of theViewOptions to 120
        set text size of theViewOptions to 12
        set label position of theViewOptions to bottom
        set background picture of theViewOptions to file ".background:dmg_background.png"

        set position of item "$APP_BUNDLE" to {180, 135}
        set position of item "Applications" to {500, 135}

        update without registering applications
        delay 2
    end tell
end tell
EOF
fi

if [ -f "$PROJECT_ROOT/Resources/AppIcon.icns" ]; then
    cp "$PROJECT_ROOT/Resources/AppIcon.icns" "/Volumes/$VOLUME_NAME/.VolumeIcon.icns" 2>/dev/null || true
    SetFile -c icnC "/Volumes/$VOLUME_NAME/.VolumeIcon.icns" 2>/dev/null || true
    SetFile -a C "/Volumes/$VOLUME_NAME" 2>/dev/null || true
    SetFile -a V "/Volumes/$VOLUME_NAME/.VolumeIcon.icns" 2>/dev/null || true
fi
if [ -d "/Volumes/$VOLUME_NAME/.background" ]; then
    SetFile -a V "/Volumes/$VOLUME_NAME/.background" 2>/dev/null || true
fi
if [ "$HEADLESS" = false ] && pgrep -x "Finder" >/dev/null 2>&1; then
    osascript -e "tell application \"Finder\" to close (every window whose name is \"$VOLUME_NAME\")" 2>/dev/null || true
fi

sync
sleep 1
if [ -n "$DEVICE" ]; then
    hdiutil detach "$DEVICE" -force > /dev/null 2>&1 || hdiutil detach "/Volumes/$VOLUME_NAME" -force > /dev/null 2>&1 || true
else
    hdiutil detach "/Volumes/$VOLUME_NAME" -force > /dev/null 2>&1 || true
fi
sleep 1

hdiutil convert "$TEMP_DMG" -format UDZO -imagekey zlib-level=9 -o "$FINAL_DMG" > /dev/null
rm -f "$TEMP_DMG"

if [ -n "$SIGN_IDENTITY" ]; then
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$FINAL_DMG"
fi

if [ "$SKIP_NOTARIZE" = false ] && [ -n "$SIGN_IDENTITY" ]; then
    if [ ! -f "$NOTARY_AUTH_KEY" ]; then
        echo "Error: Notary AuthKey not found at $NOTARY_AUTH_KEY" >&2
        exit 1
    fi
    echo "[6/8] Submitting Organum.dmg to Apple Notary Service (Key $NOTARY_KEY_ID)..."
    xcrun notarytool submit "$FINAL_DMG" \
        --key "$NOTARY_AUTH_KEY" \
        --key-id "$NOTARY_KEY_ID" \
        --issuer "$NOTARY_ISSUER_ID" \
        --wait

    echo "    Stapling notarization tickets..."
    xcrun stapler staple "$FINAL_DMG"
    xcrun stapler staple "$TARGET_APP"
    xcrun stapler validate "$FINAL_DMG"
    xcrun stapler validate "$TARGET_APP"
    spctl -a -t exec -vvv "$TARGET_APP" || true
else
    echo "[6/8] Skipping Apple Notarization (--skip-notarize or ad-hoc)..."
fi

echo "[7/8] Creating Organum.zip & release metadata..."
rm -f "$FINAL_ZIP"
ditto -c -k --keepParent "$TARGET_APP" "$FINAL_ZIP"

DMG_SHA256="$(shasum -a 256 "$FINAL_DMG" | awk '{print $1}')"
ZIP_SHA256="$(shasum -a 256 "$FINAL_ZIP" | awk '{print $1}')"

cat <<EOF > "$DIST_DIR/checksums.txt"
$DMG_SHA256  ${APP_NAME}.dmg
$ZIP_SHA256  ${APP_NAME}.zip
EOF

RELEASE_DATE="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
python3 - "$DIST_DIR/latest.json" "$APP_VERSION" "$APP_BUILD" "$RELEASE_DATE" "$DMG_SHA256" "$ZIP_SHA256" "$CUSTOM_RELEASE_NOTES" "$APP_MIN_OS" <<'PY'
import json, sys
out_path, ver, build_str, rel_date, dmg_sha, zip_sha, notes, min_os = sys.argv[1:9]
payload = {
    "version": ver,
    "build": int(build_str),
    "releaseDate": rel_date,
    "downloadUrl": "https://organum.33rd.pro/Organum.dmg",
    "zipUrl": "https://organum.33rd.pro/Organum.zip",
    "githubDownloadUrl": f"https://github.com/UniversalSDK/Organum/releases/download/v{ver}/Organum.dmg",
    "githubZipUrl": f"https://github.com/UniversalSDK/Organum/releases/download/v{ver}/Organum.zip",
    "sha256": dmg_sha,
    "zipSha256": zip_sha,
    "releaseNotes": notes,
    "minOS": min_os,
}
with open(out_path, "w", encoding="utf-8") as f:
    json.dump(payload, f, indent=2, ensure_ascii=False)
    f.write("\n")
PY

ARCH_CASK_LINE=""
if [ "$ARCH_MODE" = "arm64" ]; then
    ARCH_CASK_LINE=$'  depends_on arch: :arm64\n'
fi

cat <<EOF > "$DIST_DIR/organum.rb"
cask "organum" do
  version "$APP_VERSION"
  sha256 "$DMG_SHA256"

  url "https://github.com/UniversalSDK/Organum/releases/download/v#{version}/Organum.dmg"
  name "Organum"
  desc "Native macOS menu bar player for YouTube Music and offline audio with edge gestures and synced lyrics"
  homepage "https://organum.33rd.pro/"

  livecheck do
    url "https://organum.33rd.pro/api/latest.json"
    strategy :json do |json|
      json["version"]
    end
  end

  auto_updates true
  depends_on macos: ">= :ventura"
${ARCH_CASK_LINE}
  app "Organum.app"

  zap trash: [
    "~/Library/Application Support/Mooziac",
    "~/Library/Application Support/Organum",
    "~/Library/Caches/app.mooziac.mac",
    "~/Library/HTTPStorages/app.mooziac.mac",
    "~/Library/Preferences/app.mooziac.mac.plist",
  ]
end
EOF

if [ "$INSTALL_LOCALLY" = true ]; then
    echo "[8/8] Installing $APP_BUNDLE to $LOCAL_APP_DEST..."
    rm -rf "$LOCAL_APP_DEST"
    ditto "$TARGET_APP" "$LOCAL_APP_DEST"
    if [ "$LAUNCH_AFTER_BUILD" = true ]; then
        open "$LOCAL_APP_DEST"
    fi
else
    echo "[8/8] Skipping local install (pass --install to copy to $LOCAL_APP_DEST)."
fi

DMG_SIZE="$(du -h "$FINAL_DMG" | cut -f1 | tr -d ' ')"
ZIP_SIZE="$(du -h "$FINAL_ZIP" | cut -f1 | tr -d ' ')"

echo ""
echo "=================================================="
echo "  Organum Release Build Complete"
echo "=================================================="
echo "  Version:        $APP_VERSION ($APP_BUILD)"
echo "  Bundle ID:      $APP_BUNDLE_ID"
echo "  Arch:           $ARCH_MODE"
echo "  Signing:        $SIGN_STATUS"
echo "  App Bundle:     $TARGET_APP"
echo "  DMG Installer:  $FINAL_DMG ($DMG_SIZE) sha256=$DMG_SHA256"
echo "  ZIP Archive:    $FINAL_ZIP ($ZIP_SIZE) sha256=$ZIP_SHA256"
echo "  Manifest:       $DIST_DIR/latest.json"
echo "  Homebrew Cask:  $DIST_DIR/organum.rb"
echo "=================================================="
