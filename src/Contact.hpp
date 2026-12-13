#pragma once
#include "Motion.hpp"

namespace growth {
// A soft contact layer on C's guide motion. Only the two growing colonies
// and their immediate neighbors react. No force acts between ancestors.
struct Contacts {
    struct Response {
        F3 shift{};
        float spin = 0;
    };
    std::vector<Response> response;
    std::vector<Transform> prior;
    int step = -1;
    unsigned pairs = 0;
    float maxShift = 0, maxTurn = 0;

    std::vector<Transform> advance(const std::vector<F4> &base, const std::vector<unsigned> &roots,
                                   int frame, bool enabled) {
        const int last = 2 * frame;
        std::vector<Transform> result;
        const F3 right = {.92434f, 0, -.38156f}, up = {0, 1, 0};
        std::vector<unsigned> parent;
        size_t first = 0;
        if (!enabled)
            return pose(base, roots, frame / 60.f, true, Motion::Bank, &parent, &first);
        for (int sub = step + 1; sub <= last; ++sub) {
            auto free = pose(base, roots, sub / 120.f, true, Motion::Bank, &parent, &first);
            size_t n = free.size(), begin = base.size();
            response.resize(n);
            // Construct children in their displaced parent's rotating frame.
            auto update = [&]() {
                result = free;
                for (size_t i = begin; i < n; ++i) {
                    size_t p = parent[i];
                    auto &v = result[i];
                    F3 offset = free[i].current.xyz - free[p].current.xyz;
                    float inherited = std::atan2(result[p].rotation.y, result[p].rotation.x) -
                                      std::atan2(free[p].rotation.y, free[p].rotation.x);
                    F3 arm = rotate(offset, inherited) + response[i].shift;
                    // Maintain a neck, even at peak crowding.
                    float cap = std::max(simd_length(offset), .93f * (v.current.w + free[p].current.w));
                    float length = simd_length(arm);
                    if (length > cap)
                        arm *= cap / length;
                    if (inherited != 0 || simd_length_squared(response[i].shift) > 0 ||
                        simd_length_squared(result[p].current.xyz - free[p].current.xyz) > 0)
                        v.current.xyz = result[p].current.xyz + arm;
                    float turn = inherited + response[i].spin;
                    if (turn != 0) {
                        float angle = std::atan2(v.rotation.y, v.rotation.x) + turn;
                        v.rotation.x = std::cos(angle);
                        v.rotation.y = std::sin(angle);
                    }
                }
            };
            auto ancestor = [&](size_t a, size_t b) {
                while (b >= begin) {
                    b = parent[b];
                    if (a == b)
                        return true;
                }
                return false;
            };
            for (size_t i = begin; i < n; ++i) {
                response[i].shift *= .974f;
                response[i].spin *= .991f;
            }
            update();
            std::vector<Response> delta(n);
            pairs = 0;
            for (size_t i = first; i < n && !prior.empty(); ++i) {
                for (size_t j = begin; j < i; ++j) {
                    if (ancestor(j, i))
                        continue;
                    auto a = result[i].current, b = result[j].current;
                    float overlap = 1.04f * (a.w + b.w) - simd_distance(a.xyz, b.xyz);
                    float emerge =
                        ease(result[i].rotation.z, .17f, .73f) * ease(result[j].rotation.z, .15f, .65f);
                    if (overlap <= 0 || emerge == 0)
                        continue;
                    ++pairs;
                    F3 separation = a.xyz - b.xyz;
                    F3 normal = separation / std::max(.001f, simd_length(separation));
                    float wa = b.w * b.w / (a.w * a.w + b.w * b.w), wb = 1 - wa;
                    // Let the growing bud slide up the contacted surface. Its
                    // neighbor receives a reciprocal push and rolls under it.
                    float dr = std::max(0.f, a.w - prior[i].current.w);
                    F3 tangent = up - normal * normal.y;
                    float grip = emerge * ease(overlap, 0, .38f);
                    F3 push = .145f * overlap * emerge * normal +
                              grip * (3.8f * dr + .039f * overlap) * tangent;
                    delta[i].shift += wa * push;
                    delta[j].shift -= wb * push;
                    F3 slip = (a.xyz - prior[i].current.xyz) - (b.xyz - prior[j].current.xyz) + push;
                    float angular = simd_dot(normal, right) * slip.y - normal.y * simd_dot(slip, right);
                    float turn = grip * angular / (a.w + b.w);
                    delta[i].spin += 1.55f * turn;
                    delta[j].spin += 1.15f * turn;
                    // A stem bends when its tip is displaced.
                    auto transmit = [&](size_t child, F3 impulse) {
                        size_t p = parent[child];
                        if (p < begin)
                            return;
                        F3 arm = result[child].current.xyz - result[p].current.xyz;
                        float torque =
                            simd_dot(arm, right) * impulse.y - arm.y * simd_dot(impulse, right);
                        delta[p].shift += .62f * impulse;
                        delta[p].spin += .65f * torque / std::max(1.f, simd_length_squared(arm));
                    };
                    transmit(i, wa * push);
                    transmit(j, -wb * push);
                }
            }
            maxShift = maxTurn = 0;
            for (size_t i = begin; i < n; ++i) {
                auto &s = response[i];
                F3 shift = delta[i].shift;
                s.shift += shift * std::min(1.f, .085f / std::max(.0001f, simd_length(shift)));
                s.spin = std::clamp(s.spin + std::clamp(delta[i].spin, -.05f, .05f), -1.04f, 1.04f);
            }
            update();
            for (size_t i = begin; i < n; ++i) {
                maxShift = std::max(maxShift, simd_distance(result[i].current.xyz, free[i].current.xyz));
                maxTurn = std::max(maxTurn, std::abs(response[i].spin));
            }
            prior = result;
            step = sub;
        }
        return result;
    }
};
} // namespace growth
