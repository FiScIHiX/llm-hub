#!/bin/sh
# Downloads the official ONNX Runtime 1.24.1 iOS build (onnxruntime-c pod archive, MIT)
# into this package: onnxruntime.xcframework and the C/C++ headers in Sources/PocketTTSCore/ort.
set -eu
cd "$(dirname "$0")"
VERSION=1.24.1
[ -d onnxruntime.xcframework ] && [ -f Sources/PocketTTSCore/ort/onnxruntime_cxx_api.h ] && exit 0
TMP=$(mktemp -d)
# The same archive is published on the ONNX Runtime download host and its Azure storage origin.
OK=""
for BASE in https://download.onnxruntime.ai https://onnxruntimepackages.z14.web.core.windows.net; do
  if curl -fSL --retry 3 -o "$TMP/ort.zip" "$BASE/pod-archive-onnxruntime-c-$VERSION.zip"; then OK=1; break; fi
  echo "Download from $BASE failed"
done
[ -n "$OK" ] || { echo "Could not download ONNX Runtime $VERSION"; exit 1; }
unzip -q "$TMP/ort.zip" -d "$TMP/ort"
find "$TMP/ort" -maxdepth 4 | head -50
XCF=$(find "$TMP/ort" -type d -name 'onnxruntime.xcframework' | head -1)
HDR=$(find "$TMP/ort" -name 'onnxruntime_cxx_api.h' -not -path '*/onnxruntime.xcframework/*' | head -1)
[ -n "$HDR" ] || HDR=$(find "$TMP/ort" -name 'onnxruntime_cxx_api.h' | head -1)
[ -n "$XCF" ] && [ -n "$HDR" ] || { echo "Unexpected archive layout"; exit 1; }
rm -rf onnxruntime.xcframework
cp -R "$XCF" .
mkdir -p Sources/PocketTTSCore/ort
cp "$(dirname "$HDR")"/*.h Sources/PocketTTSCore/ort/
LIC=$(find "$TMP/ort" -maxdepth 2 -name LICENSE | head -1)
[ -n "$LIC" ] && cp "$LIC" LICENSE-onnxruntime
rm -rf "$TMP"
ls Sources/PocketTTSCore/ort
echo "ONNX Runtime $VERSION ready"
