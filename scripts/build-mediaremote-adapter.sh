#!/bin/bash
# 从开源项目 ungive/mediaremote-adapter 编译 Universal (arm64 + x86_64) MediaRemoteAdapter.framework，
# 让 Intel MacBook Pro (macOS 15.4+) 与 Apple Silicon 均可使用通用系统级「正在播放」通道。
set -euo pipefail
cd "$(dirname "$0")/.."

UPSTREAM_URL="https://github.com/ungive/mediaremote-adapter.git"
UPSTREAM_REF="${MEDIAREMOTE_REF:-v0.9.1}"
ARCHS="${ADAPTER_ARCHS:-arm64;x86_64}"
OUT_DIR="Resources/NowPlaying"

if ! command -v cmake >/dev/null 2>&1; then
    echo "错误：需要 cmake。请先运行：brew install cmake" >&2
    exit 1
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "Cloning ungive/mediaremote-adapter (${UPSTREAM_REF})..."
git clone --depth 1 --branch "$UPSTREAM_REF" "$UPSTREAM_URL" "$TMP_DIR/src"

echo "Building MediaRemoteAdapter.framework for architectures: ${ARCHS}..."
cmake -S "$TMP_DIR/src" -B "$TMP_DIR/build" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES="$ARCHS" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0
cmake --build "$TMP_DIR/build" --config Release --parallel

BUILT_FW="$(find "$TMP_DIR/build" -maxdepth 3 -name 'MediaRemoteAdapter.framework' -type d | head -n 1)"
if [ -z "$BUILT_FW" ]; then
    echo "错误：未在构建目录中找到 MediaRemoteAdapter.framework" >&2
    exit 1
fi

mkdir -p "$OUT_DIR"
rm -rf "$OUT_DIR/MediaRemoteAdapter.framework"
cp -R "$BUILT_FW" "$OUT_DIR/MediaRemoteAdapter.framework"

if [ -f "$TMP_DIR/src/bin/mediaremote-adapter.pl" ]; then
    cp "$TMP_DIR/src/bin/mediaremote-adapter.pl" "$OUT_DIR/mediaremote-adapter.pl"
    chmod +x "$OUT_DIR/mediaremote-adapter.pl"
fi

echo "Updated $OUT_DIR/MediaRemoteAdapter.framework:"
lipo -info "$OUT_DIR/MediaRemoteAdapter.framework/Versions/A/MediaRemoteAdapter" || true
