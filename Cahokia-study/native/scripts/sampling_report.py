"""Compare two timed Metal trials with a separate linear studio reference."""
import argparse
import csv
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont


def read_pfm(file, shape=(180, 333, 3)):
    with file.open("rb") as src:
        if src.readline().strip() != b"PF":
            raise ValueError(file)
        width, height = map(int, src.readline().split())
        if float(src.readline()) != -1:
            raise ValueError("Expected little-endian linear PFM")
        rgb = np.fromfile(src, dtype="<f4").reshape(height, width, 3)[::-1]
    if rgb.shape != shape or not np.isfinite(rgb).all():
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


def viewer_report(root):
    """Compare the graph viewer backends without counting cloud edits as noise."""
    with (root / "timing.csv").open() as f:
        rows = {(r["mode"], int(r["trial"])): r for r in csv.DictReader(f)}
    modes = ["dense", "sparse"]
    budgets = {int(rows[m, t]["seconds"]) for m in modes for t in (0, 1)}
    if len(budgets) != 1:
        raise ValueError("Different time budgets")
    seconds = budgets.pop()
    rgb = {k: read_pfm(root / f"{k[0]}-{k[1]}.pfm", (320, 512, 3)) for k in rows}
    # The left column of the reset camera is clear sky. Use the common
    # cloud interior of the two independent reference renders.
    mask = np.ones((320, 512), dtype=bool)
    for m in modes:
        ref = rgb[m, 2]
        mask &= ref[:, :, 0] > ref[:, :1, 0] + .01
    if not mask.any():
        raise ValueError("Empty cloud mask")
    sheet = Image.new("RGB", (1552, 414), "#101924")
    draw = ImageDraw.Draw(sheet)
    font = "/System/Library/Fonts/Helvetica.ttc"

    def label(x, y, text, size, color="#eef4ff"):
        draw.text((x, y), text, font=ImageFont.truetype(font, size), fill=color)

    label(24, 14, f"Seed 999    /    {seconds} seconds per render    /    Classic sampling", 29)
    label(24, 58, "Same camera and exposure. First trial shown at 1.5×. Noise estimated from both trials.", 20)
    with (root / "errors.csv").open("w", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["mode", "cloud_pixels", "spp_0", "spp_1", "noise", "reference_rmse",
                         "noise_times_sqrt_spp", "density_MiB"])
        for i, m in enumerate(modes):
            spp = [int(rows[m, t]["spp"]) for t in (0, 1)]
            v = np.stack([rgb[m, t][mask] for t in (0, 1)])
            variance = np.mean((v[0]-v[1])**2) / 2
            rmse = np.sqrt(np.mean((v-rgb[m, 2][mask])**2))
            equal_sample = np.sqrt(variance * 2 / sum(1/n for n in spp))
            mb = int(rows[m, 0]["density_bytes"]) / 2**20
            writer.writerow([m, mask.sum(), *spp, np.sqrt(variance), rmse, equal_sample, mb])
            x = i*776 + 4
            title = ["Dense VDB", "Sparse Metal"][i]
            label(x+20, 102, f"{title}    /    {spp[0]} spp    /    {mb:.0f} MiB density", 23, "#94ded7")
            v = np.clip(rgb[m, 0][108:288], 0, 1)
            srgb = np.where(v < .0031308, 12.92*v, 1.055*v**(1/2.4)-.055)
            image = Image.fromarray(np.rint(255*srgb).astype("uint8"))
            sheet.paste(image.resize((768, 270), Image.Resampling.NEAREST), (x, 140))
    sheet.save(root / "comparison.png")


