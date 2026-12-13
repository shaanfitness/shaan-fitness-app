"""Writes the 66 Days Challenge's content (parts 60–61):
* supabase/migrations/20261213000077_habits_and_plan.sql (part 62; part 61's 20261213000076_challenge_content.sql stays
  as it was): the hybrid plan day by day (kept in the database and sent only to members with App Premium) and the habit
  catalogue the database checks picks against;
* src/data/habits66.json: the habit catalogue with its names in English and Telugu, for the app.
The sessions are the 66 days Sabir supplied (13 Dec 2026), day by day: the weekly pattern is push, squat, mobility,
Olympic lifting, legs, WOD, mobility. The app adds, without changing the sessions: links to the exercise library, the kg
for every % from the client's maxes, and an easier option for the advanced gymnastics.
Usage: python3 scripts/make-challenge-66.py"""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LIB = {e["id"] for e in json.loads((ROOT / "src/data/exercises.json").read_text())}
OUT = ROOT / "supabase/migrations/20261213000077_habits_and_plan.sql"
HABITS_OUT = ROOT / "src/data/habits66.json"

# Items ------------------------------------------------------------------------------------------------------------------
def S(n, p, rest=None, id=None, pct=None, lift=None, note=None, log=True, g=None, test=None):
    """Straight sets: name and "3 × 8–10"."""
    it = {"n": n, "p": p}
    if rest: it["rest"] = rest
    if id: it["id"] = id
    if pct: it["pct"] = pct
    if lift: it["lift"] = lift
    if note: it["note"] = note
    if log: it["log"] = 1
    if g: it["g"] = g
    if test: it["test"] = test
    return it

def Q(q, n, id=None, note=None, g=None, pct=None, lift=None):
    """A line of a circuit or metcon: "5 Devil Press", "20 s Cat-Cow"."""
    it = {"n": n}
    if q: it["q"] = q
    if id: it["id"] = id
    if note: it["note"] = note
    if g: it["g"] = g
    if pct: it["pct"] = pct
    if lift: it["lift"] = lift
    return it

def B(c, items, t=None, f=None, r=None, note=None):
    b = {"c": c, "x": items}
    if t: b["t"] = t
    if f: b["f"] = f
    if r: b["r"] = r
    if note: b["note"] = note
    return b

R90, R60, R2, R23, R3 = "Rest 90 s", "Rest 60 s", "Rest 2 min", "Rest 2–3 min", "Rest 3 min"

# Blocks that repeat -----------------------------------------------------------------------------------------------------
def mobility_day():
    return [B("mobility", [
        Q("8 each side", "World’s Greatest Stretch", "worlds-greatest-stretch"),
        Q("20 s each side", "Couch Stretch", "hip-flexor-stretch"),
        Q("20 s", "Cat-Cow", "cat-cow"),
        Q("20 s", "Hip 90/90 Stretch"),
        Q("30 s", "Isometric Horse Stance Squat Hold"),
    ], f="3 rounds")]

def warm(mins="5 min", what="Bike or cardio"):
    return B("warm", [Q(mins, what, "exercise-bike")])

def squat_mobility():
    return B("mobility", [Q("10", "90/90 Hip Rotations"), Q("10/10", "Adductor Rock Backs")], f="2 rounds")

def snatch_activation(t=None):
    return B("activation", [
        Q("10–15", "Plate Shoulder Internal/External Rotations"),
        Q("10–15", "Banded Pull-Aparts", "band-pull-apart"),
        Q("10–15", "Scapular Push-Ups"),
        Q("20 s each side", "Pec Stretch", "chest-stretch"),
    ], t=t, f="3 rounds")

def clean_activation(t=None):
    return B("activation", [
        Q("10–15", "90/90 Hip Rotations"),
        Q("10–15", "Single-Leg RDL", "single-leg-rdl"),
        Q("10–15", "Air Squats", "bodyweight-squat"),
        Q("20 s each side", "Front Rack Stretch"),
    ], t=t, f="3 rounds")

def snatch_primer():
    return B("primer", [
        Q("20 s each side", "KB Upside-Down Hold"),
        Q("10", "Barbell Overhead Squats", "overhead-squat"),
        Q("8–10", "Barbell High Snatch Pulls"),
        Q("6", "Muscle Snatches"),
        Q("6", "Barbell Snatch Balances"),
    ], t="Snatch primer", f="2 rounds")

def clean_primer():
    return B("primer", [Q("5", "Clean High Pulls"), Q("10", "Front Squats", "front-squat"), Q("5", "Tall Cleans")], t="Clean primer", f="2 rounds")

def power_prep():
    return B("power", [Q("4", "Seated Box Jumps", "box-jump"), Q("3", "Max Broad Jumps", "broad-jump")], t="Power preparation", f="2 rounds", r=R60)

def pulls(name, lift, pcts_reps, rest=R2, id=None):
    return [S(name, f"1 × {reps}", rest=rest if i == len(pcts_reps) - 1 else None, id=id, pct=[p], lift=lift, log=i == 0) for i, (p, reps) in enumerate(pcts_reps)]

