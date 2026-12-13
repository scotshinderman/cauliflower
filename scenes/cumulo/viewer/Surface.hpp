#pragma once
#include <simd/simd.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <random>
#include <vector>
#include <stdexcept>

namespace surface {
using V = simd_float3;
using Ball = simd_float4;
struct Options {
    unsigned generation;
    float ratio, coverage, protrusion, blend, upward, jitter, crest;
    unsigned seed;
};

// Normalized coordinates, root radius 1. The same sorted local lists serve
// CPU attachment queries and Metal voxelization. A ball can only affect
// the zero surface within one blend width of its boundary.
struct Tree {
    static constexpr int side = 48;
    static constexpr float extent = 3.f;
    static constexpr unsigned budget = 24000;
    Options opt;
    std::vector<Ball> balls;
    std::vector<std::vector<unsigned>> bins;
    std::vector<unsigned> counts;
    std::mt19937 rng;
    bool capped = false;
    float rand01() { return float(rng() >> 8) / 16777216.f; }
    static int cell(float x) { return std::clamp(int((x + extent) * 8.f), 0, side - 1); }
    static int index(int x, int y, int z) { return x + side * (y + side * z); }
    const auto &nearby(V x) const { return bins[index(cell(x.x), cell(x.y), cell(x.z))]; }
    void insert(Ball b) {
        unsigned id = unsigned(balls.size());
        balls.push_back(b);
        // Also cover sibling spacing queries and the narrow density ramp.
        float pad = b.w * 1.55f + .025f;
        V a = b.xyz - pad, c = b.xyz + pad;
        for (int z = cell(a.z); z <= cell(c.z); z++)
            for (int y = cell(a.y); y <= cell(c.y); y++)
                for (int x = cell(a.x); x <= cell(c.x); x++)
                    bins[index(x, y, z)].push_back(id);
    }
    // Positive inside. The polynomial smooth maximum must be evaluated
    // in insertion order on both CPU and GPU. Ignore all current siblings.
    float depth(V x, unsigned end) const {
        float d = -10;
        for (auto i : nearby(x)) {
            if (i >= end)
                break;
            Ball b = balls[i];
            float s = b.w - simd_distance(x, b.xyz);
            float k = opt.blend * b.w;
            float h = std::max(0.f, k - std::abs(d - s));
            d = std::max(d, s) + (k > 0 ? .25f * h * h / k : 0.f);
        }
        return d;
    }
    bool exposed(V x, unsigned parent, unsigned end) const {
        for (auto i : nearby(x)) {
            if (i >= end)
                break;
            Ball b = balls[i];
            if (i != parent && simd_distance_squared(x, b.xyz) < b.w * b.w)
                return false;
        }
        return true;
    }
    bool crowded(V x, float r, unsigned end) const {
        const auto &list = nearby(x);
        for (auto it = list.rbegin(); it != list.rend() && *it >= end; ++it) {
            Ball b = balls[*it];
            float gap = .57f * (b.w + r);
            if (simd_distance_squared(x, b.xyz) < gap * gap)
                return true;
        }
        return false;
    }

    // Animate a frozen layout. Use a separate random stream for timing so
    // the final geometry stays identical to the static, seeded experiment.
    struct Birth {
        unsigned parent;
        float start, duration;
    };
    std::vector<Birth> births;
    float finish = 0, lead = 0;
    void schedule() {
        std::mt19937 clock(opt.seed ^ 0xd351af91u);
        auto random = [&]() { return float(clock() >> 8) / 16777216.f; };
        for (unsigned level = 1; level < counts.size(); ++level) {
            for (unsigned i = counts[level - 1]; i < counts[level]; ++i) {
                auto &b = births[i];
                auto parent = births[b.parent];
                // New branches overlap in time. A bud starts once its parent
                // is swelling and finishes after its parent reaches full size.
                float onset = .62f * (level - 1) + .52f * random();
                b.start = std::max(onset, parent.start + (.38f + .22f * random()) * parent.duration);
                b.duration = std::max(1.32f - .09f * (level - 1) + .32f * random(),
                                      parent.start + parent.duration + .15f - b.start);
                finish = std::max(finish, b.start + b.duration);
                // Bound the invisible lead-in using first-generation births.
                float hidden = b.start + .36f * b.duration;
                if (level == 1)
                    lead = i == 1 ? hidden : std::min(lead, hidden);
            }
        }
    }

