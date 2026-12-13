#pragma once
// On-disk float32 format. Time in seconds, LWP statistics in g/m²,
// peak |w| in m/s. section pairs are (w, ql) with ql in g/kg.
// Keep the layout stable for recordings saved before the live viewer.
template <int Width> struct Frame {
    float t, mean, sd, peak;
    int row;
    float path[Width * Width], section[300 * Width * 2];
};
using Snapshot = Frame<RF_N>;

static_assert(sizeof(Frame<96>) == 267284);
static_assert(sizeof(Frame<192>) == 608276);
