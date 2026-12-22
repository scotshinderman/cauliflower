#include "engine.hpp"
struct Step {
    float dt, alpha;
    int row, mode;
};
struct Sim : Engine {
    bool inversion;
    Buf a, b, heat, path, slice, stats;
    // Three momentum and two scalar fluxes per face (Metal Flux).
    Buf fx, fy, fz;
    Buf m1, m2, a1, a2;
    Buf means;
    Buf params[3];
    float rate, div, w;
    explicit Sim(NSString *source, MTLCompileOptions *opts = nil, bool bm = false)
        : Engine(source, opts, bm) {
        inversion = false;
        rate = div = w = 0;
        a = buf(2 * V);
        b = buf(2 * V);
        heat = buf();
        path = buf(H);
        slice = buf(2 * N * Z);
        stats = buf(V / 8);
        fx = buf(V * 5);
        fy = buf(V * 5);
        fz = buf(V * 5);
        m1 = buf(4 * V);
        m2 = buf(4 * V);
        a1 = buf(2 * V);
        a2 = buf(2 * V);
        means = buf(4 * Z);
        for (auto &stage : params)
            stage = buf(4);
    }
    void init(int mode) {
        *(Step *)params[0].contents = {0, 0, N / 2, mode};
        begin();
        run(@"initState", V, {m, a, params[0], levels});
        finish();
    }
    void diagnose(Buf q) {
        run(@"thermo", 128 * Z, {q, levels, b});
        if (!bomex) run(@"radiation", H, {b, levels, heat, path, q}, int(inversion));
    }
    // SSPRK3. Keep the initial state intact for all three convex blends.
    // Project each stage before using its mass fluxes for transport.
    void step(float dt, int mode = 0) {
        begin();
        Buf u = m, q = a;
        for (int r = 0; r < 3; r++) {
            *(Step *)params[r].contents = {dt, r == 0 ? 0.f : r == 1 ? .75f : 1.f / 3, N / 2, mode};
            diagnose(q);
            if (bomex) run(@"bmMeans", 128 * Z, {u, q, means});
            run(@"transport", V, {u, q, levels, fx}, 0);
            run(@"transport", V, {u, q, levels, fy}, 1);
            run(@"transport", V, {u, q, levels, fz}, 2);
            Buf next = r == 1 ? m2 : m1, nq = r == 1 ? a2 : a1;
            run(@"advance", V, {u, q, m, a, fx, fy, fz, b, heat, levels, next, nq, params[r], means});
            project(next);
            u = next;
            q = nq;
        }
        std::swap(m, m1);
        std::swap(a, a1);
        run(@"diagnostics", V, {m, a, levels, b, slice, stats, params[0]});
        finish();
    }
    void check() {
        auto d = (float *)stats.contents;
        rate = div = w = 0;
        for (int i = 0; i < V / 32; i++, d += 4) {
            rate = fmax(rate, d[0]);
            div = fmax(div, d[1]);
            w = fmax(w, d[2]);
            if (d[3] || div > 1e-4)
                throw std::runtime_error("invalid flow");
        }
    }
    // Manufactured advection, energy balance and inversion-height checks.
    void verify(double extent = 0) {
        if (!extent) extent = bomex ? 6400. : 3360.;
        init(1);
        step(1, 1);
        check();
        double err = 0, err2 = 0;
        for (int i = 0; i < V; i++) {
            auto v = (float *)a.contents + 2 * i;
            double rho = ((Level *)levels.contents)[i / H].rho;
            err = fmax(err, fabs(v[0] - sin(2 * M_PI * (i % N - 1 / (extent * rho / N)) / N)));
            err2 = fmax(err2, fabs(v[1] - .3));
        }
        printf("translation %.6g constant %.6g div %.6g\n", err, err2, div);
        if (err > 2e-6 || err2 > 2e-6)
            throw std::runtime_error("advection");
        init(0);
        begin();
        diagnose(a);
        finish();
        if (bomex) {
            auto state = (float *)a.contents;
            if (fabs(289+state[0]-298.7)>.051 || fabs(9+state[1]-16.99327)>.013 ||
                fabs(289+state[2*200*H]-308.21825)>.001)
                throw std::runtime_error("BOMEX sounding");
            return;
        }
        double budget = 0;
        for (int k = 0; k < Z; k++) {
            auto l = ((Level *)levels.contents)[k];
            budget += ((float *)heat.contents)[H * k] * l.rho * l.pi * 1015 * 5;
        }
        double lwp = *(float *)path.contents;
        printf("initial LWP %.6g radiative budget %.6g\n", lwp, budget);
        double expected = -48 * (1 - exp(-.085 * lwp));
        if (inversion) {
            auto lev = (Level *)levels.contents;
            expected -= lev[167].rho * 1004. * 3.75e-6 * std::cbrt(660.) * (840. + 660. / 4);
            // Compare two columns with different cap heights against a CPU
            // flux calculation. Hold diagnosed liquid fixed to isolate this term.
            auto state = (float *)a.contents;
            state[2 * (168 * H + 1) + 1] = 0;
            begin();
            run(@"radiation", H, {b, levels, heat, path, a}, 0);
            finish();
            std::vector<float> base(2 * Z);
            for (int k = 0; k < Z; k++)
                for (int j = 0; j < 2; j++)
                    base[2 * k + j] = ((float *)heat.contents)[k * H + j];
            begin();
            run(@"radiation", H, {b, levels, heat, path, a}, 1);
            finish();
            double error = 0;
            for (int j = 0; j < 2; j++) {
                int top = 167 + j;
                double prev = 0;
                for (int k = 0; k < Z; k++) {
                    double d = 5. * std::max(0, k - top);
                    double flux = lev[top].rho * 1004. * 3.75e-6 * std::cbrt(d) * (5. * (top + 1) + d / 4);
                    double delta = ((float *)heat.contents)[k * H + j] - base[2 * k + j];
                    error = std::max(error, fabs(delta * lev[k].rho * 1015 * lev[k].pi * 5 + flux - prev));
                    prev = flux;
                }
            }
            printf("max layer flux error %.6g W/m2\n", error);
            if (error > .001)
                throw std::runtime_error("local inversion test");
            init(0);
        }
        if (fabs(budget - expected) > .001 || lwp < 60 || lwp > 75)
            throw std::runtime_error("radiation");
    }
};
