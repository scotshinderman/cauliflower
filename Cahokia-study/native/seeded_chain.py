"""Rebuild Basic Billowy with generated noise tables. Use --native for a self-contained run."""
import argparse
import csv
import json
import math
import os
from pathlib import Path
import subprocess
import time


# Same names, order and file format as SeedSettings.mm.
SHAPE = dict(seed=1, length=2, width=.25, distortion=1, offset=30, lift=1,
             minRadius=1, maxRadius=2, generations=3)
MOUNTAIN = dict(elementSize=7, amplitude=3, roughness=.4, lacunarity=2.01234,
                octaves=8, raw=0, noiseSeed=-1)


def run_settings(seed, shoulder=False):
    # The recorded shot edits shape lift and Mountain roughness.
    shape = SHAPE | (dict(lift=.75) if shoulder else {})
    mountain = MOUNTAIN | (dict(roughness=.9) if shoulder else {})
    return dict(version=1, seed=seed, shape=shape, mountain=mountain)


def generate(bin_dir, study, run, seed, native=False, shoulder=False, sparse=False, timings=False):
    started = time.perf_counter()
    cahokia = bin_dir/'Cahokia.app/Contents/MacOS/Cahokia'

    def launch(command, **kwargs):
        # Capture the footprint of each actual worker. Timing only the
        # Python driver misses private Metal resources on unified memory.
        if timings:
            command = ['/usr/bin/time', '-l', *command]
        subprocess.run(command, **kwargs)

    # The seed-noise command refuses existing directories, including calibrated assets.
    launch([cahokia, 'seed-noise', str(seed), run], check=True)
    root = run/'Billowy'
    stages = root/'corrected-chain/chain'
    final = root/'hero/chain'
    for folder in (stages, final):
        folder.mkdir(parents=True)
    settings = run_settings(seed, shoulder)
    if native:
        (run/'settings.json').write_text(json.dumps(settings, indent=2)+'\n')
    baseline = study/'corrected-chain/chain'
    env = dict(os.environ, CAHOKIA_XNOISE_BASIS=str(run/'Mountain/reference/basis.bin'),
               CAHOKIA_FLOW_BASIS=str(root/'flow/basis.bin'))
    source = baseline/'profile1.vdb'
    with (run/'progress.log').open('w') as log:
        if native:
            # Keep the guide preset fixed. This seed drives Mountain and both
            # downstream noise bases, just as it does in the graph.
            shape = map(str, settings['shape'].values())
            terrain = [str(value) for name, value in settings['mountain'].items()
                       if name != 'noiseSeed']
            launch([cahokia, 'shape-generate', stages, *shape], check=True, stderr=log)
            launch([cahokia, 'mountain', 'native', run/'Mountain/reference',
                    stages/'shape3.points', stages/'mountain.points',
                    *terrain, *([] if sparse else [stages/'density.vdb'])],
                   check=True, stderr=log)
            if sparse:
                if timings:
                    print('setup_s', time.perf_counter() - started, flush=True)
                launch([cahokia, 'sparse-preview', run], check=True, stderr=log)
                return
            source = stages/'density.vdb'
        steps = ('clip5', 'profile1') if native else ()
        for stage in (*steps, 'billowy2', 'billowy3', 'profile3'):
            print(stage, file=log, flush=True)
            target = stages/(stage+'.vdb')
            with target.with_suffix('.json').open('w') as out:
                expected = [] if native else [baseline/target.name]
                launch([cahokia, 'billowy', stage, source, target, *expected],
                       env=env, stdout=out, stderr=log, check=True)
            source = target
        for stage in ('clips', 'wisps', 'finish'):
            print(stage, file=log, flush=True)
            launch([cahokia, 'hero', stage, root, final],
                   env=env, stdout=log, stderr=log, check=True)
        if timings:
            print('regenerate_s', time.perf_counter() - started, flush=True)
        launch([cahokia, 'billowy-preview', '--hero', final/'HERO_CLOUD.vdb'],
               stdout=log, stderr=log, check=True)


def compare(bin_dir, a, b):
    result = subprocess.check_output(
        [bin_dir/'Cahokia.app/Contents/MacOS/Cahokia', 'hero-measure', a, b, 'HERO_CLOUD'],
        text=True)
    row = next(csv.DictReader(result.splitlines()))
    return {key: float(row[key]) for key in ('overlap', 'mass_ratio')}


def luma(image):
    raw = subprocess.check_output(['ffmpeg', '-v', 'error', '-i', image,
                                   '-pix_fmt', 'gray', '-f', 'rawvideo', '-'])
    if len(raw) != 1296*810:
        raise ValueError('Expected a 1296 x 810 Metal preview')
    return raw


