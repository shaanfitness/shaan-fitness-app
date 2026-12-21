"""The exercise library, Train now and packaged foods, against the local test stack: browse and filter the library, open an
exercise's how-to; make a no-equipment workout, play it set by set and save it; make an own plan from a home kit (its
exercises keep their library figure); scan a packaged food that Open Food Facts knows and one it doesn't (added from the
label), and log both. Open Food Facts is answered by a stand-in here.
Usage: python3 scripts/e2e-library.py <base-url> <out-dir>"""
import json
import re
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-library")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []
step = 0
ANDROID = "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"
LIB = {e["id"]: e for e in json.loads((Path(__file__).resolve().parent.parent / "src/data/exercises.json").read_text())}


def sql(q: str) -> str:
    return subprocess.check_output(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-Atc", q]).decode().strip()


def ean(body: str) -> str:
    d = [int(x) for x in body][::-1]
    return body + str((10 - sum(x * (3 if i % 2 == 0 else 1) for i, x in enumerate(d)) % 10) % 10)


KNOWN, UNKNOWN = ean("890123400001"), ean("890123400002")
OFF = {"found": True, "code": KNOWN, "name": "Rolled Oats", "brand": "Test Mills", "pack": "1 kg", "serving_label": "40 g", "serving_qty": 40, "unit": "g",
       "per100": {"calories": 389, "protein": 13.2, "carbs": 66, "fats": 7, "fibre": 10, "sugar": 1}, "image": None, "veg": True, "source": "Open Food Facts"}


def type_mode(dlg):
    # The test browser has no camera: the scanner falls back to typing (or we switch to it).
    try:
        dlg.get_by_label("Barcode numbers").wait_for(timeout=3000)
    except Exception:
        dlg.get_by_role("button", name="Type the numbers instead").click()


def shot(page, name, full=False):
    global step
    step += 1
    page.screenshot(path=str(OUT / f"{step:02d}-{name}.png"), full_page=full)


def watch(pg):
    pg.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    pg.on("console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and errors.append(f"console: {m.text[:200]}"))
    pg.on("response", lambda r: r.status >= 400 and "/auth/v1/token" not in r.url and errors.append(f"{r.status} {r.request.method} {r.url[:160]}"))


ROHIT = sql("select id from members where email = 'member@example.com'")
STUDIO = "00000000-0000-4000-8000-000000000001"
sql(f"delete from workout_sessions where member_id = '{ROHIT}'")
sql(f"delete from workout_plans where owner_member_id = '{ROHIT}'")
sql(f"delete from food_logs where member_id = '{ROHIT}' and name ilike any (array['%oats%', '%protein crunch%'])")
sql(f"delete from foods where barcode in ('{KNOWN}', '{UNKNOWN}')")


def deck_to(dk, key, n=40):
    """Next, card by card, until the deck shows the card `key` (forms ask one card at a time)."""
    for _ in range(n):
        cur = dk.get_attribute("data-deck-at")
        if cur == key:
            return
        dk.locator("[data-deck-next]").click()
        expect(dk).not_to_have_attribute("data-deck-at", cur)
    raise AssertionError(f"the deck never reached {key}")


def make_week(b, kit=None):
    """The workout maker's cards (goals, level, days, equipment), then Make my week; or Make my week again once made."""
    dk = b.locator("[data-deck=workout]")
    if dk.count() == 0:
        b.locator("[data-make-plan]").click()
        return
    deck_to(dk, "kit")
    if kit:
        b.locator(f'[data-kit-preset="{kit}"]').click()
    dk.locator("[data-deck-next]").click()
    expect(b.locator("[data-own-item]").first).to_be_visible()


def only_goal(scope, g):
    """Leaves one goal picked in the goals picker (part 52: up to three)."""
    if scope.locator("[data-own-change]").count():
        scope.locator("[data-own-change]").click()
    pk = scope.locator("[data-goals-picker]").first
    b = pk.locator(f"[data-goal={g}]")
    expect(b).to_be_visible(timeout=20000)
    if b.get_attribute("aria-pressed") != "true":
        b.click()
    for other in pk.locator("[data-goal][aria-pressed=true]").evaluate_all("els => els.map(e => e.dataset.goal)"):
        if other != g:
            pk.locator(f"[data-goal={other}]").click()
    expect(pk.locator("[data-goal][aria-pressed=true]")).to_have_count(1)

with sync_playwright() as p:
    browser = p.chromium.launch()
    ctx = browser.new_context(viewport={"width": 390, "height": 844}, user_agent=ANDROID, is_mobile=True, has_touch=True)
    ctx.route("**/food/barcode/**", lambda route: route.fulfill(status=200, content_type="application/json",
              body=json.dumps(OFF if route.request.url.endswith(KNOWN) else {"found": False, "code": UNKNOWN})))
    page = ctx.new_page()
    watch(page)
    page.goto(BASE + "/login")
    page.fill("#email", "member@example.com")
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url("**/app")
    page.evaluate("localStorage.removeItem('sf.kit'); localStorage.removeItem('sf.train')")

    # The library: every exercise, filters, a how-to.
    page.goto(BASE + "/app/library")
    expect(page.get_by_text(f"{len(LIB)} exercises")).to_be_visible()
    expect(page.locator("[data-library] li").first.locator("svg g line").first).to_be_attached()
    page.get_by_role("button", name="Cardio & HIIT").click()
    n_cardio = sum(1 for e in LIB.values() if e["type"] in ("cardio", "hiit", "plyometric"))
    expect(page.get_by_text(f"{n_cardio} exercises")).to_be_visible()
    page.get_by_role("button", name="All", exact=True).click()
    page.get_by_role("textbox", name="Search exercises or muscles").fill("goblet")
    page.locator("[data-ex='goblet-squat']").click()
    sheet = page.locator("dialog[open]")
    expect(sheet.locator("[data-exercise='goblet-squat']")).to_be_visible()
    expect(sheet.get_by_role("heading", name="How to do it")).to_be_visible()
    expect(sheet.locator("ol li")).to_have_count(len(LIB["goblet-squat"]["steps"]))
    expect(sheet).to_contain_text("Quads")
    sheet.get_by_role("button", name="Slow motion").click()
    expect(sheet.get_by_role("button", name="Normal speed")).to_be_visible()
    expect(sheet).not_to_contain_text("in English for now")
    shot(page, "how-to")
    page.keyboard.press("Escape")

    # In Telugu, the steps, tips and mistakes are in Telugu (part 58).
    TE = json.loads((Path(__file__).resolve().parent.parent / "src/data/exercises-te.json").read_text())
    page.evaluate("localStorage.setItem('sf.lang', 'te')")
    page.reload()
    page.locator("[data-ex='goblet-squat']").click()
    sheet = page.locator("dialog[open]")
    expect(sheet.locator("ol li").first).to_contain_text(TE["goblet-squat"]["s"][0], timeout=10000)
    expect(sheet).to_contain_text(TE["goblet-squat"]["c"][0])
    expect(sheet).to_contain_text(TE["goblet-squat"]["m"][0])
    expect(sheet).not_to_contain_text("Hold a kettlebell")
    expect(sheet).not_to_contain_text("ఇంగ్లీష్‌లోనే")
    shot(page, "how-to-telugu")
    page.keyboard.press("Escape")
    page.evaluate("localStorage.setItem('sf.lang', 'en')")
    page.reload()
    page.get_by_role("textbox", name="Search exercises or muscles").fill("")
    page.get_by_role("button", name="My equipment").click()
    page.locator("dialog[open]").get_by_role("button", name=re.compile("^No equipment")).click()
    page.locator("dialog[open]").get_by_role("button", name="Show my exercises").click()
    n_none = sum(1 for e in LIB.values() if set(e["equip"]) <= {"run"})   # "No equipment" counts space to run
    expect(page.get_by_text(f"{n_none} exercises")).to_be_visible()
    expect(page.locator("[data-ex='barbell-bench-press']")).to_have_count(0)
    shot(page, "library-no-equipment")

    # Train now: lower body, 10 minutes, no equipment.
    page.goto(BASE + "/app/train")
    tr = page.locator("[data-deck=train]")
    expect(tr).to_have_attribute("data-deck-at", "style")
    tr.locator("[data-deck-next]").click()
    expect(tr).to_have_attribute("data-deck-at", "focus")
    tr.get_by_role("radio", name=re.compile("^Lower body")).click()            # a choice moves on by itself
    expect(tr).to_have_attribute("data-deck-at", "time")
    tr.get_by_role("radio", name="10 min").click()
    expect(tr).to_have_attribute("data-deck-at", "level")
    tr.locator("[data-deck-next]").click()
    expect(tr).to_have_attribute("data-deck-at", "kit")
    tr.get_by_role("button", name=re.compile("^No equipment")).click()
    shot(page, "train-cards")
    tr.get_by_role("button", name="Make my workout").click()
    items = page.locator("[data-session-item]")
    expect(items.first).to_be_visible()
    ids = items.evaluate_all("els => els.map(e => e.dataset.sessionItem)")
    assert ids and all(set(LIB[i]["equip"]) <= {"run"} for i in ids), f"no-equipment workout: {ids}"
    assert any(LIB[i]["part"] in ("Quadriceps", "Glutes", "Hamstrings", "Calves") for i in ids), "a lower-body workout"
    shot(page, "train-plan", full=True)
    items.nth(2).get_by_role("button", name=re.compile("^Swap")).click()
    page.locator("[data-start]").click()
    expect(page.locator("[data-player]")).to_be_visible()
    shot(page, "player")
    typed = False
    for _ in range(60):
        if page.locator("[data-train-done]").count():
            break
        if page.locator("[data-skip-rest]").count():
            page.locator("[data-skip-rest]").click()
        elif page.locator("[data-done-set]").count():
            if not typed and page.locator("[data-train-reps]").count():
                page.locator("[data-train-reps]").fill("14")   # the workout logger: the reps actually done
                shot(page, "player-reps")
                typed = True
            page.locator("[data-done-set]").click()
    expect(page.locator("[data-train-done]")).to_be_visible()
    shot(page, "train-done")
    page.locator("[data-save-session]").click()
    expect(page.get_by_text("Saved. It counts in your week.")).to_be_visible()
    assert sql(f"select count(*) from workout_sessions where member_id = '{ROHIT}'") == "1"
    assert int(sql(f"select jsonb_array_length(items) from workout_sessions where member_id = '{ROHIT}'")) >= 3
    assert typed and sql(f"select count(*) from set_logs where member_id = '{ROHIT}' and reps = 14 and session_id is not null") == "1", "the typed reps are kept"
    assert int(sql(f"select count(*) from set_logs where member_id = '{ROHIT}' and session_id is not null")) >= 3, "every finished set is kept"

    # Own plan from a home kit: library exercises with figures and how-to.
    page.goto(BASE + "/app/plan?tab=workout")
    page.locator("[data-own-cta='workout']").get_by_role("button", name=re.compile("^(Make your own|My) workout plan")).click()
    b = page.locator("[data-workout-builder]")
    only_goal(b, "muscle")
    make_week(b, kit="home")
    expect(b.locator("[data-own-item]").first).to_be_visible()
    first = b.locator("[data-own-item]").first
    expect(first.locator("svg.mv")).to_be_attached()
    first.get_by_role("button", name=re.compile("^How to do")).click()
    expect(page.locator("dialog[open] [data-exercise]")).to_be_visible()
    shot(page, "plan-builder-howto")
    page.keyboard.press("Escape")
    expect(page.locator("dialog[open] [data-exercise]")).to_have_count(0)
    expect(b).to_be_visible()
    b.locator("[data-save-plan]").click()
    expect(page.get_by_text("Your workout plan is saved.")).to_be_visible()
    keys = sql(f"select string_agg(coalesce(i.library_key, '-'), ',') from workout_plan_items i join workout_plans p on p.id = i.plan_id where p.owner_member_id = '{ROHIT}'").split(",")
    assert keys and all(k in LIB for k in keys), f"plan items keep their library exercise: {keys}"
    home = {"dumbbell", "band", "bench", "box", "jump_rope"}
    assert all(set(LIB[k]["equip"]) <= home for k in keys), "only home kit"
    expect(page.locator("main").locator("button[aria-label^='How to do']").first).to_be_visible()
    shot(page, "plan-with-figures", full=True)

    # Packaged foods: a known product (Open Food Facts), then one added from its label.
    page.goto(BASE + "/app/track")
    page.get_by_role("button", name="Add food").first.click()
    dlg = page.locator("dialog[open]")
    dlg.locator("[data-scan-food]").click()
    type_mode(dlg)
    dlg.get_by_label("Barcode numbers").fill(KNOWN[:-1] + str((int(KNOWN[-1]) + 1) % 10))
    dlg.get_by_role("button", name="Find this product").click()
    expect(dlg.get_by_text("Those numbers aren’t a full barcode")).to_be_visible()
    dlg.get_by_label("Barcode numbers").fill(KNOWN)
    dlg.get_by_role("button", name="Find this product").click()
    expect(dlg.locator("[data-off-product]")).to_contain_text("Test Mills Rolled Oats")
    shot(page, "scan-known")
    dlg.locator("[data-add-off]").click()
    expect(dlg.get_by_text("Test Mills Rolled Oats")).to_be_visible()
    expect(dlg.get_by_label(re.compile("^Amount"))).to_have_value("40")
    dlg.get_by_role("button", name="Add", exact=True).click()
    expect(page.get_by_text(re.compile("Added to"))).to_be_visible()
    row = sql(f"select round(l.calories)::int || '|' || f.source from food_logs l join foods f on f.id = l.food_id where l.member_id = '{ROHIT}' and f.barcode = '{KNOWN}'")
    assert row == "156|off", row
    page.get_by_role("button", name="Add food").first.click()
    dlg = page.locator("dialog[open]")
    dlg.locator("[data-scan-food]").click()
    type_mode(dlg)
    dlg.get_by_label("Barcode numbers").fill(UNKNOWN)
    dlg.get_by_role("button", name="Find this product").click()
    form = dlg.locator("[data-label-form]")
    expect(form).to_contain_text(UNKNOWN)
    form.get_by_label("Product name").fill("Protein Crunch")
    form.get_by_label("Brand").fill("Test Bars")
    form.get_by_role("button", name="Per serving").click()
    form.get_by_label(re.compile("^One serving")).fill("50")
    form.get_by_label("Calories (kcal)").fill("200")
    form.get_by_label("Protein (g)").fill("20")
    shot(page, "scan-label")
    form.locator("[data-add-label]").click()
    expect(dlg.get_by_text("Test Bars Protein Crunch")).to_be_visible()
    dlg.get_by_role("button", name="Add", exact=True).click()
    expect(page.get_by_text(re.compile("Added to"))).to_be_visible()
    f = sql(f"select calories::int || '|' || protein::int || '|' || quantity::int || '|' || serving_qty::int || '|' || source || '|' || is_verified from foods where barcode = '{UNKNOWN}'")
    assert f == "400|40|100|50|member|false", f
    shot(page, "food-logged", full=True)

    # Quick add, saving a meal, and adding it again in one tap (part 45).
    page.get_by_role("button", name="Add food").first.click()
    dlg = page.locator("dialog[open]")
    expect(dlg.locator("[data-recent-foods]")).to_contain_text("Test Bars Protein Crunch")
    dlg.locator("[data-quick-add]").click()
    dlg.get_by_label("Calories (kcal)").fill("250")
    shot(page, "quick-add")
    dlg.get_by_role("button", name="Add", exact=True).click()
    expect(page.get_by_text(re.compile("Added to")).first).to_be_visible()
    assert sql(f"select count(*) from food_logs where member_id = '{ROHIT}' and name = 'Quick add' and calories = 250") == "1"
    page.locator("[data-save-meal-open]").first.click()
    dlg = page.locator("dialog[open]")
    dlg.get_by_label("Name").fill("My test breakfast")
    dlg.locator("[data-save-meal]").click()
    expect(page.get_by_text("My test breakfast saved")).to_be_visible()
    before = int(sql(f"select count(*) from food_logs where member_id = '{ROHIT}' and date = app.today('{STUDIO}')"))
    page.get_by_role("button", name="Add food").first.click()
    dlg = page.locator("dialog[open]")
    expect(dlg.locator("[data-saved-meals]")).to_contain_text("My test breakfast")
    shot(page, "saved-meals")
    dlg.locator("[data-saved-meal='My test breakfast']").click()
    expect(page.get_by_text(re.compile(r"My test breakfast: \d+ foods? added"))).to_be_visible()
    assert int(sql(f"select count(*) from food_logs where member_id = '{ROHIT}' and date = app.today('{STUDIO}')")) > before, "the saved meal was added"

    # The workout logger in the plan: last week 3 × 10 at 40 kg; today 3 × 8 at 45 kg is a new best.
    sql(f"update member_workouts set active = false where member_id = '{ROHIT}'")
    sql(f"insert into workout_plans (id, studio_id, name, goal, days_per_week) values ('00000000-0000-4000-8000-00000000e501', '{STUDIO}', 'Logger plan', 'Muscle Gain', 7)")
    sql(f"insert into workout_plan_items (studio_id, plan_id, day, seq, exercise_name, body_part, sets, reps, weight_kg) select '{STUDIO}', "
        f"'00000000-0000-4000-8000-00000000e501', d, 1, 'Barbell Bench Press', 'Chest', 3, 10, 40 from generate_series(1, 7) d")
    sql(f"insert into member_workouts (studio_id, member_id, plan_id, weekdays) values ('{STUDIO}', '{ROHIT}', '00000000-0000-4000-8000-00000000e501', '{{1,2,3,4,5,6,7}}')")
    sql(f"delete from set_logs where member_id = '{ROHIT}' and ex_key = 'barbell bench press'")
    sql(f"insert into set_logs (studio_id, member_id, date, ex_key, ex_name, part, set_no, kg, reps) select '{STUDIO}', '{ROHIT}', app.today('{STUDIO}') - 7, "
        f"'barbell bench press', 'Barbell Bench Press', 'Chest', g, 40, 10 from generate_series(1, 3) g")
    page.goto(BASE + "/app/plan?tab=workout")
    expect(page.locator("[data-ex-line]").first).to_contain_text("Last: 3 × 10 · 40 kg")
    page.locator("[data-log-sets='Barbell Bench Press']").first.click()
    logger = page.locator("[data-set-logger]")
    expect(logger.locator("[data-last]")).to_contain_text("3 × 10 · 40 kg")
    expect(logger.locator("[data-set-row]")).to_have_count(3)
    for i in range(3):
        row = logger.locator(f"[data-set-row='{i + 1}']")
        assert row.locator("[data-kg]").input_value() == "40", "kg filled from the plan and last time"
        row.locator("[data-kg]").fill("45")
        row.locator("[data-reps]").fill("8")
    shot(page, "logger-sets")
    logger.locator("[data-save-sets]").click()
    expect(page.get_by_text("New personal best! 45 kg · est. 1-rep max 57 kg")).to_be_visible()
    expect(page.locator("[data-ex-line]").first).to_contain_text("Today: 3 × 8 · 45 kg")
    assert sql(f"select sets_done || '|' || weight_kg from workout_logs where member_id = '{ROHIT}' and date = app.today('{STUDIO}') "
               f"and item_id in (select id from workout_plan_items where plan_id = '00000000-0000-4000-8000-00000000e501')") == "3|45.00", "ticked off"
    expect(page.get_by_role("checkbox", name=re.compile("Barbell Bench Press")).first).to_be_checked()
    page.locator("[data-log-sets='Barbell Bench Press']").first.click()
    logger.get_by_role("tab", name="History").click()
    expect(logger.locator("[data-ex-history] li")).to_have_count(2)
    expect(logger.locator("[data-ex-history] figure")).to_contain_text("Heaviest set")
    shot(page, "logger-history")
    page.keyboard.press("Escape")
    page.goto(BASE + "/app/analysis")
    expect(page.locator("[data-bests]")).to_contain_text("Barbell Bench Press")
    shot(page, "analysis-bests", full=True)

    # The owner checks the food Rohit added by barcode (part 43): from the notification's link to Verify.
    assert sql(f"select count(*) from staff_alerts where kind = 'food' and done_at is null and title = 'Food to check: Test Bars Protein Crunch'") == "1", "the desk is told"
    owner_ctx = browser.new_context(viewport={"width": 1280, "height": 860})
    owner = owner_ctx.new_page()
    watch(owner)
    owner.goto(BASE + "/login")
    owner.fill("#email", "shaanfitnessgym@gmail.com")
    owner.fill("#password", "local-test")
    owner.get_by_role("button", name="Sign in").click()
    owner.wait_for_url("**/dashboard")
    owner.goto(BASE + "/diets/foods?tab=check")
    card = owner.locator("[data-food-check='Test Bars Protein Crunch']")
    expect(card).to_contain_text(f"Barcode {UNKNOWN}")
    expect(card).to_contain_text("by Rohit")
    shot(owner, "food-check")
    card.locator("[data-verify-food]").click()
    expect(owner.get_by_text("Test Bars Protein Crunch verified")).to_be_visible()
    expect(card).to_have_count(0)
    assert sql(f"select is_verified from foods where barcode = '{UNKNOWN}'") == "t"
    assert sql(f"select done_at is not null from staff_alerts where kind = 'food' and title = 'Food to check: Test Bars Protein Crunch'") == "t", "closed"
    owner_ctx.close()

    # Telugu.
    page.evaluate("localStorage.setItem('sf.lang', 'te')")
    page.goto(BASE + "/app/train")
    expect(page.get_by_role("heading", name="ఇప్పుడు ట్రైన్ అవ్వండి")).to_be_visible()
    shot(page, "telugu")
    browser.close()

errors = [e for e in errors if "favicon" not in e]
print("\n".join(errors) if errors else "no errors")
print("library e2e: ok")
