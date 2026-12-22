"""Writes src/data/exercises.json: the app's exercise library (original text; the figures are drawn by src/lib/moves).

Each exercise: id, name, type, part (the app's body part), primary/secondary muscles, equipment it needs (none = no
equipment), level, the animation (pattern + options), how to do it (steps), cues, common mistakes, a default dose, and
other names the gym uses for it (so a coach's plan can show the same how-to).

Usage: python3 scripts/make-exercises.py
"""
import json
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "src" / "data" / "exercises.json"
LIB: list[dict] = []


def E(id, name, type, part, primary, secondary, equip, level, anim, steps, cues, mistakes, dose=None, alias=()):
    m, *o = anim if isinstance(anim, tuple) else (anim,)
    LIB.append({
        "id": id, "name": name, "type": type, "part": part, "primary": primary, "secondary": secondary,
        "equip": equip, "level": level, "anim": {"m": m, "o": o[0] if o else {}},
        "steps": steps, "cues": cues, "mistakes": mistakes,
        "dose": dose or {}, "alias": list(alias),
    })


B, I, A = "beginner", "intermediate", "advanced"
SECS = lambda s: {"secs": s}

# ---------------------------------------------------------------------------------------------------------------------- Chest
E("push-up", "Push-up", "bodyweight", "Chest", ["chest"], ["triceps", "shoulders", "abs"], [], B, ("pushup",),
  ["Hands on the floor a little wider than your shoulders, legs straight behind you on your toes.",
   "Brace your stomach and squeeze your glutes so your body is one straight line from head to heels.",
   "Bend your elbows to lower your chest to just above the floor, elbows about 45° from your body.",
   "Press the floor away to straighten your arms."],
  ["Breathe in on the way down, out as you push.", "Keep your neck long: look at the floor just ahead of your hands."],
  ["Hips sagging or piking up.", "Elbows flared straight out to the sides."], alias=["Push Ups", "Pushups"])
E("knee-push-up", "Knee push-up", "bodyweight", "Chest", ["chest"], ["triceps", "shoulders"], [], B, ("pushup", {"kind": "knee"}),
  ["Kneel, then walk your hands forward until your body is a straight line from knees to head.",
   "Lower your chest towards the floor, elbows about 45° from your body.", "Press back up to straight arms."],
  ["Keep the line from knees to shoulders straight.", "Move up to full push-ups once 15 good reps feel easy."],
  ["Bending at the hips instead of the elbows.", "Only going halfway down."])
E("incline-push-up", "Incline push-up", "bodyweight", "Chest", ["chest"], ["triceps", "shoulders"], ["bench"], B, ("pushup", {"kind": "incline"}),
  ["Hands on the edge of a bench, sturdy chair or table, a little wider than your shoulders.", "Step your feet back until your body is straight.",
   "Lower your chest to the edge, then press back up."],
  ["The higher the surface, the easier it is.", "Squeeze your glutes to keep your hips in line."], ["Letting the hips sag.", "Rushing the way down."])
E("decline-push-up", "Decline push-up", "bodyweight", "Chest", ["chest", "shoulders"], ["triceps"], ["bench"], I, ("pushup", {"kind": "decline"}),
  ["Feet on a bench or step behind you, hands on the floor under your shoulders.", "Keep your body straight from heels to head.",
   "Lower your chest to the floor and press back up."], ["Works the upper chest and shoulders more.", "Keep your stomach tight the whole time."],
  ["Hips dropping towards the floor.", "Head poking forward."])
E("diamond-push-up", "Diamond push-up", "bodyweight", "Triceps", ["triceps"], ["chest", "shoulders"], [], I, ("pushup", {"kind": "diamond"}),
  ["Hands close together under your chest, thumbs and index fingers touching in a diamond.", "Legs straight, body in one line.",
   "Lower your chest to your hands, keeping your elbows close to your ribs.", "Press back up."],
  ["Elbows brush your sides on the way down.", "Start on your knees if you can't do 8 good reps."], ["Elbows flaring out.", "Short reps that stop halfway."])
E("barbell-bench-press", "Barbell bench press", "strength", "Chest", ["chest"], ["triceps", "shoulders"], ["barbell", "bench"], I, ("benchPress", {"load": "bb"}),
  ["Lie on the bench with your eyes under the bar and your feet flat on the floor.", "Grip the bar a little wider than shoulder width and squeeze your shoulder blades together.",
   "Unrack the bar over your shoulders, then lower it to the middle of your chest.", "Press it back up over your shoulders until your arms are straight."],
  ["Wrists straight, stacked over your elbows.", "Breathe in at the top, hold it as you lower, breathe out as you press.", "Use a spotter or safety arms for heavy sets."],
  ["Bouncing the bar off the chest.", "Lifting the hips off the bench.", "Elbows flared at 90°."], alias=["Barbell Bench Press (Flat)", "Bench Press", "Flat Bench Press"])
E("incline-barbell-press", "Incline barbell press", "strength", "Chest", ["chest", "shoulders"], ["triceps"], ["barbell", "bench"], I, ("benchPress", {"load": "bb", "incline": 30}),
  ["Set the bench to about 30°. Lie back with your feet flat.", "Grip a little wider than your shoulders, shoulder blades pulled back.",
   "Lower the bar to your upper chest, just under the collarbones.", "Press it straight back up."],
  ["A low incline (30°) keeps the chest working, not just the shoulders.", "Keep your back in contact with the bench."],
  ["Setting the bench too steep.", "Lowering the bar to the neck."], alias=["Barbell Bench Press (Incline)", "Incline Bench Press"])
E("decline-barbell-press", "Decline barbell press", "strength", "Chest", ["chest"], ["triceps"], ["barbell", "bench"], I, ("benchPress", {"load": "bb", "incline": -15}),
  ["Hook your legs into the decline bench and lie back.", "Grip a little wider than your shoulders.", "Lower the bar to your lower chest, then press it up."],
  ["Works the lower part of the chest.", "Have a spotter hand you the bar."], ["Letting the bar drift towards the face.", "Bouncing off the chest."],
  alias=["Barbell Bench Press (Decline)"])
E("dumbbell-bench-press", "Dumbbell bench press", "strength", "Chest", ["chest"], ["triceps", "shoulders"], ["dumbbell", "bench"], B, ("benchPress", {"load": "db"}),
  ["Sit on the bench with a dumbbell on each thigh, then lie back and bring them to your chest.", "Press the dumbbells up over your chest, palms facing your feet.",
   "Lower them slowly until your elbows are just below the bench.", "Press back up and let them come close together at the top."],
  ["Each side works on its own, which evens out a weaker side.", "Keep your shoulder blades squeezed together."],
  ["Dropping the dumbbells too low and straining the shoulders.", "Clanking them together at the top."], alias=["Dumbbell Bench Press (Flat)", "DB Bench Press"])
E("incline-dumbbell-press", "Incline dumbbell press", "strength", "Chest", ["chest", "shoulders"], ["triceps"], ["dumbbell", "bench"], B, ("benchPress", {"load": "db", "incline": 30}),
  ["Set the bench to about 30° and lie back with a dumbbell in each hand at chest level.", "Press them up over your upper chest.", "Lower them slowly to the sides of your chest."],
  ["Lead with the elbows slightly in, about 45°.", "Control the way down for 2 to 3 seconds."], ["Bench set too steep.", "Arching the lower back off the bench."],
  alias=["Dumbbell Bench Press (Incline)", "Incline DB Press"])
E("dumbbell-fly", "Dumbbell fly", "strength", "Chest", ["chest"], ["shoulders"], ["dumbbell", "bench"], I, ("fly", {"kind": "db"}),
  ["Lie on a flat bench, dumbbells held above your chest, palms facing each other, elbows slightly bent.", "Open your arms out to the sides in a wide arc until you feel a stretch across your chest.",
   "Hug the dumbbells back together over your chest along the same arc."],
  ["Keep the same small bend in your elbows the whole time.", "Go lighter than you would for a press."], ["Turning it into a press by bending the elbows more.", "Lowering too far and straining the shoulders."],
  alias=["Dumbbell Fly (Flat)", "Dumbbell Fly (Incline)", "DB Fly"])
E("cable-crossover", "Cable crossover", "strength", "Chest", ["chest"], ["shoulders"], ["cable"], I, ("fly", {"kind": "cable"}),
  ["Set both pulleys high and hold a handle in each hand. Step forward, one foot in front of the other.", "With a slight bend in your elbows, bring your hands down and together in front of your hips.",
   "Squeeze your chest, then let your arms open back out slowly."],
  ["Lean your chest slightly forward.", "Think of hugging a big tree."], ["Using too much weight and bending the elbows.", "Letting the cables yank your arms back."],
  alias=["Cable Crossover", "Cable Fly"])
E("pec-deck", "Pec deck", "machine", "Chest", ["chest"], ["shoulders"], ["machine"], B, ("machine", {"kind": "pecdeck"}),
  ["Sit with your back flat on the pad and the handles at chest height.", "Bring the handles together in front of your chest.", "Pause and squeeze, then open slowly."],
  ["Set the seat so your hands are level with your chest.", "Keep your shoulders down and back."], ["Shrugging the shoulders up.", "Letting the weights slam."],
  alias=["Pec Deck", "Pec Fly Machine"])
E("chest-press-machine", "Chest press machine", "machine", "Chest", ["chest"], ["triceps", "shoulders"], ["machine"], B, ("benchPress", {"machine": True}),
  ["Sit with your back flat on the pad and the handles level with your mid chest.", "Press the handles forward until your arms are straight.", "Bring them back slowly until you feel a stretch."],
  ["A good first chest exercise: the machine guides the path.", "Breathe out as you press."], ["Seat too low or too high.", "Locking the elbows hard."],
  alias=["Chest Press Machine", "Machine Chest Press"])
E("chest-dip", "Chest dip", "bodyweight", "Chest", ["chest", "triceps"], ["shoulders"], ["dip_bars"], I, ("dip",),
  ["Hold the parallel bars and lift yourself up on straight arms.", "Lean your chest forward slightly and bend your elbows to lower yourself.",
   "Stop when your shoulders are just below your elbows, then press back up."],
  ["Leaning forward works the chest more; upright works the triceps more.", "Use an assisted dip machine or a band if you can't do 5."],
  ["Dropping too low and straining the shoulders.", "Swinging the legs."], alias=["Chest Dips", "Dips"])

# ----------------------------------------------------------------------------------------------------------------------- Back
E("pull-up", "Pull-up", "bodyweight", "Back", ["lats"], ["biceps", "back", "forearms"], ["pullup_bar"], I, ("pullUp",),
  ["Hang from the bar with your hands a little wider than your shoulders, palms facing away.", "Pull your shoulder blades down, then pull your chest up towards the bar.",
   "Get your chin over the bar, then lower yourself all the way down with control."],
  ["Think of pulling your elbows down into your back pockets.", "Use a band or the assisted machine to build up to them."],
  ["Kicking and swinging to get up.", "Half reps that never straighten the arms."], alias=["Pull-up", "Pull Ups", "Wide Grip Pull-up"])
E("chin-up", "Chin-up", "bodyweight", "Back", ["lats", "biceps"], ["back", "forearms"], ["pullup_bar"], I, ("pullUp",),
  ["Hang from the bar with your hands shoulder-width apart, palms facing you.", "Pull your chest up until your chin is over the bar.", "Lower yourself slowly to straight arms."],
  ["Usually easier than a pull-up because the biceps help more.", "Keep your legs still and your stomach tight."], ["Craning the neck to get the chin over.", "Dropping fast on the way down."],
  alias=["Chin-up", "Chin Ups"])
E("assisted-pull-up", "Assisted pull-up", "machine", "Back", ["lats"], ["biceps", "back"], ["machine"], B, ("pullUp",),
  ["Kneel or stand on the assist platform and grip the handles.", "Pull your chest up towards the handles.", "Lower yourself slowly. Use less help as you get stronger."],
  ["More counterweight makes it easier.", "Pull with your back, not just your arms."], ["Bouncing off the platform.", "Shrugging the shoulders to the ears."],
  alias=["Assisted Pull-up"])
E("lat-pulldown", "Lat pulldown", "machine", "Back", ["lats"], ["biceps", "back"], ["cable"], B, ("pullUp", {"kind": "pulldown"}),
  ["Sit with your thighs under the pad and grip the bar a little wider than your shoulders.", "Lean back slightly and pull the bar down to your upper chest.", "Let the bar go back up slowly until your arms are straight."],
  ["Lead with your elbows, driving them down to your sides.", "Keep your chest up."], ["Pulling the bar behind the neck.", "Leaning far back and rowing it down."],
  alias=["Lat Pull Down (Wide Grip)", "Lat Pull Down (Close Grip)", "Lat Pulldown"])
E("seated-cable-row", "Seated cable row", "strength", "Back", ["back", "lats"], ["biceps", "forearms"], ["cable"], B, ("row", {"kind": "cable"}),
  ["Sit with your feet on the platform and knees slightly bent, holding the handle with straight arms.", "Sit tall, then pull the handle to your stomach, squeezing your shoulder blades together.",
   "Let your arms go forward slowly until they are straight again."],
  ["Chest up, shoulders down.", "Don't rock back and forth: only the arms move."], ["Rounding the back as the arms go forward.", "Swinging the body to move the weight."],
  alias=["Seated Cable Row", "Cable Row"])
