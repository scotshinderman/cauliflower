#pragma once
#include "Graph.hpp"
#include <optional>

namespace graph {
struct Request {
    Recipe recipe;
    int node;
    bool full, guide;
    float slice;
};

// Confined to the viewer's serial queue. A time/slice change needs only a
// draw. Selection or bypass changes can reuse cached rasterized pieces.
class Preview {
    std::string resource, vdb;
    std::optional<Assembly> sourceGrid;
    std::optional<Renderer> renderer;
    std::optional<Request> loaded;

    static Recipe inputs(const Request &req) {
        Recipe r = req.recipe;
        if (req.node == source) {
            // Fit the uncut Disney field in the fixed 384 x 240 world window.
            r.parts = {{"original", 35, 72, 0, 900, 900, 900, 0, 0, 0, .72, .72, .72, 0, .1}};
            r.mask = 0;
        } else if (piece(req.node)) {
            Part p = r.parts[req.node - 1];
            r.parts = {p};
        }
        return r;
    }

  public:
    Preview(std::string dir, std::string path) : resource(dir), vdb(path) {}
    void purge() {
        loaded.reset();
        renderer.reset();
        sourceGrid.reset();
    }
    size_t cache() const { return sourceGrid ? sourceGrid->cachedBytes() : 0; }
    size_t metal() const { return renderer ? renderer->allocatedBytes() : 0; }
    Image evaluate(const Request &req) {
        if (!sourceGrid)
            sourceGrid.emplace(vdb);
        if (!renderer)
            renderer.emplace(resource);
        auto r = inputs(req);
        if (!loaded || loaded->full != req.full || loaded->guide != req.guide ||
            loaded->recipe.parts != r.parts || loaded->recipe.mask != r.mask) {
            if (!loaded || loaded->full != req.full || req.full)
                renderer->reset();
            loaded.reset();
            renderer->upload(sourceGrid->build(r, req.full ? Grid{} : Grid::draft(), req.guide));
            loaded = req;
            loaded->recipe = r;
        }
        int frame = req.node >= deform && r.motion ? r.frame : -1;
        return renderer->draw({req.full ? 1024u : 512u, frame, req.slice});
    }
};
} // namespace graph