def deep_report(root, reference, diffusion=False):
    """Four independent trials per method. Compare independent repeats in the same cloud mask."""
    shape = (320, 512, 3)
    ref = read_pfm(reference, shape)
    mask = ref[:, :, 0] > ref[:, :1, 0] + .01
    modes = ['classic', 'diffusion' if diffusion else 'deep']
    with (root/'timing.csv').open() as f:
        rows = {(r['mode'], int(r['trial'])): r for r in csv.DictReader(f)}
    budgets = {int(r['seconds']) for r in rows.values()}
    if len(budgets) != 1 or not mask.any():
        raise ValueError('Expected one time budget and a nonempty cloud')
    seconds = budgets.pop()
    trials = range(4)

    def frames(m, suffix=''):
        return np.stack([read_pfm(root/f'{m}-{t}{suffix}.pfm', shape) for t in trials])

    if not diffusion and not np.array_equal(frames('classic', '-pilot'), frames('deep', '-pilot')):
        raise ValueError('Pilot samples differ')
    # Suppress pixel noise to check for broad shading changes in the trial mean.
    def blocks(rgb):
        return rgb.mean(axis=2).reshape(40,8,64,8).mean(axis=(1,3))

    coarse = blocks(ref)
    interior = coarse > coarse[:, :1] + .02
    matched = all((root/f'{m}-{t}-128.pfm').exists() for m,t in rows)
    sheet = Image.new('RGB', (1560, 590), '#101924')
    draw = ImageDraw.Draw(sheet)

    def text(x,y,msg,size=22,color='#e6f1fa'):
        font = ImageFont.truetype('/System/Library/Fonts/Helvetica.ttc', size)
        draw.text((x,y), msg, fill=color, font=font)

    text(22,14,f'Seed 999    /    {seconds} seconds per render    /    Sparse Metal',30)
    text(22,60,'First trial shown. Four trials per method. Each hybrid render includes a fresh diffusion solve.' if diffusion else 'First trial shown. Four trials per method. Each guided render trains from scratch inside the time budget.',21)
    with (root/'errors.csv').open('w', newline='') as f:
        writer = csv.writer(f)
        writer.writerow(['mode','spp_mean','rms_noise','rmse_vs_reference','noise_128spp',
                         'relative_mean_vs_reference','mask_pixels','block8_mean_rmse'])
        for i,m in enumerate(modes):
            spp = [int(rows[m,t]['spp']) for t in trials]
            images = frames(m)
            cloud = images[:,mask]
            noise = np.sqrt(cloud.var(axis=0,ddof=1).mean())
            rmse = np.sqrt(np.mean((cloud-ref[mask])**2))
            same = np.sqrt(frames(m,'-128')[:,mask].var(axis=0,ddof=1).mean()) if matched else None
            delta = blocks(images.mean(axis=0)) - coarse
            block_error = np.sqrt(np.mean(delta[interior]**2)) if interior.any() else None
            writer.writerow([m,np.mean(spp),noise,rmse,same,cloud.mean()/ref[mask].mean()-1,
                             mask.sum(),block_error])
            x=8+i*776
            title=['Classic','8 bounces + interior diffusion' if diffusion else 'High-order guide'][i]
            text(x+12,108,f'{title}    /    {spp[0]} spp',25,'#93e1d5')
            v=np.clip(images[0,108:288],0,1)
            srgb=np.where(v<.0031308,12.92*v,1.055*v**(1/2.4)-.055)
            panel=Image.fromarray(np.rint(255*srgb).astype('uint8'))
            sheet.paste(panel.resize((768,270),Image.Resampling.NEAREST),(x,152))
            text(x+12,445,f'Mean samples per pixel      {np.mean(spp):g}')
            text(x+12,482,f'RMS noise                         {noise:.5f}')
            text(x+12,519,f'RMSE vs. reference           {rmse:.5f}')
    sheet.save(root/f'{modes[1]}-comparison.png')


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("reference", type=Path, nargs="?")
    parser.add_argument('--deep', action='store_true', help='Compare classic and high-order guiding')
    parser.add_argument('--diffusion', action='store_true', help='Compare classic and sparse diffusion')
    args = parser.parse_args()
    if args.deep or args.diffusion:
        if not args.reference:
            parser.error('This comparison requires an independent sparse reference PFM')
        deep_report(args.directory, args.reference, args.diffusion)
    elif args.reference:
        report(args.directory, args.reference)
    else:
        viewer_report(args.directory)
