"""Build the app's exercise library from the RepDB free dataset.

Usage: python3 library.py <RepDB checkout> <output folder> [slug ...]   (slugs: only these pictures, for a quick test)

Needs pillow, numpy and scipy. Writes library.json (English texts) and one WebP per picture with a clear background.

License (LICENSE-DATA.md of https://github.com/RepDB/exercise-dataset): free inside apps with a visible credit
"Exercise data by RepDB (repdb.co)"; recoloring is allowed; the files may NOT be republished as a dataset or repository
and may NOT go through generative AI. So the output is never committed: the build makes it and puts it in the app only.
The recoloring below is plain color arithmetic.
"""
import json
import os
import re
import sys
from concurrent.futures import ProcessPoolExecutor

import numpy as np
from PIL import Image
from scipy import ndimage as nd

# Our older library ids (24 in total) that show a RepDB exercise. The id stays, because saved exercises link to it.
CLASSIC = {
    "Dumbbell_Bench_Press": "db-bench-press", "Barbell_Bench_Press_-_Medium_Grip": "bench-press",
    "Dumbbell_Shoulder_Press": "dumbbell-shoulder-press", "Seated_Cable_Rows": "seated-cable-row",
    "Wide-Grip_Lat_Pulldown": "lat-pulldown", "Dumbbell_Bicep_Curl": "bicep-curl", "Alternate_Hammer_Curl": "hammer-curl",
    "Alternate_Incline_Dumbbell_Curl": "incline-db-curl", "Dumbbell_Flyes": "db-fly", "Side_Lateral_Raise": "lateral-raise",
    # Not the rope pushdown: RepDB only has the straight bar.
    "Barbell_Full_Squat": "squat", "Leg_Press": "leg-press",
    "Leg_Extensions": "leg-extension", "Lying_Leg_Curls": "leg-curl", "Seated_Calf_Raise": "seated-calf-raise",
    "Ab_Crunch_Machine": "machine-seated-crunch", "Ab_Roller": "ab-wheel-rollout", "Crunches": "crunches", "Plank": "plank",
    "Alternate_Heel_Touchers": "heel-touches", "Dumbbell_Side_Bend": "dumbbell-side-bend",
}

