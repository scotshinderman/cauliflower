#pragma once
#include "sim.hpp"
#include "snapshot.hpp"
#include <cstdio>
// Appends one CSV row per level, with a heading at time zero.
void profiles(FILE *file, const Sim &s, const Snapshot &f);
