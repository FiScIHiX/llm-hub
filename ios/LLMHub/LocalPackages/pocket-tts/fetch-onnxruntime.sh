#!/bin/sh
# Downloads the official ONNX Runtime 1.24.1 iOS build (onnxruntime-c pod archive, MIT)
# into this package: onnxruntime.xcframework and the C/C++ headers in Sources/PocketTTSCore/ort.
set -eu
cd "$(dirname "$0")"
VERSION=1.24.1
[ -d onnxruntime.xcframework ] && [ -f Sources/PocketTTSCore/ort/onnxruntime_cxx_api.h ] && exit 0
TMP=$(mktemp -d)
curl -fsSL --retry 3 -o "$TMP/ort.zip" "https://download.onnxruntime.ai/pod-archive-onnxruntime-c-$VERSION.zip"
unzip -q "$TMP/ort.zip" -d "$TMP/ort"
rm -rf onnxruntime.xcframework
cp -R "$TMP/ort/onnxruntime.xcframework" .
mkdir -p Sources/PocketTTSCore/ort
cp "$TMP"/ort/Headers/*.h Sources/PocketTTSCore/ort/
cp "$TMP/ort/LICENSE" LICENSE-onnxruntime
rm -rf "$TMP"
echo "ONNX Runtime $VERSION ready"
