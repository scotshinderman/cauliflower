// Project along y and measure the two main heads and saddle, in metres.
// Count only additional peaks separated by a trough at least 20 m deep.
#include <algorithm>
#include <cstdio>
#include <vector>
#include <cmath>
using namespace std;
int main(int argc, char **argv) {
    if (argc != 2)
        return 1;
    vector<float> v(192 * 192 * 300);
    puts("case,t,mg_m3,left_x,left_top,right_x,right_top,saddle,depth,heads,liquid_kg");
    for (auto name : {"A", "B", "C", "passive"})
        for (int t = 0; t <= 180; t += 5) {
            char path[2048];
            snprintf(path, sizeof path, "%s/%s/%d.lwc", argv[1], name, t);
            FILE *fp = fopen(path, "rb");
            if (!fp)
                continue;
            if (fread(v.data(), 4, v.size(), fp) != v.size())
                return 2;
            fclose(fp);
            double sum = 0;
            float side[300][192] = {};
            for (int i = 0; i < int(v.size()); i++) {
                if (!isfinite(v[i]))
                    return 3;
                auto &q = side[i / (192 * 192)][i % 192];
                q = max(q, v[i]);
                sum += v[i];
            }
            for (float cut : {.00005f, .00015f, .0003f}) {
                int h[192] = {};
                for (int k = 0; k < 300; k++)
                    for (int x = 0; x < 192; x++)
                        if (side[k][x] >= cut)
                            h[x] = 5 * (k + 1);
                // The right head can grow across the original midpoint. Locate the
                // left local maximum before the trough, not that rising flank.
                int l = 52, r = max_element(h + 91, h + 136) - h;
                for (int x = 53; x < 91; x++)
                    if (h[x] > h[l] && h[x] >= h[x - 1] && h[x] >= h[x + 1]) {
                        int drop = h[x] - *min_element(h + x, h + r + 1);
                        if (drop >= 20)
                            l = x;
                    }
                if (l == 52)
                    l = max_element(h + 52, h + 91) - h;
                int s = *min_element(h + l, h + r + 1);
                int peaks = 0, high = 0, low = 0;
                bool up = true;
                for (int x = 52; x < 136; x++) {
                    if (up) {
                        high = max(high, h[x]);
                        if (high - h[x] >= 20) {
                            peaks += high >= 650;
                            up = false;
                            low = h[x];
                        }
                    } else {
                        low = min(low, h[x]);
                        if (h[x] - low >= 20) {
                            up = true;
                            high = h[x];
                        }
                    }
                }
                printf("%s,%d,%.0f,%.1f,%d,%.1f,%d,%d,%d,%d,%.0f\n", name, t, cut * 1e6, (l - 95.5) * 17.5,
                       h[l], (r - 95.5) * 17.5, h[r], s, min(h[l], h[r]) - s, peaks, sum * 17.5 * 17.5 * 5);
            }
        }
}
