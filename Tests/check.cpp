#include "Detector.hpp"
#include <algorithm>
#include <cmath>
#include <iostream>
#include <random>
#include <vector>

// Use the same acoustic model for each trial, with independent stream state.
int main(int argc, char **argv) {
    if (argc < 5) return 2;
    auto word = std::stoi(argv[2]), level = std::stoi(argv[3]);
    if (word < 0 || word >= std::size(words) || level < 0 || level >= std::size(levels)) return 2;
    Detector detector(argv[1], words[word], levels[level], !getenv("NO_PAUSE_CHECK"));
    for (int i = 4; i < argc; ++i) {
        auto wav = SherpaOnnxReadWave(argv[i]);
        if (!wav || wav->sample_rate != 16000) return 2;
        std::vector<float> input(8000 + wav->num_samples + 16000);
        std::copy_n(wav->samples, wav->num_samples, input.begin() + 8000);
        SherpaOnnxFreeWave(wav);
        if (getenv("ROOM")) {
            // Attenuate, add two delayed reflections and deterministic noise.
            std::mt19937 rng(42);
            std::normal_distribution<float> noise(0, .00045);
            for (int j = (int)input.size() - 1; j >= 0; --j) {
                float echo = j > 1600 ? .35f*input[j-500] + .18f*input[j-1600] : 0;
                input[j] = .08f * (input[j] + echo) + noise(rng);
            }
        }
        detector.reset();
        int hits = 0;
        for (int j = 0; j < (int)input.size(); j += 320) {
            hits += detector.feed(input.data() + j, std::min(320, (int)input.size()-j));
            auto m = detector.metrics;
            if (getenv("TRACE_WAKE") && m.decision != WakeDecision::none)
                std::cerr << "decision=" << int(m.decision) << " before=" << m.beforeMs
                          << " after=" << m.afterMs << " span=" << m.spanMs << std::endl;
        }
        std::cout << hits << " " << argv[i] << std::endl;
    }
}
