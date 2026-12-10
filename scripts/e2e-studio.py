"""Click-through of the coach studio (part 48) against the local test stack (fresh stack): the coach opens My clients,
writes Rohit's brief (a knee injury, high blood pressure, low vitamin D), makes a workout that leaves out what could hurt
the knee, changes it and sends it with an end date, makes a diet with no salty foods and sends it; Rohit sees both under
his coach's cover with the effort and tempo; when the end date passes, both leave his app by themselves.
Usage: python3 scripts/e2e-studio.py <base-url> <out-dir>"""
import re
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-studio")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []
step = 0
STUDIO = "00000000-0000-4000-8000-000000000001"
RAVI = "00000000-0000-4000-8000-0000000000d2"


def sql(q: str) -> str:
    return subprocess.check_output(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-Atc", q]).decode().strip()


def shot(page, name):
    global step
    step += 1
    page.screenshot(path=str(OUT / f"{step:02d}-{name}.png"), full_page=True)


def watch(pg):
    pg.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    pg.on("console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and errors.append(f"console: {m.text[:200]}"))
    pg.on("response", lambda r: r.status >= 400 and "booking_track" not in r.url and errors.append(f"{r.status} {r.request.method} {r.url[:160]}"))
    pg.on("dialog", lambda d: d.accept())


def answer_check(page):
    """The plan check (part 51): keep any open point with a reason, so the plan can be sent."""
    for li in page.locator("[data-check=warning], [data-check=critical]").all():
        li.locator("[data-check-keep]").click()
        li.locator("[data-check-reason]").fill("Reviewed with him in person")


def login(page, email, home):
    page.route("**/rpc/booking_track", lambda r: r.fulfill(status=200, body="null", headers={"content-type": "application/json"}))
    page.goto(BASE + "/login")
    page.fill("#email", email)
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url("**" + home)


def toast(page, text):
    expect(page.locator('div[aria-live="polite"]').filter(has_text=text).first).to_be_visible(timeout=10000)


TODAY = sql(f"select app.today('{STUDIO}')")
ROHIT = sql("select id from members where email = 'member@example.com'")
sql(f"delete from client_briefs where member_id = '{ROHIT}'")
# A fresh brief, with his health check done (part 51), so the app opens straight to his pages.
sql(f"insert into client_briefs (member_id, studio_id, checked_at, risk) select id, studio_id, now(), 'low' from members where id = '{ROHIT}'")
# A measurement for his BMI.
sql(f"insert into measurements (studio_id, member_id, measured_on, weight_kg, height_cm) values ('{STUDIO}', '{ROHIT}', '{TODAY}', 82, 172)")


def run(p):
    browser = p.chromium.launch()
    # The coach, on a phone ----------------------------------------------------------------------------------------------
    ctx = browser.new_context(viewport={"width": 390, "height": 844})
    page = ctx.new_page()
    watch(page)
    login(page, "coach@example.com", "/coach")
    link = page.locator("[data-coach-studio-link]")
    expect(link).to_contain_text("My clients")
    expect(link).to_contain_text(re.compile(r"\d+ clients"))
    link.click()
    page.wait_for_url("**/coach/clients")
    card = page.locator('[data-coach-client="Rohit Sharma"]')
    expect(card).to_be_visible()
    expect(card).to_contain_text("No brief yet")
    shot(page, "my-clients")
    # Rohit already follows plans from the library (no end date); Pooja has none.
    page.get_by_role("radio", name="Needs a plan").click()
    expect(page.locator('[data-coach-client="Pooja Reddy"]')).to_be_visible()
    expect(card).to_have_count(0)
    page.get_by_role("radio", name="All").click()
    page.get_by_label("Search clients").fill("rohit")
    expect(page.locator("[data-coach-client]")).to_have_count(1)
    card.click()
    page.wait_for_url(f"**/coach/clients/{ROHIT}")
    expect(page.get_by_text("Rohit Sharma").first).to_be_visible()
    expect(page.get_by_text(re.compile(r"BMI 27\.7"))).to_be_visible()

    # The brief --------------------------------------------------------------------------------------------------------------
    page.select_option("#br-level", "Beginner")
    page.fill("#br-push", "8")
    page.fill("#br-goal", "Lose 8 kg without knee pain")
    page.locator("[data-add-injury]").click()
    page.select_option("#inj-a0", "knee")
    page.select_option("#inj-s0", "left")
    page.select_option("#inj-v0", "moderate")
    page.fill("#inj-n0", "Meniscus tear 2025")
    page.locator('[data-condition="hypertension"]').click()
    page.fill("#lab-vit_d", "14")
    page.fill("#lab-hb", "15")
    expect(page.locator("[data-lab-flags]")).to_contain_text("Vitamin D")
    page.fill("#hb-sleep", "6")
    page.select_option("#hb-eats", "nonveg")
    shot(page, "brief")
    page.locator("[data-save-brief]").click()
    toast(page, "Brief saved")
    assert sql(f"select injuries->0->>'area' || ' ' || (conditions @> array['hypertension']) || ' ' || (labs->'vit_d'->>'value') from client_briefs where member_id = '{ROHIT}'") == "knee true 14", "the brief is saved"
    expect(page.locator("[data-flags]")).to_contain_text("Knee")
    expect(page.locator("[data-flags]")).to_contain_text("High blood pressure")

    # The workout studio -----------------------------------------------------------------------------------------------------
    page.locator('[data-coach-tab="workout"]').click()
    left = page.locator("[data-left-out]")
    expect(left).to_contain_text("Left out for Rohit", timeout=30000)
    left.locator("summary").click()
    expect(left).to_contain_text("knee")
    only_goal(page.locator("[data-workout-studio]"), "fat")
    page.select_option("#ws-days", "3")
    page.select_option("#ws-weeks", "4")
    ends = page.locator("#ws-ends").input_value()
    page.locator("[data-generate-workout]").click()
    expect(page.locator('[data-day="1"] [data-item]').first).to_be_visible()
    names = page.locator("[data-item]").evaluate_all("els => els.map(e => e.getAttribute('data-item'))")
    assert len(names) >= 9, names
    bad = [n for n in names if re.search(r"jump|lunge|pistol|box", n, re.I)]
    assert not bad, f"knee-unsafe exercises left in: {bad}"
    first = page.locator('[data-day="1"] [data-item]').first
    first_name = first.get_attribute("data-item")
    first.locator('input[id^="s"]').first.fill("4")
    first.locator('input[id^="e"]').fill("6")
    first.locator('input[id^="tp"]').fill("3-1-1-0")
    first.get_by_placeholder("Your cue for this exercise (optional)").fill("Slow on the way down")
    # Swap the second exercise for another.
    second = page.locator('[data-day="1"] [data-item]').nth(1)
    second_name = second.get_attribute("data-item")
    second.get_by_role("button", name=f"Swap {second_name}").click()
    picker = page.locator("[data-coach-picker]")
    expect(picker).to_be_visible()
    picker.locator("ul button").nth(2).click()
    expect(picker).to_have_count(0)
    page.fill("#ws-note", "Four weeks to build your base. Keep the knee pain-free.")
    shot(page, "workout-studio")
    answer_check(page)
    page.locator("[data-send-workout]").click()
    toast(page, "Workout sent to Rohit")
    row = sql(f"select w.expires_on || '|' || w.assigned_by || '|' || coalesce(w.coach_note, '') || '|' || (p.for_member_id = w.member_id) from member_workouts w join workout_plans p on p.id = w.plan_id where w.member_id = '{ROHIT}' and w.active")
    assert row == f"{ends}|{RAVI}|Four weeks to build your base. Keep the knee pain-free.|true", row
    assert sql(f"select sets || ' ' || rpe || ' ' || tempo || ' ' || notes from workout_plan_items i join member_workouts w on w.plan_id = i.plan_id where w.member_id = '{ROHIT}' and w.active and i.exercise_name = '{first_name}' and i.day = 1") \
        == "4 6 3-1-1-0 Slow on the way down"
    expect(page.locator("[data-current-workout]")).to_contain_text("until")

    # The diet studio --------------------------------------------------------------------------------------------------------
    page.locator('[data-coach-tab="diet"]').click()
    expect(page.locator("#ds-w")).to_have_value("82")
    expect(page.locator("[data-diet-care]")).to_contain_text("no salty foods")
    page.locator("[data-chips=ds-goal] [data-chip=lose]").click()
    page.locator("[data-generate-diet]").click()
    expect(page.locator("[data-meal]").first).to_be_visible()
    expect(page.locator("[data-diet-sum]")).to_contain_text("kcal")
    foods = page.locator("[data-meal] .font-semibold").evaluate_all("els => els.map(e => e.textContent)")
    salty = [f for f in foods if re.search(r"pickle|papad|chips|namkeen", f or "", re.I)]
    assert not salty, salty
    page.fill("#ds-note", "Send me a photo of your plate once a day.")
    shot(page, "diet-studio")
    answer_check(page)
    page.locator("[data-send-diet]").click()
    toast(page, "Diet sent to Rohit")
    assert sql(f"select count(*) from member_diets d join diet_plans p on p.id = d.plan_id where d.member_id = '{ROHIT}' and d.active and d.expires_on is not null and p.for_member_id = d.member_id and (p.macros->>'protein')::int > 0") == "1"
    # The client-only plans stay out of the studio's library lists.
    assert sql(f"select count(*) from workout_plans where for_member_id = '{ROHIT}' and owner_member_id is null") != "0", "the plan is Rohit's alone"
    page.goto(BASE + "/coach/clients")
    expect(page.locator('[data-coach-client="Rohit Sharma"]')).to_contain_text(re.compile(r"Workout: Until"))
    ctx.close()

    # The coach on a computer: one look at the studio ------------------------------------------------------------------------
    ctx = browser.new_context(viewport={"width": 1366, "height": 900})
    page = ctx.new_page()
    watch(page)
    login(page, "coach@example.com", "/coach")
    page.goto(BASE + f"/coach/clients/{ROHIT}?tab=workout")
    page.locator("[data-generate-workout]").click()
    expect(page.locator("[data-item]").first).to_be_visible()
    shot(page, "workout-studio-desktop")
    ctx.close()

    # Rohit -------------------------------------------------------------------------------------------------------------------
    ctx = browser.new_context(viewport={"width": 390, "height": 844})
    page = ctx.new_page()
    watch(page)
    login(page, "member@example.com", "/app")
    page.goto(BASE + "/app/plan?tab=workout")
    cover = page.locator('[data-coach-cover="workout"]')
    expect(cover).to_contain_text("From your coach")
    expect(cover).to_contain_text("Ravi")
    expect(cover.locator("[data-coach-note]")).to_contain_text("Keep the knee pain-free")
    expect(cover.locator("[data-coach-progress]")).to_contain_text(re.compile(r"Day 1 of 28"))
    # The planned day that is today shows the coach's effort and tempo (day 1 is on the plan's first weekday).
    for d in range(1, 4):
        chip = page.get_by_role("tab", name=re.compile(rf"^Day {d}\b"))
        if chip.count():
            chip.first.click()
            if page.get_by_text(first_name, exact=True).count():
                break
    dose = page.locator("[data-coach-dose]").first
    expect(dose).to_contain_text("Effort 6/10")
    expect(dose).to_contain_text("Tempo 3-1-1-0")
    shot(page, "client-workout")
    page.goto(BASE + "/app/plan?tab=diet")
    dcover = page.locator('[data-coach-cover="diet"]')
    expect(dcover).to_contain_text("Send me a photo")
    expect(dcover.locator("[data-coach-macros]")).to_contain_text("Protein")
    shot(page, "client-diet")

    # The end date passes: both plans leave his app ------------------------------------------------------------------------
    sql(f"update member_workouts set start_date = '{TODAY}'::date - 30, expires_on = '{TODAY}'::date - 1 where member_id = '{ROHIT}' and active")
    sql(f"update member_diets set start_date = '{TODAY}'::date - 30, expires_on = '{TODAY}'::date - 1 where member_id = '{ROHIT}' and active")
    sql("select app.expire_coach_plans()")
    assert sql(f"select count(*) from member_workouts where member_id = '{ROHIT}' and active") == "0"
    assert sql(f"select count(*) from notifications where member_id = '{ROHIT}' and title ilike '%has ended%'") != "0"
    page.goto(BASE + "/app/plan?tab=workout")
    expect(page.locator('[data-coach-ended="workout"]')).to_contain_text("has ended")
    expect(page.locator('[data-coach-cover="workout"]')).to_have_count(0)
    shot(page, "client-ended")
    ctx.close()
    browser.close()



def only_goal(scope, g):
    """Leaves one goal picked in the goals picker (part 52: up to three)."""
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
    try:
        run(p)
    except Exception as e:  # noqa: BLE001
        print("FAILED:", e)
        errors.append(f"failed: {e}")

real = [e for e in errors if "favicon" not in e]
print("errors:", len(real))
for e in real[:20]:
    print(" ", e)
sys.exit(1 if real else 0)
