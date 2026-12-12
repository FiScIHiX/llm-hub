// C interface to PocketTTS.cpp for the LLM Hub iOS app.
#ifndef LLMHUB_POCKET_TTS_CORE_H
#define LLMHUB_POCKET_TTS_CORE_H

// Xcode links package targets with ld -r, which drops hidden symbols; keep the API visible.
#define LLMHUB_POCKET_API __attribute__((visibility("default")))

#ifdef __cplusplus
extern "C" {
#endif

/// Receives a chunk of 24 kHz mono float samples. Return 0 to cancel generation.
typedef int (*llmhub_pocket_chunk_cb)(void* context, const float* samples, long count);

/// Loads the ONNX models from models_dir (with tokenizer.model). Voice caches go to voices_dir/.cache.
/// Returns NULL and fills error on failure.
LLMHUB_POCKET_API void* llmhub_pocket_create(const char* models_dir, const char* voices_dir, int threads,
                           char* error, int error_length);

/// Encodes a reference recording (WAV, MP3 or FLAC, 3 to 30 seconds) and caches its voice state.
/// Returns 0 on success, -1 on failure.
LLMHUB_POCKET_API int llmhub_pocket_encode(void* engine, const char* voice_path, char* error, int error_length);

/// Speaks text in the voice of voice_path, streaming audio to callback.
/// Returns 0 when finished, 1 when the callback cancelled, -1 on failure.
LLMHUB_POCKET_API int llmhub_pocket_stream(void* engine, const char* text, const char* voice_path,
                         llmhub_pocket_chunk_cb callback, void* context,
                         char* error, int error_length);

LLMHUB_POCKET_API void llmhub_pocket_close(void* engine);

#ifdef __cplusplus
}
#endif

#endif
