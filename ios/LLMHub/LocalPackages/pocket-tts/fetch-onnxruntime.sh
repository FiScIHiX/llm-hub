#!/bin/sh
# Downloads the official ONNX Runtime 1.24.1 iOS build (MIT) into this package:
# onnxruntime.xcframework (static) and the C/C++ headers in Sources/PocketTTSCore/ort.
# Source: Microsoft's Microsoft.ML.OnnxRuntime NuGet package, which ships the same iOS
# xcframework as the onnxruntime-c pod. The package is checked against its SHA-256.
set -eu
cd "$(dirname "$0")"
VERSION=1.24.1
SHA256=5fca4421974b450711520f17a27e527fec60a78c2b6f9db3b05c159d9b5a346d
[ -d onnxruntime.xcframework ] && [ -f Sources/PocketTTSCore/ort/onnxruntime_cxx_api.h ] && exit 0
TMP=$(mktemp -d)
curl -fSL --retry 3 -o "$TMP/ort.nupkg" "https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/$VERSION/microsoft.ml.onnxruntime.$VERSION.nupkg"
echo "$SHA256  $TMP/ort.nupkg" | shasum -a 256 -c -
unzip -q "$TMP/ort.nupkg" 'runtimes/ios/native/onnxruntime.xcframework.zip' 'build/native/include/*' LICENSE -d "$TMP/pkg"
unzip -q "$TMP/pkg/runtimes/ios/native/onnxruntime.xcframework.zip" -d "$TMP/xcf"
rm -rf onnxruntime.xcframework
cp -R "$TMP/xcf/onnxruntime.xcframework" .
mkdir -p Sources/PocketTTSCore/ort
cp "$TMP"/pkg/build/native/include/*.h Sources/PocketTTSCore/ort/
cp "$TMP/pkg/LICENSE" LICENSE-onnxruntime
rm -rf "$TMP"
echo "ONNX Runtime $VERSION ready"
