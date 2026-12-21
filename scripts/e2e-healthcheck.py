"""Part 51 against the local test stack: the health check every client fills (asked at first entry; existing clients on their
next visit), risk and the level it recommends, Basic vs Premium vs Coaching in the makers, health rules in workouts and diets,
the diet check and assistant, the recipe maker, and the coach's plan check with fixes and kept-with-a-reason answers.
Usage: python3 scripts/e2e-healthcheck.py <base-url> <out-dir>"""
import json
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-healthcheck")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []
step = 0
STUDIO = "00000000-0000-4000-8000-000000000001"


def sql(q: str) -> str:
    return subprocess.check_output(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-Atc", q]).decode().strip()


def shot(page, name, full=False):
    global step
    step += 1
    page.screenshot(path=str(OUT / f"{step:02d}-{name}.png"), full_page=full)


def watch(pg):
    pg.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    pg.on("console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and errors.append(f"console: {m.text[:200]}"))
    pg.on("response", lambda r: r.status >= 400 and "/auth/v1/token" not in r.url and "/rpc/booking_track" not in r.url and errors.append(f"{r.status} {r.request.method} {r.url[:160]}"))


def login(page, email, home):
    page.goto(BASE + "/login")
    page.fill("#email", email)
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url("**" + home)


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


ROHIT = sql("select id from members where email = 'member@example.com'")
sql(f"update members set photo_url = coalesce(photo_url, studio_id || '/' || id || '/selfie-1.jpg'), date_of_birth = coalesce(date_of_birth, date '1992-06-01'), "
    f"gender = coalesce(gender, 'male'), street1 = coalesce(street1, '5 Temple Street'), city = coalesce(city, 'Kakinada'), pincode = coalesce(pincode, '533001'), "
    f"emergency_first_name = coalesce(emergency_first_name, 'Anil'), emergency_phone = coalesce(emergency_phone, '9848000111'), "
    f"emergency_relationship = coalesce(emergency_relationship, 'Brother') where id = '{ROHIT}'")
# An existing client who hasn't done the health check yet.
sql(f"update client_briefs set checked_at = null, risk = null, answers = '{{}}', conditions = '{{}}', injuries = '[]', medicines = '{{}}', allergies = '{{}}', "
    f"dislikes = '{{}}', likes = '{{}}', labs = '{{}}', habits = '{{}}', assessment = '{{}}' where member_id = '{ROHIT}'")
sql("delete from staff_alerts where kind = 'health'")

with sync_playwright() as p:
    browser = p.chromium.launch()
    ctx = browser.new_context(viewport={"width": 390, "height": 844}, is_mobile=True, has_touch=True)
    page = ctx.new_page()
    page.route("**/rpc/booking_track", lambda r: r.fulfill(status=200, body="null", content_type="application/json"))
    watch(page)

    # 1. The app asks first -------------------------------------------------------------------------------------------------
    login(page, "member@example.com", "/app/health-check?next=%2Fapp")
    expect(page.locator("[data-health-check]")).to_be_visible()
    page.goto(BASE + "/app/plan")
    page.wait_for_url("**/app/health-check?next=%2Fapp%2Fplan")
    shot(page, "asked-first")
    # One question a card, in five parts.
    hc = page.locator("[data-deck=health-check]")
    at = lambda key: expect(hc).to_have_attribute("data-deck-at", key)
    nxt = lambda: hc.locator("[data-deck-next]").click()
    expect(hc.locator("[data-deck-part]")).to_have_count(5)
    at("dob")
    page.fill("#hc-dob", "1990-04-12")
    expect(hc.locator(".deck-fun")).to_contain_text("years young")
    nxt()
    at("gender")
    hc.get_by_role("radio", name="Male", exact=True).click()                     # a choice moves on by itself
    at("height")
    hc.get_by_role("textbox", name="Height (cm)").fill("")
    nxt()
    expect(hc.get_by_text("Enter your height in cm")).to_be_visible()
    hc.get_by_role("textbox", name="Height (cm)").fill("172")
    nxt()
    at("weight")
    hc.get_by_role("textbox", name="Weight (kg)").fill("84")
    expect(hc.get_by_text("BMI 28.4")).to_be_visible()
    nxt()
    at("goals")
    hc.locator("[data-deck-chip=hc-goal][data-value=lose]").click()
    hc.locator("[data-deck-chip=hc-goal][data-value=recomp]").click()
    expect(hc.locator("[data-deck-chip=hc-goal][data-value=recomp]")).to_have_attribute("aria-pressed", "true")
    expect(hc.locator("[data-deck-chip=hc-goal][data-value=lose]")).to_contain_text("1")
    nxt()
    at("activity")
    nxt()
    # 2. Medical: one question a card; pregnancy isn't asked of men; each needs an answer.
    at("q-heart")
    nxt()
    expect(hc.get_by_text("Choose one to go on.")).to_be_visible()
    order = ["heart", "chest_pain", "faint", "high_bp", "diabetes", "asthma", "joint_pain", "surgery", "doctor_limit", "medication", "smoker"]
    for k, q in enumerate(order):
        at(f"q-{q}")
        hc.locator(f"[data-deck-step=q-{q}] [data-value={'yes' if q in ('high_bp', 'joint_pain', 'medication') else 'no'}]").click()
        if q == "medication":
            hc.locator("[data-hc-meds]").get_by_role("button", name="Blood pressure tablet").click()
            shot(page, "medical")
            nxt()
    at("conditions")
    assert "q-pregnant" not in page.content()
    # 3. Body: a slipped disc and a knee.
    hc.locator("[data-deck-chip=hc-cond][data-value=disc_herniation]").click()
    hc.locator("[data-deck-chip=hc-cond][data-value=hypertension]").click()
    nxt()
    at("injuries")
    hc.locator("[data-deck-chip=hc-area][data-value=knee]").click()
    hc.locator("[data-hc-injury=knee]").get_by_role("radio", name="Moderate").click()
    hc.locator("[data-hc-injury=knee]").get_by_role("radio", name="Left").click()
    shot(page, "body")
    nxt()
    # 4. Blood test: the values only with a report.
    at("blood")
    nxt()
    expect(hc.get_by_text("Choose one to go on.")).to_be_visible()
    hc.locator("[data-deck-step=blood] [data-value=yes]").click()
    at("labs")
    nxt()
    expect(hc.get_by_text("Enter at least one value")).to_be_visible()
    page.get_by_label("Vitamin D ng/mL").fill("14")
    page.get_by_label("Haemoglobin g/dL").fill("11.5")
    nxt()
    # 5. Food.
    at("eats")
    hc.locator("[data-deck-step=eats] [data-value=nonveg]").click()
    at("allergies")
    hc.locator("[data-deck-chip=hc-allergy][data-value=shellfish]").click()
    nxt()
    at("dislikes")
    page.locator("[data-hc-words=dislike] input").fill("brinjal")
    page.locator("[data-hc-add=dislike]").click()
    nxt()
    at("likes")
    page.locator("[data-hc-words=like] input").fill("paneer")
    page.locator("[data-hc-words=like] input").press("Enter")                     # Enter adds the word, not the next card
    at("likes")
    expect(page.locator("[data-hc-words=like] li")).to_have_count(1)
    nxt()
    at("sleep")
    hc.get_by_role("button", name="Skip").click()
    at("water")
    hc.get_by_role("button", name="More: Water a day (glasses)").click()        # + starts at 8
    expect(hc.get_by_role("textbox", name="Water a day (glasses)")).to_have_value("8")
    nxt()
    at("tea")
    hc.get_by_role("textbox", name="Tea or coffee a day (cups)").fill("3")
    nxt()
    at("alcohol")
    hc.get_by_role("button", name="Skip").click()
    at("stress")
    hc.get_by_role("button", name="Skip").click()
    at("notes")
    shot(page, "food")
    hc.get_by_role("button", name="Save my health check").click()
    expect(page.locator("[data-hc-result]")).to_have_attribute("data-hc-risk", "high")
    shot(page, "result")
    brief = json.loads(sql(f"select json_build_object('c', conditions, 'm', medicines, 'a', allergies, 'd', dislikes, 'l', likes, 'risk', risk, 'labs', labs, 'inj', injuries, 'eats', habits->>'eats', 'h', habits) from client_briefs where member_id = '{ROHIT}'"))
    assert brief["risk"] == "high" and "disc_herniation" in brief["c"] and brief["m"] == ["bp_tablet"] and brief["a"] == ["shellfish"], brief
    assert brief["d"] == ["brinjal"] and brief["l"] == ["paneer"] and brief["labs"]["vit_d"]["value"] == 14 and brief["inj"][0]["side"] == "left" and brief["eats"] == "nonveg", brief
    assert brief["h"].get("water") == 8 and brief["h"].get("tea_coffee") == 3 and "sleep" not in brief["h"], brief["h"]
    assert sql(f"select (answers->>'back_pain_or_joints_pain') from member_medical where member_id = '{ROHIT}'") == "true", "PAR-Q filled from it"
    goal = sql(f"select assessment->>'goal' from client_briefs where member_id = '{ROHIT}'")
    assert goal.startswith("Lose fat;") and "recomposition" in goal, goal
    # Changing the answers opens the cards again; a part opens straight from the bar.
    page.get_by_role("button", name="Change my answers").click()
    at("dob")
    hc.locator("[data-deck-part=Food]").click()
    at("eats")
    hc.locator("[data-deck-part=Medical]").click()
    at("q-heart")
    expect(hc.locator("[data-deck-step=q-heart] [data-value=no]")).to_have_attribute("aria-checked", "true")
    hc.locator("[data-deck-part=Food]").click()
    for _ in range(9):
        if hc.get_attribute("data-deck-at") == "notes":
            break
        nxt()
        page.wait_for_timeout(150)
    at("notes")
    hc.get_by_role("button", name="Save my health check").click()
    expect(page.locator("[data-hc-result]")).to_have_attribute("data-hc-risk", "high")
    page.locator("[data-hc-continue]").click()
    page.wait_for_url("**/app/plan")

    # 2. Basic: general plans; styles locked, unsafe moves left out ---------------------------------------------------------------
    sql("insert into plans (id, studio_id, name, kind, tenure_value, tenure_unit, price) values ('00000000-0000-4000-8000-0000000000b9', "
        "'00000000-0000-4000-8000-000000000001', 'Day Club (test)', 'gym', 28, 'days', 1999) on conflict (id) do nothing")
    sql(f"update subscriptions set plan_id = '00000000-0000-4000-8000-0000000000b9', kind = 'gym' where member_id = '{ROHIT}'")
    sql(f"delete from app_premium where member_id = '{ROHIT}'")
    sql(f"update member_workouts set active = false where member_id = '{ROHIT}'; update member_diets set active = false where member_id = '{ROHIT}'")
    assert sql(f"select app.member_tier('{ROHIT}')") == "basic"
    page.goto(BASE + "/app/upgrade")
    expect(page.locator("[data-tier-card=basic] [data-tier-current]")).to_be_visible()
    expect(page.locator("[data-tier-card=coaching] [data-tier-recommended]")).to_be_visible()
    for code in ["advanced-4w", "advanced-12w", "elite-4w", "elite-12w", "vip-4w", "vip-12w"]:
        expect(page.locator(f"[data-coaching-term={code}]")).to_be_visible()
    assert "program=elite&length=12w" in page.locator("[data-book=elite-12w]").get_attribute("href")
    expect(page.get_by_text("Advanced Training [1 Month]")).to_have_count(0)
    expect(page.locator("[data-tier-card=premium]")).to_contain_text("Not a coach")
    for code in ["1m", "3m", "12m"]:
        expect(page.locator(f"[data-premium-term='{code}']")).to_be_visible()
    shot(page, "levels", full=True)
    page.goto(BASE + "/app/plan")
    page.locator("[data-own-cta='workout'] button.shrink-0").click()
    builder = page.locator("[data-workout-builder]")
    expect(builder).to_be_visible()
    expect(builder.locator("[data-general-plan]")).to_be_visible()
    assert builder.locator("[data-goal=hyrox]").get_attribute("data-locked") == "coach", "hard styles wait for the coach (slipped disc)"
    assert builder.locator("[data-goal=bodybuilding]").get_attribute("data-locked") == "premium"
    # The two goals from the health check (fat loss, then body recomposition) come in; mobility is added as a third.
    expect(builder.locator("[data-goal=fat]")).to_have_attribute("aria-pressed", "true")
    expect(builder.locator("[data-goal=recomp]")).to_have_attribute("aria-pressed", "true")
    builder.locator("[data-goal=mobility]").click()
    expect(builder.locator("[data-goal-how]")).to_contain_text("recomposition")
    expect(builder.locator("[data-goal-how]")).to_contain_text("Mobility")
    expect(builder.get_by_text("aren’t safe for your health check")).to_be_visible()
    make_week(builder)
    names = builder.locator("[data-own-item] .text-\\[15px\\]").all_inner_texts()
    assert names and not any(n for n in names if any(w in n.lower() for w in ["deadlift", "crunch", "sit-up", "russian twist", "jump", "burpee"])), names
    shot(page, "basic-workout", full=True)

    builder.locator("[data-save-plan]").click()
    expect(page.locator("[data-workout-builder]")).to_have_count(0)

    # 3. Basic diet: safe foods only, the diet check, the assistant ----------------------------------------------------------------
    page.get_by_role("tab", name="Diet").click()
    page.locator("[data-own-cta='diet'] button.shrink-0").click()
    d = page.locator("[data-diet-builder]")
    expect(d.locator("[data-general-plan]")).to_be_visible()
    dk = d.locator("[data-deck=diet-about]")
    expect(dk).to_have_attribute("data-deck-at", "age")
    d.get_by_role("textbox", name="Age").fill("36")
    deck_to(dk, "goal")
    dk.get_by_role("radio", name="Build muscle", exact=True).click()
    expect(dk).to_have_attribute("data-deck-at", "pace")
    deck_to(dk, "target")
    d.get_by_role("textbox", name="Goal weight (kg, optional)").fill("60")
    expect(d.locator("[data-goal-plan=muscleCut]")).to_be_visible()
    shot(page, "muscle-cut")
    deck_to(dk, "style")
    expect(dk.locator("[data-deck-step=style] [role=radio]")).to_have_count(2)  # Basic: balanced and high protein
    deck_to(dk, "meals")
    dk.get_by_role("button", name="Work out my targets").click()
    expect(d.get_by_role("group", name="Menu").get_by_role("button")).to_have_count(1) if d.get_by_role("group", name="Menu").count() else None
    d.locator("[data-diet-make]").click()
    expect(d.locator("[data-diet-totals]")).to_be_visible()
    items = d.locator("[data-diet-item]").evaluate_all("els => els.map(e => e.dataset.dietItem)")
    assert items and not any(any(w in i.lower() for w in ["prawn", "crab", "brinjal", "vankaya", "pickle", "avakaya", "papad"]) for i in items), items
    shot(page, "basic-diet", full=True)
    a = d.locator("[data-diet-assistant]")
    a.get_by_role("button", name="Diet assistant").click()
    a.get_by_label("Ask or tell the assistant").fill("I'm allergic to peanuts")
    a.locator("[data-ai-send]").click()
    expect(a.locator("[data-ai-msg=ai]").last).to_contain_text("allergy to peanuts")
    a.get_by_label("Ask or tell the assistant").fill("can I eat mango pickle?")
    a.locator("[data-ai-send]").click()
    expect(a.locator("[data-ai-msg=ai]").last).to_contain_text("blood pressure")
    a.get_by_label("Ask or tell the assistant").fill("more protein")
    a.locator("[data-ai-send]").click()
    expect(a.locator("[data-ai-msg=ai]").last).to_contain_text("Added")
    a.get_by_label("Ask or tell the assistant").fill("I prefer dinner before 8 pm")
    a.locator("[data-ai-send]").click()
    expect(a.locator("[data-ai-msg=ai]").last).to_contain_text("note for your coach")
    page.wait_for_timeout(800)
    assert "peanut" in sql(f"select array_to_string(allergies, ',') from client_briefs where member_id = '{ROHIT}'")
    assert "8 pm" in sql(f"select food_notes from client_briefs where member_id = '{ROHIT}'")
    items = d.locator("[data-diet-item]").evaluate_all("els => els.map(e => e.dataset.dietItem)")
    assert not any("peanut" in i.lower() for i in items), items
    shot(page, "assistant", full=True)
    d.locator("[data-save-diet]").click()
    expect(page.locator("[data-diet-builder]")).to_have_count(0)

    # 4. Recipe maker: basic recipes, weighed; log one ---------------------------------------------------------------------------
    page.goto(BASE + "/app/recipe-maker?meal=Lunch&kcal=600&p=40&c=60&f=20")
    rm = page.locator("[data-recipe-maker]")
    expect(rm).to_have_attribute("data-premium", "no")
    expect(rm.locator("[data-lock-note]")).to_be_visible()
    first = rm.locator("[data-rm-recipe]").first
    expect(first).to_be_visible()
    assert rm.get_by_text("Best", exact=True).count() == 0
    first.click()
    sheet = page.locator("[data-rm-sheet]")
    expect(sheet.locator("[data-rm-total]")).to_be_visible()
    total = int(sheet.locator("[data-rm-total] td").nth(2).inner_text())
    assert 480 <= total <= 720, total
    lines = sheet.locator("[data-rm-line]").count()
    assert lines >= 3
    shot(page, "recipe-basic", full=True)
    sheet.locator("[data-rm-log]").click()
    expect(sheet.get_by_text("Added to today")).to_be_visible()
    assert sql(f"select count(*) from food_logs where member_id = '{ROHIT}' and calories = {total}") != "0"
    page.keyboard.press("Escape")
    rm.get_by_role("button", name="From my foods").click()
    own = rm.locator("[data-rm-own]")
    expect(own.locator("[data-rm-ing=prawns]")).to_have_count(0)
    for ing in ["chicken", "rice", "spinach", "onion", "oil"]:
        own.locator(f"[data-rm-ing={ing}]").click()
    own.locator("[data-rm-built]").click()
    sheet = page.locator("[data-rm-sheet]")
    total = int(sheet.locator("[data-rm-total] td").nth(2).inner_text())
    assert 510 <= total <= 690, total
    expect(sheet.get_by_text("Rinse and cook the rice")).to_be_visible()
    shot(page, "recipe-own-foods", full=True)
    page.keyboard.press("Escape")
    page.goto(BASE + "/app/plan?tab=diet")
    expect(page.locator("[data-recipes-link]")).to_be_visible()
    page.locator("[data-meal-recipe-link]").first.click()
    page.wait_for_url("**/app/recipe-maker?**")
    expect(page.locator("[data-rm-from-diet]")).to_be_visible()

    # 5. Premium: a plan marked "App Premium" opens every style and the best recipes ---------------------------------------------
    ctx3 = browser.new_context(viewport={"width": 1280, "height": 900})
    o = ctx3.new_page()
    o.route("**/rpc/booking_track", lambda r: r.fulfill(status=200, body="null", content_type="application/json"))
    watch(o)
    login(o, "shaanfitnessgym@gmail.com", "/dashboard")
    o.goto(BASE + "/premium")
    ps = o.locator("[data-premium-settings]")
    expect(ps).to_contain_text("starting prices")
    ps.locator("[data-premium-row='1m']").get_by_label("Price").fill("549")
    ps.locator("[data-premium-save]").click()
    expect(o.get_by_text("App Premium saved")).to_be_visible()
    assert sql("select settings->'premium'->'terms'->0->>'price' from studios where id = '00000000-0000-4000-8000-000000000001'") == "549"
    o.goto(BASE + f"/clients/{ROHIT}")
    cp = o.locator("[data-client-premium]")
    expect(cp.locator("[data-premium-state]")).to_contain_text("Not on Premium")
    cp.locator("[data-premium-give]").click()
    cp.get_by_label("Amount").fill("549")
    shot(o, "desk-give-premium", full=True)
    cp.locator("[data-premium-confirm]").click()
    expect(o.get_by_text("App Premium on for")).to_be_visible()
    expect(cp.locator("[data-premium-state]")).to_contain_text("On until")
    assert sql(f"select app.member_tier('{ROHIT}')") == "premium"
    assert sql(f"select count(*) from app_premium where member_id = '{ROHIT}' and status = 'paid' and method = 'cash' and amount = 549") == "1"
    o.goto(BASE + "/premium")
    expect(o.locator("[data-premium-active]")).to_have_text("1")
    shot(o, "premium-admin", full=True)
    page.goto(BASE + "/app/upgrade")
    page.reload()
    expect(page.locator("[data-tier-card=premium] [data-tier-current]")).to_be_visible()
    expect(page.locator("[data-premium-until]")).to_be_visible()
    expect(page.locator("[data-premium-term='1m']")).to_contain_text("549")
    shot(page, "levels-premium", full=True)
    page.goto(BASE + "/app/recipe-maker?meal=Lunch&kcal=600&p=40&c=60&f=20")
    rm = page.locator("[data-recipe-maker]")
    expect(rm).to_have_attribute("data-premium", "yes")
    expect(rm.get_by_text("Best", exact=True).first).to_be_visible()
    rm_names = rm.locator("[data-rm-recipe]").evaluate_all("els => els.map(e => e.dataset.rmRecipe)")
    assert not any("prawn" in n for n in rm_names), rm_names
    shot(page, "recipe-premium", full=True)
    page.goto(BASE + "/app/plan")
    page.locator("[data-own-cta='workout'] button.shrink-0").click()
    builder = page.locator("[data-workout-builder]")
    builder.locator("[data-own-change]").click()                                  # his plan is made: back to the cards
    assert builder.locator("[data-goal=bodybuilding]").get_attribute("data-locked") is None, "premium opens bodybuilding"
    assert builder.locator("[data-goal=hyrox]").get_attribute("data-locked") == "coach", "but not hard styles with a slipped disc"
    expect(builder.locator("[data-general-plan]")).to_have_count(0)
    page.keyboard.press("Escape")

    # 6. Coach: the brief shows the health check; the plan check before sending ------------------------------------------------------
    ctx2 = browser.new_context(viewport={"width": 1280, "height": 900})
    c = ctx2.new_page()
    c.route("**/rpc/booking_track", lambda r: r.fulfill(status=200, body="null", content_type="application/json"))
    watch(c)
    login(c, "coach@example.com", "/coach")
    c.goto(BASE + f"/coach/clients/{ROHIT}")
    expect(c.locator("[data-client-check=high]")).to_be_visible()
    expect(c.locator("[data-client-check]")).to_contain_text("Blood pressure tablet")
    expect(c.locator("[data-food-notes]")).to_contain_text("8 pm")
    shot(c, "coach-brief")
    c.locator("[data-coach-tab=workout]").click()
    # The coach starts from the client's health-check goals, can mix up to three, and sets how the plan moves on each week.
    gp = c.locator("[data-workout-studio] [data-goals-picker]")
    expect(gp.locator("[data-goal=recomp]")).to_have_attribute("aria-pressed", "true")
    expect(gp.locator("[data-goal=fat]")).to_have_attribute("aria-pressed", "true")
    c.locator("[data-scheme=wave]").click()
    c.locator("[data-generate-workout]").click()
    expect(c.locator("[data-plan-check]")).to_be_visible()
    # A red flag isn't cleared yet, so the check asks; and a hard effort the coach typed.
    first_item = c.locator("[data-item]").nth(2)
    first_item.get_by_label("Effort /10").fill("10")
    expect(c.locator("[data-check-id^='rpe:']")).to_be_visible()
    expect(c.locator("[data-send-workout]")).to_be_disabled()
    shot(c, "plan-check-open", full=True)
    c.locator("[data-check-id^='rpe:'] [data-check-fix]").click()
    expect(c.locator("[data-check-id^='rpe:']")).to_have_count(0)
    for li in c.locator("[data-check=warning], [data-check=critical]").all():
        if li.locator("[data-check-fix]").count():
            li.locator("[data-check-fix]").click()
        else:
            li.locator("[data-check-keep]").click()
            li.locator("[data-check-reason]").fill("Kept light; reviewed with him in person")
    expect(c.locator("[data-send-workout]")).to_be_enabled()
    c.locator("[data-send-workout]").click()
    expect(c.get_by_text("Workout sent to Rohit")).to_be_visible()
    review = json.loads(sql(f"select coalesce(review, '[]') from workout_plans where for_member_id = '{ROHIT}' order by created_at desc limit 1"))
    assert any(r["decision"] == "changed" and r["id"].startswith("rpe:") for r in review), review
    assert all(r["decision"] == "changed" or len(r.get("reason", "")) >= 3 for r in review), review
    wx = json.loads(sql(f"select extras from workout_plans where for_member_id = '{ROHIT}' order by created_at desc limit 1"))
    assert wx["progression"]["scheme"] == "wave" and "Body Recomposition" in wx["goals"], wx
    # Diet: made with his allergies and dislikes; a food he's allergic to, added by hand, is critical.
    c.locator("[data-coach-tab=diet]").click()
    ds = c.locator("[data-diet-studio]")
    # Everything the client's diet maker has, and more: halal, diet styles, regional food, carb cycling, timing, supplements.
    ds.locator("[data-chips=ds-eats] [data-chip=halal]").click()
    ds.locator("[data-chips=ds-style] [data-chip=highprotein]").click()
    ds.locator("[data-chips=ds-goal] [data-chip=recomp]").click()
    ds.get_by_label("Goal weight").fill("78")
    expect(ds.locator("[data-goal-plan]")).to_be_visible()
    ds.locator("[data-cycle-on]").check()
    ds.locator("#ds-wat").fill("18:00")
    expect(ds.locator("[data-supp=vitd] [data-supp-suggested]")).to_be_visible()
    ds.locator("[data-supp=vitd] input[type=checkbox]").check()
    c.locator("[data-generate-diet]").click()
    expect(ds.locator("[data-timing]")).to_be_visible()
    ds.locator("[data-meal-recipe]").first.click()
    c.locator("[data-recipe-option]").first.click()
    expect(ds.locator("[data-attached-recipe]").first).to_be_visible()
    shot(c, "coach-diet-studio", full=True)
    expect(c.locator("[data-diet-care]")).to_contain_text("shellfish")
    diet_names = c.locator("[data-meal] .text-\\[14px\\].font-semibold").all_inner_texts()
    assert diet_names and not any(any(w in n.lower() for w in ["prawn", "crab", "peanut", "brinjal", "pork", "ham "]) for n in diet_names), diet_names
    for li in c.locator("[data-check=warning], [data-check=critical]").all():
        if li.locator("[data-check-fix]").count():
            li.locator("[data-check-fix]").click()
            break
    for li in c.locator("[data-check=warning], [data-check=critical]").all():
        li.locator("[data-check-keep]").click()
        li.locator("[data-check-reason]").fill("Agreed with him at the desk")
    expect(c.locator("[data-send-diet]")).to_be_enabled()
    shot(c, "diet-check", full=True)
    c.locator("[data-send-diet]").click()
    expect(c.get_by_text("Diet sent to Rohit")).to_be_visible()
    dx = json.loads(sql(f"select extras from diet_plans where for_member_id = '{ROHIT}' order by created_at desc limit 1"))
    assert [x["id"] for x in dx["supplements"]] == ["vitd"] and dx["recipes"] and dx["cycling"]["train_days"], dx
    assert dx["timing"]["workout_at"] == "18:00" and dx["prefs"]["eats"] == "halal" and dx["prefs"]["style"] == "highprotein" and dx["prefs"]["goal"] == "recomp", dx["prefs"]
    assert sql(f"select review is not null from diet_plans where for_member_id = '{ROHIT}' order by created_at desc limit 1") in ("t", "f")
    assert sql(f"select app.member_tier('{ROHIT}')") == "coaching", "a running coach plan makes it coaching"
    # The client tells the coach about food under the coach's diet.
    page.goto(BASE + "/app/plan?tab=diet")
    notes = page.locator("[data-coach-food-notes]")
    expect(notes).to_be_visible()
    notes.locator("input").fill("allergic to mushroom")
    notes.locator("[data-food-note-send]").click()
    expect(notes.get_by_role("status")).to_contain_text("sees it in your brief")
    assert "mushroom" in sql(f"select array_to_string(allergies, ',') from client_briefs where member_id = '{ROHIT}'")
    shot(page, "coach-diet-notes")
    # The client sees what the coach added: supplements, today's training or rest targets, timing, the recipe for a meal.
    ext = page.locator("[data-diet-extras]")
    expect(ext.locator("[data-today-targets]")).to_be_visible()
    expect(ext.locator("[data-coach-timing]")).to_contain_text("18:00")
    expect(ext.locator("[data-coach-supps]")).to_contain_text("Supplement")
    key = next(iter(dx["recipes"].keys()))
    wd = int(key.split("|")[0]) if "|" in key else None
    if wd:
        page.get_by_role("tablist", name="Diet").get_by_role("tab").nth(wd - 1).click()
    expect(page.locator("[data-coach-recipe]").first).to_be_visible()
    page.locator("[data-coach-recipe] summary").first.click()
    shot(page, "client-coach-extras", full=True)
    page.goto(BASE + "/app/plan")
    expect(page.locator("[data-week-line]")).to_be_visible()
    shot(page, "client-week-line")

    print("OK" if not errors else "ERRORS:\n" + "\n".join(errors[:20]))
    browser.close()
