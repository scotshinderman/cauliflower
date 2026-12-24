#pragma once
#include <initializer_list>
#include <map>
#include <string>
#include <vector>

// Words in order, with name=value settings from the allowed names kept apart.
struct Arguments {
    std::vector<std::string> words;
    std::map<std::string, std::string> settings;

    Arguments(int argc, char **argv, std::initializer_list<const char *> allowed = {});
    bool has(const char *name) const;
    std::string text(const char *name) const; // Empty if not given.
    int number(const char *name, int standard) const;
};

// Each takes its own name as argv[0]. Failures throw or return nonzero.
int commandView(int argc, char **argv);
int commandPlots(int argc, char **argv);
int commandSolve(int argc, char **argv);
int commandBomex(int argc, char **argv);
int commandClouds(int argc, char **argv);
int commandRender(int argc, char **argv);
int commandWeno(int argc, char **argv);
int commandConvert(int argc, char **argv);
int commandFaces(int argc, char **argv);
int commandResample(int argc, char **argv);