# Everyday names people type, so an exercise you made yourself finds its pictures.
ALIASES = {
    "bench-press": ["Bench Press", "Flat Bench Press"], "squat": ["Squat", "Back Squat", "Barbell Squat"],
    "deadlift": ["Deadlift", "Conventional Deadlift"], "ohp": ["Overhead Press", "Military Press", "OHP", "Shoulder Press"],
    "incline-bench-press": ["Incline Bench Press", "Incline Press"], 
    "tricep-pushdown": ["Tricep Pushdown", "Cable Pushdown"],
    "lat-pulldown": ["Wide Grip Lat Pulldown", "Cable Lat Pulldown"], "leg-curl": ["Leg Curl", "Hamstring Curl"],
    "hip-adduction": ["Hip Adduction Machine", "Machine Hip Adduction", "Hip Adductor"], "hip-abduction": ["Hip Abduction", "Hip Abductor"],
    "bicep-curl": ["Bicep Curl", "Dumbbell Curl"], "hammer-curl": ["Hammer Curl"],
    "lateral-raise": ["Lateral Raise", "Side Lateral Raise", "Side Raise"],
    "barbell-row": ["Barbell Row", "Bent Over Row"], "seated-cable-row": ["Cable Row", "Seated Row", "Close Grip Seated Row"],
    "single-arm-db-row": ["Dumbbell Row", "One Arm Dumbbell Row", "Single Arm Row"], "hip-thrust": ["Hip Thrust"],
    "face-pull": ["Face Pull", "Rear Delt Rope Pull"], "shrug": ["Shrug"], "standing-calf-raise": ["Calf Raise"], "db-fly": ["Dumbbell Chest Fly", "Chest Fly"],
    "machine-chest-fly": ["Chest Fly Machine", "Machine Pec Fly"], "cable-fly": ["Cable Crossover", "Cable Chest Fly", "Standing Decline Cable Chest Fly"], "dips": ["Dip", "Parallel Bar Dip"],
    "romanian-deadlift": ["RDL", "Barbell Romanian Deadlift"], "dumbbell-romanian-deadlift": ["Dumbbell RDL"],
    "chest-press-machine": ["Chest Press"], "dumbbell-reverse-fly": ["Reverse Fly"], "dumbbell-front-raise": ["Front Raise"],
    "upright-row": ["Upright Row"], "wrist-curl": ["Wrist Curl"], "lying-leg-raise": ["Leg Raise"], "db-lunge": ["Dumbbell Walking Lunge"],
    "dumbbell-farmers-walk": ["Farmers Walk", "Farmers Carry"], "tricep-kickback": ["Tricep Kickback"], "db-shrug": ["Dumbbell Shrugs"],
    "barbell-ab-rollout": ["Barbell Rollout"], "ab-wheel-rollout": ["Ab Roller", "Ab Rollout"], "machine-seated-crunch": ["Ab Crunch Machine"],
    "seated-db-press": ["Seated Dumbbell Press"], "db-skull-crusher": ["Dumbbell Skullcrusher"],
    "cable-hammer-curl": ["Rope Hammer Curl"], "wide-grip-seated-cable-row": ["Wide Grip Seated Row"],
    "v-bar-tricep-pushdown": ["Tricep Pushdown (Triangle Bar)", "Tricep Pushdown (Triangle Bar/EZ Bar)"],
    "cable-lateral-raise": ["Single Arm Cable Lateral Raise"], "one-arm-lat-pulldown": ["Single Arm Pulldown", "Alternating Single Arm Pulldown"],
    "db-bench-press": ["Flat Dumbbell Press"], "cable-crunch": ["Kneeling Cable Crunch", "Kneeling Cable Crunch With Rope"],
    "cable-front-raise": ["Cable Front Delt Raise"], "seated-dip-machine": ["Tricep Dips", "Machine Dips"],
    "single-arm-tricep-pushdown": ["Single Arm Tricep Extension", "Single Arm Cable Tricep Extension"],
    "decline-bench-press-barbell": ["Decline Bench Press", "Decline Press"],
}

# RepDB names that hide the equipment.
RENAME = {"decline-bench-press": "Decline Dumbbell Bench Press"}

# Equipment that is a weight to log, also for holds and carries.
WEIGHTS = {"barbell", "dumbbell", "kettlebell", "ez_bar", "trap_bar", "plates", "sandbag", "medicine_ball", "slam_ball", "sled"}

LABEL = {
    "pectoralis_major": "chest", "latissimus_dorsi": "lats", "rhomboids": "upper back", "trapezius": "traps", "erector_spinae": "lower back",
    "infraspinatus_teres_minor": "rotator cuff", "supraspinatus": "rotator cuff", "quadratus_lumborum": "lower back",
    "anterior_deltoid": "front shoulders", "lateral_deltoid": "side shoulders", "posterior_deltoid": "rear shoulders",
    "biceps_brachii": "biceps", "brachialis": "biceps", "brachioradialis": "forearms", "forearm_flexors": "forearms", "forearm_extensors": "forearms",
    "forearms": "forearms", "triceps_brachii": "triceps", "rectus_abdominis": "abs", "transverse_abdominis": "deep abs", "obliques": "obliques",
    "serratus_anterior": "serratus", "hip_flexors": "hip flexors", "gluteus_maximus": "glutes", "gluteus_medius": "side glutes",
    "quadriceps": "quads", "hamstrings": "hamstrings", "adductors": "inner thighs", "abductors": "outer hips", "gastrocnemius": "calves",
    "soleus": "calves", "tibialis_anterior": "shins",
}
# The app's own muscle ids (Vocabulary.muscles). Hip flexors have no match there.
MUSCLE = {
    "pectoralis_major": "chest", "latissimus_dorsi": "back", "rhomboids": "back", "trapezius": "back", "erector_spinae": "back",
    "quadratus_lumborum": "back", "infraspinatus_teres_minor": "shoulders", "supraspinatus": "shoulders", "anterior_deltoid": "shoulders",
    "lateral_deltoid": "shoulders", "posterior_deltoid": "shoulders", "biceps_brachii": "biceps", "brachialis": "biceps",
    "brachioradialis": "forearms", "forearm_flexors": "forearms", "forearm_extensors": "forearms", "forearms": "forearms",
    "triceps_brachii": "triceps", "rectus_abdominis": "abs", "transverse_abdominis": "abs", "obliques": "obliques",
    "serratus_anterior": "serratus-anterior", "gluteus_maximus": "glutes", "gluteus_medius": "glutes", "quadriceps": "quads",
    "hamstrings": "hamstrings", "adductors": "adductors", "abductors": "abductors", "gastrocnemius": "calves", "soleus": "calves",
    "tibialis_anterior": "tibialis-anterior",
}