E("barbell-row", "Bent-over barbell row", "strength", "Back", ["back", "lats"], ["biceps", "lowerback", "hamstrings"], ["barbell"], I, ("row", {"load": "bb"}),
  ["Stand with the bar, knees soft, and hinge at the hips until your chest is leaning well forward.", "Let the bar hang at arm's length with your back flat.",
   "Pull the bar to your lower ribs, squeezing your shoulder blades together.", "Lower it slowly to straight arms."],
  ["Keep your back flat and your neck in line.", "The bar stays close to your legs."], ["Standing up as you pull.", "Rounding the lower back."],
  alias=["Bent Over Barbell Row", "Barbell Row", "T-Bar Row"])
E("dumbbell-row", "Bent-over dumbbell row", "strength", "Back", ["back", "lats"], ["biceps"], ["dumbbell"], B, ("row", {"load": "db"}),
  ["Hold a dumbbell in each hand and hinge forward at the hips, knees soft, back flat.", "Pull both dumbbells up to your waist.", "Lower them slowly."],
  ["Lead with the elbows.", "Squeeze your shoulder blades together at the top."], ["Rounding the back.", "Jerking the weights up."], alias=["Bent Over Dumbbell Row"])
E("one-arm-dumbbell-row", "One-arm dumbbell row", "strength", "Back", ["lats", "back"], ["biceps"], ["dumbbell", "bench"], B, ("row", {"kind": "onearm"}),
  ["Put one knee and the same hand on a bench, back flat like a table.", "Hold a dumbbell in the other hand with your arm straight down.",
   "Pull the dumbbell up to your hip, elbow close to your body.", "Lower it slowly. Do all reps, then switch sides."],
  ["Imagine starting a lawnmower slowly.", "Keep your shoulders level."], ["Twisting the body to lift.", "Pulling to the chest instead of the hip."],
  alias=["Single Arm Dumbbell Row", "One Arm DB Row"])
E("inverted-row", "Inverted row", "bodyweight", "Back", ["back", "lats"], ["biceps", "abs"], ["pullup_bar"], B, ("row", {"kind": "inverted"}),
  ["Lie under a low bar (a Smith machine bar or a sturdy table edge), hold it with straight arms.", "Make your body straight from heels to head.",
   "Pull your chest up to the bar, then lower yourself slowly."],
  ["Bend your knees to make it easier.", "Squeeze your glutes so your hips don't sag."], ["Hips dropping.", "Pulling with the neck."],
  alias=["TRX Row", "Body Row", "Machine Row"])
E("band-row", "Resistance band row", "strength", "Back", ["back", "lats"], ["biceps"], ["band"], B, ("row", {"kind": "band"}),
  ["Sit with legs straight and loop the band around your feet (or a sturdy post).", "Hold the ends with straight arms and sit tall.", "Pull the band to your stomach, squeezing your shoulder blades, then return slowly."],
  ["Great at home or when travelling.", "Choke up on the band to make it harder."], ["Leaning back to pull.", "Letting the band snap back."])
E("deadlift", "Deadlift", "strength", "Back", ["lowerback", "glutes", "hamstrings"], ["quads", "back", "forearms", "traps"], ["barbell"], I, ("hinge", {"kind": "deadlift"}),
  ["Stand with the bar over the middle of your feet, feet hip-width apart.", "Hinge down and grip the bar just outside your legs. Shins touch the bar, back flat, chest up.",
   "Push the floor away and stand up, keeping the bar close to your legs.", "Lower it by pushing your hips back first, then bending your knees."],
  ["Take a big breath and brace before each rep.", "The bar should travel in a straight line up and down."],
  ["Rounding the back.", "Jerking the bar off the floor.", "Leaning back at the top."], alias=["Deadlift", "Conventional Deadlift", "Rack Pull"])
E("straight-arm-pulldown", "Straight-arm pulldown", "strength", "Back", ["lats"], ["abs", "triceps"], ["cable"], I, ("pullUp", {"kind": "straightarm"}),
  ["Stand facing a high cable, hold the bar with straight arms at eye level.", "Hinge forward slightly and keep your arms straight.", "Sweep the bar down to your thighs, then let it rise slowly."],
  ["Arms stay straight like levers.", "Feel it along the sides of your back."], ["Bending the elbows into a pushdown.", "Using the body to swing."], alias=["Straight Arm Pulldown"])
E("face-pull", "Face pull", "strength", "Shoulder", ["shoulders", "back"], ["traps"], ["cable"], B, ("facePull",),
  ["Set a rope on a cable at face height. Hold it with your thumbs towards you.", "Step back so your arms are straight.",
   "Pull the rope towards your face, hands going past your ears, elbows high.", "Return slowly."],
  ["Great for posture and healthy shoulders.", "Finish like a double biceps pose."], ["Pulling the rope to the chest.", "Using too much weight and leaning back."],
  alias=["Face Pull"])
E("band-pull-apart", "Band pull-apart", "strength", "Shoulder", ["shoulders", "back"], ["traps"], ["band"], B, ("fly", {"kind": "pullapart"}),
  ["Hold a band in front of your chest with straight arms, hands shoulder-width apart.", "Pull the band apart until it touches your chest, squeezing your shoulder blades.", "Return slowly."],
  ["Do a set every day for posture.", "Keep your arms at shoulder height."], ["Shrugging up.", "Bending the elbows."])
E("back-extension", "Back extension", "strength", "Lower Back", ["lowerback"], ["glutes", "hamstrings"], ["bench"], B, ("core", {"kind": "backext"}),
  ["Set the hyperextension bench so the pad is just below your hips. Hook your heels in.", "Cross your arms on your chest and lower your upper body towards the floor.",
   "Raise your body until it is in line with your legs. Don't go past straight."],
  ["Squeeze your glutes at the top.", "Hold a plate on your chest to make it harder."], ["Swinging up fast.", "Arching far past straight."],
  alias=["Back Extension", "Hyperextension"])
E("superman", "Superman", "bodyweight", "Lower Back", ["lowerback"], ["glutes", "shoulders"], [], B, ("core", {"kind": "superman"}),
  ["Lie on your stomach, arms straight in front of you.", "Lift your arms, chest and legs a few centimetres off the floor at the same time.", "Hold for 2 seconds, then lower."],
  ["Look at the floor to keep your neck long.", "Squeeze your glutes."], ["Jerking up high.", "Holding the breath."])
E("good-morning", "Good morning", "strength", "Hamstrings", ["hamstrings", "lowerback"], ["glutes"], ["barbell"], I, ("hinge", {"kind": "goodmorning"}),
  ["Rest a light barbell on your upper back, feet hip-width apart, knees soft.", "Push your hips back and lean forward with a flat back until you feel your hamstrings stretch.",
   "Squeeze your glutes and stand back up."], ["Start light: this is about the stretch, not the weight.", "Keep your back flat the whole time."],
  ["Rounding the back.", "Bending the knees into a squat."], alias=["Good Morning"])

# ------------------------------------------------------------------------------------------------------------------ Shoulders
E("overhead-press", "Barbell overhead press", "strength", "Shoulder", ["shoulders"], ["triceps", "traps", "abs"], ["barbell"], I, ("press", {"load": "bb"}),
  ["Hold the bar at the front of your shoulders, hands just outside shoulder width, elbows slightly in front of the bar.", "Squeeze your glutes and brace your stomach.",
   "Press the bar straight up, moving your head back slightly so it passes your face, then push your head through at the top.", "Lower it to your shoulders with control."],
  ["The bar ends over the middle of your feet.", "Breathe out as you press."], ["Leaning back and turning it into an incline press.", "Pressing the bar forward away from you."],
  alias=["Barbell Overhead Press", "Military Press", "OHP"])
E("dumbbell-shoulder-press", "Dumbbell shoulder press", "strength", "Shoulder", ["shoulders"], ["triceps"], ["dumbbell"], B, ("press", {"load": "db", "seated": True}),
  ["Sit tall (or stand) with a dumbbell at each shoulder, palms facing forward.", "Press both dumbbells up until your arms are straight overhead.", "Lower them slowly back to your shoulders."],
  ["Keep your ribs down: don't arch your back.", "The dumbbells come close at the top without touching."], ["Lowering only halfway.", "Arching the lower back."],
  alias=["Dumbbell Shoulder Press", "DB Shoulder Press", "Arnold Press"])
E("machine-shoulder-press", "Machine shoulder press", "machine", "Shoulder", ["shoulders"], ["triceps"], ["machine"], B, ("press", {"load": "db", "seated": True}),
  ["Sit with the handles at shoulder height and your back on the pad.", "Press the handles up until your arms are straight.", "Lower them slowly to shoulder height."],
  ["Set the seat so the handles start level with your shoulders.", "Breathe out as you press."], ["Shrugging up.", "Bouncing at the bottom."], alias=["Machine Shoulder Press"])
E("pike-push-up", "Pike push-up", "bodyweight", "Shoulder", ["shoulders"], ["triceps", "chest"], [], I, ("pushup", {"kind": "pike"}),
  ["Start in a push-up, then walk your feet in and lift your hips high into an upside-down V.", "Bend your elbows to lower the top of your head towards the floor between your hands.",
   "Press back up to straight arms."], ["The no-equipment shoulder press.", "Put your feet on a step to make it harder."], ["Letting the hips drop.", "Elbows flaring straight out."])
E("lateral-raise", "Dumbbell lateral raise", "strength", "Shoulder", ["shoulders"], ["traps"], ["dumbbell"], B, ("raise", {"kind": "lateral"}),
  ["Stand tall with a light dumbbell in each hand at your sides.", "With a small bend in your elbows, raise your arms out to the sides to shoulder height.", "Lower them slowly."],
  ["Lead with your elbows; little fingers slightly up.", "Light weight, slow reps."], ["Swinging the weights up.", "Shrugging the shoulders towards the ears."],
  alias=["Dumbbell Lateral Raise", "Side Raise"])
E("cable-lateral-raise", "Cable lateral raise", "strength", "Shoulder", ["shoulders"], [], ["cable"], I, ("raise", {"kind": "cable"}),
  ["Stand side-on to a low pulley and hold the handle with the far hand.", "Raise your arm out to the side to shoulder height.", "Lower it slowly. Switch sides."],
  ["The cable keeps tension all the way.", "Keep your body still."], ["Leaning away to swing it up.", "Going above shoulder height."], alias=["Cable Lateral Raise"])
E("band-lateral-raise", "Band lateral raise", "strength", "Shoulder", ["shoulders"], [], ["band"], B, ("raise", {"kind": "lateral", "load": "band"}),
  ["Stand on the middle of a band, holding one end in each hand.", "Raise your arms out to the sides to shoulder height.", "Lower them slowly."],
  ["Stand with feet wider to make it harder.", "Keep a slight bend in the elbows."], ["Shrugging.", "Swinging."])
E("front-raise", "Dumbbell front raise", "strength", "Shoulder", ["shoulders"], ["chest"], ["dumbbell"], B, ("raise", {"kind": "front"}),
  ["Stand with dumbbells in front of your thighs.", "Raise them straight in front of you to shoulder height, arms nearly straight.", "Lower slowly."],
  ["Keep your body still.", "A plate held with both hands works too."], ["Leaning back to lift.", "Going too heavy."], alias=["Dumbbell Front Raise", "Front Raise"])
E("rear-delt-fly", "Rear delt fly", "strength", "Shoulder", ["shoulders", "back"], ["traps"], ["dumbbell"], B, ("fly", {"kind": "reverse"}),
  ["Hinge forward at the hips with light dumbbells hanging under your chest.", "With a small bend in your elbows, raise the dumbbells out to the sides.", "Squeeze your shoulder blades, then lower slowly."],
  ["Think of spreading your arms like wings.", "Very light weight works best."], ["Using momentum.", "Standing up as you lift."],
  alias=["Rear Delt Fly", "Reverse Pec Deck", "Reverse Fly"])
E("upright-row", "Upright row", "strength", "Shoulder", ["shoulders", "traps"], ["biceps"], ["barbell"], I, ("raise", {"kind": "upright"}),
  ["Hold a barbell or dumbbells in front of your thighs, hands shoulder-width apart.", "Pull the weight up close to your body until your elbows reach shoulder height.", "Lower slowly."],
  ["Elbows lead and stay higher than your hands.", "Stop at shoulder height to keep the shoulders happy."], ["Pulling up to the chin with a narrow grip.", "Jerking the weight."],
  alias=["Upright Row"])
E("shrug", "Shrug", "strength", "Traps", ["traps"], ["forearms"], ["dumbbell"], B, ("raise", {"kind": "shrug"}),
  ["Stand tall with heavy dumbbells (or a barbell) at your sides.", "Lift your shoulders straight up towards your ears.", "Hold for a second, then lower all the way."],
  ["Straight up and down, no rolling.", "Keep your arms straight."], ["Rolling the shoulders.", "Bending the elbows."], alias=["Barbell Shrug", "Dumbbell Shrug"])

