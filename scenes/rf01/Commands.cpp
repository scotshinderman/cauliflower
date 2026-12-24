#include "Commands.hpp"
#include <algorithm>
#include <stdexcept>
#include <string>

Arguments::Arguments(int argc, char **argv, std::initializer_list<const char *> allowed) {
    for (int i = 1; i < argc; i++) {
        std::string word = argv[i];
        auto at = word.find('=');
        std::string name = word.substr(0, at);
        if (at == std::string::npos || name.find_first_of("/.") != std::string::npos)
            words.push_back(word);
        else if (std::find(allowed.begin(), allowed.end(), name) != allowed.end())
            settings[name] = word.substr(at + 1);
        else
            throw std::runtime_error("Unknown setting " + word);
    }
}
bool Arguments::has(const char *name) const { return settings.count(name); }
std::string Arguments::text(const char *name) const { return has(name) ? settings.at(name) : ""; }
int Arguments::number(const char *name, int standard) const {
    return has(name) ? std::stoi(settings.at(name)) : standard;
}
