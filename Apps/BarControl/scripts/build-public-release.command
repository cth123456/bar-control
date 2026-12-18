#!/bin/zsh
set -euo pipefail

# CI 公共发行构建：只负责生成已经签名、公证并可下载的 ZIP/DMG，
# 不创建 Git 标签、不改源码、不直接操作 GitHub Release。

PROJECT_DIR=${0:A:h:h}
cd "$PROJECT_DIR"

VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)
BUILD=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Info.plist)
NOTES="docs/release-notes/$VERSION.md"
APP_BUNDLE="$PROJECT_DIR/dist/Bar Control.app"
ZIP="$PROJECT_DIR/dist/BarControl-$VERSION.zip"
DMG="$PROJECT_DIR/dist/BarControl-$VERSION.dmg"

[[ -f "$NOTES" ]] || { print -u2 "缺少发布说明：$NOTES"; exit 2; }
[[ -n "${BARCONTROL_NOTARY_PROFILE:-}" ]] || {
    print -u2 "缺少 BARCONTROL_NOTARY_PROFILE；公共包必须完成 Apple 公证后才能发布。"
    exit 2
}

print "构建 Bar Control $VERSION (build $BUILD)"
BARCONTROL_DISTRIBUTION_BUILD=1 "$PROJECT_DIR/build.command"

[[ ! -e "$APP_BUNDLE/Contents/embedded.provisionprofile" ]] \
    || { print -u2 "公共 App 不得包含 embedded.provisionprofile"; exit 3; }
ENTITLEMENTS=$(/usr/bin/codesign -d --entitlements :- "$APP_BUNDLE" 2>/dev/null || true)
[[ "$ENTITLEMENTS" != *"com.apple.developer.icloud"* ]] \
    || { print -u2 "公共 App 不得包含 CloudKit development entitlement"; exit 3; }
/usr/bin/codesign --verify --deep --strict "$APP_BUNDLE"

/bin/rm -f "$ZIP" "$DMG"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP"
/usr/bin/xcrun notarytool submit "$ZIP" --keychain-profile "$BARCONTROL_NOTARY_PROFILE" --wait
/usr/bin/xcrun stapler staple "$APP_BUNDLE"
/usr/bin/xcrun stapler validate "$APP_BUNDLE"
/usr/bin/spctl --assess --type execute --verbose=4 "$APP_BUNDLE"

# 将已 stapled 的 App 重新封装，确保下载 ZIP 自身包含公证票据。
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP"
DMG_STAGING=$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/BarControlDMG.XXXXXX")
trap '/bin/rm -rf "$DMG_STAGING"' EXIT
/usr/bin/ditto --rsrc --extattr "$APP_BUNDLE" "$DMG_STAGING/Bar Control.app"
/bin/ln -s /Applications "$DMG_STAGING/Applications"
/usr/bin/hdiutil create -volname "Bar Control $VERSION" -srcfolder "$DMG_STAGING" -ov -format UDZO "$DMG"
/usr/bin/xcrun notarytool submit "$DMG" --keychain-profile "$BARCONTROL_NOTARY_PROFILE" --wait
/usr/bin/xcrun stapler staple "$DMG"
/usr/bin/xcrun stapler validate "$DMG"

print "PUBLIC_VERSION=$VERSION"
print "PUBLIC_BUILD=$BUILD"
print "PUBLIC_ZIP=$ZIP"
print "PUBLIC_DMG=$DMG"
print "PUBLIC_ZIP_SHA256=$(/usr/bin/shasum -a 256 "$ZIP" | /usr/bin/awk '{print $1}')"