# ----------------------------------------------------------------------------------------------------------------------- Arms
E("dumbbell-curl", "Dumbbell biceps curl", "strength", "Biceps", ["biceps"], ["forearms"], ["dumbbell"], B, ("curl", {"load": "db"}),
  ["Stand with a dumbbell in each hand, arms straight, palms forward.", "Keep your elbows by your sides and curl the dumbbells up to your shoulders.", "Lower them slowly to straight arms."],
  ["Elbows stay still: only the forearms move.", "Squeeze at the top."], ["Swinging the body.", "Elbows drifting forward."],
  alias=["Dumbbell Biceps Curl", "DB Curl", "Incline Dumbbell Curl"])
E("hammer-curl", "Hammer curl", "strength", "Biceps", ["biceps", "forearms"], [], ["dumbbell"], B, ("curl", {"load": "db", "alternate": True}),
  ["Hold dumbbells at your sides, palms facing your body.", "Curl one or both up, keeping your palms facing in.", "Lower slowly."],
  ["Builds the forearm and the outer biceps.", "Keep your wrists straight."], ["Swinging.", "Elbows moving forward."], alias=["Dumbbell Hammer Curl", "Hammer Curl"])
E("barbell-curl", "Barbell curl", "strength", "Biceps", ["biceps"], ["forearms"], ["barbell"], B, ("curl", {"load": "bb"}),
  ["Hold the bar with palms up, hands shoulder-width apart, arms straight.", "Curl the bar up to your chest, elbows at your sides.", "Lower it slowly."],
  ["An EZ bar is kinder to the wrists.", "Stand tall: no leaning back."], ["Rocking the hips.", "Cutting the way down short."],
  alias=["Barbell Biceps Curl", "EZ Bar Curl", "Barbell Curl"])
E("preacher-curl", "Preacher curl", "strength", "Biceps", ["biceps"], [], ["ez_bar", "bench"], I, ("curl", {"kind": "preacher", "load": "ez"}),
  ["Sit at the preacher bench with your upper arms flat on the pad.", "Hold the bar with palms up and curl it towards your shoulders.", "Lower until your arms are almost straight."],
  ["The pad stops you cheating.", "Don't lock out hard at the bottom."], ["Lifting the elbows off the pad.", "Dropping the bar fast."], alias=["Preacher Curl"])
E("concentration-curl", "Concentration curl", "strength", "Biceps", ["biceps"], [], ["dumbbell", "bench"], B, ("curl", {"kind": "concentration"}),
  ["Sit on a bench, lean forward and rest the back of your upper arm on the inside of your thigh.", "Curl the dumbbell up towards your shoulder.", "Lower slowly. Switch arms."],
  ["Slow and strict.", "Squeeze hard at the top."], ["Moving the upper arm.", "Swinging."], alias=["Concentration Curl"])
E("cable-curl", "Cable curl", "strength", "Biceps", ["biceps"], ["forearms"], ["cable"], B, ("curl", {"load": "cable"}),
  ["Stand facing a low cable with a bar attached, palms up.", "Curl the bar up to your chest.", "Lower slowly against the cable."],
  ["Constant tension all the way.", "Elbows pinned to your sides."], ["Leaning back.", "Letting the weight drag the arms down."], alias=["Cable Biceps Curl"])
E("band-curl", "Band curl", "strength", "Biceps", ["biceps"], ["forearms"], ["band"], B, ("curl", {"load": "band"}),
  ["Stand on the middle of a band, ends in your hands, palms up.", "Curl your hands to your shoulders.", "Lower slowly."],
  ["A wider stance makes it harder.", "Keep your elbows still."], ["Letting the band snap down.", "Swinging."])
E("triceps-pushdown", "Triceps pushdown", "strength", "Triceps", ["triceps"], [], ["cable"], B, ("triceps", {"kind": "pushdown"}),
  ["Stand facing a high cable with a rope or bar, elbows by your sides.", "Push the handle down until your arms are straight.", "Let it come back up to chest height slowly."],
  ["Only your forearms move.", "With a rope, spread the ends apart at the bottom."], ["Elbows flaring or moving forward.", "Leaning over the weight."],
  alias=["Triceps Pushdown (Rope)", "Triceps Pushdown (Bar)", "Tricep Pushdown"])
E("band-pushdown", "Band triceps pushdown", "strength", "Triceps", ["triceps"], [], ["band"], B, ("triceps", {"kind": "band"}),
  ["Hook a band over a door top or a high bar.", "Hold the ends at chest height, elbows at your sides.", "Push down to straight arms, then return slowly."],
  ["Keep your elbows pinned.", "Step back to make it harder."], ["Elbows moving.", "Rushing."])
E("overhead-triceps-extension", "Overhead triceps extension", "strength", "Triceps", ["triceps"], [], ["dumbbell"], B, ("triceps", {"kind": "overhead"}),
  ["Hold one dumbbell with both hands over your head, arms straight.", "Bend your elbows to lower the dumbbell behind your head.", "Straighten your arms to lift it back up."],
  ["Elbows point forward and stay close to your head.", "Keep your ribs down."], ["Elbows flaring out wide.", "Arching the back."],
  alias=["Overhead Dumbbell Triceps Extension", "Cable Overhead Triceps Extension"])
E("skull-crusher", "Skull crusher", "strength", "Triceps", ["triceps"], [], ["ez_bar", "bench"], I, ("triceps", {"kind": "skull"}),
  ["Lie on a bench holding an EZ bar over your chest with straight arms.", "Bend only your elbows to lower the bar towards your forehead.", "Straighten your arms to press it back up."],
  ["Upper arms stay still, slightly angled back.", "Go slow near your head."], ["Turning it into a press.", "Elbows flaring."], alias=["Skull Crusher", "Lying Triceps Extension"])
E("close-grip-bench-press", "Close-grip bench press", "strength", "Triceps", ["triceps", "chest"], ["shoulders"], ["barbell", "bench"], I, ("benchPress", {"load": "bb", "close": True}),
  ["Lie on the bench and hold the bar with hands shoulder-width apart.", "Lower it to your lower chest with your elbows close to your body.", "Press back up."],
  ["Hands not too close: shoulder width protects the wrists.", "Elbows brush your sides."], ["Grip too narrow.", "Flaring the elbows."], alias=["Close Grip Bench Press"])
E("bench-dip", "Bench dip", "bodyweight", "Triceps", ["triceps"], ["chest", "shoulders"], ["bench"], B, ("dip", {"kind": "bench"}),
  ["Sit on the edge of a bench or sturdy chair, hands next to your hips.", "Slide off the edge and walk your feet forward.", "Bend your elbows to lower your hips, then press back up."],
  ["Bend your knees to make it easier.", "Keep your back close to the bench."], ["Going too deep and straining the shoulders.", "Shrugging."], alias=["Bench Dips"])
E("triceps-kickback", "Triceps kickback", "strength", "Triceps", ["triceps"], [], ["dumbbell"], B, ("triceps", {"kind": "kickback"}),
  ["Hinge forward with a dumbbell in each hand, upper arms by your sides parallel to the floor.", "Straighten your arms back behind you.", "Bend them back slowly."],
  ["Upper arms stay still.", "Squeeze at the top for a second."], ["Swinging the weight.", "Dropping the elbows."], alias=["Triceps Kickback"])
E("wrist-curl", "Wrist curl", "strength", "Forearms", ["forearms"], [], ["dumbbell", "bench"], B, ("curl", {"kind": "concentration"}),
  ["Sit and rest your forearms on your thighs or a bench, wrists over the edge, palms up.", "Let the dumbbell roll down to your fingers.", "Curl it back up with your wrists only."],
  ["Palms down works the top of the forearm.", "High reps, light weight."], ["Moving the forearms.", "Bouncing."], alias=["Wrist Curl", "Reverse Wrist Curl"])

# ----------------------------------------------------------------------------------------------------------------------- Legs
E("bodyweight-squat", "Bodyweight squat", "bodyweight", "Quadriceps", ["quads", "glutes"], ["hamstrings", "abs"], [], B, ("squat",),
  ["Stand with your feet shoulder-width apart, toes turned out slightly.", "Push your hips back and bend your knees to sit down between your heels, arms forward for balance.",
   "Go as low as you can with a flat back, ideally thighs parallel to the floor.", "Push through your whole foot to stand up."],
  ["Knees follow the direction of your toes.", "Chest up, weight in the middle of your feet."], ["Heels lifting.", "Knees caving in.", "Rounding the back at the bottom."],
  alias=["Air Squat", "Squats"])
E("goblet-squat", "Goblet squat", "strength", "Quadriceps", ["quads", "glutes"], ["abs", "hamstrings"], ["kettlebell"], B, ("squat", {"load": "goblet"}),
  ["Hold a kettlebell or dumbbell against your chest with both hands.", "Feet a little wider than your hips, toes slightly out.",
   "Squat down between your heels, elbows inside your knees.", "Drive back up to standing."],
  ["The weight in front helps you sit upright.", "A dumbbell held by one end works the same."], ["Letting the weight pull you forward.", "Heels lifting."],
  alias=["Goblet Squat", "Kettlebell Goblet Squat", "Dumbbell Goblet Squat"])
E("back-squat", "Barbell back squat", "strength", "Quadriceps", ["quads", "glutes"], ["hamstrings", "lowerback", "abs"], ["barbell"], I, ("squat", {"load": "back"}),
  ["Set the bar in a rack at chest height. Step under it so it rests on your upper back, not your neck.", "Walk it out, feet shoulder-width apart, toes slightly out.",
   "Brace, then sit down and back until your thighs are at least parallel.", "Drive up through your whole foot."],
  ["Big breath and brace before each rep.", "Use the safety bars in the rack."], ["Knees caving in.", "Hips shooting up first.", "Half reps."],
  alias=["Barbell Back Squat", "Back Squat", "Squat", "Hack Squat"])
E("front-squat", "Front squat", "strength", "Quadriceps", ["quads"], ["glutes", "abs"], ["barbell"], A, ("squat", {"load": "front"}),
  ["Rest the bar on the front of your shoulders, fingertips under it, elbows high.", "Squat down keeping your chest and elbows up.", "Stand back up."],
  ["Elbows up keeps the bar in place.", "Very upright: great for the quads."], ["Elbows dropping and the bar rolling forward.", "Rounding the upper back."], alias=["Front Squat"])
E("sumo-squat", "Sumo squat", "strength", "Glutes", ["glutes", "adductors", "quads"], [], ["dumbbell"], B, ("sumoSquat", {"load": "db"}),
  ["Stand with your feet wide and toes turned out, a dumbbell or kettlebell hanging between your legs.", "Squat straight down, pushing your knees out over your toes.", "Stand back up and squeeze your glutes."],
  ["Works the inner thighs and glutes.", "Keep your chest up."], ["Knees falling in.", "Leaning forward."], alias=["Sumo Squat"])
E("jump-squat", "Jump squat", "plyometric", "Quadriceps", ["quads", "glutes"], ["calves", "cardio"], [], I, ("squat", {"jump": True}),
  ["Squat down to about halfway.", "Jump up as high as you can, swinging your arms.", "Land softly on the balls of your feet and go straight into the next squat."],
  ["Land quietly with soft knees.", "Quality over speed."], ["Landing with straight legs.", "Knees caving in on landing."])
E("wall-sit", "Wall sit", "bodyweight", "Quadriceps", ["quads"], ["glutes"], [], B, ("squat", {"hold": True, "wall": True}),
  ["Lean your back against a wall and walk your feet forward.", "Slide down until your knees are at about 90°.", "Hold, breathing steadily."],
  ["Knees over ankles.", "Press your back flat into the wall."], ["Hands on the thighs pushing.", "Holding the breath."], dose=SECS(40))
E("forward-lunge", "Forward lunge", "bodyweight", "Quadriceps", ["quads", "glutes"], ["hamstrings", "calves"], [], B, ("lunge", {"kind": "forward"}),
  ["Stand tall with your feet hip-width apart.", "Take a big step forward and lower your back knee towards the floor.",
   "Both knees bend to about 90°, front knee over the ankle.", "Push off the front foot to step back. Switch legs."],
  ["Torso upright.", "Hold dumbbells at your sides to make it harder."], ["Front knee shooting far past the toes.", "Back knee slamming the floor."],
  alias=["Lunges", "Dumbbell Lunges"])
E("reverse-lunge", "Reverse lunge", "bodyweight", "Glutes", ["glutes", "quads"], ["hamstrings"], [], B, ("lunge", {"kind": "reverse"}),
  ["Stand tall. Step one foot back.", "Lower until your back knee nearly touches the floor.", "Drive through the front heel to bring the back foot in. Switch legs."],
  ["Easier on the knees than a forward lunge.", "Keep your weight on the front foot."], ["Leaning forward a lot.", "Short steps."])
E("walking-lunge", "Walking lunge", "strength", "Quadriceps", ["quads", "glutes"], ["hamstrings", "calves"], ["dumbbell"], I, ("lunge", {"kind": "walking", "load": "db"}),
  ["Hold dumbbells at your sides.", "Step forward into a lunge, back knee towards the floor.", "Push up and step straight into the next lunge with the other leg."],
  ["Long, steady steps.", "Look ahead, not down."], ["Wobbling side to side.", "Narrow steps like a tightrope."], alias=["Walking Lunges"])