def unique(values):
    return list(dict.fromkeys(v for v in values if v))


def record(e, classic):
    slug = e["id"]
    assert re.fullmatch(r"[a-z0-9-]{1,80}", slug), slug
    for m in e.get("primary_muscles", []) + e.get("secondary_muscles", []):
        assert m in LABEL, f"new muscle {m}"
    flat = e["images"]["flat"]
    primary = unique(LABEL[m] for m in e.get("primary_muscles", []))
    gear = e.get("equipment") or ""
    timed = e["force_type"] == "static" or e["category"] == "cardio"   # holds and cardio are logged by time
    return {
        "id": classic.get(slug, "repdb:" + slug), "name": RENAME.get(slug, e["name_en"]), "aliases": ALIASES.get(slug, []),
        "primary": primary, "secondary": [m for m in unique(LABEL[m] for m in e.get("secondary_muscles", [])) if m not in primary],
        "muscleIds": unique(MUSCLE.get(m) for m in e.get("primary_muscles", [])),
        "equipment": gear.replace("_", " ") or "body only",
        "category": e["body_part"].replace("_", " "), "level": e["difficulty"],
        "timed": timed, "loaded": gear in WEIGHTS,
        "about": e["description_en"], "steps": e["instructions_en"], "tips": e["tips_en"],
        "pictures": [os.path.basename(flat[k])[:-5] for k in ("start", "peak", "main") if k in flat] or [os.path.basename(v)[:-5] for v in flat.values()],
    }


def lum(a):
    return a @ np.array([.299, .587, .114])


