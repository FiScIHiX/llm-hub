# pocket-tts (iOS)

English and German speech and fully local voice cloning for the LLM Hub iOS app, using
[PocketTTS.cpp](https://github.com/VolgaGerm/PocketTTS.cpp) at the same pinned revision as the Android app
(`e801e7d6c2692121a39e80ae525cb5265174a495`, MIT, with the Android app's local patches; see
`android/docs/pocket-tts.md`). `Sources/PocketTTSCore/pocket_tts.inc` is that file with one iOS change: the
tokenizer calls SentencePiece through the C API of the app's existing `swift-sentencepiece` package, so the app
links one SentencePiece copy. dr_libs are the same vendored decoders (MIT-0).

ONNX Runtime 1.24.1 is the official iOS xcframework from the `Microsoft.ML.OnnxRuntime` NuGet package (checked by SHA-256). It is not committed: run
`./fetch-onnxruntime.sh` once before opening the project. Models (KevinAHM/pocket-tts-onnx, CC-BY-4.0) are
downloaded in the app.

## German

The German model is the `onnx/german` bundle of KevinAHM/pocket-tts-onnx (same revision). Its graphs have
the same inputs and outputs as the English ones. `pocket_tts.inc` reads the bundle's `bundle.json`: it
inserts `bos_before_voice.npy` before the voice embeddings, replaces semicolons, removes the characters the
German config lists as absent from training data and skips the short-input space padding. The original
English layout has no `bundle.json` and behaves as before. Checked on Linux with the same C++ code and
ONNX Runtime 1.24.1: German speech from a cloned voice was transcribed correctly by Whisper.