E("bulgarian-split-squat", "Bulgarian split squat", "strength", "Quadriceps", ["quads", "glutes"], ["hamstrings"], ["bench"], I, ("lunge", {"kind": "bulgarian"}),
  ["Stand a big step in front of a bench and put the top of your back foot on it.", "Lower straight down until your front thigh is nearly parallel to the floor.", "Push through the front foot to stand. Do all reps, then switch."],
  ["Hold dumbbells to make it harder.", "A sturdy chair or sofa works at home."], ["Front foot too close to the bench.", "Pushing off the back foot."],
  alias=["Bulgarian Split Squat"])
E("split-squat", "Split squat", "bodyweight", "Quadriceps", ["quads", "glutes"], [], [], B, ("lunge", {"kind": "split"}),
  ["Stand in a long stride, back heel up.", "Bend both knees to lower straight down.", "Push back up. Do all reps, then switch legs."],
  ["Stay tall like you're in a lift going up and down.", "Front knee over the ankle."], ["Leaning forward.", "Back knee crashing down."])
E("side-lunge", "Side lunge", "bodyweight", "Adductors", ["adductors", "glutes", "quads"], [], [], B, ("lunge", {"kind": "side"}),
  ["Stand with your feet wide.", "Shift your weight to one side, bending that knee and pushing your hips back. The other leg stays straight.", "Push back to the middle and go to the other side."],
  ["Both feet stay flat.", "Stretches the inner thigh."], ["Knee caving in.", "Rounding the back."])
E("step-up", "Step-up", "strength", "Quadriceps", ["quads", "glutes"], ["hamstrings", "calves"], ["box"], B, ("stepUp",),
  ["Stand facing a box, bench or sturdy step.", "Put one foot fully on it and push through that heel to stand up on it.", "Step back down slowly. Do all reps on one leg, then switch."],
  ["Let the top leg do the work, not a push from the bottom foot.", "Hold dumbbells to make it harder."], ["Box too high.", "Bouncing off the back foot."], alias=["Step-up", "Step Ups"])
E("romanian-deadlift", "Romanian deadlift", "strength", "Hamstrings", ["hamstrings", "glutes"], ["lowerback", "forearms"], ["barbell"], I, ("hinge", {"kind": "rdl", "load": "bb"}),
  ["Stand tall holding the bar at your thighs, knees soft.", "Push your hips back and slide the bar down your legs, back flat.",
   "Stop when you feel a strong stretch in your hamstrings (around the knees or a bit lower).", "Squeeze your glutes to stand back up."],
  ["It's a hip movement, not a squat.", "Bar stays touching your legs."], ["Rounding the back.", "Bending the knees too much."],
  alias=["Romanian Deadlift", "RDL", "Stiff Leg Deadlift"])
E("dumbbell-rdl", "Dumbbell Romanian deadlift", "strength", "Hamstrings", ["hamstrings", "glutes"], ["lowerback"], ["dumbbell"], B, ("hinge", {"kind": "rdl", "load": "db"}),
  ["Hold dumbbells in front of your thighs, knees soft.", "Push your hips back and lower the dumbbells along your legs.", "Stand up by squeezing your glutes."],
  ["Back flat, neck in line.", "Feel it in the back of your thighs."], ["Rounding the back.", "Squatting down."])
E("single-leg-rdl", "Single-leg Romanian deadlift", "strength", "Hamstrings", ["hamstrings", "glutes"], ["abs"], [], I, ("hinge", {"kind": "single", "load": "none"}),
  ["Stand on one leg, knee soft.", "Tip forward from the hip as the other leg goes straight back, like a see-saw.", "Stop when your body is near parallel to the floor, then return."],
  ["Hips stay square to the floor.", "Hold a dumbbell to make it harder."], ["Opening the hip to the side.", "Rounding the back."])
E("leg-press", "Leg press", "machine", "Quadriceps", ["quads", "glutes"], ["hamstrings"], ["machine"], B, ("machine", {"kind": "legpress"}),
  ["Sit in the machine with your back flat and feet hip-width on the platform.", "Release the safety and lower the platform until your knees are at about 90°.", "Press it back up without locking your knees."],
  ["Feet higher works the glutes more; lower works the quads more.", "Keep your lower back on the pad."], ["Locking the knees.", "Lowering so far the hips curl up."],
  alias=["Leg Press"])
E("leg-extension", "Leg extension", "machine", "Quadriceps", ["quads"], [], ["machine"], B, ("machine", {"kind": "legext"}),
  ["Sit with the pad on the front of your ankles and your knees at the edge of the seat.", "Straighten your legs to lift the pad.", "Lower slowly."],
  ["Pause at the top.", "Hold the handles to stay in the seat."], ["Kicking the weight up.", "Letting it drop."], alias=["Leg Extension"])
E("lying-leg-curl", "Lying leg curl", "machine", "Hamstrings", ["hamstrings"], ["calves"], ["machine"], B, ("machine", {"kind": "legcurl"}),
  ["Lie face down with the pad just above your heels.", "Curl your heels towards your glutes.", "Lower slowly."],
  ["Keep your hips pressed down.", "Slow on the way down."], ["Lifting the hips.", "Swinging the weight."], alias=["Lying Leg Curl", "Seated Leg Curl", "Leg Curl"])
E("glute-bridge", "Glute bridge", "bodyweight", "Glutes", ["glutes"], ["hamstrings", "lowerback"], [], B, ("bridge",),
  ["Lie on your back, knees bent, feet flat near your glutes.", "Push through your heels to lift your hips until your body is straight from knees to shoulders.", "Squeeze your glutes at the top, then lower."],
  ["Ribs down: don't arch the lower back.", "Put a weight on your hips to make it harder."], ["Pushing through the toes.", "Over-arching at the top."])
E("single-leg-bridge", "Single-leg glute bridge", "bodyweight", "Glutes", ["glutes"], ["hamstrings"], [], I, ("bridge", {"kind": "single"}),
  ["Lie on your back with one knee bent and the other leg straight.", "Push through the bent leg's heel to lift your hips.", "Lower and repeat. Switch legs."],
  ["Hips stay level.", "Slow and controlled."], ["Hips tilting.", "Pushing off the shoulders."])
E("hip-thrust", "Barbell hip thrust", "strength", "Glutes", ["glutes"], ["hamstrings", "quads"], ["barbell", "bench"], I, ("bridge", {"kind": "thrust"}),
  ["Sit with your upper back against a bench and a padded bar over your hips.", "Feet flat, about hip-width apart.",
   "Drive your hips up until your body is flat from shoulders to knees.", "Squeeze your glutes hard, then lower."],
  ["Chin tucked, look forward at the top.", "Shins vertical at the top."], ["Arching the lower back.", "Feet too far away."], alias=["Hip Thrust"])
E("calf-raise", "Standing calf raise", "strength", "Calves", ["calves"], [], [], B, ("calfRaise",),
  ["Stand with the balls of your feet on a step (or the floor), heels free.", "Rise up onto your toes as high as you can.", "Pause, then lower your heels slowly below the step."],
  ["Hold dumbbells or use the machine to make it harder.", "Full range: all the way up and down."], ["Bouncing.", "Bending the knees."],
  alias=["Standing Calf Raise", "Calf Raise"])
E("seated-calf-raise", "Seated calf raise", "machine", "Calves", ["calves"], [], ["machine"], B, ("calfRaise", {"seated": True}),
  ["Sit with the pad on your thighs and the balls of your feet on the platform.", "Lift your heels as high as you can.", "Lower slowly to a stretch."],
  ["Works the lower calf muscle.", "Pause at the top."], ["Bouncing.", "Half reps."], alias=["Seated Calf Raise"])
E("hip-abduction-machine", "Hip abduction machine", "machine", "Glutes", ["abductors", "glutes"], [], ["machine"], B, ("machine", {"kind": "abduction"}),
  ["Sit with the pads on the outside of your knees.", "Push your knees apart as far as you can.", "Return slowly."],
  ["Lean slightly forward to work the glutes more.", "Slow and steady."], ["Letting the weights slam.", "Using momentum."], alias=["Hip Abduction Machine", "Hip Adduction Machine"])
E("cable-glute-kickback", "Cable glute kickback", "strength", "Glutes", ["glutes"], ["hamstrings"], ["cable"], I, ("hinge", {"kind": "kickback"}),
  ["Attach an ankle strap to a low cable and face the machine.", "Holding on, kick the strapped leg straight back.", "Squeeze your glute, then return slowly."],
  ["Don't arch your back to get higher.", "Small, strong movement."], ["Swinging.", "Twisting the hips."], alias=["Cable Glute Kickback"])

# ----------------------------------------------------------------------------------------------------------------------- Core
E("plank", "Plank", "core", "Abs", ["abs"], ["shoulders", "glutes"], [], B, ("plank",),
  ["Lie face down, then lift up onto your forearms and toes.", "Elbows under your shoulders, body straight from head to heels.", "Brace your stomach and squeeze your glutes. Hold."],
  ["Breathe slowly; don't hold your breath.", "Push the floor away with your forearms."], ["Hips sagging.", "Bum high in the air."], dose=SECS(40))
E("high-plank", "High plank", "core", "Abs", ["abs"], ["shoulders", "chest"], [], B, ("plank", {"kind": "high"}),
  ["Hold the top of a push-up: hands under shoulders, arms straight.", "Body straight from head to heels.", "Hold, breathing steadily."],
  ["Spread your fingers.", "Squeeze your glutes."], ["Sagging.", "Locking the elbows hard."], dose=SECS(40))
E("side-plank", "Side plank", "core", "Abs", ["obliques", "abs"], ["shoulders", "glutes"], [], I, ("plank", {"kind": "side"}),
  ["Lie on your side and prop yourself on your forearm, elbow under your shoulder.", "Lift your hips so your body is straight.", "Hold, then switch sides."],
  ["Bend the bottom knee to make it easier.", "Hips forward, not sticking back."], ["Hips dropping.", "Shoulder up by the ear."], dose=SECS(30))
E("crunch", "Crunch", "core", "Abs", ["abs"], [], [], B, ("core", {"kind": "crunch"}),
  ["Lie on your back, knees bent, fingertips lightly behind your head.", "Curl your shoulders off the floor by tightening your stomach.", "Lower slowly."],
  ["Look at the ceiling, not your knees.", "Small, controlled movement."], ["Pulling on the neck.", "Swinging up."], alias=["Crunches"])
E("sit-up", "Sit-up", "core", "Abs", ["abs", "hipflexors"], [], [], B, ("core", {"kind": "situp"}),
  ["Lie on your back, knees bent, feet flat, arms crossed on your chest.", "Curl all the way up until you're sitting.", "Lower back down slowly, one vertebra at a time."],
  ["Anchor your feet under something if needed.", "Breathe out as you come up."], ["Jerking up.", "Flopping down."], alias=["Sit Ups"])
E("bicycle-crunch", "Bicycle crunch", "core", "Abs", ["obliques", "abs"], ["hipflexors"], [], B, ("core", {"kind": "bicycle"}),
  ["Lie on your back, hands behind your head, legs lifted.", "Bring one knee in as you turn the opposite elbow towards it, the other leg straight.", "Switch sides in a slow pedalling motion."],
  ["Turn from the ribs, not the elbows.", "Slow beats fast."], ["Pulling the neck.", "Racing through it."])
E("leg-raise", "Lying leg raise", "core", "Abs", ["abs", "hipflexors"], [], [], B, ("core", {"kind": "legraise"}),
  ["Lie on your back, legs straight, hands under your hips.", "Lift your legs up to vertical, keeping them straight.", "Lower slowly without letting your back arch."],
  ["Press your lower back into the floor.", "Bend your knees to make it easier."], ["Arching the lower back.", "Dropping the legs."])
E("hanging-leg-raise", "Hanging knee raise", "core", "Abs", ["abs", "hipflexors"], ["forearms"], ["pullup_bar"], I, ("pullUp", {"kind": "knee"}),
  ["Hang from a bar with straight arms.", "Lift your knees up towards your chest.", "Lower slowly without swinging."],
  ["Curl your hips up at the top.", "Straight legs make it much harder."], ["Swinging.", "Only lifting the knees to hip height."], alias=["Hanging Leg Raise"])
E("reverse-crunch", "Reverse crunch", "core", "Abs", ["abs"], [], [], B, ("core", {"kind": "reverse"}),
  ["Lie on your back, knees bent at 90° in the air.", "Curl your hips off the floor, bringing your knees to your chest.", "Lower slowly."],
  ["Use your stomach, not momentum.", "Hands by your sides for balance."], ["Swinging the legs.", "Rushing."])
E("mountain-climber", "Mountain climber", "hiit", "Abs", ["abs", "cardio"], ["shoulders", "quads", "hipflexors"], [], B, ("core", {"kind": "mountain"}),
  ["Start at the top of a push-up.", "Drive one knee towards your chest, then switch legs quickly, like running.", "Keep your hips low and your shoulders over your hands."],
  ["Fast feet, still upper body.", "Breathe."], ["Bouncing the hips up.", "Hands drifting forward."], dose=SECS(30))
E("dead-bug", "Dead bug", "core", "Abs", ["abs"], ["hipflexors"], [], B, ("core", {"kind": "deadbug"}),
  ["Lie on your back, arms straight up, knees bent at 90° in the air.", "Lower one arm behind you and the opposite leg towards the floor.", "Bring them back and switch sides."],
  ["Lower back stays pressed down.", "Move slowly, breathe out as you reach."], ["Back arching.", "Moving the same-side arm and leg."])