# The 66 days ------------------------------------------------------------------------------------------------------------
D = {}
D[1] = ("push", "Upper push", [
    B("strength", [
        S("DB Military Press", "3 × 8–10", R90, "dumbbell-shoulder-press"),
        S("Chest Press Machine", "3 × 12–15", R90, "chest-press-machine"),
    ]),
    B("superset", [Q("8", "DB Bench Press", "dumbbell-bench-press"), Q("8", "Plate Deficit Push-Ups", "push-up")], f="3 sets", r=R23),
    B("accessories", [S("Hammer Curls", "3 × 12", R90, "hammer-curl"), S("Lateral Raises", "3 × 8", R90, "lateral-raise")]),
])
D[2] = ("squat", None, [
    warm(), squat_mobility(),
    B("test", [S("Back Squat", "Work up to your 1-rep max", None, "back-squat", test="squat")], note="Test your 1RM back squat"),
    B("backoff", pulls("Back Squat", "squat", [(50, 4), (65, 4), (75, 4)], rest=None, id="back-squat"), r="Rest 2 min between sets"),
    B("strength", [S("Barbell Reverse Lunge", "3 × 8", R2, "reverse-lunge")]),
    B("metcon", [Q("5", "Dual DB Step-Overs"), Q("5", "Dual DB Devil Press", "devil-press"), Q("10", "Box Jump-Overs", "box-jump")],
      f="2 × 7-min AMRAP", r="Rest 3 min between rounds"),
])
D[3] = ("mobility", None, mobility_day())
D[4] = ("olympic", None, [
    warm("5–10 min"), snatch_activation(), snatch_primer(),
    B("lift", [
        S("Snatch", "EMOM 10 min: 3 reps", None, "snatch", pct=[75], lift="snatch", note="RPE 7 or 75%"),
        S("Snatch Pull", "EMOM 10 min: 3 reps", None, pct=[95], lift="snatch", note="RPE 9 or 95%"),
    ], t="Snatch work"),
    B("wod", [Q("6", "Thrusters @ 30 kg", "thruster"), Q("8", "Toes-to-Bar", "toes-to-bar"), Q("30", "Double Unders", "double-under")], f="AMRAP 20 min"),
])
D[5] = ("legs", None, [B("strength", [
    S("Leg Extensions", "3 × 12", R90, "leg-extension"),
    S("Leg Press", "3 × 8", R90, "leg-press"),
    S("Barbell Lunge", "3 × 10", R90, "forward-lunge"),
    S("Smith Machine Front Squat", "3 × 10", R90, "front-squat"),
    S("Sissy Squats", "3 × 12", R90),
])])
D[6] = ("wod", None, [
    B("strength", [S("Pull-Ups", "5 × 5", R90, "pull-up"), S("Banded Pull-Ups", "3 sets, as many reps as you can", R90, "assisted-pull-up")]),
    B("metcon", [Q("50–40–30–20–10", "Double Unders", "double-under"), Q("10–8–6–4–2", "Ring Muscle-Ups")], f="For time"),
])
D[7] = ("mobility", None, mobility_day())
D[8] = ("push", None, [B("strength", [
    S("Seated Arnold Press", "6 × 3", R90),
    S("Lateral Raise", "4 × 8", R90, "lateral-raise"),
    S("DB Incline Chest Press", "3 × 8", R90, "incline-dumbbell-press"),
    S("Cable Front Raise", "2 × 10", R90, "front-raise"),
    S("Overhead Tricep Extension", "2 × 10", R90, "overhead-triceps-extension"),
])])
D[9] = ("squat", None, [
    warm(), squat_mobility(),
    B("strength", [S("Back Squat", "4 × 8", None, "back-squat", pct=[65, 70], lift="squat"), S("Bulgarian Split Squat", "3 × 8 each leg", None, "bulgarian-split-squat")]),
    B("metcon", [Q("500 m", "Ski or Bike", "ski-erg"), Q("20", "DB Box Step-Ups", "step-up")], f="4 rounds"),
    B("accessories", [Q("20", "Banded Good Mornings", "good-morning"), Q("20", "Deficit Calf Raises", "calf-raise")], f="2 rounds"),
])
D[10] = ("mobility", None, mobility_day())
D[11] = ("olympic", None, [
    warm("5–10 min"), clean_activation(), clean_primer(),
    B("lift", [
        S("Clean", "EMOM 10 min: 3 reps", None, "power-clean", pct=[70], lift="clean", note="RPE 7 or 70%"),
        S("Clean Pull", "EMOM 10 min: 1 rep", None, pct=[95], lift="clean", note="RPE 9 or 95%"),
    ], t="Clean work"),
    B("wod", [Q("3", "Deadlifts @ 45 kg", "deadlift"), Q("6", "Hang Cleans", "hang-power-clean"), Q("3", "Push Jerks")], t="WOD part A", f="5 rounds for time", r=R2),
    B("wod", [Q("12", "Cal Row", "rowing-machine"), Q("8", "Burpees Over the Rower", "burpee")], t="WOD part B", f="AMRAP 5 min", r=R2),
    B("wod", [Q("8", "Box Jumps", "box-jump"), Q("4", "DB Devil Press", "devil-press")], t="WOD part C", f="AMRAP 5 min"),
])
D[12] = ("legs", None, [B("strength", [
    S("Front Squat", "4 × 12", R2, "front-squat"),
    S("Barbell RDL", "4 × 12", R2, "romanian-deadlift"),
    S("Single-Leg Calf Raise", "3 × 15 each side", R2, "calf-raise"),
    S("Reverse Lunge", "3 × 12 each side", R2, "reverse-lunge"),
])])
D[13] = ("wod", None, [
    B("strength", [S("Lat Pulldown", "4 × 8", R90, "lat-pulldown"), S("Close-Grip Seated Row", "3 × 8", R90, "seated-cable-row"),
                   S("Kneeling Cable Face Pull", "3 × 10", R90, "face-pull")]),
    B("metcon", [Q("25 ft", "Handstand Walk"), Q("25", "Toes-to-Bar", "toes-to-bar"), Q("25 ft", "Handstand Walk"),
                 Q("50", "Alternating DB Snatches (15/22.5 kg)", "dumbbell-snatch"), Q("25 ft", "Handstand Walk"), Q("25", "Toes-to-Bar", "toes-to-bar"),
                 Q("25 ft", "Handstand Walk")], f="For time"),
])
D[14] = ("mobility", None, mobility_day())
D[15] = ("push", None, [B("strength", [
    S("DB Shoulder Press", "4 × 8", R90, "dumbbell-shoulder-press"),
    S("DB Incline Chest Press", "3 × 8", R90, "incline-dumbbell-press"),
    S("DB Lateral Raise", "3 × 10", R90, "lateral-raise"),
    S("Alternating Neutral-Grip Front Raise", "3 × 12", R90, "front-raise"),
])])
D[16] = ("squat", None, [
    warm(), squat_mobility(),
    B("strength", [S("Back Squat", "5 × 3", R3, "back-squat", pct=[80], lift="squat"), S("Lying Hamstring Curl", "3 × 8", R2, "lying-leg-curl")]),
    B("metcon", [Q("150", "Wall Balls", "wall-ball")], t="Karen", f="For time"),
    B("accessories", [Q("30 s each side", "Couch Stretch", "hip-flexor-stretch"), Q("30 s each side", "Pigeon Stretch")], f="3 rounds"),
])
D[17] = ("mobility", None, mobility_day())
D[18] = ("olympic", None, [
    warm("5–10 min"), snatch_activation(), snatch_primer(),
    B("lift", [
        S("Snatch-Grip Deadlift + Snatch + Hang Snatch", "Build to a heavy complex", None, log=False),
        S("Snatch-Grip Deadlift + Snatch + Hang Snatch", "Then 3 × 3", R23, pct=[85], lift="snatch"),
        S("Deficit Snatch Pull", "3 × 3", R2, pct=[85], lift="snatch"),
    ], t="Snatch work"),
    B("wod", [Q("15", "Cal Row", "rowing-machine"), Q("15", "Dual DB Clean & Jerks"), Q("3", "Rope Climbs")], f="3 rounds for time"),
])
D[19] = ("legs", None, [B("strength", [
    S("Pendulum Squats", "4 × 10", R90),
    S("Weighted Walking Lunges", "4 × 24 steps", R90, "walking-lunge"),
    S("45° Leg Press", "4 × 10", R90, "leg-press"),
    S("Calf Raises on the Leg Press", "4 × 25", R90, "calf-raise"),
    S("Single-Leg Hamstring Curl", "4 × 12 each side", R90, "lying-leg-curl"),
    S("Single-Leg Leg Extensions", "4 × 12 each side", R90, "leg-extension"),
])])
D[20] = ("wod", None, [
    B("strength", [S("Pull-Ups", "5 × 5", R90, "pull-up"), S("Straight-Arm Pulldown", "4 × 12–15", R60, "straight-arm-pulldown"),
                   S("Single-Arm Dumbbell Row", "4 × 6–8", R60, "one-arm-dumbbell-row"), S("T-Bar Row", "4 × 6–8", R60)]),
    B("metcon", [Q("1,000 m", "Run", "run"), Q("50", "Burpee Box Jump-Overs", "burpee"), Q("20", "Bar Muscle-Ups")], f="For time"),
])
D[21] = ("mobility", None, mobility_day())
D[22] = ("push", None, [
    B("strength", [S("DB Seated Shoulder Press", "4 × 8", R90, "dumbbell-shoulder-press"), S("Lateral Raise", "2 × 8", R90, "lateral-raise"),
                   S("DB Incline Chest Press", "4 × 8", R90, "incline-dumbbell-press"), S("Alternating Neutral-Grip Front Raise", "3 × 12", R90, "front-raise")]),
    B("superset", [Q("8", "Cable Rope Overhead Extension", "overhead-triceps-extension"), Q("8", "Cable Rope Tricep Pushdown", "triceps-pushdown")], f="3 sets", r=R23),
])
D[23] = ("squat", None, [
    warm(), squat_mobility(),
    B("strength", [S("Back Squat", f"1 × {reps}", None, "back-squat", pct=[p], lift="squat", log=i == 0) for i, (p, reps) in enumerate([(50, 10), (60, 8), (70, 6), (80, 4), (90, 2)])],
      t="Squat pyramid", r="Rest 2 min between sets"),
    B("accessories", [S("Quad Extension", "3 × 8", R2, "leg-extension")]),
    B("metcon", [Q("20", "Cal Ski", "ski-erg"), Q("15", "Wall Balls (6/9 kg)", "wall-ball"), Q("5", "Strict Pull-Ups", "pull-up")],
      f="4 rounds for time", r="Rest 60 s between rounds"),
    B("accessories", [Q("8 each side", "Single-Leg KB RDL", "single-leg-rdl"), Q("8 each side", "Cossack Squats", "side-lunge")], f="2 rounds", r=R2),
])
D[24] = ("mobility", None, mobility_day())
D[25] = ("olympic", None, [
    warm("5–10 min"), clean_activation(), clean_primer(),
    B("lift", [
        S("Deadlift + Clean + Hang Clean", "Build to a heavy complex", None, log=False),
        S("Deadlift + Clean + Hang Clean", "Then 3 × 3", R23, pct=[85], lift="clean"),
        S("Deficit Clean Pull", "3 × 5", R2, pct=[85], lift="clean"),
    ], t="Clean work"),
    B("wod", [
        Q("40", "Double Unders", "double-under", g="A"), Q("20", "Chest-to-Bar Pull-Ups", "pull-up", g="A"),
        Q("Max reps", "Cleans @ 42.5 kg", "power-clean", g="A"),
        Q("40", "Double Unders", "double-under", g="B"), Q("20", "Toes-to-Bar", "toes-to-bar", g="B"),
        Q("Max reps", "Snatches @ 30 kg", "snatch", g="B"),
    ], f="2 min on, 1 min off × 8 rounds, A and B in turn"),
])
D[26] = ("legs", None, [B("strength", [
    S("Barbell Front Squat", "4 × 4", R90, "front-squat"),
    S("Alternating Lateral Lunge", "3 × 8 each side", R90, "side-lunge"),
    S("Front-Rack Step-Up", "3 × 8 each side", R90, "step-up"),
    S("Dumbbell Walking Lunge", "3 × 12 each side", R90, "walking-lunge"),
    S("Seated Calf Raise", "3 × 12", R90, "seated-calf-raise"),
])])
D[27] = ("wod", None, [
    B("strength", [S("Barbell Bent-Over Row", "3 × 8", R90, "barbell-row"), S("Lat Pulldown", "4 × 6", R90, "lat-pulldown"),
                   S("Lying Lat Pullover", "3 × 8", R90), S("Cable Bicep Curl", "2 × 10", R90, "cable-curl")]),
    B("metcon", [Q("10 × 400 m", "Run", "run", note="RPE 8")], f="For time", r="Rest as long as each run took"),
    B("core", [Q("8–12", "Weighted Knee Raises", "hanging-leg-raise", g="Minute 1"), Q("8–12", "Russian Dips", g="Minute 2"),
               Q("20–30 s", "Wall-Facing Handstand Hold", g="Minute 3")], t="Core and skill EMOM", f="EMOM 15 min (5 cycles)"),
])
D[28] = ("mobility", None, mobility_day())
D[29] = ("push", None, [B("strength", [
    S("Standing Arnold Press", "4 × 6", R90),
    S("DB Chest Press", "3 × 8", R90, "dumbbell-bench-press"),
    S("T Raise", "3 × 6", R90),
    S("Overhead Tricep Extension", "3 × 8", R90, "overhead-triceps-extension"),
    S("Cable Rope Tricep Pushdown", "4 sets: 6, 8, 10, 12 reps", R90, "triceps-pushdown", note="Lower the weight each set"),
])])
D[30] = ("squat", None, [
    warm(), squat_mobility(),
    B("strength", [S("Paused Back Squat", "5 × 5", R23, "back-squat", pct=[60, 70], lift="squat", note="2-second pause at the bottom"),
                   S("Goblet Squat (heavy, wide stance)", "3 × 8", R2, "goblet-squat")]),
    B("metcon", [Q(None, "Cal Ski", "ski-erg"), Q(None, "DB Snatch", "dumbbell-snatch"), Q(None, "Burpee Box Jump", "burpee")],
      f="3 sets for time: 15, 12, 9 reps", r=R90),
    B("accessories", [Q("5/5", "Turkish Get-Up", "turkish-get-up"), Q("8/8", "Patrick Step-Down")], f="2 rounds", r=R60),
])
D[31] = ("mobility", None, mobility_day())
D[32] = ("olympic", None, [
    warm("5–10 min"), snatch_activation(), snatch_primer(),
    B("lift", [S("Squat Snatch", "5 × 3", "Rest 30 s", "snatch", pct=[75], lift="snatch"),
               S("Band-Assisted Squat Jumps", "5 sets", R2, "jump-squat", log=False),
               S("Front Squat", "5 × 3", R2, "front-squat", note="3-second lowering")], t="Snatch work"),
    B("wod", [Q("20", "Toes-to-Bar", "toes-to-bar"), Q("30", "Wall Balls", "wall-ball"), Q("400 m", "Run", "run")], f="5 rounds for time"),
])
D[33] = ("legs", None, [B("strength", [
    S("Leg Press (heavy)", "5 × 3", R23, "leg-press"),
    S("Hip Thrust", "3 × 8", R2, "hip-thrust"),
    S("Dumbbell Romanian Deadlift", "3 × 8", R2, "dumbbell-rdl"),
    S("Bulgarian Split Squat", "3 × 8 each side", R2, "bulgarian-split-squat"),
])])
D[34] = ("wod", None, [
    B("strength", [S("Lat Pulldown", "4 × 8", R90, "lat-pulldown"), S("Close-Grip Seated Row", "3 × 8", R90, "seated-cable-row"),
                   S("Kneeling Cable Face Pull", "3 × 10", R90, "face-pull"), S("Single-Arm Dumbbell Row", "3 × 8", R90, "one-arm-dumbbell-row")]),
    B("metcon", [Q("24", "Cal Bike Erg", "exercise-bike"), Q("5", "Power Cleans (70/100 kg or 80% of your clean)", "power-clean", pct=[80], lift="clean"),
                 Q("19", "Toes-to-Bar", "toes-to-bar"), Q("99", "Double Unders", "double-under")], f="AMRAP 24 min"),
])
D[35] = ("mobility", None, mobility_day())
D[36] = ("push", None, [B("strength", [
    S("Lateral Raises", "3 × 8", R90, "lateral-raise"),
    S("Seated Shoulder Press", "4 × 12", R90, "dumbbell-shoulder-press"),
    S("Overhead Cable Tricep Extension", "3 × 12", R90, "overhead-triceps-extension"),
    S("Tricep Pushdown", "3 × 12", R90, "triceps-pushdown"),
    S("Incline Dumbbell Chest Press", "4 × 8", R90, "incline-dumbbell-press"),
    S("Neutral-Grip Front Raise", "3 × 8", R90, "front-raise"),
])])
D[37] = ("squat", None, [
    warm(), squat_mobility(),
    B("strength", [S("Box Squat", "4 × 8", R2, "back-squat", pct=[80, 90], lift="squat"), S("Quad Extension", "4 × 8", R2, "leg-extension")]),
    B("metcon", [Q("16", "Cal Row", "rowing-machine", g="A"), Q("8", "DB Devil Press (15/22.5 kg)", "devil-press", g="A"),
                 Q("12", "Cal Bike", "exercise-bike", g="B"), Q("15", "Hand-Release Push-Ups", "push-up", g="B")], f="2 min × 10 rounds, A and B in turn"),
    B("accessories", [Q("30 s each side", "Pec Doorway Stretch", "chest-stretch"), Q("8/8", "World’s Greatest Stretch", "worlds-greatest-stretch")], f="2 rounds"),
])
D[38] = ("mobility", None, mobility_day())
D[39] = ("olympic", None, [
    warm("5–10 min"), clean_activation(), clean_primer(),
    B("lift", [S("Hip Clean", "EMOM 5 min: 3 reps", None, pct=[60], lift="clean"),
               S("Clean + Power Clean + Front Squat", "5 sets", R2, pct=[75], lift="clean")], t="Clean work"),
    B("wod", [Q(None, "Handstand Push-Ups"), Q(None, "Toes-to-Bar", "toes-to-bar"), Q(None, "Burpees", "burpee")], f="21–15–9 for time"),
])
D[40] = ("legs", None, [B("strength", [
    S("Heel-Elevated Back Squat", "3 × 12", R90, "back-squat"),
    S("Goblet Squat", "3 × 16", R90, "goblet-squat"),
    S("Narrow-Stance Leg Press", "3 × 8", R90, "leg-press"),
    S("Single-Leg Leg Extension", "3 × 10 each side", R90, "leg-extension"),
    S("Leg Extension", "3 × 10", R90, "leg-extension"),
    S("DB Spanish Squat", "3 × 12", R90),
])])
D[41] = ("wod", None, [
    B("strength", [S("Weighted Pull-Ups", "2 sets, as many reps as you can", R90, "pull-up"), S("Pull-Ups", "2 × 5–8", R90, "pull-up"),
                   S("Banded Pull-Ups", "1 set, as many reps as you can", R90, "assisted-pull-up"), S("DB Single-Arm Row", "3 × 10", R90, "one-arm-dumbbell-row"),
                   S("Heavy Lat Pulldown", "3 × 6–8", R90, "lat-pulldown")]),
    B("metcon", [Q("500 m", "Ski Erg", "ski-erg"), Q("500 m", "Row", "rowing-machine"), Q("1,000 m", "Bike Erg", "exercise-bike")],
      t="Acid Bath", f="For time", note="Time cap: 6 min (men)"),
])
D[42] = ("mobility", None, mobility_day())
D[43] = ("push", None, [
    B("strength", [S("Plate-Loaded Fly", "4 × 12–15", R90), S("Plate-Loaded Seated Chest Press", "5 × 8–10", R90, "chest-press-machine"),
                   S("Incline Barbell Press", "4 × 15", R90, "incline-barbell-press")]),
    B("superset", [Q("12", "Cable Press"), Q("10", "Pin-Loaded Seated Press")], t="Superset A", f="4 sets", r="No rest between the two; 90 s after each superset"),
    B("superset", [Q("10–12", "Tricep Dip", "chest-dip"), Q("12", "Rope Overhead Cable Extension", "overhead-triceps-extension")], t="Superset B", f="4 sets",
      r="No rest between the two; 90 s after each superset"),
    B("accessories", [S("Tricep Cable Kickback", "4 × 10", R90, "triceps-kickback")]),
])
D[44] = ("squat", None, [
    warm("5 min", "Bike Erg"), squat_mobility(),
    B("strength", [S("Back Squat", "4 × 2", None, "back-squat", pct=[85, 90], lift="squat"), S("Back Squat", "2 × 4", R23, "back-squat", pct=[75], lift="squat", log=False),
                   S("Sled Push (heavy)", "6 lengths", "Rest as needed", "sled-push", log=False)], t="Heavy squat"),
    B("metcon", [Q("20", "Cal Bike Erg", "exercise-bike"), Q("20", "Toes-to-Bar", "toes-to-bar"), Q("20", "Dumbbell Snatches (15/22.5 kg)", "dumbbell-snatch")],
      f="4 rounds for time", r="Rest 30 s between rounds"),
    B("accessories", [Q("60 s", "Cat-Cow Flow", "cat-cow"), Q("30 s each side", "Pigeon Pose")], f="2 rounds"),
])
D[45] = ("mobility", None, mobility_day())
D[46] = ("olympic", None, [
    B("warm", [Q("5–10 min", "On an erg", "rowing-machine")]), snatch_activation(), snatch_primer(),
    B("lift", [S("Power Snatch", "6 × 2", R2, "snatch", pct=[70], lift="snatch")] + pulls("Snatch Pull", "snatch", [(85, 3), (90, 3), (95, 3), (85, 3)]), t="Snatch work"),
    B("metcon", [Q(None, "Dumbbell Thrusters", "dumbbell-thruster"), Q(None, "Double Unders", "double-under"), Q(None, "Pull-Ups", "pull-up")], f="20–16–12–8 for time"),
])
D[47] = ("legs", None, [B("strength", [
    S("Barbell Front Squat", "4 × 4", R90, "front-squat"),
    S("Alternating Lateral Lunge", "3 × 8", R90, "side-lunge"),
    S("Front-Rack Step-Up", "3 × 8", R90, "step-up"),
    S("Dumbbell Walking Lunge", "3 × 12", R90, "walking-lunge"),
    S("Seated Calf Raise", "3 × 12", R90, "seated-calf-raise"),
])])
D[48] = ("wod", None, [
    B("strength", [S("Close-Grip Seated Row", "4 × 12", R90, "seated-cable-row"), S("Chest-Supported Row", "4 × 15", R90),
                   S("Upper-Back Rope Pull", "4 × 12", R90), S("Single-Arm Gorilla Row", "4 × 12 each side", R90)]),
    B("metcon", [Q("40", "Cal Row", "rowing-machine")], f="Start with", note="Then go straight into the rounds below"),
    B("metcon", [Q("20", "GHD Sit-Ups", "sit-up"), Q("20 m", "Sandbag Carry (50–70 kg)", "sandbag-carry")], f="4 rounds"),
])
D[49] = ("mobility", None, mobility_day())
D[50] = ("push", None, [B("strength", [
    S("Pec Deck", "4 × 12", R90, "pec-deck"),
    S("Standing Single-Arm Lateral Raise", "3 × 8–10", R90, "lateral-raise"),
    S("Dumbbell Lateral Raise", "2 × 12", R90, "lateral-raise"),
    S("Dumbbell Shrugs", "4 × 12", R90, "shrug"),
    S("Dumbbell Coffin Press", "4 × 10–12", R90),
    S("Tricep Dip", "4 × 10–12", R60, "chest-dip"),
    S("Banded Tricep Pushdown", "4 × 20", R90, "band-pushdown"),
])])
D[51] = ("squat", None, [
    warm(), squat_mobility(), power_prep(),
    B("strength", [S("Speed Squats", "5 × 5", R2, "back-squat", pct=[50], lift="squat"), S("Barbell Split Squat", "3 × 8 each side", R23, "split-squat")]),
    B("metcon", [Q("40", "Cal Ski", "ski-erg"), Q("30 steps", "Walking Dumbbell Lunges (2 × 15/22.5 kg)", "walking-lunge"),
                 Q("20", "Wall Balls (6/9 kg)", "wall-ball"), Q("10", "Dual Dumbbell Push Press", "push-press")], f="3 sets", r=R60),
    B("accessories", [Q("20 s each side", "Couch Stretch", "hip-flexor-stretch"), Q("30 s each side", "Pigeon Pose")], f="3 rounds"),
])
D[52] = ("mobility", None, mobility_day())
D[53] = ("olympic", None, [
    warm("5–10 min"), clean_activation(), clean_primer(),
    B("lift", [S("Hang Clean + Front Squat", "6 sets of 1 + 1", R2, "hang-power-clean", pct=[70], lift="clean")]
      + pulls("Clean Pull", "clean", [(85, 3), (90, 3), (95, 3), (85, 3)]), t="Clean work"),
    B("wod", [Q("6–8", "Cal Row", "rowing-machine", g="Minute 1"), Q("8", "Burpees Over the Rower", "burpee", g="Minute 1"),
              Q("50", "Double Unders", "double-under", g="Minute 2"),
              Q("8", "Cal Bike", "exercise-bike", g="Minute 3"), Q("6", "Bar Muscle-Ups", g="Minute 3"),
              Q("6–8", "Cal Ski", "ski-erg", g="Minute 4"), Q("8", "Kipping Handstand Push-Ups", g="Minute 4")], f="EMOM 24 min (6 rounds)"),
])
D[54] = ("legs", None, [B("strength", [
    S("Heel-Elevated Back Squat", "4 × 12", R90, "back-squat"),
    S("Goblet Squat", "4 × 16", R90, "goblet-squat"),
    S("Narrow-Stance Leg Press", "4 × 8", R90, "leg-press"),
    S("Single-Leg Leg Extension", "4 × 10 each side", R90, "leg-extension"),
    S("Leg Extension", "4 × 10", R90, "leg-extension"),
    S("Dumbbell Spanish Squat", "4 × 12", R90),
])])
D[55] = ("wod", None, [
    B("strength", [S("Deadlift", "4 × 10–12", R90, "deadlift"), S("T-Bar Row", "4 × 15", R90), S("Smith Machine Row", "4 × 12", R90),
                   S("Close-Grip Lat Pulldown", "4 × 12", R90, "lat-pulldown")]),
    B("metcon", [Q("2", "Rope Climbs (15 ft)"), Q("15", "Single-Arm Dumbbell Thrusters", "dumbbell-thruster"), Q("10", "Toes-to-Bar", "toes-to-bar"),
                 Q("15", "Single-Arm Dumbbell Hang Clean & Jerks")], f="Every 3 min for 12 min"),
    B("finisher", [Q("10 each arm", "Bicep Curls", "dumbbell-curl"), Q("10", "Bent-Over Rows", "barbell-row"), Q("10", "One-and-a-Quarter Bench Press", "barbell-bench-press"),
                   Q("30 s", "Dead Hang")], t="Pump finisher", f="3 rounds", r=R2),
])
D[56] = ("mobility", None, mobility_day())
D[57] = ("push", None, [B("strength", [
    S("Incline Barbell Press", "4 × 10–12", R90, "incline-barbell-press"),
    S("Dumbbell Bench Press", "4 × 12", R90, "dumbbell-bench-press"),
    S("Cable Fly", "4 × 10–12", R90, "cable-crossover"),
    S("Skullcrusher", "4 × 8", R90, "skull-crusher"),
    S("Dumbbell Pullover", "4 × 12", R90),
])])
D[58] = ("squat", None, [
    warm(), squat_mobility(), power_prep(),
    B("strength", [S("Back Squat", "4 × 6–8", R23, "back-squat", pct=[75], lift="squat"), S("Bulgarian Split Squat", "3 × 8 each side", R23, "bulgarian-split-squat")]),
    B("metcon", [Q("500 m", "Ski Erg", "ski-erg"), Q("20", "Burpees to a Target", "burpee"), Q("500 m", "Run", "run"), Q("25 m", "Sled Push", "sled-push"),
                 Q("500 m", "Row", "rowing-machine"), Q("30", "Wall Balls", "wall-ball")], f="3 rounds for time"),
])
D[59] = ("mobility", None, mobility_day())
D[60] = ("olympic", None, [
    warm("5–10 min"), snatch_activation(), snatch_primer(),
    B("lift", [S("Snatch", "3 × 3", R2, "snatch", pct=[85, 90], lift="snatch"), S("Power Snatch", "3 × 2", R2, "snatch", pct=[80], lift="snatch"),
               S("Panda Pulls", "Build to 4 × 3", None, pct=[105], lift="snatch"),
               S("Snatch-Grip Upright Row", "3 × 8", R90, "upright-row", note="Light and fast")], t="Snatch work"),
    B("wod", [Q("40", "V-Ups", "v-up"), Q("8", "Deadlifts (70 kg women / 102 kg men)", "deadlift"), Q("800 m", "Run", "run"), Q("30", "V-Ups", "v-up"),
              Q("4", "Deadlifts", "deadlift"), Q("400 m", "Run", "run"), Q("20", "V-Ups", "v-up"), Q("2", "Deadlifts", "deadlift"), Q("200 m", "Run", "run")], f="For time"),
])
D[61] = ("legs", None, [B("strength", [
    S("Leg Extension", "3 × 8 each side", R60, "leg-extension"),
    S("Front Squat", "3 × 12", R90, "front-squat"),
    S("Narrow Leg Press", "3 × 16", R60, "leg-press"),
    S("Single-Leg Leg Extension", "3 × 8 each side", R60, "leg-extension"),
    S("Stiff-Leg Deadlift", "3 × 16", R90, "romanian-deadlift"),
])])
D[62] = ("wod", None, [
    B("strength", [S("Chest-Supported Single-Arm Row", "4 sets: 15, 10, 8, 8 reps", R90, note="Add weight each set"), S("Pull-Ups", "3 × 12", R90, "pull-up"),
                   S("T-Bar Row", "4 sets: 15, 12, 12, 15 reps", R90), S("Weighted Hyperextension", "4 × 12", R90, "back-extension")]),
    B("metcon", [Q("20", "Cal Echo Bike", "air-bike"), Q("8", "Bar Muscle-Ups")], f="5 rounds of a 4-min AMRAP", r="Rest 90 s between rounds"),
])
D[63] = ("mobility", None, mobility_day())
D[64] = ("push", None, [B("strength", [
    S("Incline Press", "4 × 12", R90, "incline-barbell-press"),
    S("Pec Deck", "4 × 12", R90, "pec-deck"),
    S("Dumbbell Seated Strict Press", "4 × 12", R90, "dumbbell-shoulder-press"),
    S("Cable Fly", "4 × 12", R90, "cable-crossover"),
    S("Dumbbell Coffin Press", "4 × 10–12", R90),
    S("Tricep Dip", "4 × 10–12", R60, "chest-dip"),
    S("Dumbbell Pullover", "3 × 16", R90),
])])
D[65] = ("squat", None, [
    B("test", [S("Back Squat", "A true 1-rep max", None, "back-squat", test="squat_retest")], note="Retest your max back squat"),
    B("metcon", [Q("12", "Cal Bike", "exercise-bike"), Q("12", "Devil Press", "devil-press"), Q("12", "Wall Balls", "wall-ball")], f="6 sets", r="Rest 3 min between sets"),
    B("accessories", [Q("60 s", "Cat-Cow Flow", "cat-cow"), Q("30 s each side", "Pigeon Pose")], t="Mobility", f="2 rounds"),
])
D[66] = ("olympic", None, [
    warm("5–10 min"), clean_activation("Mobility circuit"), clean_primer(),
    B("lift", [S("Hang Clean (2-second pause above the knee)", "4 × 2", None, "hang-power-clean", pct=[80], lift="clean"),
               S("Push Press + Push Jerk", "3 sets: 2 push press + 1 push jerk", None, "push-press", note="70% (RPE 7)"),
               S("Clean Pull (1-second pause below the knee)", "4 × 3", None, pct=[90], lift="clean")], t="Clean work"),
    B("wod", [Q("10", "Handstand Push-Ups"), Q("10", "Pull-Ups", "pull-up")], f="10 rounds for time"),
])

