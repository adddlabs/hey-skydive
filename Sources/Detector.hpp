#pragma once
#include "c-api.h"
#include "WakeFilter.hpp"
#include <string>
#include <stdexcept>

#include <cstring>

struct WakeWord {
    const char *name;
    const char *tokens;
    int trailingBlanks = 1;
};

// BPE segmentations from the bundled English GigaSpeech model.
inline constexpr WakeWord words[] = {
    // Give the decoder time to hear the ending and reject near matches.
    {"Computer", "▁COMP U TER\n▁COMP U TE @ignore\n▁COM M U TER @ignore\n"
                 "▁COMP U TER S @ignore\n▁COMP U T ING @ignore\n", 3},
    // Give similar sounds competing paths so they needn't resolve to "Sky".
    {"Hey Sky", "▁HE Y ▁S K Y\n▁HE Y ▁S K Y E\n"
                "▁HE Y ▁S CO T T @ignore\n▁HE Y ▁S K Y PE @ignore\n▁HE Y ▁GU Y S @ignore\n"},
    {"Jarvis", "▁JA R VI S\n▁JA R ▁VI S\n▁JA R VI CE\n"},
    {"Skydive", "▁S K Y D IVE\n▁S K Y ▁DI VE\n"},
    {"Hey Skydive", "▁HE Y ▁S K Y D IVE\n▁HE Y ▁S K Y ▁DI VE\n"}
};

struct Tuning {
    const char *name;
    float score, threshold;
};
inline constexpr Tuning levels[] = {
    {"Balanced", 1.2f, .12f},
    {"More sensitive", 1.45f, .07f},
    {"Fewer false triggers", .8f, .29f}
};

// One detector per audio callback queue.
class Detector {
    const SherpaOnnxKeywordSpotter *model = nullptr;
    const SherpaOnnxOnlineStream *stream = nullptr;
    WakeFilter filter;
    bool isolate;
public:
    WakeMetrics metrics;
    explicit Detector(std::string dir, WakeWord word = words[0], Tuning tuning = levels[0],
                      bool requirePause = true) : isolate(requirePause && std::strcmp(word.name,"Computer")==0) {
        auto enc = dir + "/encoder.onnx", dec = dir + "/decoder.onnx";
        auto join = dir + "/joiner.onnx", tokens = dir + "/tokens.txt";
        SherpaOnnxKeywordSpotterConfig c{};
        c.feat_config.sample_rate = 16000;
        c.feat_config.feature_dim = 80;
        c.model_config.transducer.encoder = enc.c_str();
        c.model_config.transducer.decoder = dec.c_str();
        c.model_config.transducer.joiner = join.c_str();
        c.model_config.tokens = tokens.c_str();
        c.model_config.num_threads = 1;
        c.model_config.provider = "cpu";
        c.keywords_buf = word.tokens;
        c.keywords_buf_size = (int)std::strlen(word.tokens);
        c.max_active_paths = 4;
        c.num_trailing_blanks = word.trailingBlanks;
        c.keywords_score = tuning.score;
        c.keywords_threshold = tuning.threshold;
        model = SherpaOnnxCreateKeywordSpotter(&c);
        if (!model) throw std::runtime_error("Could not load the wake word model");
        stream = SherpaOnnxCreateKeywordStream(model);
        if (!stream) {
            SherpaOnnxDestroyKeywordSpotter(model);
            throw std::runtime_error("Could not initialize the audio stream");
        }
    }
    Detector(const Detector &) = delete;
    Detector &operator=(const Detector &) = delete;
    ~Detector() {
        SherpaOnnxDestroyOnlineStream(stream);
        SherpaOnnxDestroyKeywordSpotter(model);
    }
    void reset() {
        auto fresh = SherpaOnnxCreateKeywordStream(model);
        if (!fresh) throw std::runtime_error("Could not create fresh stream");
        SherpaOnnxDestroyOnlineStream(stream);
        stream = fresh;
        filter = {};
        metrics = {};
    }
    bool feed(const float *samples, int count, int rate = 16000) {
        metrics = {};
        if (isolate) filter.add(samples,count);
        SherpaOnnxOnlineStreamAcceptWaveform(stream, rate, samples, count);
        bool hit = false;
        while (SherpaOnnxIsKeywordStreamReady(model, stream)) {
            SherpaOnnxDecodeKeywordStream(model, stream);
            auto result = SherpaOnnxGetKeywordResult(model, stream);
            if (!result) continue;
            if (result->keyword && *result->keyword) {
                if (!hit && std::strcmp(result->keyword, "ignore") != 0) {
                    metrics = isolate ? filter.evaluate() : WakeMetrics{WakeDecision::pass};
                    if (result->timestamps && result->count > 1) {
                        float span = result->timestamps[result->count-1] - result->timestamps[0];
                        if (span >= 0 && span < 10) metrics.spanMs = std::lround(span*1000);
                    }
                    hit = metrics.accepted();
                }
                SherpaOnnxResetKeywordStream(model, stream);
            }
            SherpaOnnxDestroyKeywordResult(result);
        }
        return hit;
    }
};