E("bird-dog", "Bird dog", "core", "Lower Back", ["abs", "lowerback"], ["glutes", "shoulders"], [], B, ("core", {"kind": "birddog"}),
  ["Start on hands and knees.", "Reach one arm forward and the opposite leg back until both are straight.", "Hold for 2 seconds, return, switch sides."],
  ["Imagine a glass of water on your back.", "Keep your hips level."], ["Twisting the hips.", "Lifting the leg too high."])
E("russian-twist", "Russian twist", "core", "Abs", ["obliques", "abs"], [], [], I, ("core", {"kind": "twist"}),
  ["Sit with knees bent, lean back slightly with a straight back.", "Lift your feet (or keep them down to make it easier).", "Turn your chest and hands from side to side."],
  ["Hold a medicine ball or plate to make it harder.", "Turn the ribs, not just the arms."], ["Rounding the back.", "Moving only the arms."])
E("hollow-hold", "Hollow hold", "core", "Abs", ["abs"], ["hipflexors"], [], I, ("core", {"kind": "hollow"}),
  ["Lie on your back, arms overhead.", "Press your lower back down and lift your shoulders and legs a little off the floor.", "Hold the banana shape."],
  ["Bend your knees or bring your arms down to make it easier.", "Keep breathing."], ["Lower back lifting.", "Holding the breath."], dose=SECS(30))
E("flutter-kicks", "Flutter kicks", "core", "Abs", ["abs", "hipflexors"], [], [], B, ("core", {"kind": "flutter"}),
  ["Lie on your back, hands under your hips, legs straight and a little off the floor.", "Kick your legs up and down in small, quick movements.", "Keep your lower back pressed down."],
  ["Small kicks.", "Head down to protect the neck."], ["Back arching.", "Big swinging kicks."], dose=SECS(30))
E("v-up", "V-up", "core", "Abs", ["abs", "hipflexors"], [], [], A, ("core", {"kind": "vup"}),
  ["Lie flat, arms overhead, legs straight.", "Lift your arms and legs together to touch your toes above your hips.", "Lower slowly."],
  ["Bend your knees (tuck-up) to make it easier.", "Control the way down."], ["Using momentum.", "Crashing down."])
E("ab-wheel-rollout", "Ab wheel rollout", "core", "Abs", ["abs"], ["lats", "shoulders"], ["ab_wheel"], A, ("core", {"kind": "rollout"}),
  ["Kneel holding the ab wheel under your shoulders.", "Roll forward slowly, keeping your back flat, as far as you can control.", "Pull back to the start with your stomach."],
  ["Short rollouts first.", "Squeeze your glutes."], ["Lower back sagging.", "Going too far too soon."], alias=["Ab Wheel Rollout"])
E("toe-touch", "Toe touch crunch", "core", "Abs", ["abs"], [], [], B, ("core", {"kind": "toetouch"}),
  ["Lie on your back with your legs straight up.", "Reach your hands up towards your toes, lifting your shoulders.", "Lower slowly."],
  ["Keep your legs still.", "Breathe out as you reach."], ["Swinging.", "Pulling with the neck."])
E("cable-crunch", "Cable crunch", "core", "Abs", ["abs"], ["obliques"], ["cable"], I, ("core", {"kind": "cablecrunch"}),
  ["Kneel facing a high cable, holding a rope beside your head.", "Crunch down, bringing your elbows towards your thighs.", "Rise slowly."],
  ["Hips stay still: curl the spine.", "Squeeze your abs at the bottom."], ["Sitting back on the heels to pull.", "Pulling with the arms."], alias=["Cable Crunch"])
E("cable-woodchop", "Cable woodchop", "core", "Abs", ["obliques", "abs"], ["shoulders"], ["cable"], I, ("core", {"kind": "woodchop"}),
  ["Stand side-on to a high cable, holding the handle with both hands.", "Pull it down and across your body to the opposite hip, turning your chest.", "Return slowly. Do both sides."],
  ["Turn through your middle and pivot the back foot.", "Arms stay fairly straight."], ["Pulling with the arms only.", "Rounding the back."])

# -------------------------------------------------------------------------------------------------------------- Cardio and HIIT
E("jumping-jack", "Jumping jacks", "cardio", "Cardio", ["cardio"], ["calves", "shoulders"], [], B, ("cardio", {"kind": "jack"}),
  ["Stand with feet together, arms by your sides.", "Jump your feet out wide as your arms swing up overhead.", "Jump back to the start. Keep a steady rhythm."],
  ["Land softly on the balls of your feet.", "Step out instead of jumping for a low-impact version."], ["Landing heavily.", "Bent arms halfway up."], dose=SECS(40))
E("star-jump", "Star jump", "plyometric", "Full Body", ["cardio", "quads"], ["shoulders", "calves"], [], I, ("cardio", {"kind": "star"}),
  ["Crouch slightly, arms down.", "Jump up and spread your arms and legs into a star.", "Land softly with feet together, knees bent."],
  ["Explode up, land quiet.", "Rest between reps if needed."], ["Landing stiff-legged.", "Knees caving on landing."])
E("high-knees", "High knees", "cardio", "Cardio", ["cardio", "hipflexors"], ["quads", "calves"], [], B, ("cardio", {"kind": "highknees"}),
  ["Run on the spot, driving your knees up to hip height.", "Pump your arms.", "Stay on the balls of your feet."],
  ["Stand tall.", "March instead of running for a lower-impact version."], ["Leaning back.", "Knees only half-way up."], dose=SECS(30))
E("butt-kicks", "Butt kicks", "cardio", "Cardio", ["cardio", "hamstrings"], ["calves"], [], B, ("cardio", {"kind": "butt"}),
  ["Jog on the spot, kicking your heels up towards your glutes.", "Keep your knees pointing down.", "Quick, light steps."],
  ["A good warm-up for the legs.", "Arms move with the legs."], ["Leaning forward.", "Heavy landings."], dose=SECS(30))
E("burpee", "Burpee", "hiit", "Full Body", ["cardio", "chest", "quads"], ["shoulders", "abs", "glutes"], [], I, ("cardio", {"kind": "burpee"}),
  ["From standing, squat down and put your hands on the floor.", "Jump or step your feet back to a plank.", "Jump or step your feet back in to your hands.",
   "Stand up and jump with your arms overhead."],
  ["Step instead of jumping to make it easier.", "Add a push-up at the bottom to make it harder."], ["Hips sagging in the plank.", "Landing heavily."], dose=SECS(30))
E("jump-rope", "Skipping rope", "cardio", "Cardio", ["cardio", "calves"], ["shoulders", "forearms"], ["jump_rope"], B, ("cardio", {"kind": "skip"}),
  ["Hold the handles at hip height with the rope behind you.", "Turn the rope with your wrists and hop just high enough for it to pass under your feet.", "Land lightly on the balls of your feet."],
  ["Small, quick jumps.", "Elbows close to your sides."], ["Jumping too high.", "Turning the rope with the whole arm."], dose=SECS(60), alias=["Skipping Rope", "Skipping"])
E("treadmill-run", "Treadmill run", "cardio", "Cardio", ["cardio"], ["quads", "hamstrings", "calves"], ["treadmill"], B, ("cardio", {"kind": "run"}),
  ["Start walking at an easy speed, then build to a jog or run.", "Run tall, landing under your hips.", "Slow to a walk for the last 2 minutes to cool down."],
  ["Use a slight incline (1%) to feel like outdoor running.", "Walking briskly at 8–12% incline is great too."], ["Holding the handrails.", "Overstriding."],
  dose={"secs": 900}, alias=["Treadmill Walk", "Treadmill Run", "Running"])
E("run-in-place", "Running in place", "cardio", "Cardio", ["cardio"], ["calves", "quads"], [], B, ("cardio", {"kind": "highknees"}),
  ["Jog on the spot at a steady pace.", "Stay light on your feet and swing your arms."], ["Raise the knees higher to make it harder.", "Breathe through your nose if you can."],
  ["Stomping.", "Holding the breath."], dose=SECS(60))
E("exercise-bike", "Exercise bike", "cardio", "Cardio", ["cardio"], ["quads", "glutes", "calves"], ["bike"], B, ("cardio", {"kind": "bike"}),
  ["Set the seat so your knee is slightly bent at the bottom of the pedal stroke.", "Pedal at a steady pace, back tall.", "Raise the resistance or pace for intervals."],
  ["Push and pull through the whole circle.", "Easy on the knees."], ["Seat too low.", "Bouncing in the saddle."], dose={"secs": 900}, alias=["Exercise Bike", "Spin Bike", "Cycling"])
E("rowing-machine", "Rowing machine", "cardio", "Cardio", ["cardio", "back"], ["quads", "hamstrings", "biceps"], ["rower"], I, ("cardio", {"kind": "row"}),
  ["Strap your feet in and sit with knees bent, arms straight holding the handle.", "Push with your legs, then lean back slightly, then pull the handle to your ribs.",
   "Return in reverse: arms, body, then legs."],
  ["Legs, body, arms; arms, body, legs.", "Power comes mostly from the legs."], ["Pulling with the arms first.", "Rounding the back."], dose={"secs": 600}, alias=["Rowing Machine", "Rower"])
E("stair-climber", "Stair climber", "cardio", "Cardio", ["cardio", "glutes"], ["quads", "calves"], ["stepper"], B, ("cardio", {"kind": "stairs"}),
  ["Step on and hold the rails lightly for balance.", "Climb at a steady pace, pressing through your whole foot.", "Stand tall."],
  ["Don't lean on the rails.", "Use real stairs at home."], ["Hanging on the handles.", "Tiny steps on the toes."], dose={"secs": 600}, alias=["Stair Climber", "Cross Trainer"])
E("box-jump", "Box jump", "plyometric", "Quadriceps", ["quads", "glutes"], ["calves", "cardio"], ["box"], I, ("stepUp", {"kind": "box"}),
  ["Stand a short step from a sturdy box.", "Swing your arms back, squat a little, then jump up onto the box.", "Land softly with both feet, knees bent. Stand up, then step down."],
  ["Step down, don't jump down.", "Start with a low box."], ["Landing in a deep squat.", "Box too high."], alias=["Box Jumps"])
E("broad-jump", "Broad jump", "plyometric", "Quadriceps", ["quads", "glutes"], ["hamstrings", "calves"], [], I, ("cardio", {"kind": "broad"}),
  ["Stand with feet hip-width apart.", "Swing your arms back and jump forward as far as you can.", "Land softly with bent knees, then walk back."],
  ["Use your arms to drive the jump.", "Stick the landing."], ["Landing with straight legs.", "Knees caving in."])
E("skater-jump", "Skater jumps", "plyometric", "Glutes", ["glutes", "quads", "cardio"], ["abductors", "calves"], [], I, ("cardio", {"kind": "skater"}),
  ["Stand on one leg.", "Jump sideways to land on the other leg, the back leg swinging behind.", "Jump back. Keep a rhythm."],
  ["Land softly and pause to balance at first.", "Stay low."], ["Landing stiff.", "Knee caving in."], dose=SECS(30))
E("tuck-jump", "Tuck jump", "plyometric", "Full Body", ["quads", "abs", "cardio"], ["calves"], [], A, ("cardio", {"kind": "tuck"}),
  ["Stand with feet hip-width apart.", "Jump up and bring your knees towards your chest.", "Land softly and go again."],
  ["Short rests are fine.", "Land quietly."], ["Landing with straight legs.", "Hunching the back."])
E("bear-crawl", "Bear crawl", "hiit", "Full Body", ["shoulders", "abs", "quads"], ["cardio"], [], I, ("cardio", {"kind": "bear"}),
  ["Start on hands and feet with your knees hovering just off the floor.", "Crawl forward by moving opposite hand and foot together.", "Keep your back flat and hips low."],
  ["Small steps.", "Go backwards too."], ["Hips high.", "Knees touching the floor."], dose=SECS(30))
E("battle-ropes", "Battle ropes", "hiit", "Full Body", ["cardio", "shoulders"], ["forearms", "abs"], ["battle_ropes"], I, ("cardio", {"kind": "ropes"}),
  ["Hold one rope end in each hand, feet shoulder-width, knees bent.", "Whip your arms up and down quickly to make waves.", "Keep a strong half-squat."],
  ["Alternate arms or move both together.", "Breathe steadily."], ["Standing straight up.", "Tiny waves."], dose=SECS(30), alias=["Battle Ropes"])
E("shadow-boxing", "Shadow boxing", "cardio", "Cardio", ["cardio", "shoulders"], ["abs"], [], B, ("cardio", {"kind": "boxing"}),
  ["Stand side-on, fists up by your chin.", "Throw quick straight punches: jab with the front hand, cross with the back.", "Bring each punch straight back to your chin."],
  ["Turn your hips into the cross.", "Stay light on your feet."], ["Dropping the hands.", "Locking the elbows hard."], dose=SECS(60))