# Easier options for the advanced gymnastics (shown under the move; the session itself is unchanged) ----------------------------
EASY = [
    (r"ring muscle-up", "Easier: jumping muscle-ups from a box, or 1 pull-up + 1 ring dip for each rep"),
    (r"bar muscle-up", "Easier: chest-to-bar pull-ups, or pull-ups"),
    (r"handstand push-up", "Easier: pike push-ups with your feet on a box"),
    (r"handstand walk", "Easier: a wall walk for every 25 ft, or a 20 s wall-facing hold"),
    (r"wall-facing handstand hold", "Easier: a pike hold with your feet on a box"),
    (r"rope climb", "Easier: rope pulls from lying to standing"),
    (r"double under", "Easier: twice as many single unders"),
    (r"toes-to-bar", "Easier: hanging knee raises"),
    (r"chest-to-bar", "Easier: pull-ups, or banded pull-ups"),
    (r"ghd sit-up", "Easier: sit-ups on a mat"),
    (r"^burpee box jump-over", "Easier: a burpee, then step over the box"),
    (r"^box jump-over", "Easier: step over the box"),
    (r"^weighted pull-up", "Easier: pull-ups"),
]
EASY_METCON_PULLUPS = "Easier: banded pull-ups or ring rows"

KINDS = {"push", "squat", "mobility", "olympic", "legs", "wod"}
BLOCKS = {"warm", "mobility", "activation", "primer", "test", "backoff", "strength", "lift", "superset", "accessories", "metcon", "wod", "power", "core", "finisher"}
LIFTS = {"squat", "snatch", "clean"}

