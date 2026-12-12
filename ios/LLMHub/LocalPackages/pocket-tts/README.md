# pocket-tts (iOS)

English speech and fully local voice cloning for the LLM Hub iOS app, using
[PocketTTS.cpp](https://github.com/VolgaGerm/PocketTTS.cpp) at the same pinned revision as the Android app
(`e801e7d6c2692121a39e80ae525cb5265174a495`, MIT, with the Android app's local patches; see
`android/docs/pocket-tts.md`). `Sources/PocketTTSCore/pocket_tts.inc` is that file with one iOS change: the
tokenizer calls SentencePiece through the C API of the app's existing `swift-sentencepiece` package, so the app
links one SentencePiece copy. dr_libs are the same vendored decoders (MIT-0).

ONNX Runtime 1.24.1 is the official iOS xcframework from the `Microsoft.ML.OnnxRuntime` NuGet package (checked by SHA-256). It is not committed: run
`./fetch-onnxruntime.sh` once before opening the project. Models (KevinAHM/pocket-tts-onnx, CC-BY-4.0) are
downloaded in the app.
