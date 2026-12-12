// LLM Hub iOS adapter for PocketTTS.cpp (same role as android pocket_jni.cpp).
#define PTT_EMBEDDED
#define PTT_SHARED_LIB
#include "pocket_tts.inc"
#include "PocketTTSCore.h"

// Upstream RNG and profiler are process-global, so every engine operation is serialized.
static std::mutex llmhub_engine_mutex;

static void llmhub_copy_error(const char* message, char* error, int error_length) {
    if (!error || error_length <= 0) return;
    std::snprintf(error, size_t(error_length), "%s", message ? message : "Unknown error");
}

extern "C" void* llmhub_pocket_create(const char* models_dir, const char* voices_dir, int threads,
                                      char* error, int error_length) {
    std::lock_guard<std::mutex> lock(llmhub_engine_mutex);
    try {
        pocket_tts::Config config;
        config.models_dir = models_dir;
        config.voices_dir = voices_dir;
        config.tokenizer_path = config.models_dir + "/tokenizer.model";
        config.num_threads = threads;
        return new pocket_tts::PocketTTS(config);
    } catch (const std::exception& e) {
        llmhub_copy_error(e.what(), error, error_length);
        return nullptr;
    }
}

extern "C" int llmhub_pocket_encode(void* engine, const char* voice_path, char* error, int error_length) {
    std::lock_guard<std::mutex> lock(llmhub_engine_mutex);
    try {
        static_cast<pocket_tts::PocketTTS*>(engine)->encode_voice(voice_path);
        return 0;
    } catch (const std::exception& e) {
        llmhub_copy_error(e.what(), error, error_length);
        return -1;
    }
}

extern "C" int llmhub_pocket_stream(void* engine, const char* text, const char* voice_path,
                                    llmhub_pocket_chunk_cb callback, void* context,
                                    char* error, int error_length) {
    std::lock_guard<std::mutex> lock(llmhub_engine_mutex);
    try {
        if (!std::ifstream(voice_path).good()) throw std::runtime_error("Reference audio was deleted");
        bool cancelled = false;
        static_cast<pocket_tts::PocketTTS*>(engine)->stream(text, voice_path, [&](const float* data, size_t size) {
            if (callback(context, data, long(size)) == 0) { cancelled = true; return false; }
            return true;
        }, 500);
        return cancelled ? 1 : 0;
    } catch (const std::exception& e) {
        llmhub_copy_error(e.what(), error, error_length);
        return -1;
    }
}

extern "C" void llmhub_pocket_close(void* engine) {
    std::lock_guard<std::mutex> lock(llmhub_engine_mutex);
    delete static_cast<pocket_tts::PocketTTS*>(engine);
}
