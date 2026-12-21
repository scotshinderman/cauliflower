"""Compare hero_shoulder control and --buds frames with the same crop and timing."""
import argparse
from pathlib import Path
import subprocess

from PIL import Image, ImageDraw, ImageFont


def load_pairs(root):
    """Reject identical gaps in both sequences as well as mismatched frame sets."""
    pairs = []
    for folder in ("frames", "buds"):
        files = sorted((root / folder).glob("[0-9][0-9][0-9][0-9].ppm"))
        if len(files) < 2 or any(int(path.stem) != i for i, path in enumerate(files)):
            raise ValueError(f"Expected consecutive frames starting at 0000.ppm in {root / folder}")
        pairs.append(files)
    originals, variants = pairs
    if len(originals) != len(variants):
        raise ValueError("Different frame counts")
    if originals[0].read_bytes() != variants[0].read_bytes():
        raise ValueError("Frame zero mismatch")
    return list(zip(originals, variants))


def compare(root, pairs, name, crop, scale, fps):
    width = (crop[2] - crop[0]) * scale
    height = (crop[3] - crop[1]) * scale
    margin, gap, header = 12, 8, 60
    sheet = Image.new("RGB", (2 * width + gap + margin * 2, height + header + margin), "#111b29")
    font = ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial Bold.ttf", 24)
    labels = ["Original shoulder", "Growing billows"]
    draw = ImageDraw.Draw(sheet)
    for j, label in enumerate(labels):
        draw.text((margin + j * (width + gap) + 8, 30), label, font=font, anchor="lm",
                  fill="#f1f6ff" if not j else "#94e4d4")
    command = ["ffmpeg", "-loglevel", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24",
               "-s", f"{sheet.width}x{sheet.height}", "-r", str(fps), "-i", "-",
               "-vf", f"tpad=start_mode=clone:start={round(fps * .4)}:stop_mode=clone:stop={fps}",
               "-c:v", "libx264", "-crf", "13", "-pix_fmt", "yuv420p", "-movflags", "+faststart",
               str(root / (name + ".mp4"))]
    with subprocess.Popen(command, stdin=subprocess.PIPE) as proc:
        for i, pair in enumerate(pairs):
            for j, path in enumerate(pair):
                with Image.open(path) as frame:
                    tile = frame.crop(crop)
                    if scale != 1:
                        tile = tile.resize((width, height), Image.Resampling.LANCZOS)
                    sheet.paste(tile, (margin + j * (width + gap), header))
            if i == len(pairs) - 1:
                sheet.save(root / (name + ".png"))
            proc.stdin.write(sheet.tobytes())
        proc.stdin.close()
        if proc.wait():
            raise RuntimeError("Video encoding failed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, help="Parent of frames/ and buds/")
    directory = parser.parse_args().directory
    pairs = load_pairs(directory)
    compare(directory, pairs, "shoulder-pair", (112, 116, 1120, 646), 1, 24)
    compare(directory, pairs, "rim-pair", (484, 146, 948, 510), 2, 16)
