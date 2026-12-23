#pragma once

int commandAssemblyRender(int argc, char **argv);
int commandCoreTests(int argc, char **argv);
int commandVerify(int argc, char **argv);
int commandShapeGenerate(int argc, char **argv);
int commandShapeProbe(int argc, char **argv);
int commandMountain(int argc, char **argv);
int commandBillowy(int argc, char **argv);
int commandBillowyPreview(int argc, char **argv);
int commandSites(int argc, char **argv);
int commandFirstPass(int argc, char **argv);
int commandOctave(int argc, char **argv);
int commandWarp(int argc, char **argv);
int commandFlow(int argc, char **argv);
int commandDifference(int argc, char **argv);
int commandHero(int argc, char **argv);
int commandHeroMeasure(int argc, char **argv);
int commandSeedNoise(int argc, char **argv);
int commandDisneyTransport(int argc, char **argv);
int commandHeroThermo(int argc, char **argv);
int commandHeroMinute(int argc, char **argv);
int commandShoulder(int argc, char **argv);
int commandAnimate(int argc, char **argv);
int commandSparsePreview(int argc, char **argv);
int commandFit(int argc, char **argv);

int cahokiaRunCommand(const char *name, int argc, char **argv);
int cahokiaCommandLine(int argc, char **argv);