problems = []
days = []
assert sorted(D) == list(range(1, 67)), "66 days, 1 to 66"
for d in range(1, 67):
    kind, title, blocks = D[d]
    assert kind in KINDS, (d, kind)
    for b in blocks:
        assert b["c"] in BLOCKS, (d, b["c"])
        assert b["x"], (d, "empty block")
        in_metcon = b["c"] in ("metcon", "wod")
        for it in b["x"]:
            if it.get("id") and it["id"] not in LIB:
                problems.append(f"day {d}: {it['n']}: no exercise {it['id']}")
            if it.get("lift") and it["lift"] not in LIFTS:
                problems.append(f"day {d}: {it['n']}: lift {it['lift']}")
            if it.get("pct") and not it.get("lift"):
                problems.append(f"day {d}: {it['n']}: a % with no lift")
            low = it["n"].lower()
            for pat, text in EASY:
                if re.search(pat, low):
                    it["easy"] = text
                    break
            else:
                if in_metcon and re.fullmatch(r"(strict )?pull-ups", low):
                    it["easy"] = EASY_METCON_PULLUPS
    day = {"d": d, "k": kind, "b": blocks}
    if title: day["t"] = title
    days.append(day)

if problems:
    raise SystemExit("\n".join(problems))

# The outline everyone sees (day, kind, title, the first main moves and the figure of the first one).
WARMUP = {"warm", "mobility", "activation", "primer", "power"}
outline = []
for d in days:
    main = [it for b in d["b"] if d["k"] == "mobility" or b["c"] not in WARMUP for it in b["x"]] or [it for b in d["b"] for it in b["x"]]
    names = []
    for it in main:
        if it["n"] not in names:
            names.append(it["n"])
    o = {"d": d["d"], "k": d["k"], "sub": ", ".join(names[:2]), "lead": next((it["id"] for it in main if it.get("id")), None)}
    if d.get("t"): o["t"] = d["t"]
    outline.append(o)

