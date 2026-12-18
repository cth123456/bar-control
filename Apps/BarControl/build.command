#!/bin/zsh
set -euo pipefail

PROJECT_DIR=${0:A:h}
PRODUCT_NAME="Bar Control"
APP_BUNDLE="$PROJECT_DIR/dist/$PRODUCT_NAME.app"
DISTRIBUTION_BUILD=${BARCONTROL_DISTRIBUTION_BUILD:-0}
SIGN_IDENTITY=${SIGN_IDENTITY:--}
CLOUDKIT_PROFILE=${CLOUDKIT_PROFILE:-}
PRIVATE_BUILD_ENV="$PROJECT_DIR/.signing/build.env"
if [[ -n "${BARCONTROL_TIMESTAMP_ARG+x}" ]]; then
    TIMESTAMP_ARG="$BARCONTROL_TIMESTAMP_ARG"
else
    TIMESTAMP_ARG="--timestamp"
fi
if [[ "$DISTRIBUTION_BUILD" == "1" ]]; then
    # Public builds must not inherit a device-bound Mac Development profile
    # or the optional CloudKit Development entitlement from this machine.
    CLOUDKIT_PROFILE=""
    BARCONTROL_CLOUDKIT_CONTAINER=""
    ENTITLEMENTS_PATH=""
    SIGN_IDENTITY=${BARCONTROL_DISTRIBUTION_SIGN_IDENTITY:-$(
        /usr/bin/security find-identity -v -p codesigning \
            | /usr/bin/awk -F '"' '/Developer ID Application/ { print $2; exit }'
    )}
    if [[ -z "$SIGN_IDENTITY" || "$SIGN_IDENTITY" == "-" ]]; then
        echo "缺少 Developer ID Application 证书。不能用 Apple Development/设备描述文件发布给其他 Mac。" >&2
        exit 2
    fi
    if [[ "$SIGN_IDENTITY" != *"Developer ID Application"* ]]; then
        echo "公共发布身份必须是 Developer ID Application；收到：$SIGN_IDENTITY" >&2
        exit 2
    fi
else
    [[ -f "$PRIVATE_BUILD_ENV" ]] && source "$PRIVATE_BUILD_ENV"
    ENTITLEMENTS_PATH=${BARCONTROL_ENTITLEMENTS:-"$PROJECT_DIR/.signing/BarControl.entitlements"}
    if [[ -z "$CLOUDKIT_PROFILE" && -f "$PROJECT_DIR/.signing/BarControlCloudKit.provisionprofile" ]]; then
        CLOUDKIT_PROFILE="$PROJECT_DIR/.signing/BarControlCloudKit.provisionprofile"
    fi
    if [[ "$SIGN_IDENTITY" == "-" && -n "$CLOUDKIT_PROFILE" ]]; then
        SIGN_IDENTITY=$(/usr/bin/security find-identity -v -p codesigning | /usr/bin/awk -F '"' '/Apple Development/ { print $2; exit }')
    fi
fi

cd "$PROJECT_DIR"
/usr/bin/swift build -c release
BUILD_BIN_PATH=$(/usr/bin/swift build -c release --show-bin-path)

/bin/rm -rf "$APP_BUNDLE"
/bin/mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
/usr/bin/ditto "$PROJECT_DIR/.build/release/CodexTouchBarNative" "$APP_BUNDLE/Contents/MacOS/CodexTouchBarNative"
/usr/bin/ditto "$BUILD_BIN_PATH/CodexTouchBarNative_CodexTouchBarNative.bundle" "$APP_BUNDLE/Contents/Resources/CodexTouchBarNative_CodexTouchBarNative.bundle"
/usr/bin/ditto "$PROJECT_DIR/.build/release/BarControlPowerHelper" "$APP_BUNDLE/Contents/MacOS/barcontrol-power-helper"
/usr/bin/ditto "$PROJECT_DIR/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
if [[ -n "${BARCONTROL_CLOUDKIT_CONTAINER:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Add :BarControlCloudKitContainerIdentifier string $BARCONTROL_CLOUDKIT_CONTAINER" "$APP_BUNDLE/Contents/Info.plist" 2>/dev/null \
        || /usr/libexec/PlistBuddy -c "Set :BarControlCloudKitContainerIdentifier $BARCONTROL_CLOUDKIT_CONTAINER" "$APP_BUNDLE/Contents/Info.plist"
fi
/usr/bin/ditto "$PROJECT_DIR/Resources" "$APP_BUNDLE/Contents/Resources"
"$PROJECT_DIR/../../scripts/compile-app-icon.command" \
    "$PROJECT_DIR/Resources/BarControl.icns" \
    "13.0" \
    "$APP_BUNDLE/Contents/Resources"
/bin/chmod +x "$APP_BUNDLE/Contents/MacOS/CodexTouchBarNative" "$APP_BUNDLE/Contents/MacOS/barcontrol-power-helper" "$APP_BUNDLE/Contents/Resources/codex_touchbar.py"
if [[ -n "$CLOUDKIT_PROFILE" && -f "$CLOUDKIT_PROFILE" && -f "$ENTITLEMENTS_PATH" && "$SIGN_IDENTITY" != "-" ]]; then
    /usr/bin/ditto "$CLOUDKIT_PROFILE" "$APP_BUNDLE/Contents/embedded.provisionprofile"
    /usr/bin/codesign --force --deep --options runtime --entitlements "$ENTITLEMENTS_PATH" --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
elif [[ "$DISTRIBUTION_BUILD" == "1" ]]; then
    /usr/bin/codesign --force --deep --options runtime "$TIMESTAMP_ARG" --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
else
    /usr/bin/codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
fi

# The power helper is invoked by sudo. It still needs the hardened runtime
# for public notarization, plus the library-validation exception for the
# Swift runtime. Re-sign it separately because sudo rewrites the bundle's
# top-level signature boundary.
if [[ "$DISTRIBUTION_BUILD" == "1" ]]; then
    /usr/bin/codesign --force --options runtime "$TIMESTAMP_ARG" \
        --entitlements "$PROJECT_DIR/PowerHelper.entitlements" \
        --sign "$SIGN_IDENTITY" "$APP_BUNDLE/Contents/MacOS/barcontrol-power-helper"
else
    # Local installs use a development identity and must not depend on Apple's
    # timestamp service being reachable; release builds still require a timestamp.
    /usr/bin/codesign --force --options runtime \
        --entitlements "$PROJECT_DIR/PowerHelper.entitlements" \
        --sign "$SIGN_IDENTITY" "$APP_BUNDLE/Contents/MacOS/barcontrol-power-helper"
fi

echo "$APP_BUNDLE"