def contrast(a, b):
    # Compare the same interior pixels in both shots. The first column is
    # empty sky in this camera. Skip sky and faint edges in either image.
    w = 1296
    valid = bytearray(min(a[i]-a[i//w*w], b[i]-b[i//w*w]) > 12 for i in range(len(a)))
    result = {}
    for step in (2, 8, 32):
        aa = bb = count = 0
        for y in range(810-step):
            for i in range(y*w, (y+1)*w-step):
                if not valid[i]:
                    continue
                for j in (i+step, i+w*step):
                    if valid[j]:
                        aa += (a[i]-a[j])**2
                        bb += (b[i]-b[j])**2
                        count += 1
        result[step] = dict(pairs=count, current=math.sqrt(aa/count),
                            seeded=math.sqrt(bb/count), ratio=math.sqrt(bb/aa))
    return result


def report(bin_dir, study, run, seed):
    cahokia = bin_dir/'Cahokia.app/Contents/MacOS/Cahokia'
    current = study/'hero/chain'
    reference = study/'hero/reference'
    seeded = run/'Billowy/hero/chain'
    # The graph caches VDBs and renders interactively, without PNGs.
    if not (seeded/'HERO_CLOUD.vdb.png').exists():
        subprocess.run([cahokia, 'billowy-preview', '--hero', seeded/'HERO_CLOUD.vdb'], check=True)
    images = [d/'HERO_CLOUD.vdb.png' for d in (current, seeded)]
    for name, crop in [('comparison', None), ('crown', '560:388:360:116'),
                       ('base', '1160:192:64:502')]:
        filt = 'hstack' if not crop else f'[0]crop={crop}[a];[1]crop={crop}[b];[a][b]hstack'
        subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', images[0], '-i', images[1],
                        '-filter_complex', filt, '-frames:v', '1', run/(name+'.png')], check=True)
    # Match the viewer order for the direct comparison. Both PNGs were
    # rendered from their VDBs using the billowy-preview --hero command.
    subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', images[1], '-i',
                    reference/'HERO_CLOUD.vdb.png', '-filter_complex', 'hstack',
                    '-frames:v', '1', run/'seeded-houdini.png'], check=True)
    data = dict(seed=seed, seeded_vs_current=compare(bin_dir, current, seeded),
                current_vs_houdini=compare(bin_dir, reference, current),
                seeded_vs_houdini=compare(bin_dir, reference, seeded),
                luma_rms=contrast(*map(luma, images)))
    (run/'metrics.json').write_text(json.dumps(data, indent=2)+'\n')
    print(json.dumps(data, indent=2))
    (run/'comparison.html').write_text(f"""<!doctype html><meta charset="utf-8">
<title>HERO_CLOUD · Seed {seed}</title>
<style>body{{margin:2vw auto;max-width:1720px;padding:0 2vw;background:#101722;color:#e8eff8;font:16px/1.5 system-ui}}
header{{display:flex;background:#101722;position:sticky;top:0;padding:10px 0}}
b{{width:50%}}img{{width:100%}}a{{color:#84e3d4}}</style>
<h1>HERO_CLOUD · Seed {seed}</h1>
<p>Shared profile1, orthographic camera and Metal lighting. Open a pair for full resolution.
<a href="metrics.json">Measurements</a></p>
<header><b>Seed {seed} · Native</b><b>Houdini · Captured VDB</b></header>
<a href="seeded-houdini.png"><img src="seeded-houdini.png" alt="Seeded and Houdini"></a>
<p>Positive density overlap with the Houdini capture is {data['seeded_vs_houdini']['overlap']:.2%}.</p>
<h2>Native table comparison</h2>
<header><b>Native · Calibrated tables</b><b>Native tables · Seed {seed}</b></header>
<a href="comparison.png"><img src="comparison.png" alt="Full cloud"></a>
<h2>Crown</h2><a href="crown.png"><img src="crown.png" alt="Crown"></a>
<h2>Lower edge</h2><a href="base.png"><img src="base.png" alt="Lower edge"></a>
<p>Positive density overlap with the calibrated version is {data['seeded_vs_current']['overlap']:.2%}.
This measures agreement in position and density. The luma measurements compare RMS brightness differences between pixel pairs 2, 8 and 32 pixels apart on the common bright cloud interior.</p>""")


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('seed', type=int)
    parser.add_argument('--bin-dir', type=Path, default=Path('/var/tmp/cahokia-native/Cahokia-study/native'))
    parser.add_argument('--study', type=Path, default=Path.home()/'Downloads/Cahokia-study/Billowy')
    parser.add_argument('--report-only', action='store_true')
    parser.add_argument('--native', action='store_true', help='Generate particles and all VDBs without any reference files')
    parser.add_argument('--shoulder', action='store_true',
                        help='Use the edited seed 999 animation preset with --native')
    parser.add_argument('--timings', action='store_true', help='Record wall time and macOS worker footprints')
    parser.add_argument('--sparse', action='store_true', help='GPU-resident native preview without VDB intermediates')
    args = parser.parse_args()
    if args.sparse and (not args.native or args.report_only):
        parser.error('--sparse requires --native and a new run')
    if args.shoulder and (not args.native or args.seed != 999):
        parser.error('--shoulder requires --native 999')
    if not 0 <= args.seed <= 4294967295:
        parser.error('Expected an unsigned 32-bit seed')
    key = str(args.seed)
    if args.shoulder:
        key += '-shoulder'
    # Preview-only runs must never shadow a complete VDB graph cache.
    backend = 'sparse' if args.sparse else ('native' if args.native else 'seeded')
    run = args.study/backend/key
    if not args.report_only:
        generate(args.bin_dir, args.study, run, args.seed, args.native, args.shoulder, args.sparse, args.timings)
    if int((run/'seed.txt').read_text()) != args.seed:
        parser.error('Seed mismatch')
    if args.native:
        print(run/'Billowy/hero/chain'/('HERO_CLOUD.png' if args.sparse else 'HERO_CLOUD.vdb'))
    else:
        report(args.bin_dir, args.study, run, args.seed)