E("medicine-ball-slam", "Medicine ball slam", "hiit", "Full Body", ["abs", "shoulders", "cardio"], ["lats"], ["medicine_ball"], I, ("cardio", {"kind": "slam"}),
  ["Hold a slam ball overhead, rising onto your toes.", "Slam it down hard in front of your feet, bending your hips and knees.", "Catch or pick it up and go again."],
  ["Use a ball made for slamming.", "Brace your stomach."], ["Rounding the back to pick it up.", "Slamming onto your feet."], alias=["Medicine Ball Slam"])
E("wall-ball", "Wall ball", "hiit", "Full Body", ["quads", "shoulders", "cardio"], ["glutes"], ["medicine_ball"], I, ("cardio", {"kind": "wallball"}),
  ["Hold a medicine ball at your chest, facing a wall.", "Squat down, then drive up and throw the ball to a target high on the wall.", "Catch it and go straight into the next squat."],
  ["Use your legs to throw.", "Full squat every rep."], ["Throwing with the arms only.", "Half squats."], alias=["Wall Ball"])
E("farmers-walk", "Farmer's walk", "strength", "Full Body", ["forearms", "traps"], ["abs", "glutes"], ["dumbbell"], B, ("cardio", {"kind": "farmer"}),
  ["Pick up heavy dumbbells or kettlebells, one in each hand.", "Stand tall, shoulders back, and walk with short, steady steps.", "Set them down with a flat back."],
  ["Grip hard.", "Walk tall like you're balancing a book on your head."], ["Leaning to one side.", "Shrugging."], dose=SECS(40), alias=["Farmer's Walk", "Farmers Walk"])
E("sled-push", "Sled push", "hiit", "Full Body", ["quads", "glutes", "cardio"], ["calves", "shoulders"], ["sled"], I, ("cardio", {"kind": "sled"}),
  ["Hold the sled handles with your arms straight and lean in.", "Drive it forward with short, powerful steps.", "Keep your back flat."],
  ["Low and steady.", "Push through the balls of your feet."], ["Standing too upright.", "Long steps."], alias=["Sled Push"])

# ------------------------------------------------------------------------------------------------------------ Kettlebell, Olympic
E("kettlebell-swing", "Kettlebell swing", "kettlebell", "Glutes", ["glutes", "hamstrings"], ["lowerback", "shoulders", "cardio"], ["kettlebell"], I, ("hinge", {"kind": "swing"}),
  ["Stand with feet a little wider than your hips, kettlebell on the floor in front.", "Hinge and hike it back between your legs.",
   "Snap your hips forward to swing it to chest height, arms straight and relaxed.", "Let it fall back between your legs and hinge into the next swing."],
  ["It's a hip snap, not a squat or an arm lift.", "Squeeze glutes and stomach at the top."], ["Lifting with the arms.", "Squatting instead of hinging.", "Rounding the back."],
  alias=["Kettlebell Swing"])
E("kettlebell-clean", "Kettlebell clean", "kettlebell", "Full Body", ["glutes", "shoulders"], ["forearms", "hamstrings"], ["kettlebell"], I, ("olympic", {"kind": "kbclean"}),
  ["Swing the kettlebell back between your legs.", "Drive your hips forward and pull it up close to your body.", "Let it roll onto your forearm at your shoulder, elbow tucked."],
  ["Keep it close: zip up your jacket.", "Soft landing on the forearm."], ["Letting it bang the wrist.", "Swinging it far out."])
E("kettlebell-press", "Kettlebell press", "kettlebell", "Shoulder", ["shoulders"], ["triceps", "abs"], ["kettlebell"], I, ("press", {"load": "kb"}),
  ["Hold the kettlebell at your shoulder, resting on your forearm.", "Press it straight overhead.", "Lower it slowly back to your shoulder. Switch sides."],
  ["Squeeze your glutes to protect your back.", "Wrist straight."], ["Leaning to the side.", "Bent wrist."])
E("power-clean", "Power clean", "olympic", "Full Body", ["glutes", "hamstrings", "traps"], ["quads", "shoulders", "back"], ["barbell"], A, ("olympic", {"kind": "clean"}),
  ["Start like a deadlift.", "Lift the bar past your knees, then jump: extend your hips, knees and ankles explosively.", "Shrug and pull yourself under the bar, catching it on the front of your shoulders in a quarter squat.", "Stand up."],
  ["Learn it with a coach and an empty bar.", "The bar stays close to your body."], ["Pulling with the arms early.", "Catching with low elbows."], alias=["Power Clean", "Clean"])
E("push-press", "Push press", "olympic", "Shoulder", ["shoulders", "quads"], ["triceps", "glutes"], ["barbell"], I, ("press", {"push": True}),
  ["Hold the bar on the front of your shoulders.", "Dip a few centimetres by bending your knees, chest up.", "Drive up with your legs and press the bar overhead in one move."],
  ["Short, sharp dip.", "Push your head through at the top."], ["Dipping too deep.", "Pressing before the legs finish."], alias=["Push Press"])
E("thruster", "Thruster", "hiit", "Full Body", ["quads", "shoulders"], ["glutes", "triceps", "cardio"], ["barbell"], I, ("press", {"thruster": True}),
  ["Hold the bar (or dumbbells) on the front of your shoulders.", "Do a full front squat.", "Drive up and use that power to press the weight overhead in one motion."],
  ["One smooth move from the bottom of the squat.", "Dumbbells are fine at home."], ["Pausing between the squat and press.", "Elbows dropping in the squat."])
E("snatch", "Barbell snatch", "olympic", "Full Body", ["glutes", "shoulders", "traps"], ["quads", "hamstrings"], ["barbell"], A, ("olympic", {"kind": "snatch"}),
  ["Grip the bar very wide and start like a deadlift.", "Extend explosively and pull the bar high, close to your body.", "Drop under it, catching it overhead with straight arms in a squat.", "Stand up."],
  ["A technical lift: learn it with a coach and a PVC pipe first.", "Fast elbows."], ["Swinging the bar away.", "Bent arms on the catch."])
E("turkish-get-up", "Turkish get-up", "kettlebell", "Full Body", ["shoulders", "abs"], ["glutes", "obliques"], ["kettlebell"], A, ("stretch", {"kind": "worldsgreatest"}),
  ["Lie on your back holding a kettlebell straight up in one hand, same-side knee bent.", "Roll onto the other elbow, then hand, keeping the bell straight up.",
   "Lift your hips, sweep the straight leg under you into a kneeling lunge, then stand.", "Reverse every step to lie back down."],
  ["Eyes on the bell the whole time.", "Learn it with a shoe on your fist before using a weight."], ["Rushing.", "Bending the arm holding the bell."], alias=["Turkish Get-up"])
E("landmine-press", "Landmine press", "strength", "Shoulder", ["shoulders", "chest"], ["triceps", "abs"], ["barbell"], I, ("press", {"load": "bb"}),
  ["Wedge one end of a barbell in a corner or landmine holder.", "Hold the other end at your shoulder.", "Press it up and forward until your arm is straight, then lower."],
  ["Kind to the shoulders.", "Stay tall."], ["Leaning back.", "Shrugging."])

# ----------------------------------------------------------------------------------------------------- Stretching, mobility, yoga
S = "stretch"
E("hamstring-stretch", "Seated hamstring stretch", S, "Hamstrings", ["hamstrings"], ["lowerback", "calves"], [], B, ("stretch", {"kind": "hamstring"}),
  ["Sit with your legs straight in front of you.", "Hinge forward from your hips, reaching for your shins or toes.", "Hold where you feel a gentle stretch, breathing slowly."],
  ["Lead with your chest, not your head.", "Never bounce."], ["Rounding the back to reach further.", "Forcing it."], dose=SECS(30))
E("forward-fold", "Standing forward fold", S, "Hamstrings", ["hamstrings"], ["lowerback", "calves"], [], B, ("stretch", {"kind": "forwardfold"}),
  ["Stand tall, then fold forward from your hips.", "Let your head and arms hang.", "Bend your knees as much as you need."],
  ["Roll up slowly.", "Relax your neck."], ["Locking the knees.", "Coming up fast."], dose=SECS(30))
E("quad-stretch", "Standing quad stretch", S, "Quadriceps", ["quads"], ["hipflexors"], [], B, ("stretch", {"kind": "quad"}),
  ["Stand tall (hold a wall for balance).", "Bend one knee and hold your ankle behind you.", "Gently pull your heel towards your glutes, knees together. Switch legs."],
  ["Squeeze the glute of the bent leg.", "Stand tall."], ["Arching the back.", "Knee swinging out."], dose=SECS(30))
E("hip-flexor-stretch", "Kneeling hip flexor stretch", S, "Glutes", ["hipflexors"], ["quads"], [], B, ("stretch", {"kind": "hipflexor"}),
  ["Kneel on one knee with the other foot in front.", "Tuck your hips under and shift forward until you feel a stretch at the front of the back hip.", "Hold, then switch."],
  ["Great after long sitting.", "Raise the arm on the kneeling side to deepen it."], ["Arching the lower back.", "Front knee caving in."], dose=SECS(30))
E("childs-pose", "Child's pose", "yoga", "Lower Back", ["lowerback", "lats"], ["glutes"], [], B, ("stretch", {"kind": "child"}),
  ["Kneel, big toes together, knees apart.", "Sit back towards your heels and walk your hands forward.", "Rest your forehead down and breathe deeply."],
  ["A resting pose: stay as long as you like.", "Put a cushion under your hips if needed."], ["Forcing the hips down.", "Holding the breath."], dose=SECS(45))
E("cat-cow", "Cat-cow", "mobility", "Lower Back", ["lowerback"], ["abs", "neck"], [], B, ("stretch", {"kind": "catcow"}),
  ["Start on hands and knees.", "Breathe in as you drop your belly and lift your chest and gaze (cow).", "Breathe out as you round your back up and tuck your chin (cat)."],
  ["Move slowly with your breath.", "Move one vertebra at a time."], ["Rushing.", "Only moving the neck."], dose=SECS(40))
E("cobra", "Cobra stretch", "yoga", "Abs", ["abs"], ["lowerback", "chest"], [], B, ("stretch", {"kind": "cobra"}),
  ["Lie on your stomach, hands under your shoulders.", "Press up gently, lifting your chest while your hips stay down.", "Hold, shoulders away from your ears, then lower."],
  ["Only go as high as feels comfortable.", "Elbows can stay bent."], ["Shrugging.", "Forcing the back to bend."], dose=SECS(30))
E("downward-dog", "Downward dog", "yoga", "Hamstrings", ["hamstrings", "calves"], ["shoulders", "lats"], [], B, ("stretch", {"kind": "downdog"}),
  ["From hands and knees, tuck your toes and lift your hips up and back.", "Make an upside-down V: arms and back in a line, heels reaching down.", "Bend your knees if your hamstrings are tight."],
  ["Push the floor away.", "Pedal your heels to loosen the calves."], ["Rounding the back.", "Shoulders by the ears."], dose=SECS(40))
E("chest-stretch", "Chest opener", S, "Chest", ["chest"], ["shoulders"], [], B, ("stretch", {"kind": "chest"}),
  ["Stand tall and clasp your hands behind your back.", "Straighten your arms and lift them slightly, opening your chest.", "Hold and breathe."],
  ["Use a doorway: forearm on the frame, step through.", "Keep your chin level."], ["Leaning forward.", "Arching the lower back."], dose=SECS(30))
E("cross-body-shoulder", "Cross-body shoulder stretch", S, "Shoulder", ["shoulders"], ["back"], [], B, ("stretch", {"kind": "crossbody"}),
  ["Bring one arm across your chest.", "Hold it above the elbow with the other hand and draw it closer.", "Hold, then switch."],
  ["Keep the shoulder down.", "Gentle pressure."], ["Twisting the body.", "Pulling on the elbow joint."], dose=SECS(30))
E("triceps-stretch", "Overhead triceps stretch", S, "Triceps", ["triceps"], ["lats"], [], B, ("stretch", {"kind": "tricepsstretch"}),
  ["Raise one arm and bend it so your hand reaches down your back.", "Gently press the elbow with the other hand.", "Hold, then switch."],
  ["Stand tall.", "Breathe slowly."], ["Pushing the head forward.", "Arching the back."], dose=SECS(30))
E("calf-stretch", "Wall calf stretch", S, "Calves", ["calves"], [], [], B, ("stretch", {"kind": "calf"}),
  ["Face a wall with your hands on it.", "Step one foot back, heel down, leg straight.", "Lean into the wall until you feel the calf stretch. Switch."],
  ["Bend the back knee slightly to stretch the lower calf.", "Toes point forward."], ["Lifting the back heel.", "Turning the foot out."], dose=SECS(30))
E("figure-four", "Figure-four stretch", S, "Glutes", ["glutes"], ["lowerback"], [], B, ("stretch", {"kind": "figure4"}),
  ["Lie on your back with knees bent.", "Cross one ankle over the opposite knee.", "Pull the lower leg towards your chest until you feel it in the glute. Switch."],
  ["Push the crossed knee away gently.", "Head stays down."], ["Lifting the head and shoulders.", "Forcing it."], dose=SECS(30))
E("butterfly-stretch", "Butterfly stretch", S, "Adductors", ["adductors"], ["hipflexors"], [], B, ("stretch", {"kind": "butterfly"}),
  ["Sit tall with the soles of your feet together, knees out.", "Hold your feet and let your knees fall towards the floor.", "Lean forward from your hips to deepen it."],
  ["Sit on a cushion if your back rounds.", "Relax, don't push the knees down."], ["Bouncing the knees.", "Slumping."], dose=SECS(30))
