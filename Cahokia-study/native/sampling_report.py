"""Compare two timed Metal trials with a separate linear studio reference."""
import argparse
import csv
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont


def read_pfm(file):
    with file.open("rb") as src:
        if src.readline().strip() != b"PF":
            raise ValueError(file)
        width, height = map(int, src.readline().split())
        if float(src.readline()) != -1:
            raise ValueError("Expected little-endian linear PFM")
        rgb = np.fromfile(src, dtype="<f4").reshape(height, width, 3)[::-1]
    if rgb.shape != (180, 333, 3) or not np.isfinite(rgb).all():
        raise ValueError(file)
    return rgb.astype(float)


def report(root, reference):
    ref = read_pfm(reference)
    # Same mask for every trial. Exclude the flat blue environment.
    mask = ref[:, :, 0] > .08
    if not mask.any():
        raise ValueError("Empty cloud mask")
    with (root / "timing.csv").open() as f:
        rows = {(r["mode"], int(r["trial"])): r for r in csv.DictReader(f)}
    budgets = {r["budget_s"] for r in rows.values()}
    if len(budgets) != 1:
        raise ValueError("Different time budgets")
    budget = budgets.pop()
    spatial = ("spatial", 0) in rows
    sheet = Image.new("RGB", (2034, 446 if spatial else 810), "#101924")
    draw = ImageDraw.Draw(sheet)

    def label(x, y, text, size, color="#eef4ff"):
        font = ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial Bold.ttf", size)
        draw.text((x, y), text, fill=color, font=font)

    def panel(i, name, rgb, subtitle):
        x, y = 12 + i % 3 * 674, 84 + i // 3 * 362
        label(x, y, name, 25)
        label(x, y+34, subtitle, 20, "#98dcd0")
        # Fixed exposure for display only. Metrics always use full linear RGB.
        v = np.clip(rgb[45:179], 0, 1)
        srgb = np.where(v < .0031308, 12.92*v, 1.055*v**(1/2.4)-.055)
        im = Image.fromarray(np.rint(255*srgb).astype("uint8"))
        sheet.paste(im.resize((666, 268), Image.Resampling.NEAREST), (x, y+66))

    label(14, 17, f"HERO_CLOUD    /    999       •       {budget} seconds per render", 32)
    label(14, 55, "First trial shown. RGB error is measured across both trials against the reference.", 19, "#b9cbe0")
    names = {"classic": "Classic", "guide": "Sun guide", "short": "Short ratio",
             "ratio": "Full ratio", "both": "Full ratio + sun guide"}
    if spatial:
        names = {"classic": "Classic", "spatial": "Spatial guide including training"}
    with (root / "errors.csv").open("w", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["mode", "spp_0", "spp_1", "rmse_0", "rmse_1", "rms_error",
                         "repeat_noise", "relative_mean_error"])
        for i, (mode, title) in enumerate(names.items()):
            images = [read_pfm(root / f"{mode}-{trial}.pfm") for trial in range(2)]
            spp = [int(rows[mode, trial]["spp"]) for trial in range(2)]
            v = np.stack([im[mask] for im in images])
            errors = np.mean((v-ref[mask])**2, axis=(1,2))
            rms = np.sqrt(errors.mean())
            noise = np.sqrt(np.mean((v[0]-v[1])**2)/2)
            writer.writerow([mode, *spp, *np.sqrt(errors), rms, noise, v.mean()/ref[mask].mean()-1])
            panel(i, title, images[0], f"{spp[0]} spp     /     RMSE {rms:.4f}")
    panel(len(names), "Reference", ref, "Separate render   /   outside time budget")
    sheet.save(root / "comparison.png")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("reference", type=Path)
    args = parser.parse_args()
    report(args.directory, args.reference)
