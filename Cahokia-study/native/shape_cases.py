"""Shared parameter matrix for the independent mediocris generator and HIP."""
DEFAULT = dict(seed=1, length=2., width=.25, shapedistort=1., shapeoffset=30,
               secdisp=1., scalemin=1., scalemax=2., secniter=3)
PROFILES = dict(preset={}, low=dict(secdisp=.65), broad=dict(width=.45,length=2.6),
                short=dict(length=1.5,secniter=2), straight=dict(shapedistort=0.),
                fine=dict(scalemin=.8,scalemax=1.6,shapeoffset=12))
SEEDS = [1,2,3,4,5,11,27,42,73,101]
def cases():
    for profile, overrides in PROFILES.items():
        for seed in SEEDS:
            yield f"{profile}-{seed}",dict(DEFAULT, **overrides, seed=seed)

# New guide and scatter phases, excluded from fitting the guide translation
# and emission rate. These also change the length, width and lift together.
def validation_cases():
    yield from cases()
    for i, offset in enumerate([7, 19, 44, 83]):
        for seed in SEEDS[5:]:
            yield f"offset{offset}-{seed}", dict(DEFAULT, seed=seed, shapeoffset=offset,
                length=[1.8, 2.4, 2.2, 1.7][i], width=[.35, .22, .42, .28][i],
                secdisp=[.85, 1.2, 1., .7][i])