E("seated-twist", "Seated spinal twist", "mobility", "Lower Back", ["obliques", "lowerback"], ["glutes"], [], B, ("stretch", {"kind": "twist"}),
  ["Sit with one leg straight and the other knee bent, foot crossed over.", "Hug the knee with the opposite arm and turn your chest towards the bent leg.", "Hold, breathing tall, then switch."],
  ["Grow tall on each breath in, turn a little more on each breath out.", "Look over your shoulder gently."], ["Slumping.", "Forcing the twist."], dose=SECS(30))
E("worlds-greatest-stretch", "World's greatest stretch", "mobility", "Full Body", ["hipflexors", "hamstrings"], ["obliques", "shoulders"], [], B, ("stretch", {"kind": "worldsgreatest"}),
  ["Step into a long lunge and put both hands on the floor inside the front foot.", "Drop the front-side elbow towards the floor.", "Turn and reach that arm up to the ceiling, then back down. Switch sides."],
  ["A complete warm-up in one move.", "Follow the top hand with your eyes."], ["Rushing.", "Back knee bent and hips high."], dose=SECS(40))
E("neck-stretch", "Neck stretch", S, "Traps", ["neck", "traps"], [], [], B, ("stretch", {"kind": "neck"}),
  ["Sit or stand tall.", "Tilt one ear towards your shoulder.", "Hold, then slowly switch sides."],
  ["Drop the opposite shoulder.", "Gentle: no pulling."], ["Pulling the head.", "Shrugging."], dose=SECS(30))
E("arm-circles", "Arm circles", "mobility", "Shoulder", ["shoulders"], [], [], B, ("stretch", {"kind": "armcircles"}),
  ["Stand with arms out to the sides.", "Make small circles forwards, slowly getting bigger.", "Reverse direction."], ["Great shoulder warm-up.", "Keep the shoulders down."],
  ["Shrugging.", "Going too fast."], dose=SECS(30))
E("leg-swings", "Leg swings", "mobility", "Hamstrings", ["hipflexors", "hamstrings"], ["glutes"], [], B, ("stretch", {"kind": "legswing"}),
  ["Hold a wall and stand on one leg.", "Swing the other leg forward and back, relaxed.", "Let it swing a little higher each time. Switch."],
  ["A warm-up for runs and leg days.", "Stand tall."], ["Forcing the height.", "Rounding the back."], dose=SECS(30))
E("foam-roll-quads", "Foam roll quads", "mobility", "Quadriceps", ["quads"], [], ["foam_roller"], B, ("stretch", {"kind": "foamquad"}),
  ["Lie face down with the roller under your thighs, on your forearms.", "Roll slowly from above the knee to the hip.", "Pause on tight spots for a few breaths."],
  ["Slow: about 2–3 cm a second.", "Breathe through it."], ["Rolling over the kneecap.", "Rushing."], dose=SECS(60))
E("foam-roll-back", "Foam roll upper back", "mobility", "Back", ["back"], ["lats"], ["foam_roller"], B, ("stretch", {"kind": "foamback"}),
  ["Lie with the roller under your upper back, hands behind your head, hips down.", "Lift your hips slightly and roll from mid back to the top of the shoulders.", "Avoid the lower back."],
  ["Hug yourself to roll between the shoulder blades.", "Slow and easy."], ["Rolling the lower back.", "Pulling on the neck."], dose=SECS(60))
E("tree-pose", "Tree pose", "yoga", "Full Body", ["abs", "glutes"], ["calves"], [], B, ("stretch", {"kind": "tree"}),
  ["Stand on one leg and place the other foot on the inside of your calf or thigh (not the knee).", "Bring your hands together at your chest or overhead.", "Hold, looking at a still point. Switch."],
  ["Press the foot and leg into each other.", "Wobbling is fine."], ["Foot on the knee.", "Holding the breath."], dose=SECS(30))
E("warrior-two", "Warrior II", "yoga", "Quadriceps", ["quads", "glutes"], ["shoulders", "adductors"], [], B, ("stretch", {"kind": "warrior2"}),
  ["Step your feet wide. Turn the front foot out and bend that knee over the ankle.", "Stretch your arms out to the sides at shoulder height.", "Look over the front hand. Hold, then switch."],
  ["Back leg strong and straight.", "Shoulders relaxed."], ["Front knee caving in.", "Leaning over the front leg."], dose=SECS(30))
E("warrior-one", "Warrior I", "yoga", "Quadriceps", ["quads", "hipflexors"], ["shoulders"], [], B, ("lunge", {"kind": "warrior"}),
  ["Step one foot back, back foot turned out slightly.", "Bend the front knee over the ankle and raise your arms overhead.", "Hold, then switch."],
  ["Hips face forward.", "Lift through your fingertips."], ["Front knee past the toes.", "Arching the lower back."], dose=SECS(30))
E("chair-pose", "Chair pose", "yoga", "Quadriceps", ["quads", "glutes"], ["shoulders"], [], B, ("stretch", {"kind": "chair"}),
  ["Stand with feet together and raise your arms overhead.", "Bend your knees and sit back as if into a chair.", "Hold, weight in your heels."],
  ["Chest lifted.", "Knees behind your toes."], ["Arching the back.", "Heels lifting."], dose=SECS(30))
E("boat-pose", "Boat pose", "yoga", "Abs", ["abs", "hipflexors"], [], [], I, ("stretch", {"kind": "boat"}),
  ["Sit and lean back slightly with a straight back.", "Lift your legs (bent or straight) and reach your arms forward.", "Balance on your sit bones and hold."],
  ["Bent knees make it easier.", "Chest up."], ["Rounding the back.", "Holding the breath."], dose=SECS(30))
E("bridge-pose", "Bridge pose", "yoga", "Glutes", ["glutes"], ["hamstrings", "chest"], [], B, ("bridge",),
  ["Lie on your back, knees bent, feet flat.", "Lift your hips and roll your shoulders underneath you.", "Hold, breathing evenly, then roll down slowly."],
  ["Knees point forward.", "Press through your feet."], ["Knees falling out.", "Turning the head."], dose=SECS(30))

# ---------------------------------------------------------------------------------------------- Hybrid, Hyrox, CrossFit, more
E("run", "Run", "cardio", "Cardio", ["cardio", "quads"], ["calves", "hamstrings", "glutes"], ["run"], B, ("cardio", {"kind": "run", "outdoor": True}),
  ["Start at an easy pace you could talk at.", "Land softly under your hips with short, quick steps.", "Arms swing forward and back, not across your body."],
  ["Tall posture, eyes ahead.", "For intervals, go hard on the work part and easy on the rest."], ["Overstriding: landing far in front on the heel.", "Starting too fast."],
  dose=SECS(600), alias=["Running", "Outdoor run", "Jog", "Run 1 km", "1 km run"])
E("sprint", "Sprint", "hiit", "Cardio", ["cardio", "quads", "glutes"], ["hamstrings", "calves"], ["run"], I, ("cardio", {"kind": "run", "outdoor": True, "fast": True}),
  ["Warm up well first.", "Lean slightly forward and drive your knees and arms hard.", "Run fast for the set time or distance, then walk back to recover."],
  ["Stay on the balls of your feet.", "Fast, relaxed face and hands."], ["Sprinting without a warm-up.", "Reaching with the feet."],
  dose=SECS(20), alias=["Sprints", "Shuttle run", "Shuttle sprint"])
E("brisk-walk", "Brisk walk", "cardio", "Cardio", ["cardio"], ["calves", "glutes", "quads"], [], B, ("cardio", {"kind": "run", "outdoor": True, "walk": True}),
  ["Walk at a pace that makes you breathe a little faster.", "Swing your arms and push off your back foot.", "Keep going for the full time."],
  ["You should be able to talk, but not sing.", "Comfortable shoes."], ["Strolling too slowly to raise the heart rate.", "Hunching over a phone."],
  dose=SECS(1200), alias=["Walk", "Walking", "Brisk walking"])
E("ski-erg", "SkiErg", "cardio", "Cardio", ["cardio", "lats", "triceps"], ["abs", "shoulders", "glutes"], ["skierg"], I, ("cardio", {"kind": "ski"}),
  ["Stand tall facing the machine, a handle in each hand, arms high.", "Pull the handles down past your hips, hinging at the hips and bending the knees a little.",
   "Let the arms rise again as you stand back up, and repeat in a steady rhythm."],
  ["The power comes from the hips and lats, not just the arms.", "Breathe out on each pull."], ["Squatting deep instead of hinging.", "Pulling only with the arms."],
  dose=SECS(300), alias=["Ski erg", "Ski", "Ski ergometer"])
E("air-bike", "Air bike", "hiit", "Cardio", ["cardio", "quads"], ["shoulders", "back", "glutes"], ["air_bike"], I, ("cardio", {"kind": "bike"}),
  ["Set the seat so your leg is nearly straight at the bottom.", "Push and pull the handles while you pedal.", "The harder you go, the harder it gets."],
  ["Great for short hard intervals.", "Count calories or watts for each round."], ["Seat too low.", "Using only the legs."],
  dose=SECS(600), alias=["Assault bike", "Echo bike", "Fan bike", "Air bike calories"])
E("sled-pull", "Sled pull", "hiit", "Back", ["back", "hamstrings", "glutes"], ["biceps", "forearms", "cardio"], ["sled"], I, ("cardio", {"kind": "sledpull"}),
  ["Face the sled holding the rope, feet braced, leaning back a little.", "Pull the rope in hand over hand, keeping your back straight.",
   "When the sled reaches you, walk back and go again."],
  ["Sit back into your legs and use your whole body.", "Keep the rope moving."], ["Rounding the back.", "Pulling only with the arms."], alias=["Rope sled pull"])
E("burpee-broad-jump", "Burpee broad jump", "hiit", "Full Body", ["cardio", "quads", "chest"], ["glutes", "shoulders"], [], I, ("cardio", {"kind": "burpeebroad"}),
  ["Do a burpee: chest to the floor, then feet back under you.", "From the squat, jump forward as far as you can with both feet.", "Land softly and go straight into the next burpee."],
  ["Steady rhythm beats big jumps you can't keep up.", "Land with soft knees."], ["Landing with straight legs.", "Jumping before the feet are under you."],
  alias=["Burpee broad jumps"])
E("sandbag-lunge", "Sandbag walking lunge", "strength", "Quadriceps", ["quads", "glutes"], ["hamstrings", "abs"], ["sandbag"], I, ("lunge", {"kind": "walking", "load": "bag"}),
  ["Rest a sandbag across your shoulders behind your neck.", "Step forward and lower until the back knee nearly touches the floor.", "Push up and step straight into the next lunge."],
  ["Chest up, stomach tight.", "Front knee follows your toes."], ["Short steps.", "Back knee slamming the floor."], alias=["Sandbag lunges", "Sandbag lunge"])
E("double-under", "Double-under", "cardio", "Cardio", ["cardio", "calves"], ["shoulders", "forearms"], ["jump_rope"], A, ("cardio", {"kind": "skip", "fast": True}),
  ["Jump a little higher than for normal skipping.", "Spin the rope fast with the wrists so it passes twice under your feet per jump.", "Stay relaxed and keep your elbows close."],
  ["Practise single-double-single first.", "Wrists, not arms."], ["Bending the knees to buy time.", "Arms flying out."], dose=SECS(30), alias=["Double unders", "DU"])
E("toes-to-bar", "Toes-to-bar", "core", "Abs", ["abs", "hipflexors"], ["lats", "forearms"], ["pullup_bar"], A, ("pullUp", {"kind": "toes"}),
  ["Hang from a bar, hands shoulder-width.", "Press the bar down and swing your legs up until your toes touch it.", "Lower with control and repeat."],
  ["Hanging knee raises first if this is too hard.", "Keep the arms straight."], ["Big swings with no control.", "Letting go too early when tired."], alias=["T2B"])
E("devil-press", "Dumbbell devil press", "hiit", "Full Body", ["shoulders", "glutes", "cardio"], ["chest", "hamstrings"], ["dumbbell"], A, ("cardio", {"kind": "burpee", "load": "db"}),
  ["Hands on two dumbbells, do a burpee down to the floor.", "Jump your feet in, hinge with a flat back.", "Swing the dumbbells from between your legs straight overhead in one move."],
  ["Hips do the work.", "Light dumbbells until it flows."], ["Rounding the back on the swing.", "Pressing with the arms only."], alias=["Devil press"])
E("dumbbell-snatch", "Dumbbell snatch", "olympic", "Full Body", ["glutes", "shoulders", "hamstrings"], ["traps", "abs"], ["dumbbell"], I, ("olympic", {"kind": "snatch", "load": "db"}),
  ["Dumbbell between your feet, hinge down and grip it with one hand.", "Drive up through the legs and hips, pulling the dumbbell close to your body.",
   "Punch it straight overhead in one move and stand tall. Lower and switch hands."],
  ["Jump, then punch.", "Arm straight and locked at the top."], ["Pressing it up slowly.", "Rounding the back at the bottom."], alias=["DB snatch", "Alternating dumbbell snatch"])