    // time is normalized over the chosen generation range. Rebuild the
    // spatial index from moving balls, which can cross their final bins.
    void pose(float time, unsigned fixedLevels = 0) {
        if (!(time >= 0 && time <= 1))
            throw std::runtime_error("Invalid growth time");
        if (time == 1 || balls.size() == 1)
            return;
        auto target = std::move(balls);
        balls.clear();
        for (auto &bin : bins)
            bin.clear();
        insert(target[0]);
        std::vector<Ball> posed(target.size());
        posed[0] = target[0];
        // Compress the hidden start, then give large-scale emergence
        // more scrubbing range. Both ends still evaluate the original poses.
        float early = 1 - std::pow(1 - time, 36.f);
        float now = lead * early + (finish - lead) * time * (.75f + .25f * time * time);
        // For a continuation, freeze the already formed ancestors. Translate
        // the clock so the first new generation starts inside those parents.
        unsigned fixed = counts.at(fixedLevels);
        if (fixedLevels) {
            float start = finish;
            for (unsigned i = fixed; i < target.size(); ++i)
                start = std::min(start, births[i].start);
            now = start + time * (finish - start);
        }
        for (unsigned i = 1; i < target.size(); ++i) {
            if (i < fixed) {
                posed[i] = target[i];
                insert(target[i]);
                continue;
            }
            auto b = births[i];
            if (now <= b.start)
                continue;
            auto parent = posed[b.parent], rest = target[b.parent], child = target[i];
            if (parent.w <= 0)
                continue;
            if (now >= b.start + b.duration) {
                posed[i] = child;
            } else {
                float u = (now - b.start) / b.duration;
                float grow = u * u * (3 - 2 * u);
                float scale = parent.w / rest.w;
                // Start beneath the surface. Increase radius slightly ahead
                // of translation so a broad cap emerges from inside.
                V offset = child.xyz - rest.xyz;
                float travel = std::min(.48f * child.w, .65f * simd_length(offset));
                float retreat = std::max(travel, simd_length(offset) - .78f * rest.w);
                V local = offset * (1 - retreat * (1 - grow) / std::max(1.e-6f, simd_length(offset)));
                float radius = child.w * scale * grow * (1 + .32f * (1 - grow));
                posed[i] = simd_make_float4(parent.xyz + scale * local, radius);
            }
            if (posed[i].w > 0)
                insert(posed[i]);
        }
    }

    void grow(float nominal) {
        const unsigned end = unsigned(balls.size());
        // Propose uniformly by sphere area, including older exposed patches.
        // Randomizing the order prevents the original sphere from claiming
        // every available site before the newer lobes get a chance.
        std::vector<unsigned> proposals;
        for (unsigned j = 0; j < end; ++j) {
            float a = balls[j].w / nominal;
            bool older = counts.size() > 1 && j < counts[counts.size() - 2];
            float weight = older ? 1 - opt.crest : 1 + opt.crest;
            unsigned n = unsigned(4 * opt.coverage * weight * a * a + rand01());
            proposals.insert(proposals.end(), n, j);
        }
        std::shuffle(proposals.begin(), proposals.end(), rng);
        for (unsigned j : proposals) {
            if (balls.size() >= budget) {
                capped = true;
                break;
            }
            Ball b = balls[j];
            float y = rand01() * 2 - 1, theta = 6.2831853f * rand01(),
                  h = std::sqrt(std::max(0.f, 1 - y * y));
            if (rand01() > 1 - opt.upward * (1 - std::max(y, 0.f)))
                continue;
            V dir = {h * std::cos(theta), y, h * std::sin(theta)};
            V x = b.xyz + b.w * dir;
            if (!exposed(x, j, end))
                continue;
            // Smooth union rounds creases outward. Move the attachment onto
            // its zero crossing. Discard rays blocked by another lobe.
            if (depth(x, end) > .00001f) {
                float lo = 0, hi = b.w * opt.blend;
                if (depth(x + dir * hi, end) > 0)
                    continue;
                for (int i = 0; i < 12; i++) {
                    float mid = (lo + hi) * .5f;
                    if (depth(x + dir * mid, end) > 0)
                        lo = mid;
                    else
                        hi = mid;
                }
                x += dir * lo;
                if (std::abs(depth(x, end)) > .0002f)
                    continue;
            }
            float r = nominal * (1 + opt.jitter * (2 * rand01() - 1));
            V center = x - dir * ((1 - opt.protrusion) * r);
            if (crowded(center, r, end))
                continue;
            // The outer tip must extend beyond the previous smooth union.
            if (depth(center + dir * r, end) >= 0)
                continue;
            insert(simd_make_float4(center, r));
            births.push_back({j, 0, 0});
        }
    }

    explicit Tree(Options o) : opt(o), bins(side * side * side), rng(o.seed) {
        if (!(o.generation <= 6 && o.ratio >= .25f && o.ratio <= .65f && o.coverage >= 0 &&
              o.coverage <= 2 && o.protrusion >= .2f && o.protrusion <= .9f && o.blend >= 0 &&
              o.blend <= .3f && o.upward >= 0 && o.upward <= 1 && o.jitter >= 0 && o.jitter <= .3f &&
              o.crest >= 0 && o.crest <= 1))
            throw std::runtime_error("Invalid surface parameters");
        insert({0, 0, 0, 1});
        births.push_back({0, 0, 0});
        counts.push_back(1);
        float radius = 1;
        for (unsigned i = 0; i < o.generation; ++i) {
            radius *= o.ratio;
            if (radius < .010f) {
                capped = true;
                break;
            }
            grow(radius);
            counts.push_back(unsigned(balls.size()));
            if (capped)
                break;
        }
        schedule();
    }
};
} // namespace surface
