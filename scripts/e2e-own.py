"""The owner's checks of 8 Dec, against the local test stack: the app's Book page is now the client's start time, with only
the open times at their price; the app lists only the plans on sale; a client makes their own workout plan (goal, days →
a week by muscle, then edits it) and a diet made from their details (targets, a menu for each day, swaps), switches back to their coach's plan,
and sees sets by muscle this week.
Usage: python3 scripts/e2e-own.py <base-url> <out-dir>"""
import re
import subprocess
import sys
from datetime import datetime
from pathlib import Path
from zoneinfo import ZoneInfo

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-own")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []
step = 0
STUDIO = "00000000-0000-4000-8000-000000000001"
ANDROID = "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"


def sql(q: str) -> str:
    return subprocess.check_output(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-Atc", q]).decode().strip()


def shot(page, name, full=False):
    global step
    step += 1
    page.screenshot(path=str(OUT / f"{step:02d}-{name}.png"), full_page=full)


def watch(pg):
    pg.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    pg.on("console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and errors.append(f"console: {m.text[:200]}"))
    pg.on("response", lambda r: r.status >= 400 and "/auth/v1/token" not in r.url and errors.append(f"{r.status} {r.request.method} {r.url[:160]}"))


def login(page, email, home):
    page.goto(BASE + "/login")
    page.fill("#email", email)
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url("**" + home)


ROHIT = sql("select id from members where email = 'member@example.com'")
SUB = sql(f"select id from subscriptions where member_id = '{ROHIT}' and app.subscription_state(subscriptions) = 'active' order by end_date desc limit 1")
sql(f"update members set photo_url = coalesce(photo_url, studio_id || '/' || id || '/selfie-1.jpg'), date_of_birth = coalesce(date_of_birth, date '1992-06-01'), "
    f"gender = coalesce(gender, 'male'), street1 = coalesce(street1, '5 Temple Street'), city = coalesce(city, 'Kakinada'), pincode = coalesce(pincode, '533001'), "
    f"emergency_first_name = coalesce(emergency_first_name, 'Anil'), emergency_phone = coalesce(emergency_phone, '9848000111'), "
    f"emergency_relationship = coalesce(emergency_relationship, 'Brother') where id = '{ROHIT}'")
# Rohit on Day Club at 11:30 AM; sold at ₹999, so 12 noon and 2 PM cost the same. 2 PM is filled for now.
SLOTS = dict(r.split("|") for r in sql(f"select to_char(start_time, 'HH24:MI'), app.slot_batch(id) || ',' || id from online_slots "
                                        f"where studio_id = '{STUDIO}' and program = 'dayclub' and start_time in ('11:30', '12:00', '14:00') order by 1").splitlines())
OPTS = ",".join(v.split(",")[1] for v in SLOTS.values())
sql(f"update subscriptions set start_date = app.today('{STUDIO}'), base_end_date = app.today('{STUDIO}') + 27, batch_id = '{SLOTS['11:30'].split(',')[0]}', "
    f"time_options = '{{{OPTS}}}' where id = '{SUB}'")
sql(f"update online_slots set restricted = true where id = '{SLOTS['14:00'].split(',')[1]}'")
# Only Day Club and coaching on sale (as the 8 Dec update does on the live site).
sql(f"update studios st set settings = jsonb_set(coalesce(st.settings, '{{}}'::jsonb), '{{booking}}', coalesce(st.settings->'booking', '{{}}'::jsonb) "
    f"|| jsonb_build_object('programs', (select jsonb_agg(case when p->>'code' in ('club5am', 'evening') then p || '{{\"active\": false}}'::jsonb else p end order by o) "
    f"from jsonb_array_elements(app.booking_settings(st.id)->'programs') with ordinality x(p, o)))) where id = '{STUDIO}'")
# A coach's workout plan he follows now.
sql(f"update member_workouts set active = false where member_id = '{ROHIT}'")
sql(f"insert into workout_plans (studio_id, name, goal, days_per_week) select '{STUDIO}', 'Coach Varun’s 3-day plan', 'Fat Loss', 3 "
    "where not exists (select 1 from workout_plans where name = 'Coach Varun’s 3-day plan')")
COACH_PLAN = sql("select id from workout_plans where name = 'Coach Varun’s 3-day plan'")
sql(f"insert into workout_plan_items (studio_id, plan_id, day, seq, exercise_name, body_part, sets, reps) select '{STUDIO}', '{COACH_PLAN}', d, 1, 'Goblet squat', 'Quadriceps', 3, 12 "
    f"from generate_series(1, 3) d where not exists (select 1 from workout_plan_items where plan_id = '{COACH_PLAN}')")
sql(f"insert into member_workouts (studio_id, member_id, plan_id, weekdays, assigned_by) values ('{STUDIO}', '{ROHIT}', '{COACH_PLAN}', '{{1,3,5}}', "
    f"(select id from staff where studio_id = '{STUDIO}' and role = 'coach' order by created_at limit 1))")
sql(f"delete from workout_logs where member_id = '{ROHIT}'")
sql(f"delete from workout_plans where owner_member_id = '{ROHIT}'")
sql(f"delete from diet_plans where owner_member_id = '{ROHIT}'")
sql(f"delete from member_diets where member_id = '{ROHIT}'")
TODAY = datetime.now(ZoneInfo("Asia/Kolkata")).isoweekday()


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
    phone = browser.new_context(viewport={"width": 390, "height": 844}, user_agent=ANDROID, is_mobile=True, has_touch=True)
    page = phone.new_page()
    watch(page)
    login(page, "member@example.com", "/app")

    # 3. Book is now "Your start time": only the open times at his price.
    page.goto(BASE + "/app/profile")
    page.get_by_role("link", name="Your start time").click()
    page.wait_for_url("**/app/book")
    times = page.locator("[data-times-page]")
    expect(times.get_by_role("heading", name="Your start time")).to_be_visible()
    expect(times.locator("[data-time]")).to_have_count(2)
    expect(times.locator("[data-time^='11:30']")).to_contain_text("Your time")
    expect(times.locator("[data-time^='12:00']")).to_contain_text("seats left")
    expect(times.locator("[data-time^='14:00']")).to_have_count(0)
    expect(times).not_to_contain_text("Classes")
    shot(page, "book-is-start-time")

    # 4. Plans: Day Club and the coaching plans on sale; no 5AM Club, no old plans.
    page.goto(BASE + "/app/plans")
    plans = page.locator("[data-sale-plans]")
    expect(plans.locator("[data-plan]")).to_have_count(4)
    for code in ("dayclub", "advanced", "elite", "vip"):
        expect(plans.locator(f"[data-plan='{code}']")).to_be_visible()
    expect(plans.locator("[data-plan='club5am']")).to_have_count(0)
    expect(plans.locator("[data-plan='dayclub']")).to_contain_text("from ₹")
    expect(page.get_by_text("Signature")).to_have_count(0)
    shot(page, "plans-on-sale")
    plans.locator("[data-plan='elite']").get_by_role("button", name="I want this plan").click()
    expect(page.get_by_text("We’ll call you to start Elite Coaching").or_(page.get_by_text("We already have your request"))).to_be_visible()

    # 5. His own workout plan.
    page.goto(BASE + "/app/plan?tab=workout")
    expect(page.get_by_role("heading", name="Coach Varun’s 3-day plan")).to_be_visible()
    cta = page.locator("[data-own-cta='workout']")
    expect(cta).to_contain_text("Make your own workout plan")
    cta.get_by_role("button").click()
    b = page.locator("[data-workout-builder]")
    expect(b).to_be_visible()
    only_goal(b, "muscle")
    expect(b).to_contain_text("4 sets of 10")
    dk = b.locator("[data-deck=workout]")
    deck_to(dk, "days")
    dk.get_by_role("radio", name="4 days").click()
    days = {1: "Mon", 2: "Tue", 3: "Wed", 4: "Thu", 5: "Fri", 6: "Sat", 7: "Sun"}
    if TODAY not in (1, 2, 4, 5):
        b.get_by_role("group", name="Which days").get_by_role("button", name=days[TODAY]).click()
    shot(page, "workout-days")
    make_week(b)
    items = b.locator("[data-own-item]")
    expect(items.first).to_be_visible()
    n_first = items.count()
    assert n_first >= 5, f"a day has its exercises ({n_first})"
    shot(page, "workout-made")
    # Change it: fewer sets on the first exercise, add an exercise from the library, remove one.
    first = items.first
    first.get_by_role("textbox").first.fill("3")
    b.get_by_role("button", name="Add an exercise").click()
    picker = b.locator("[data-exercise-picker]")
    picker.get_by_role("button", name="Biceps", exact=True).click()
    picker.locator("li button").first.click()
    picker.get_by_role("button", name="Done").click()
    expect(items).to_have_count(n_first + 1)
    items.nth(1).get_by_role("button", name="Remove").click()
    expect(items).to_have_count(n_first)
    b.get_by_role("textbox", name="Plan name").fill("Rohit’s muscle plan")
    shot(page, "workout-edited", full=True)
    b.locator("[data-save-plan]").click()
    expect(page.get_by_text("Your workout plan is saved.")).to_be_visible()
    expect(page.get_by_role("heading", name="Rohit’s muscle plan")).to_be_visible()
    assert sql(f"select count(*) from member_workouts where member_id = '{ROHIT}' and active") == "1", "one plan to follow"
    assert sql(f"select p.name from member_workouts w join workout_plans p on p.id = w.plan_id where w.member_id = '{ROHIT}' and w.active") == "Rohit’s muscle plan"
    assert sql(f"select sets from workout_plan_items i join workout_plans p on p.id = i.plan_id where p.owner_member_id = '{ROHIT}' and i.day = 1 order by i.seq limit 1") == "3"
    # Today is a training day: tick the first exercise; sets by muscle this week.
    page.locator("main input[type=checkbox]").first.check()
    mw = page.locator("[data-muscle-week]")
    expect(mw).to_be_visible()
    expect(mw).to_contain_text(re.compile(r"[1-9]\d*/\d+"))
    shot(page, "workout-today-muscles", full=True)
    # Back to his coach's plan, and to his own again.
    page.get_by_role("button", name="Back to my coach’s plan").click()
    expect(page.get_by_role("heading", name="Coach Varun’s 3-day plan")).to_be_visible()
    page.get_by_role("button", name="Follow my own plan instead").click()
    expect(page.get_by_role("heading", name="Rohit’s muscle plan")).to_be_visible()

    # 5. His own diet, made from him: his details, his targets (his to change), then meals for each day, with swaps.
    page.get_by_role("tab", name="Diet").click()
    dcta = page.locator("[data-own-cta='diet']")
    expect(dcta).to_contain_text("Make your own diet plan")
    dcta.get_by_role("button").click()
    d = page.locator("[data-diet-builder]")
    expect(d).to_have_attribute("data-diet-step", "about")
    dk = d.locator("[data-deck=diet-about]")
    age = sql(f"select extract(year from age(app.today('{STUDIO}'), date_of_birth))::int from members where id = '{ROHIT}'")
    expect(d.get_by_role("textbox", name="Age")).to_have_value(age)          # from his date of birth
    d.get_by_role("textbox", name="Age").fill("")
    dk.locator("[data-deck-next]").click()
    expect(d.get_by_text("Enter your age (13 to 90).")).to_be_visible()
    d.get_by_role("textbox", name="Age").fill("28")
    dk.locator("[data-deck-next]").click()
    expect(dk).to_have_attribute("data-deck-at", "sex")
    expect(d.get_by_role("radio", name="Male", exact=True)).to_have_attribute("aria-checked", "true")
    dk.locator("[data-deck-next]").click()
    expect(dk).to_have_attribute("data-deck-at", "height")
    d.get_by_role("button", name="ft / in").click()
    d.get_by_role("textbox", name="Height, feet").fill("5")
    d.get_by_role("textbox", name="Height, inches").fill("9")                # 175.3 cm
    dk.locator("[data-deck-next]").click()
    expect(dk).to_have_attribute("data-deck-at", "weight")
    d.get_by_role("textbox", name="Weight in kg").fill("78")
    dk.locator("[data-deck-next]").click()
    expect(dk).to_have_attribute("data-deck-at", "activity")
    dk.locator("[data-value=moderate]").click()                              # "Active": moves on by itself
    expect(dk).to_have_attribute("data-deck-at", "goal")
    dk.get_by_role("radio", name="Build muscle", exact=True).click()
    expect(dk).to_have_attribute("data-deck-at", "pace")
    deck_to(dk, "eats")
    dk.locator("[data-value=egg]").click()
    expect(dk).to_have_attribute("data-deck-at", "style")
    dk.locator("[data-value=highprotein]").click()
    expect(dk).to_have_attribute("data-deck-at", "avoid")
    dk.get_by_role("button", name="Peanuts").click()
    deck_to(dk, "meals")
    dk.get_by_role("radio", name="5", exact=True).click()
    shot(page, "diet-about")
    d.get_by_role("button", name="Work out my targets").click()
    expect(d).to_have_attribute("data-diet-step", "targets")
    # 10×78 + 6.25×175 − 5×28 + 5 = 1,739 at rest; ×1.55 = 2,695; +250 to build muscle = 2,950. Protein 2.2 g/kg = 172 g.
    expect(d).to_contain_text("about 1,739 kcal a day at rest, and about 2,695 kcal")
    expect(d.get_by_role("textbox", name="Calories")).to_have_value("2950")
    expect(d.get_by_role("textbox", name="Protein")).to_have_value("172")
    d.get_by_role("textbox", name="Calories").fill("2800")                    # his to change: carbs take up the difference
    expect(d.locator("[data-target='carbs']")).to_have_text("344 g")
    expect(d).to_contain_text("To build muscle, eat about 105 kcal a day more than that.")
    d.get_by_role("button", name="Different meals each day").click()
    shot(page, "diet-targets", full=True)
    d.get_by_role("button", name="Make my diet").click()
    expect(d).to_have_attribute("data-diet-step", "plan")
    expect(d.get_by_role("tab")).to_have_count(7)
    expect(d.get_by_role("tab", selected=True)).to_have_text(["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"][TODAY - 1])
    expect(d.locator("[data-diet-totals]")).to_contain_text("/ 2800")
    expect(d.locator("[data-diet-totals]")).to_contain_text("/ 172 g")
    assert d.locator("[data-own-meal]").count() >= 5, "five meals"
    total = int(re.search(r"(\d[\d,]*) / 2800", d.locator("[data-diet-totals]").inner_text()).group(1).replace(",", ""))
    assert 2300 <= total <= 3200, f"the day adds up near the target ({total})"
    shot(page, "diet-week", full=True)
    # Swap the first food for a like one.
    first = d.locator("[data-diet-item]").first
    old = first.get_attribute("data-diet-item")
    first.get_by_role("button", name=f"Swap {old}").click()
    sheet = page.locator("[data-swap-sheet]")
    expect(sheet.locator("[data-swap-results] button").first).to_be_visible()
    shot(page, "diet-swap")
    new_name = sheet.locator("[data-swap-results] button span span").first.inner_text()
    sheet.locator("[data-swap-results] button").first.click()
    expect(d.locator("[data-diet-item]").first).to_have_attribute("data-diet-item", new_name)
    # Another day has its own meals.
    other = 1 if TODAY != 1 else 2
    d.get_by_role("tab", name=["Mon", "Tue"][other - 1]).click()
    expect(d.get_by_role("tab", selected=True)).to_have_text(["Mon", "Tue"][other - 1])
    d.get_by_role("button", name="Follow this diet").click()
    expect(page.get_by_text("Your diet plan is saved.")).to_be_visible()
    expect(page.get_by_role("heading", name="My muscle diet")).to_be_visible()
    assert sql(f"select calories || '|' || protein_g || '|' || carbs_g from member_goals where member_id = '{ROHIT}'") == "2800|172|344"
    assert sql(f"select eats || '|' || style || '|' || meals || '|' || array_to_string(avoid, ',') from member_diet_profiles where member_id = '{ROHIT}'") == "egg|highprotein|5|peanut"
    assert sql(f"select count(distinct weekday) from diet_plan_items i join diet_plans p on p.id = i.plan_id where p.owner_member_id = '{ROHIT}'") == "7"
    assert sql(f"select count(*) from diet_plan_items i join diet_plans p on p.id = i.plan_id join foods f on f.id = i.food_id "
               f"where p.owner_member_id = '{ROHIT}' and (f.tags && '{{meat,fish,shellfish,peanut}}' or f.category in ('sweet', 'ingredient'))") == "0", "only foods he eats"
    assert sql(f"select weight_kg::int || '|' || round(height_cm) from measurements where member_id = '{ROHIT}' order by measured_on desc, created_at desc limit 1") == "78|175"
    shot(page, "diet-saved", full=True)
    # Track shows protein, carbs and fats against his targets.
    page.goto(BASE + "/app/track")
    expect(page.locator("[data-track-macros]")).to_contain_text("0 of 172 g")
    expect(page.locator("[data-track-macros]")).to_contain_text("0 of 344 g")
    shot(page, "track-macros")
    # Editing opens his diet as he left it.
    page.goto(BASE + "/app/plan?tab=diet")
    page.locator("[data-own-cta='diet']").get_by_role("button").click()
    expect(page.locator("[data-diet-builder]")).to_have_attribute("data-diet-step", "plan")
    expect(page.locator("[data-diet-builder]").get_by_role("tab")).to_have_count(7)

    # Progress (stage 1): streaks with daily, weekly and monthly views; a trend for any measurement; before and after.
    sql(f"delete from measurement_photos where member_id = '{ROHIT}'")
    sql(f"delete from measurements where member_id = '{ROHIT}'")
    for ago, kg, waist in ((60, 82, 90), (30, 80, 88), (2, 78.5, 86)):
        mid = sql(f"insert into measurements (studio_id, member_id, measured_on, vals, weight_kg) values ('{STUDIO}', '{ROHIT}', app.today('{STUDIO}') - {ago}, "
                  f"'{{\"weight_kg\": {kg}, \"waist\": {waist}}}', {kg}) returning id").splitlines()[0]
        if ago in (60, 2):
            sql(f"insert into measurement_photos (studio_id, member_id, measurement_id, path, created_at) values ('{STUDIO}', '{ROHIT}', '{mid}', "
                f"'{STUDIO}/{ROHIT}/progress-{ago}.webp', now() - interval '{ago} days')")
    sql(f"delete from attendance where member_id = '{ROHIT}' and date >= app.today('{STUDIO}') - 10")
    sql(f"insert into attendance (studio_id, member_id, date, check_in, source, status) select '{STUDIO}', '{ROHIT}', app.today('{STUDIO}') - g, "
        f"now() - make_interval(days => g), 'manual', 'present' from generate_series(1, 3) g")
    png = bytes.fromhex("89504e470d0a1a0a0000000d4948445200000001000000010806000000"
                        "1f15c4890000000d49444154789c6360f8cfc0f01f0005fe02fea7d6a4"
                        "6b0000000049454e44ae426082")
    def signed(route):
        req = route.request
        if req.method == "POST":
            import json as _json
            body = _json.loads(req.post_data or "{}")
            paths = body.get("paths") or ([req.url.split("/object/sign/")[1].split("?")[0].split("/", 1)[1]] if "paths" not in body else [])
            if "paths" in body:
                return route.fulfill(status=200, content_type="application/json",
                                     body=_json.dumps([{"error": None, "path": x, "signedURL": f"/object/sign/progress/{x}?token=t"} for x in paths]))
            return route.fulfill(status=200, content_type="application/json", body=_json.dumps({"signedURL": f"/object/sign/progress/{paths[0]}?token=t"}))
        return route.fulfill(status=200, content_type="image/png", body=png)
    page.route("**/storage/v1/object/sign/**", signed)
    page.goto(BASE + "/app/plan?tab=progress")
    streaks = page.locator("[data-streaks]")
    expect(streaks).to_be_visible(timeout=15000)
    assert int(streaks.locator("[data-streak='day'] dd").inner_text()) >= 3, "three days in a row at the gym"
    expect(streaks.locator("[data-trained='yes']").first).to_be_visible()
    shot(page, "progress-streaks")
    streaks.get_by_role("radio", name="Weekly").click()
    expect(streaks.get_by_text("Days trained each week, last 12 weeks").first).to_be_attached()
    streaks.get_by_role("radio", name="Monthly").click()
    expect(streaks.get_by_text("Days trained each month, last 6 months").first).to_be_attached()
    trend = page.locator("[data-trend]")
    trend.get_by_role("radio", name=re.compile("^Waist")).click()
    expect(trend.locator("[data-trend-change]")).to_contain_text("-4")
    ba = page.locator("[data-before-after]")
    expect(ba.locator("img")).to_have_count(2, timeout=15000)
    expect(ba.locator("[data-ba-change]")).to_contain_text("58 days apart · -3.5 kg")
    ba.scroll_into_view_if_needed()
    shot(page, "progress-before-after")

    # Telugu.
    page.evaluate("localStorage.setItem('sf.lang', 'te')")
    page.goto(BASE + "/app/plan?tab=workout")
    expect(page.locator("[data-own-cta='workout']")).to_contain_text("నా వర్కౌట్ ప్లాన్")
    shot(page, "telugu")
    browser.close()

sql(f"update online_slots set restricted = false where id = '{SLOTS['14:00'].split(',')[1]}'")
errors = [e for e in errors if "favicon" not in e]
print("\n".join(errors) if errors else "no errors")
print("own plans e2e: ok")
