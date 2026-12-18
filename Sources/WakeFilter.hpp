#pragma once
#include <algorithm>
#include <array>
#include <cmath>

enum class WakeDecision { none, pass, ongoing, noBreak, sibilant, missing };
struct WakeMetrics {
    WakeDecision decision = WakeDecision::none;
    int beforeMs = -1, afterMs = -1, spanMs = -1;
    bool accepted() const { return decision == WakeDecision::pass; }
};

// Analyze 10 ms frames at 16 kHz. Retain only energy and crossing counts,
// never a recording. The streaming decoder normally responds several hundred
// milliseconds after the word, so check the existing tail without a timer.
class WakeFilter {
    struct Frame { float rms; int crossings; };
    static constexpr int capacity = 180;
    std::array<Frame,capacity> frames{};
    int head = 0, size = 0, samples = 0, changes = 0;
    float energy = 0, prev = 0;
    Frame back(int i) const { return frames[(head+capacity-1-i)%capacity]; }
public:
    void add(const float *p, int count) {
        for (int i=0; i<count; ++i) {
            float x = p[i];
            changes += (x < 0) != (prev < 0);
            prev = x;
            energy += x*x;
            if (++samples == 160) {
                frames[head] = {std::sqrt(energy/160), changes};
                head = (head+1)%capacity;
                size = std::min(size+1, capacity);
                samples = changes = 0;
                energy = 0;
            }
        }
    }
    WakeMetrics evaluate() const {
        WakeMetrics m;
        m.decision = WakeDecision::missing;
        if (size < 40) return m;
        std::array<float,capacity> levels;
        for (int i=0; i<size; ++i) levels[i] = back(i).rms;
        float peak = *std::max_element(levels.begin(), levels.begin()+std::min(100,size));
        std::nth_element(levels.begin(),levels.begin()+size/10,levels.begin()+size);
        float floor = std::max(0.0001f,levels[size/10]);
        float threshold = std::max(peak*.045f, std::min(peak*.22f,floor*2.5f));
        if (peak < floor*1.6f) return m;
        int tail = 0;
        while (tail<size && back(tail).rms < threshold) ++tail;
        m.afterMs = tail*10;
        if (tail < 15) { m.decision = WakeDecision::ongoing; return m; }
        if (tail > 85) return m;
        // A sustained high-frequency ending can be the S in "computers".
        // Ignore low-level broadband noise and brief consonant bursts.
        int hiss = 0;
        for (int i=std::max(0,tail-20); i<std::min(size,tail+24); ++i) {
            auto f = back(i);
            if (f.rms > std::max(floor*1.4f,peak*.019f) && f.crossings > 90) hiss += 2;
            else hiss = std::max(0,hiss-1);
            if (hiss >= 9) { m.decision = WakeDecision::sibilant; return m; }
        }
        // Search backward over a single utterance for a clear leading gap.
        int quiet = 0, start = tail;
        for (int i=tail; i<size; ++i) {
            if (back(i).rms >= threshold) {
                if (quiet >= 14) break;
                quiet = 0;
                start = i;
            } else ++quiet;
        }
        m.beforeMs = quiet*10;
        m.decision = quiet < 14 || start-tail > 95 ? WakeDecision::noBreak :
                     start-tail < 15 ? WakeDecision::missing : WakeDecision::pass;
        return m;
    }
};
