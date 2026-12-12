// swift-tools-version:5.9
import PackageDescription

// PocketTTS.cpp (English speech and local voice cloning) for the LLM Hub iOS app.
// onnxruntime.xcframework and ort/*.h come from the official ONNX Runtime 1.24.1 iOS build (NuGet):
// run ./fetch-onnxruntime.sh once before building (the CI workflow does this).
let package = Package(
    name: "pocket-tts",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "PocketTTSCore", targets: ["PocketTTSCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/liuliu/swift-sentencepiece", revision: "8d17bf2e017c97563e8805545d676be9739b6c0e"),
    ],
    targets: [
        .binaryTarget(name: "onnxruntime", path: "onnxruntime.xcframework"),
        .target(
            name: "PocketTTSCore",
            dependencies: [
                "onnxruntime",
                .product(name: "SentencePiece", package: "swift-sentencepiece"),
            ],
            path: "Sources/PocketTTSCore",
            exclude: ["pocket_tts.inc", "dr_wav.h", "dr_mp3.h", "dr_flac.h", "ort"],
            sources: ["PocketTTSCore.cpp"],
            publicHeadersPath: "include",
            cxxSettings: [
                .headerSearchPath("."),
                .headerSearchPath("ort"),
                .unsafeFlags(["-O3", "-fvisibility=hidden", "-fvisibility-inlines-hidden"]),
            ],
            linkerSettings: [
                .linkedLibrary("c++"),
                .linkedFramework("CoreML", .when(platforms: [.iOS])),
                .linkedFramework("Foundation"),
            ]
        ),
    ],
    cxxLanguageStandard: .cxx17
)
