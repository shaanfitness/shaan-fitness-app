"""Writes src/data/exercises-te.json: the exercise library's steps, tips and mistakes in Telugu (part 58), from
scripts/exercises_te/part*.py. Checks every exercise is there with as many lines as the English, and nothing extra.
Run after scripts/make-exercises.py. Usage: python3 scripts/make-exercises-te.py"""
import importlib.util
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EN = json.loads((ROOT / "src/data/exercises.json").read_text())
TE: dict = {}
for f in sorted((ROOT / "scripts/exercises_te").glob("part*.py")):
    spec = importlib.util.spec_from_file_location(f.stem, f)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    dup = set(TE) & set(mod.TE)
    assert not dup, f"{f.name}: already given {sorted(dup)}"
    TE.update(mod.TE)

problems = []
out = {}
ids = {e["id"] for e in EN}
for e in EN:
    t = TE.get(e["id"])
    if not t:
        problems.append(f"missing: {e['id']}")
        continue
    s, c, m = t
    for name, en, te in (("steps", e["steps"], s), ("cues", e["cues"], c), ("mistakes", e["mistakes"], m)):
        if len(en) != len(te):
            problems.append(f"{e['id']} {name}: {len(en)} in English, {len(te)} in Telugu")
        if any(not x.strip() for x in te):
            problems.append(f"{e['id']} {name}: an empty line")
    out[e["id"]] = {"s": s, "c": c, "m": m}
extra = sorted(set(TE) - ids)
if extra:
    problems.append(f"not in the library: {extra}")
if problems:
    print("\n".join(problems))
    sys.exit(1)
path = ROOT / "src/data/exercises-te.json"
path.write_text(json.dumps(out, ensure_ascii=False, separators=(",", ":")))
print(f"wrote {path.relative_to(ROOT)} ({len(out)} exercises, {path.stat().st_size // 1024} KB)")
