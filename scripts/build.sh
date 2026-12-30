#!/bin/bash
# 编译并打包成 build/DockBar.app（支持 Intel x86_64 / Apple Silicon arm64 / Universal 双架构）
#   ./scripts/build.sh                    # 按当前 Mac 架构编译 .app
#   ./scripts/build.sh dmg                # 编译 .app 并打 .dmg
#   ./scripts/build.sh dmg --universal    # 编译 Universal (arm64 + x86_64) 并打 .dmg
#   ./scripts/build.sh --arch x86_64      # 指定编译 Intel x86_64
set -euo pipefail
cd "$(dirname "$0")/.."

MAKE_DMG=false
TARGET_ARCH="${ARCH:-native}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        dmg)
            MAKE_DMG=true
            shift
            ;;
        --universal)
            TARGET_ARCH="universal"
            shift
            ;;
        --arch)
            TARGET_ARCH="${2:-native}"
            shift 2
            ;;
        *)
            echo "未知参数: $1" >&2
            exit 1
            ;;
    esac
done

if [[ "$TARGET_ARCH" == "native" ]]; then
    TARGET_ARCH="$(uname -m)"
fi

APP_NAME="DockBar"
APP="build/$APP_NAME.app"
mkdir -p build
touch build/.metadata_never_index

if [ -z "${SIGN_IDENTITY:-}" ]; then
    IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
    SIGN_IDENTITY="$(awk -F'"' '/Developer ID Application/ {print $2; exit}' <<<"$IDENTITIES")"
    if [ -z "$SIGN_IDENTITY" ]; then
        SIGN_IDENTITY="$(awk -F'"' '/Apple Development/ {print $2; exit}' <<<"$IDENTITIES")"
    fi
fi
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

# 打包前把 VERSION 同步进 Info.plist，避免版本漂移
./scripts/bump-version.sh

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

HOST_ARCH="$(uname -m)"
HAS_XCTEST=false
if xcrun --find xctest >/dev/null 2>&1; then
    HAS_XCTEST=true
fi

compile_with_swiftc() {
    local arch="$1"
    local out_bin="$2"
    local sdk
    sdk="$(xcrun --show-sdk-path)"
    echo "Compiling $APP_NAME ($arch) directly with swiftc (no Xcode/xctest required)..."
    swiftc -O -module-name "$APP_NAME" \
        -sdk "$sdk" \
        -target "${arch}-apple-macos13.0" \
        Sources/DockBar/*.swift \
        -framework AppKit \
        -framework ApplicationServices \
        -framework CoreGraphics \
        -framework IOKit \
        -framework CoreAudio \
        -framework AudioToolbox \
        -o "$out_bin"
}

if [[ "$TARGET_ARCH" == "universal" ]]; then
    echo "Building $APP_NAME (Universal: arm64 + x86_64)..."
    if [[ "$HAS_XCTEST" == true ]]; then
        swift build -c release --arch arm64
        swift build -c release --arch x86_64
        ARM_BIN="$(swift build -c release --arch arm64 --show-bin-path)/$APP_NAME"
        X86_BIN="$(swift build -c release --arch x86_64 --show-bin-path)/$APP_NAME"
        lipo -create "$ARM_BIN" "$X86_BIN" -output "$APP/Contents/MacOS/$APP_NAME"
    else
        compile_with_swiftc arm64 "build/${APP_NAME}-arm64"
        compile_with_swiftc x86_64 "build/${APP_NAME}-x86_64"
        lipo -create "build/${APP_NAME}-arm64" "build/${APP_NAME}-x86_64" -output "$APP/Contents/MacOS/$APP_NAME"
        rm -f "build/${APP_NAME}-arm64" "build/${APP_NAME}-x86_64"
    fi
elif [[ "$HAS_XCTEST" == false ]]; then
    compile_with_swiftc "$TARGET_ARCH" "$APP/Contents/MacOS/$APP_NAME"
elif [[ "$TARGET_ARCH" == "$HOST_ARCH" ]]; then
    echo "Building $APP_NAME (native: $HOST_ARCH)..."
    swift build -c release
    BIN_DIR="$(swift build -c release --show-bin-path)"
    cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
else
    echo "Building $APP_NAME ($TARGET_ARCH)..."
    swift build -c release --arch "$TARGET_ARCH"
    BIN_DIR="$(swift build -c release --arch "$TARGET_ARCH" --show-bin-path)"
    cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
fi

strip -S "$APP/Contents/MacOS/$APP_NAME" || true
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp -R Resources/NowPlaying "$APP/Contents/Resources/NowPlaying"

ADAPTER_BIN="$APP/Contents/Resources/NowPlaying/MediaRemoteAdapter.framework/Versions/A/MediaRemoteAdapter"
if [[ -f "$ADAPTER_BIN" ]]; then
    ADAPTER_ARCHS="$(lipo -archs "$ADAPTER_BIN" 2>/dev/null || true)"
    if [[ "$TARGET_ARCH" == "x86_64" || "$TARGET_ARCH" == "universal" ]] && [[ "$ADAPTER_ARCHS" != *"x86_64"* ]]; then
        echo "提示：当前 MediaRemoteAdapter.framework 仅包含 [$ADAPTER_ARCHS]，缺少 x86_64。"
        echo "     Intel Mac 如需在 macOS 15.4+ 识别浏览器/第三方播放器，请先运行 ./scripts/build-mediaremote-adapter.sh"
        echo "     （未重建时仍会自动回退到原生 MediaRemote / Apple Music / Spotify 通道）"
    fi
    codesign --force --sign "$( [[ "$SIGN_IDENTITY" == "-" ]] && echo - || echo "$SIGN_IDENTITY")" \
        "$ADAPTER_BIN" 2>/dev/null || true
fi

echo "Version: $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist") ($(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist"))"
echo "Binary archs: $(lipo -archs "$APP/Contents/MacOS/$APP_NAME" 2>/dev/null || echo "$TARGET_ARCH")"

# 固定 identifier，减轻辅助功能 TCC 因签名抖动反复失效
case "$SIGN_IDENTITY" in
    -) codesign --force --sign - --identifier com.yanghuanrong.dockbar "$APP" ;;
    "Developer ID"*)
        codesign --force --options runtime --timestamp=none --sign "$SIGN_IDENTITY" "$APP" ;;
    *) codesign --force --sign "$SIGN_IDENTITY" "$APP" ;;
esac

echo "Signed with: $SIGN_IDENTITY"
echo "Built $APP"

if [[ "$MAKE_DMG" == true ]]; then
    VERSION="$(sed -n '1p' VERSION)"
    SUFFIX=""
    if [[ "$TARGET_ARCH" == "universal" ]]; then
        SUFFIX="-universal"
    elif [[ "$TARGET_ARCH" == "x86_64" ]]; then
        SUFFIX="-intel"
    fi
    DMG="build/${APP_NAME}-${VERSION}${SUFFIX}.dmg"
    STAGING="build/dmg-staging"
    rm -rf "$STAGING" "$DMG"
    mkdir -p "$STAGING"
    cp -R "$APP" "$STAGING/"
    ln -s /Applications "$STAGING/Applications"
    hdiutil create -volname "$APP_NAME" -srcfolder "$STAGING" -format UDZO "$DMG" -ov >/dev/null
    rm -rf "$STAGING"
    echo "DMG: $DMG"
fi

echo "Run: open $APP"
