"""Click-through of part 82 on the local test stack (fresh stack): plans keep nothing the client's health rules out, and
the coach can move training days.
 - Rohit's brief: a moderate left-knee injury and high blood pressure.
 - A program he already has (from the guide) is made safe by itself when the coach opens it: the clashing moves are
   swapped, noted for the coach, and the "Change days" pop-up moves Day 1 to another weekday.
 - Assigning one of the coach's programs shows what is swapped for him before it goes.
 - The workout maker: nothing the plan check can fix is left for the coach; Day 1 moves to another weekday with its
   exercises; after sending, "Change days" moves the days of the sent plan and tells Rohit.
 - The diet maker: no food the check would leave out or swap is left in.
Usage: python3 scripts/e2e-safe-plans.py <base-url> <out-dir>"""
import re
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "/tmp/shots-safe-plans")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []
step = 0
STUDIO = "00000000-0000-4000-8000-000000000001"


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


def login(page, email, home):
    page.goto(BASE + "/login")
    page.fill("#email", email)
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url("**" + home)


def toast(page, text):
    expect(page.locator('div[aria-live="polite"]').filter(has_text=text).first).to_be_visible(timeout=10000)


ROHIT = sql("select id from members where email = 'member@example.com'")
TODAY = sql(f"select app.today('{STUDIO}')")
COACH = sql(f"select id from staff where email = 'coach@example.com'")
sql(f"update members set gender = 'male' where id = '{ROHIT}'")
sql(f"delete from client_briefs where member_id = '{ROHIT}'; delete from program_runs where member_id = '{ROHIT}'")
sql(f"""insert into client_briefs (member_id, studio_id, checked_at, risk, injuries, conditions, assessment)
        select id, studio_id, now(), 'low', '[{{"area": "knee", "side": "left", "severity": "moderate"}}]'::jsonb, array['hypertension'], '{{"level": "Beginner"}}'::jsonb
        from members where id = '{ROHIT}'""")
# A program he already follows, straight from the guide (before his brief said anything about the knee).
sql(f"""insert into program_runs (studio_id, member_id, code, coach_id, start_date, created_by, title)
        values ('{STUDIO}', '{ROHIT}', 'ffl8', '{COACH}', '{TODAY}', '{COACH}', 'Rohit''s Fat Loss')""")