data = {
    "habits": [
        {"code": "no_processed", "name": "No processed food"},
        {"code": "walk", "name": "Walk before work"},
        {"code": "cold_shower", "name": "Cold shower"},
    ],
    "lead": "snatch",
    "outline": outline,
    "days": days,
}

# 66 days of habits: one in each area. Codes are what the database keeps; names are shown in English or Telugu.
HABITS = [
    ("training", "strength", "30–60 min strength training", "30–60 నిమిషాలు స్ట్రెంత్ ట్రైనింగ్"),
    ("training", "cardio", "30–60 min cardio", "30–60 నిమిషాలు కార్డియో"),
    ("training", "walk30", "30 min walk", "30 నిమిషాల నడక"),
    ("training", "walk_work", "Walk before work", "పనికి ముందు నడక"),
    ("training", "steps10k", "10,000 steps", "10,000 అడుగులు"),
    ("training", "run20", "20 min run", "20 నిమిషాల పరుగు"),
    ("training", "mobility10", "10 min mobility", "10 నిమిషాల మొబిలిటీ"),
    ("training", "stretch", "Daily stretching", "రోజూ స్ట్రెచింగ్"),
    ("training", "workout", "Daily workout", "రోజూ వర్కౌట్"),
    ("training", "stairs", "Take the stairs", "లిఫ్ట్ కాదు, మెట్లు"),
    ("training", "bodyweight15", "15 min bodyweight workout", "15 నిమిషాల బాడీవెయిట్ వర్కౌట్"),
    ("training", "new_sport", "Try a new sport or class", "కొత్త ఆట లేదా క్లాస్ ప్రయత్నించడం"),
    ("health", "water2", "Drink 2 litres of water", "2 లీటర్ల నీళ్లు తాగడం"),
    ("health", "water3", "Drink 3 litres of water", "3 లీటర్ల నీళ్లు తాగడం"),
    ("health", "water_wake", "A glass of water when I wake up", "లేవగానే ఒక గ్లాసు నీళ్లు"),
    ("health", "protein_goal", "Hit my protein goal", "నా ప్రోటీన్ లక్ష్యం చేరుకోవడం"),
    ("health", "protein_meal", "Protein with every meal", "ప్రతి భోజనంలో ప్రోటీన్"),
    ("health", "veg_meal", "Fruit or veg with every meal", "ప్రతి భోజనంలో పండు లేదా కూరగాయ"),
    ("health", "five_a_day", "5 servings of fruit and veg", "రోజుకు 5 సార్లు పండ్లు, కూరగాయలు"),
    ("health", "no_processed", "No processed food", "ప్రాసెస్ చేసిన ఆహారం వద్దు"),
    ("health", "no_sugar", "No added sugar", "అదనపు చక్కెర వద్దు"),
    ("health", "no_fried", "No fried snacks", "నూనెలో వేయించిన స్నాక్స్ వద్దు"),
    ("health", "home_food", "Home-cooked meals", "ఇంట్లో వండిన భోజనం"),
    ("health", "calories", "Stay in my calorie target", "నా క్యాలరీ లక్ష్యంలో ఉండటం"),
    ("health", "log_food", "Log my meals in the app", "యాప్‌లో నా భోజనాలు నమోదు చేయడం"),
    ("health", "tea_cut", "No tea or coffee after 2 PM", "మధ్యాహ్నం 2 తర్వాత టీ, కాఫీ వద్దు"),
    ("health", "no_alcohol", "No alcohol", "మద్యం వద్దు"),
    ("health", "no_smoking", "No smoking", "పొగ తాగడం వద్దు"),
    ("health", "sleep8", "8 hours of sleep", "8 గంటల నిద్ర"),
    ("health", "bed_same", "Same bedtime every night", "రోజూ ఒకే సమయానికి నిద్ర"),
    ("health", "cold_shower", "Cold shower", "చల్లని నీటి స్నానం"),
    ("health", "supplements", "Take my supplements", "నా సప్లిమెంట్లు తీసుకోవడం"),
    ("mindset", "gratitude", "Write 3 things I'm grateful for", "కృతజ్ఞతతో ఉన్న 3 విషయాలు రాయడం"),
    ("mindset", "journal", "Journal what went well today", "ఈరోజు బాగా జరిగినది రాయడం"),
    ("mindset", "meditate10", "10 min meditation", "10 నిమిషాల ధ్యానం"),
    ("mindset", "breathwork", "Breathing exercises", "శ్వాస వ్యాయామాలు"),
    ("mindset", "read10", "Read 10 pages", "10 పేజీలు చదవడం"),
    ("mindset", "no_phone_bed", "No phone in the hour before bed", "నిద్రకు ముందు గంట ఫోన్ వద్దు"),
    ("mindset", "social_limit", "No social media after 9 PM", "రాత్రి 9 తర్వాత సోషల్ మీడియా వద్దు"),
    ("mindset", "sunlight", "Morning sunlight", "ఉదయపు ఎండ"),
    ("mindset", "outdoors", "Time outdoors", "బయట ప్రకృతిలో సమయం"),
    ("mindset", "prayer", "Daily prayer", "రోజూ ప్రార్థన"),
    ("mindset", "learn", "Learn something new", "కొత్తది ఏదైనా నేర్చుకోవడం"),
    ("mindset", "kindness", "One kind act", "ఒక మంచి పని"),
    ("mindset", "family", "Phone-free time with family", "ఫోన్ లేకుండా కుటుంబంతో సమయం"),
    ("mindset", "wake_early", "Wake up 30 min earlier", "30 నిమిషాలు ముందే లేవడం"),
    ("mindset", "make_bed", "Make my bed", "నా బెడ్ సర్దుకోవడం"),
    ("mindset", "quiet", "10 min of quiet time", "10 నిమిషాల నిశ్శబ్దం"),
]
codes = [h[1] for h in HABITS]
assert len(codes) == len(set(codes)), "habit codes are unique"
assert all(re.fullmatch(r"[a-z0-9_]{2,30}", c) for c in codes)
HABITS_OUT.write_text(json.dumps([{"code": c, "area": a, "en": en, "te": te} for a, c, en, te in HABITS], ensure_ascii=False, indent=1) + "\n")

