"""Compare the native mediocris generator against the Basic Billowy HDA."""
import argparse
import datetime
import json
import math
from pathlib import Path
import subprocess
import sys
import time

from mountain import points, ROOT, BINARY

BASE = ROOT.parent / "Shape"
HYTHON = Path("/Applications/Houdini/Current/Frameworks/Houdini.framework/Versions/Current/Resources/bin/hython")


def evaluate(binary, output, lift, respond):
    """Send only primitive queries to the sampler, never expected particles."""
    with subprocess.Popen([binary, "shape-probe", output, str(lift)], text=True,
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as proc:
        try:
            for line in proc.stdout:
                name, size = line.split()
                coords = [] if name.startswith("stream") else [
                    proc.stdout.readline() for _ in range(int(size))]
                proc.stdin.write(respond(name, int(size), coords))
                proc.stdin.flush()
        except BaseException:
            proc.kill()
            raise
        if proc.wait():
            raise RuntimeError("Shape worker failed")


def measure(actual, reference):
    a, b = points(actual), points(reference)
    result = dict(count=len(a), expected=len(b), points=str(actual), reference=str(reference))
    if not a or len(a) != len(b):
        return dict(result, passed=False)
    for key, values in (
        ("position", [math.dist(x[:3], y[:3]) for x, y in zip(a, b)]),
        ("radius", [abs(x[3]-y[3]) for x, y in zip(a, b)]),
    ):
        result[key] = dict(rms=math.sqrt(math.fsum(d*d for d in values)/len(a)),
                           maximum=max(values), worst_index=values.index(max(values)))
    result["passed"] = max(result[k]["maximum"] for k in ("position", "radius")) < .005
    return result


def run(args, lift):
    start = time.monotonic()
    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%S.%fZ")
    output = BASE / "runs" / stamp
    output.mkdir(parents=True)
    binary = args.bin_dir / "Cahokia.app/Contents/MacOS/Cahokia"
    ref = BASE / "reference" / str(lift)
    if args.refresh:
        subprocess.run([args.hython, Path(__file__).with_name("capture_shape.py"),
                        binary, ref, str(lift), output], check=True, stdout=sys.stderr)
    data = json.loads((ref/"samples.json").read_text())
    if data["lift"] != lift:
        raise ValueError("Incorrect calibration")
    queries = data["queries"]

    def cached(name, count, coords):
        q = queries[name]
        if q["count"] != count or q["coords"] != coords:
            raise ValueError(f"Stale {name} primitive samples. Run again with --refresh")
        return q["reply"]

    evaluate(binary, output, lift, cached)
    record = dict(schema="cahokia.shape.v1", run=stamp, lift=lift,
                  houdini=data["houdini"], node=data["node"], samples=str(ref/"samples.json"),
                  sampler="houdini-cached", stages={})
    for stage in data["stages"]:
        record["stages"][stage] = measure(output/(stage+".points"), ref/(stage+".points"))
    passed = all(stage["passed"] for stage in record["stages"].values())
    if args.vdb and lift == 1:
        # Full chain, including the native shape error at Mountain's input.
        density = output/"density.vdb"
        target = ROOT.parent/"Basic/reference.vdb"
        cmd = [binary, "mountain", "native", ROOT/"reference",
               output/"shape3.points", output/"mountain.points",
               "7", "3", ".4", "2.01234", "8", "0", density, target]
        record["density"] = json.loads(subprocess.check_output(cmd, text=True))
        record["density"].update(vdb=str(density), reference=str(target))
        passed &= record["density"]["overlap"] > .999
    record["seconds"] = round(time.monotonic()-start, 4)
    record["pass"] = passed
    line = json.dumps(record, allow_nan=False)
    (output/"shape.json").write_text(json.dumps(record, indent=2)+"\n")
    with (BASE/"runs.jsonl").open("a") as log:
        log.write(line+"\n")
    print(line, flush=True)
    return passed


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--refresh", action="store_true", help="cook references and primitive samples in hython")
    parser.add_argument("--hython", type=Path, default=HYTHON)
    parser.add_argument("--bin-dir", type=Path, default=BINARY.parents[3])
    parser.add_argument("--vdb", action="store_true", help="compare the full preset chain")
    parser.add_argument("--lift", type=float, nargs="+", default=[1.0])
    args = parser.parse_args()
    if any(not 0 <= lift <= 2 for lift in args.lift):
        parser.error("Use lifts in [0, 2]")
    if args.vdb and 1 not in args.lift:
        parser.error("The reference VDB requires lift 1")
    try:
        results = [run(args, lift) for lift in args.lift]
    except (OSError, ValueError, RuntimeError, subprocess.CalledProcessError) as exc:
        parser.error(str(exc))
    sys.exit(0 if all(results) else 1)