def run(p):
    browser = p.chromium.launch()
    ctx = browser.new_context(viewport={"width": 390, "height": 844})
    page = ctx.new_page()
    watch(page)
    login(page, "coach@example.com", "/coach")

    # The program he has: made safe by itself ---------------------------------------------------------------------------------
    page.goto(f"{BASE}/coach/clients/{ROHIT}?tab=program")
    made = page.locator("[data-made-safe]")
    expect(made).to_be_visible(timeout=30000)
    expect(made).to_contain_text("knee")
    n = int(made.get_attribute("data-made-safe"))
    assert n > 0
    toast(page, "for Rohit’s health")
    got = sql(f"select (program is not null)::text || '|' || (coach_notes like 'Made safe for the brief%')::text from program_runs where member_id = '{ROHIT}' and status = 'active'")
    assert got == "true|true", got
    swapped = int(sql(f"select count(*) from program_runs r, jsonb_array_elements(r.program->'days') d, jsonb_array_elements(d->'items') i where r.member_id = '{ROHIT}' and r.status = 'active' and i->>'key' like '%-s'"))
    assert 0 < swapped <= n, (swapped, n)
    expect(page.locator("[data-clashes]")).to_have_count(0)
    expect(page.locator("[data-coach-only]")).to_contain_text("Made safe for the brief")
    shot(page, "program-made-safe")
    # Opening it again changes nothing more.
    page.reload()
    expect(page.locator("[data-program-run]")).to_be_visible(timeout=30000)
    page.wait_for_timeout(1500)
    assert sql(f"select count(*) from program_runs r, jsonb_array_elements(r.program->'days') d, jsonb_array_elements(d->'items') i where r.member_id = '{ROHIT}' and r.status = 'active' and i->>'key' like '%-s-s'") == "0"

    # Change days: Day 1 on the day after.
    page.locator("[data-change-days]").click()
    sheet = page.locator("[data-move-start]")
    expect(sheet).to_be_visible()
    nxt = sql(f"select to_char(date '{TODAY}' + 1, 'Dy')")
    if sql(f"select extract(isodow from date '{TODAY}')") == "7":
        nxt = sql(f"select to_char(date '{TODAY}' - 1, 'Dy')")   # Sunday: the week shown runs Monday to Sunday
    sheet.locator(f"[data-start-on={nxt}]").click()
    shot(page, "program-change-days")
    sheet.locator("[data-save-start]").click()
    toast(page, "Day 1 is now")
    assert sql(f"select to_char(start_date, 'Dy') from program_runs where member_id = '{ROHIT}' and status = 'active'") == nxt

    # Assigning one of the coach's programs: the swaps show before it goes ---------------------------------------------------
    page.get_by_role("button", name="Make a new program for Rohit").click()
    page.locator("[data-assign]").first.click()
    send = page.locator("[data-program-send]")
    expect(send).to_be_visible()
    safe = send.locator("[data-made-safe]")
    expect(safe).to_be_visible()
    k = int(safe.get_attribute("data-made-safe"))
    first = safe.locator("[data-swap]").first
    key = first.get_attribute("data-swap")
    first.locator("select").select_option("skip")
    shot(page, "assign-made-safe")
    send.locator("[data-send-program]").click()
    toast(page, "sent to Rohit")
    got = sql(f"select (program is not null)::text || '|' || (coach_notes like '%Made safe for the brief%')::text || '|' || "
              f"(select count(*) from jsonb_array_elements(program->'days') d, jsonb_array_elements(d->'items') i where i->>'key' = '{key}' or i->>'key' = '{key}-s') "
              f"from program_runs where member_id = '{ROHIT}' and status = 'active'")
    assert got == "true|true|0", (got, k)

    # The workout maker ----------------------------------------------------------------------------------------------------
    page.goto(f"{BASE}/coach/clients/{ROHIT}?tab=workout")
    left = page.locator("[data-left-out]")
    expect(left).to_contain_text("Kept out of Rohit", timeout=30000)
    # Six days (as Dhanesh's): no day over 30 sets, no muscle over 25 a week, nothing to answer that the app could fix.
    page.select_option("#ws-days", "6")
    page.locator("[data-generate-workout]").click()
    expect(page.locator('[data-day="6"] [data-item]').first).to_be_visible()
    expect(page.locator("[data-check-id^='daysets'], [data-check-id^='vol:'], [data-check-id^='daylong'], [data-check-id='balance']")).to_have_count(0)
    expect(page.locator("[data-check=critical] [data-check-fix], [data-check=warning] [data-check-fix]")).to_have_count(0)
    shot(page, "workout-six-days")
    page.select_option("#ws-days", "3")
    page.locator("[data-generate-workout]").click()
    expect(page.locator('[data-day="1"] [data-item]').first).to_be_visible()
    # Nothing the check can fix by itself is left for the coach.
    expect(page.locator("[data-check=critical] [data-check-fix], [data-check=warning] [data-check-fix]")).to_have_count(0)
    names = page.locator("[data-item]").evaluate_all("els => els.map(e => e.getAttribute('data-item'))")
    assert not [x for x in names if re.search(r"jump|lunge|pistol|box|step.?up|squat", x, re.I)], names
    # Day 1 to Saturday: its exercises go with it, and it becomes Day 3.
    wd = [page.locator(f"[data-day-weekday='{d}']").input_value() for d in (1, 2, 3)]
    day1 = page.locator('[data-day="1"] [data-item]').evaluate_all("els => els.map(e => e.getAttribute('data-item'))")
    page.locator("[data-day-weekday='1']").select_option("6")
    expect(page.locator("[data-day-weekday='3']")).to_have_value("6")
    assert page.locator('[data-day="3"] [data-item]').evaluate_all("els => els.map(e => e.getAttribute('data-item'))") == day1
    assert [page.locator(f"[data-day-weekday='{d}']").input_value() for d in (1, 2)] == wd[1:]
    shot(page, "workout-day-moved")
    for li in page.locator("[data-check=warning], [data-check=critical]").all():
        li.locator("[data-check-keep]").click()
        li.locator("[data-check-reason]").fill("Reviewed with him")
    page.locator("[data-send-workout]").click()
    toast(page, "Workout sent to Rohit")
    sent = sql(f"select array_to_string(weekdays, ',') from member_workouts where member_id = '{ROHIT}' and active")
    assert sent == ",".join(sorted(wd[1:] + ["6"], key=int)), sent
    on3 = sql(f"select string_agg(i.exercise_name, '|' order by i.seq) from workout_plan_items i join member_workouts w on w.plan_id = i.plan_id where w.member_id = '{ROHIT}' and w.active and i.day = 3")
    assert on3.split("|") == day1, (on3, day1)

    # After sending: Day 3 (Saturday) back to Monday, the day it was.
    page.locator("[data-move-days]").click()
    sheet = page.locator("[data-move-days-sheet]")
    expect(sheet.locator("[data-move-day='3']")).to_contain_text(re.compile("|".join(map(re.escape, day1))))
    sheet.locator("[data-move-day='3'] select").select_option(wd[0])
    shot(page, "workout-change-days")
    sheet.locator("[data-save-days]").click()
    toast(page, "Rohit now trains on")
    assert sql(f"select array_to_string(weekdays, ',') from member_workouts where member_id = '{ROHIT}' and active") == ",".join(wd)
    on1 = sql(f"select string_agg(i.exercise_name, '|' order by i.seq) from workout_plan_items i join member_workouts w on w.plan_id = i.plan_id where w.member_id = '{ROHIT}' and w.active and i.day = 1")
    assert on1.split("|") == day1, (on1, day1)
    assert sql(f"select count(*) from notifications where member_id = '{ROHIT}' and title = 'Your training days changed'") == "1"
    expect(page.locator("[data-current-workout]")).to_contain_text("Mon")

    # The diet maker -------------------------------------------------------------------------------------------------------
    page.locator('[data-coach-tab="diet"]').click()
    page.locator("[data-generate-diet]").click()
    expect(page.locator("[data-meal]").first).to_be_visible()
    # Only "add a protein" points may be left (when no protein food that fits is left to add).
    left_over = page.locator("[data-check=critical], [data-check=warning]").filter(has=page.locator("[data-check-fix]")).evaluate_all("els => els.map(e => e.getAttribute('data-check-id'))")
    assert all(x in ("prot", "quality", "carbonly") for x in left_over), left_over
    foods = page.locator("[data-meal] .font-semibold").evaluate_all("els => els.map(e => e.textContent)")
    assert not [f for f in foods if re.search(r"pickle|papad|chips|namkeen", f or "", re.I)], foods
    shot(page, "diet-made-safe")
    ctx.close()

    # Rohit sees the new days --------------------------------------------------------------------------------------------------
    ctx = browser.new_context(viewport={"width": 390, "height": 844})
    page = ctx.new_page()
    watch(page)
    login(page, "member@example.com", "/app")
    page.goto(BASE + "/app/plan?tab=workout")
    expect(page.get_by_text(re.compile("Mon"))).not_to_have_count(0)
    shot(page, "client-days")
    ctx.close()
    browser.close()


with sync_playwright() as p:
    run(p)
real = [e for e in errors if "favicon" not in e]
if real:
    print("\n".join(real))
    sys.exit(1)
print("safe plans: ok")