def theme(im):
    """Clear background, green shirt, neutral greys; skin, hair and shoes stay."""
    a = np.asarray(im.convert("RGB")).astype(float)
    edge = np.concatenate([a[:6].reshape(-1, 3), a[:, :6].reshape(-1, 3), a[:, -6:].reshape(-1, 3)])
    light = edge[lum(edge) > 200]
    b = np.median(light, axis=0) if len(light) > 200 else np.array([218, 241, 253.])
    L = lum(a)
    r, g, bl = a[..., 0], a[..., 1], a[..., 2]
    mx, mn = a.max(2), a.min(2)
    sat = (mx - mn) / np.maximum(mx, 1)
    near = np.abs(a - b).max(2) < 20
    white = (mn > 243) & (np.abs(a - b).max(2) > 9)
    warm = r > bl + 6
    # Light areas between the dark outlines; the ones in the background's color are background.
    soft = (L > 128) & ~white & ~warm & ~((sat > .42) & (bl > 120))
    parts, n = nd.label(soft)
    bg = np.zeros(L.shape, bool)
    if n:
        idx = np.arange(1, n + 1)
        size = nd.sum(soft, parts, idx)
        share = nd.sum(near, parts, idx) / np.maximum(size, 1)
        # White shoes are almost the background's color, only less blue.
        warmer = nd.median(r - bl, parts, idx) - (b[0] - b[2])
        rim = np.zeros(n + 1, bool)
        rim[np.unique(np.concatenate([parts[0], parts[-1], parts[:, 0], parts[:, -1]]))] = True
        bg = np.isin(parts, idx[(share > .55) & (size > 25) & (rim[1:] | (warmer < 8))])
    dark = np.clip(1 - L / lum(b), 0, 1)
    shadow = np.where(dark > .05, np.clip(dark * 1.5, 0, .4), 0)   # the floor shadow becomes see-through black
    band = nd.binary_dilation(bg, iterations=2) & ~bg              # soft edge of the outline
    line = np.array([26, 40, 64.])
    alpha = np.ones(L.shape)
    alpha[band] = np.clip(((b - a) @ (b - line) / ((b - line) @ (b - line)))[band] * 1.15, 0, 1)
    alpha[band & (white | warm)] = 1
    d = np.maximum(mx - mn, 1e-6)
    hue = np.where(mx == r, ((g - bl) / d) % 6, np.where(mx == g, (bl - r) / d + 2, (r - g) / d + 4)) * 60
    v = mx / 255
    blue = (np.clip((sat - .04) / .08, 0, 1) * ((hue > 178) & (hue < 250)))[..., None]

    def ramp(at, *channels):
        return np.stack([np.interp(v, at, c) for c in channels], -1)
    green = ramp([0, .30, .55, .75, .90, 1], [18, 30, 26, 38, 61, 120], [20, 34, 122, 166, 200, 226], [24, 38, 70, 94, 114, 164])
    grey = ramp([0, .20, .30, .40, .55], [14, 22, 52, 86, 122], [15, 24, 54, 88, 124], [17, 28, 59, 95, 131])
    steel = L[..., None] * np.array([.985, 1, 1.03])
    k = (np.clip((v - .46) / .12, 0, 1) * np.clip((sat - .45) / .13, 0, 1))[..., None]
    m = np.clip((v - .40) / .12, 0, 1)[..., None]
    out = a * (1 - blue) + ((grey * (1 - m) + steel * m) * (1 - k) + green * k) * blue
    out[band & ~(warm | white)] = [22, 24, 28]
    out[bg] = 0
    alpha = np.where(bg, shadow, alpha)
    return Image.fromarray(np.dstack([out, alpha * 255]).round().clip(0, 255).astype("uint8"), "RGBA")


def pictures(job):
    """All pictures of one exercise: recolored, then cropped alike so the figure fills the frame and does not jump."""
    images = []
    for source, _ in job:
        with Image.open(source) as im:
            assert im.size == (512, 512), source
            images.append(theme(im))
    solid = np.max([np.asarray(im)[..., 3] for im in images], axis=0) > 60
    ys, xs = np.where(solid)
    side = min(512, max(int(max(np.ptp(ys), np.ptp(xs)) * 1.08), 300))
    left = min(max((xs.min() + xs.max() - side) // 2, 0), 512 - side)
    top = min(max((ys.min() + ys.max() - side) // 2, 0), 512 - side)
    for im, (_, target) in zip(images, job):
        im.crop((left, top, left + side, top + side)).save(target, quality=70, alpha_quality=70, method=4)
    return sum(os.path.getsize(target) for _, target in job)


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    source, target, only = sys.argv[1], sys.argv[2], set(sys.argv[3:])
    with open(os.path.join(source, "exercises.json"), encoding="utf-8") as f:
        exercises = json.load(f)["exercises"]
    known = {e["id"] for e in exercises}
    for slug in list(CLASSIC.values()) + list(ALIASES):
        assert slug in known, f"{slug} is not in the dataset"
    classic = {slug: old for old, slug in CLASSIC.items()}
    records = [record(e, classic) for e in exercises]
    assert len({r["id"] for r in records}) == len(records)
    records.sort(key=lambda r: r["name"].lower())
    os.makedirs(target, exist_ok=True)
    with open(os.path.join(target, "library.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump(records, f, ensure_ascii=False, separators=(",", ":"))
    jobs = [[(os.path.join(source, "images", "flat", n + ".webp"), os.path.join(target, n + ".webp")) for n in record(e, classic)["pictures"]]
            for e in exercises if not only or e["id"] in only]
    with ProcessPoolExecutor() as pool:
        size = sum(pool.map(pictures, jobs, chunksize=4))
    print(f"{len(records)} exercises, {sum(map(len, jobs))} pictures, {size / 1e6:.1f} MB.")


if __name__ == "__main__":
    main()