E("kettlebell-snatch", "Kettlebell snatch", "kettlebell", "Full Body", ["glutes", "shoulders"], ["hamstrings", "forearms"], ["kettlebell"], A, ("olympic", {"kind": "snatch", "load": "kb"}),
  ["Swing the kettlebell back between your legs with one hand.", "Drive the hips forward and guide it up close to your body.", "Punch your hand through so it lands softly overhead, arm locked."],
  ["Learn swings and cleans first.", "Loose grip, punch at the top."], ["Bell banging the wrist.", "Using the arm instead of the hips."], alias=["KB snatch"])
E("hang-power-clean", "Hang power clean", "olympic", "Full Body", ["glutes", "hamstrings", "traps"], ["quads", "shoulders"], ["barbell"], I, ("olympic", {"kind": "hang"}),
  ["Stand with the bar at your thighs, hands just outside your legs.", "Hinge until the bar is above your knees.",
   "Jump with the hips, shrug, and pull yourself under the bar to catch it on your shoulders, elbows high."],
  ["Bar stays close.", "Fast elbows."], ["Curling the bar up with the arms.", "Catching it with low elbows."], alias=["Hang clean"])
E("clean-and-jerk", "Clean and jerk", "olympic", "Full Body", ["glutes", "quads", "shoulders"], ["traps", "triceps", "abs"], ["barbell"], A, ("olympic", {"kind": "jerk"}),
  ["Clean the bar from the floor to your shoulders.", "Stand tall, dip a little at the knees, then drive the bar up.", "Split your feet as you push under it, arms locked, then bring the feet together."],
  ["Learn it with a coach and a light bar.", "Dip straight down, not forward."], ["Pressing out the jerk slowly.", "Leaning back in the dip."], alias=["Clean & jerk"])
E("overhead-squat", "Overhead squat", "strength", "Quadriceps", ["quads", "glutes", "shoulders"], ["abs", "lowerback"], ["barbell"], A, ("squat", {"arms": "up", "load": "bb"}),
  ["Hold a bar overhead with a wide grip, arms locked.", "Squat down keeping the bar over the middle of your feet.", "Stand back up, arms straight the whole time."],
  ["Start with a PVC pipe or empty bar.", "Push up into the bar."], ["Bar drifting forward.", "Elbows bending."], alias=["OHS"])
E("dumbbell-thruster", "Dumbbell thruster", "hiit", "Full Body", ["quads", "shoulders"], ["glutes", "triceps", "cardio"], ["dumbbell"], I, ("press", {"thruster": True, "load": "db"}),
  ["Hold dumbbells at your shoulders.", "Squat down, then drive up hard.", "Use that drive to press the dumbbells overhead. Lower them to your shoulders as you squat again."],
  ["One smooth move.", "Elbows up in the squat."], ["Pausing between squat and press.", "Half squats."], alias=["DB thruster"])
E("kettlebell-farmers-carry", "Kettlebell farmer's carry", "strength", "Full Body", ["forearms", "traps"], ["abs", "glutes"], ["kettlebell"], B, ("cardio", {"kind": "farmer", "load": "kb"}),
  ["Pick up a kettlebell in each hand.", "Stand tall, shoulders back and down.", "Walk with short, quick steps for the distance or time."],
  ["Squeeze the handles hard.", "Don't let them swing."], ["Leaning to one side.", "Shrugging up."], alias=["Kettlebell carry", "Farmers carry"])
E("sandbag-carry", "Sandbag bear-hug carry", "strength", "Full Body", ["abs", "back", "forearms"], ["glutes", "quads"], ["sandbag"], I, ("cardio", {"kind": "farmer", "load": "bag"}),
  ["Squat down and hug the sandbag to your chest.", "Stand up tall and lock your arms around it.", "Walk for the distance or time."],
  ["Breathe into a tight stomach.", "Short steps."], ["Rounding the back to lift it.", "Holding the breath the whole way."], alias=["Bear-hug carry", "Sandbag carry"])
E("ring-row", "Ring or TRX row", "bodyweight", "Back", ["back", "lats"], ["biceps", "abs"], ["rings"], B, ("row", {"kind": "inverted", "straps": True}),
  ["Hold the rings or straps and walk your feet forward, body straight.", "Pull your chest to your hands, squeezing the shoulder blades.", "Lower with control."],
  ["The more upright, the easier.", "Body stays in one line."], ["Hips sagging.", "Shrugging."], alias=["TRX row", "Suspension row", "Ring row"])
E("ring-dip", "Ring dip", "bodyweight", "Triceps", ["triceps", "chest"], ["shoulders", "abs"], ["rings"], A, ("dip", {"straps": True}),
  ["Support yourself on the rings, arms straight, rings by your sides.", "Lower until your shoulders are just below your elbows.", "Press back up and turn the rings out at the top."],
  ["Bar dips first.", "Keep the rings close."], ["Rings drifting wide.", "Going too deep too soon."])
E("pistol-squat", "Pistol squat", "bodyweight", "Quadriceps", ["quads", "glutes"], ["abs", "calves"], [], A, ("squat", {"pistol": True}),
  ["Stand on one leg, the other held out in front.", "Squat down on the standing leg, arms forward to balance.", "Stand back up without the other foot touching down."],
  ["Hold a doorframe or sit to a box to learn it.", "Heel stays down."], ["Knee caving in.", "Dropping to the bottom with no control."], alias=["Single-leg squat"])
E("band-straight-arm-pulldown", "Band straight-arm pulldown", "strength", "Back", ["lats"], ["triceps", "abs"], ["band"], B, ("pullUp", {"kind": "straightarm", "band": True}),
  ["Anchor a band high and hold it with straight arms in front of you.", "Pull it down to your thighs, arms straight.", "Let it rise slowly and repeat."],
  ["Stand tall with a slight lean.", "Feel it in the lats, under the armpits."], ["Bending the elbows.", "Arching the back."], alias=["Band pulldown"])
E("wall-drive", "Wall drive", "hiit", "Full Body", ["quads", "glutes", "calves"], ["shoulders", "cardio"], [], B, ("cardio", {"kind": "sled", "wall": True}),
  ["Lean into a wall with straight arms, body at an angle.", "Drive your knees up fast, one after the other, like pushing a sled.", "Keep the body straight and push for the time."],
  ["A sled push drill with no sled.", "Drive through the balls of the feet."], ["Hips piking up.", "Standing too upright."], dose=SECS(30), alias=["Sled push drill", "Wall run"])
E("kettlebell-deadlift", "Kettlebell deadlift", "kettlebell", "Hamstrings", ["hamstrings", "glutes"], ["lowerback", "forearms"], ["kettlebell"], B, ("hinge", {"load": "kb"}),
  ["Stand with the kettlebell between your feet.", "Push your hips back, flat back, and grip the handle.", "Stand up tall by driving your hips forward, then lower it the same way."],
  ["Hips back, not knees forward.", "Lats tight."], ["Rounding the back.", "Squatting it up."], alias=["KB deadlift"])
E("sit-to-stand", "Sit-to-stand", "bodyweight", "Quadriceps", ["quads", "glutes"], ["abs"], ["bench"], B, ("squat", {"chair": True}),
  ["Sit near the front of a sturdy chair, feet flat.", "Lean forward a little and stand up without using your hands.", "Sit back down slowly."],
  ["Use your hands only if you need to.", "Stand all the way up."], ["Dropping into the chair.", "Knees caving in."], alias=["Chair stand", "Chair squat"])

# --------------------------------------------------------------------------------------- Coach programs (part 74, 22 Dec 2026)
E("elliptical", "Elliptical", "cardio", "Cardio", ["cardio", "quads", "glutes"], ["hamstrings", "chest", "back"], ["machine"], B, ("cardio", {"kind": "elliptical"}),
  ["Step onto the pedals and hold the moving handles.", "Push and pull the handles as your feet travel in a smooth oval.", "Stand tall and keep a steady rhythm for the time."],
  ["Lower the resistance if your form or breathing slips.", "Whole foot on the pedal."], ["Leaning on the handles.", "Bouncing on the toes."], alias=["Cross trainer", "Elliptical trainer"])
E("hack-squat", "Hack squat", "machine", "Quadriceps", ["quads", "glutes"], ["hamstrings", "adductors"], ["machine"], I, ("machine", {"kind": "hack"}),
  ["Stand on the platform with your back flat on the pad and your shoulders under the pads.", "Release the safety and lower yourself by bending your knees, as deep as stays pain-free.",
   "Press through your whole foot to straighten your legs without locking your knees hard."],
  ["Feet about shoulder-width, a little forward on the platform.", "Keep your lower back on the pad."], ["Heels lifting.", "Knees caving in.", "Locking out hard at the top."], alias=["Hack squats", "Machine hack squat"])
E("seated-leg-curl", "Seated leg curl", "machine", "Hamstrings", ["hamstrings"], ["calves"], ["machine"], B, ("machine", {"kind": "seatcurl"}),
  ["Sit with the pad on top of your thighs and the lower pad behind your ankles.", "Curl your heels down and back under the seat.", "Return slowly until your legs are almost straight."],
  ["Control both ways.", "Keep your hips on the seat."], ["Lifting the hips.", "Letting the weight drop back."], alias=["Seated hamstring curl", "Leg curl (seated)"])
E("chest-supported-row", "Chest-supported T-bar row", "strength", "Back", ["back", "lats"], ["biceps", "shoulders"], ["machine"], I, ("row", {"kind": "chestsup"}),
  ["Lie chest-down on the incline pad and take the handles with straight arms.", "Pull your elbows back until the handles reach your lower chest.", "Squeeze your shoulder blades, then lower with control."],
  ["Chest stays on the pad.", "Lead with your elbows."], ["Lifting the chest off the pad.", "Shrugging the shoulders up."], alias=["T-bar row", "Chest supported row", "Incline T-bar row"])
E("reverse-pec-deck", "Reverse pec deck", "machine", "Shoulder", ["shoulders"], ["back", "traps"], ["machine"], B, ("fly", {"kind": "pullapart"}),
  ["Sit facing the pad and hold the handles in front of you, arms long.", "Open your arms out wide in an arc through your rear delts.", "Pause, then bring them back slowly."],
  ["Soft elbows that don't bend more.", "Shoulders down, away from your ears."], ["Shrugging.", "Swinging the weight."], alias=["Rear delt machine", "Reverse fly machine", "Rear pec deck"])
E("thoracic-rotation", "Thoracic rotation", "mobility", "Back", ["back"], ["obliques", "shoulders"], [], B, ("stretch", {"kind": "thoracic"}),
  ["On hands and knees, place one hand behind your head.", "Turn your upper back to open that elbow up towards the ceiling, eyes following.", "Bring it back down under control. Finish the reps, then switch sides."],
  ["Hips stay still over the knees.", "Turn from the upper back, not the lower back."], ["Shifting the hips.", "Forcing the range."], alias=["Thoracic rotations", "Open book rotation", "T-spine rotation"])
E("ankle-rock", "Ankle mobility rock", "mobility", "Calves", ["calves"], [], [], B, ("stretch", {"kind": "ankle"}),
  ["Half-kneel with the front foot flat on the floor.", "Rock your front knee forward over your toes, keeping the heel down.", "Rock back and repeat, then switch legs."],
  ["Heel stays on the floor.", "Move only as far as is comfortable."], ["Lifting the heel.", "Letting the knee drop inwards."], alias=["Ankle dorsiflexion mobilisation", "Ankle mobility rocks", "Knee-to-wall ankle mobility"])
E("hip-90-90", "90/90 hip rotation", "mobility", "Glutes", ["glutes"], ["hipflexors", "adductors"], [], B, ("stretch", {"kind": "ninety"}),
  ["Sit on the floor with both knees bent and your hands behind you.", "Let both knees drop to one side so each leg makes a 90° angle.", "Lift and swing your knees over to the other side, chest tall."],
  ["Move slowly.", "Don't force the end range."], ["Slumping the back.", "Bouncing into the floor."], alias=["90-90 hip switch", "Hip 90/90", "90/90 hip switches"])
E("pallof-press", "Pallof press", "core", "Abs", ["abs", "obliques"], ["shoulders"], ["cable"], B, ("core", {"kind": "pallof"}),
  ["Stand side-on to a cable set at chest height and hold the handle at your chest with both hands.", "Press it straight out in front of you without letting your body turn.", "Hold for a moment, then bring it back to your chest. Finish the reps, then face the other way."],
  ["Brace as if someone might push you.", "Hips and shoulders stay square."], ["Twisting towards the cable.", "Standing too close to feel the pull."], alias=["Pallof", "Cable anti-rotation press"])

for e in LIB:
    assert e["type"] in {"strength", "bodyweight", "cardio", "hiit", "plyometric", "core", "mobility", "stretch", "yoga", "olympic", "kettlebell", "machine"}, e["id"]
ids = [e["id"] for e in LIB]
assert len(ids) == len(set(ids)), "duplicate ids"
OUT.parent.mkdir(parents=True, exist_ok=True)
OUT.write_text(json.dumps(LIB, ensure_ascii=False, separators=(",", ":")))
print(f"wrote {OUT} ({len(LIB)} exercises, {OUT.stat().st_size // 1024} KB)")