body = json.dumps(data, ensure_ascii=False, separators=(",", ":"))
assert "$plan$" not in body
catalog = json.dumps({c: a for a, c, _, _ in HABITS}, separators=(",", ":"))
OUT.write_text(f"""-- Part 62: the 66 Days Challenge's content (written by scripts/make-challenge-66.py; change it there and run it again).
-- * The habits a member can choose, by area (training, health, mindset): no sun salutations, and breathing exercises
--   without pranayama (owner, 13 Dec 2026).
-- * The 66-day hybrid plan, day by day, as in part 61: sent only to members with App Premium (public.challenge_program).

create or replace function app.habit_catalog()
returns jsonb language sql immutable as $cat$ select '{catalog}'::jsonb $cat$;

insert into public.challenge_programs (code, name, total, sort, data)
values ('hybrid66', '66-Day Hybrid Challenge', 66, 1, $plan${body}$plan$::jsonb)
on conflict (code) do update set name = excluded.name, total = excluded.total, sort = excluded.sort, data = excluded.data, updated_at = now();
""")
n_items = sum(len(b["x"]) for d in days for b in d["b"])
n_linked = sum(1 for d in days for b in d["b"] for it in b["x"] if it.get("id"))
n_easy = sum(1 for d in days for b in d["b"] for it in b["x"] if it.get("easy"))
print(f"{OUT.relative_to(ROOT)}: 66 days, {n_items} moves ({n_linked} linked to the library, {n_easy} with an easier option), {OUT.stat().st_size // 1024} KB")
print(f"{HABITS_OUT.relative_to(ROOT)}: {len(HABITS)} habits ({sum(1 for h in HABITS if h[0] == 'training')} training, {sum(1 for h in HABITS if h[0] == 'health')} health, {sum(1 for h in HABITS if h[0] == 'mindset')} mindset)")
