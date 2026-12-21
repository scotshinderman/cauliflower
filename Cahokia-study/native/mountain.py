#!/usr/bin/env python3
"""Run the native Mountain benchmark. Print one JSON record per completed case."""
import argparse
import datetime
import json
import math
from pathlib import Path
import re
import subprocess
import sys
import time

ROOT = Path.home() / "Downloads/Cahokia-study/Mountain"
BINARY = Path("/var/tmp/cahokia-native/Cahokia-study/native/Cahokia.app/Contents/MacOS/Cahokia")


def points(path):
    result = []
    for row in path.read_text().splitlines():
        p = tuple(map(float, row.split()))
        if len(p) != 4 or not all(map(math.isfinite, p)):
            raise ValueError(f"Bad XYZR row in {path}")
        result.append(p)
    return result


def compare(original, actual, expected):
    if not original or not len(original) == len(actual) == len(expected):
        raise ValueError("Point counts do not agree")
    errors = []
    for p, q, ref in zip(original, actual, expected):
        if any(abs(p[k] - v[k]) > 1e-7 for v in (q, ref) for k in (1, 3)):
            raise ValueError("Mountain must preserve height and pscale")
        errors.append(math.hypot(q[0] - ref[0], q[2] - ref[2]))
    return dict(count=len(errors), rms=math.sqrt(math.fsum(d*d for d in errors)/len(errors)),
                maximum=max(errors), worst_index=errors.index(max(errors)))


def plan(path, defaults):
    data = json.loads(path.read_text())
    if not isinstance(data, dict) or data.get("version") != 1 or not isinstance(data.get("runs"), list) or not data["runs"]:
        raise ValueError("Expected a version 1 plan with a nonempty runs array")
    runs = {}
    limits = dict(element=(.01, 1000), amplitude=(0, 100), roughness=(0, 1),
                  lacunarity=(1.8, 3), octaves=(0, 12))
    for row in data["runs"]:
        if not isinstance(row, dict):
            raise ValueError("Every run must be an object")
        name = row.pop("name", None)
        if not isinstance(name, str) or not re.fullmatch(r"[a-z][a-z0-9_-]{0,63}", name) or name == "legacy" or name in runs:
            raise ValueError(f"Invalid or repeated run name {name!r}")
        if row.keys() - defaults.keys():
            raise ValueError(f"Unknown settings in {name}")
        params = {**defaults, **row}
        if type(params["raw"]) is not bool or type(params["octaves"]) is not int:
            raise ValueError("Expected boolean raw and integer octaves")
        for key, (lo, hi) in limits.items():
            v = params[key]
            if type(v) not in (float, int) or not lo <= v <= hi:
                raise ValueError(f"{name} requires {key} in [{lo}, {hi}]")
        runs[name] = params
    return runs


def run(args):
    base = args.root.resolve()
    ref = base / "reference"
    metadata = json.loads((ref / "cases.json").read_text())
    input_file = ref / "input.points"
    original = points(input_file)
    if len(original) != 407:
        raise ValueError("Expected the Basic Billowy 407-point fixture")
    cases = metadata["cases"]
    settings = {name: {k: v for k, v in case.items() if k != "reference"}
                for name, case in cases.items()}
    selected = settings if args.suite else {args.case: settings[args.case]}
    if args.plan:
        selected = plan(args.plan, settings["preset"])
    if args.baseline:
        selected = {"legacy": settings["preset"], **selected}
    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%S.%fZ")
    dest = base / "runs" / stamp
    dest.mkdir(parents=True)
    failed = False
    for name, params in selected.items():
        start = time.monotonic()
        legacy = name == "legacy"
        match = next((k for k, v in settings.items() if v == params), None)
        reference = ref / cases[match]["reference"] if match else None
        output = dest / (name+".points")
        command = [args.binary, "mountain", "legacy" if legacy else "native", ref, input_file, output,
                   params["element"], params["amplitude"], params["roughness"],
                   params["lacunarity"], params["octaves"], int(params["raw"])]
        files = dict(input=str(input_file), points=str(output))
        if reference:
            files["reference"] = str(reference)
        if args.vdb and not legacy and (not args.suite or match == "preset"):
            files["vdb"] = str(dest / (name+".vdb" if args.plan else "density.vdb"))
            command.append(files["vdb"])
            if match == "preset":
                files["reference_vdb"] = str(base.parent/"Basic/reference.vdb")
                command.append(files["reference_vdb"])
        raw = subprocess.check_output(list(map(str,command)), text=True)
        actual = points(output)
        metrics = compare(original, actual, points(reference)) if reference else None
        record = dict(schema="cahokia.mountain.v1", run=stamp, case=name,
                      houdini=metadata["houdini"], node=metadata["node"], parameters=params,
                      files=files, horizontal_error=metrics, reference_case=match,
                      displacement=compare(original, actual, original))
        if raw.strip():
            record["density"] = json.loads(raw)
        record["seconds"] = round(time.monotonic()-start, 4)
        if not metrics:
            record["pass"] = None
        elif not legacy:
            record["pass"] = metrics["maximum"] < 1e-5
            if "density" in record:
                record["pass"] &= record["density"]["overlap"] > .9999
            failed |= not record["pass"]
        line = json.dumps(record, allow_nan=False)
        (dest/(name+".json")).write_text(json.dumps(record,indent=2)+"\n")
        with (base/"runs.jsonl").open("a") as log:
            log.write(line+"\n")
        print(line, flush=True)
    return int(failed)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--root",type=Path,default=ROOT)
    p.add_argument("--binary",type=Path,default=BINARY)
    group = p.add_mutually_exclusive_group()
    group.add_argument("--plan", type=Path, help="run a JSON parameter sweep")
    group.add_argument("--suite", action="store_true", help="test all captured Houdini settings")
    group.add_argument("--case", default="preset", choices=["basis","one","two","raw","preset","alternate"])
    p.add_argument("--baseline",action="store_true",help="also run the historical implementation")
    p.add_argument("--vdb",action="store_true",help="write density grids (preset only for --suite)")
    try:
        sys.exit(run(p.parse_args()))
    except (ValueError, OSError, subprocess.CalledProcessError) as exc:
        p.error(str(exc))
