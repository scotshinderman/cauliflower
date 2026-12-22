#include "Cloud.hpp"
#include "ResourcePaths.hpp"
#import <Foundation/Foundation.h>
#include <iostream>

int commandAssemblyRender(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 4) {
            std::cerr << "Usage: Cahokia assembly-render source.vdb prefix mask [frame ...]\n";
            return 2;
        }
        try {
            cloud::Renderer renderer(cloud::resourceDirectory());
            cloud::Assembly assembly(argv[1]);
            auto r = cloud::readAssembly(cloud::resourcePath("assembly.txt"));
            r.mask = std::stod(argv[3]);
            renderer.upload(assembly.build(r, {}));
            std::string prefix = argv[2];
            renderer.draw({}).write(prefix);
            for (int i = 4; i < argc; i++) {
                int frame = std::stoi(argv[i]);
                renderer.draw({1024, frame}).write(prefix + "-" + argv[i]);
            }
        } catch (const std::exception &e) {
            std::cerr << e.what() << "\n";
            return 1;
        }
    }
    return 0;
}
