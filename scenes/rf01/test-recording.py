"""Exercise the app bundle on Metal. Pass RF01.app/Contents/MacOS/RF01."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

app = Path(sys.argv[1]).resolve()
width = 192 if os.getenv("RF01_TEST_FINE") else 96
with tempfile.TemporaryDirectory(prefix="rf01-record-") as work:
    root = Path(work)
    subprocess.run([app], check=True, env=dict(os.environ, RF01_RECORD_TEST=work))
    whole = root / "whole"
    info = json.loads((whole / "run.json").read_text())
    bm = bool(os.getenv("BOMEX_TEST"))
    assert info["case"] == ("BOMEX" if bm else "RF01")
    assert info["dz_m"] == (10 if bm else 5)
    assert abs(info["dx_m"] * width - (6400 if bm else 3360)) < 1e-6
    assert info["width"] == width and info["first_capture_s"] == 13
    def files(folder):
        return sorted(p.name for p in folder.iterdir() if p.suffix not in {".json", ".rf01"})
    if info["density_file"] == "vdb":
        assert info["fields"] == ["density", "vel", "theta_l", "qt", "ql"]
        assert files(whole) == [f"rf.{i:04d}.vdb" for i in range(3)]
        assert files(root / "velocity") == ["rf.0000.vdb"]
    else:
        assert info["fields"] == ["lwc", "u", "v", "w", "theta_l", "qt", "ql"]
        assert files(whole) == sorted(f"{t}.{f}" for t in (13, 33, 53) for f in info["fields"])
    movie = root / "open.mp4"
    subprocess.run([app], check=True, env=dict(os.environ, RF01_OPEN_RUN=str(whole),
                                               RF_STUDIO_TEST=str(movie)))
    assert movie.stat().st_size > 1024 and movie.read_bytes()[4:8] == b"ftyp"
