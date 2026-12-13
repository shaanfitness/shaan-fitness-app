"""Challenges › 66 Days Challenge (parts 60–61) against the local test stack (fresh stack). Rohit (coaching plan, so App
Premium is included) opens the folder from his home screen, joins 66 days of habits (three, one per area), sets a
reminder, ticks a day off and sees his progress; then the hybrid plan: reads it by week, starts it, ticks a habit, saves
his squat max on Day 2 and sees the kg for every %, adds a snatch max from Day 4, sees an easier option on Day 6, ticks a
day off, finishes (the squat retest shows his gain), and reads a day in Telugu. A free app member sees the folder locked:
the outline, no sessions, and App Premium offered. The owner sees who joined. Also the join page's Premium list.
Usage: python3 scripts/e2e-challenge.py <base-url> <out-dir>"""
import json
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-challenge")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []
step = 0


def sql(q: str) -> str:
    return subprocess.check_output(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-Atc", q]).decode().strip()


def shot(page, name, full=False):
    global step
    step += 1
    page.screenshot(path=str(OUT / f"{step:02d}-{name}.png"), full_page=full)


def new_page(browser, size):
    ctx = browser.new_context(viewport=size, reduced_motion="reduce")
    ctx.route("**/rpc/booking_track", lambda r: r.fulfill(status=200, body="null", content_type="application/json"))
    ctx.route("**/net", lambda r: r.fulfill(status=200, content_type="application/json", body=json.dumps({"country": "KW"})))
    page = ctx.new_page()
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and errors.append(f"console: {m.text[:200]}"))
    page.on("dialog", lambda d: d.accept())
    return page


def no_overflow(page, what):
    w = page.evaluate("document.documentElement.scrollWidth - document.documentElement.clientWidth")
    assert w <= 1, f"{what}: the page scrolls sideways by {w}px"


ROHIT = sql("select id from members where email = 'member@example.com'")

with sync_playwright() as p:
    browser = p.chromium.launch()
    page = new_page(browser, {"width": 390, "height": 844})
    page.goto(BASE + "/login")
    page.fill("#email", "member@example.com")
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url("**/app", timeout=20000)

    # Home: the invitation leads to the folder.
    card = page.locator("[data-c66-home='invite']")
    expect(card).to_be_visible(timeout=15000)
    expect(card).to_contain_text("66 Days Challenge")
    card.click()
    page.wait_for_url("**/app/challenges/66-days")
    expect(page.locator("[data-c66-lock]")).to_have_count(0)
    expect(page.locator("[data-c66-plan='hybrid66']")).to_contain_text("66-Day Hybrid Challenge")
    shot(page, "folder")

    # 66 days of habits: intro, three habits (one per area), the commitment, a reminder.
    page.locator("[data-c66-habits-card]").click()
    page.wait_for_url("**/app/challenges/66-days/habits")
    expect(page.locator("[data-h66-intro='1']")).to_be_visible()
    page.locator("[data-h66-next]").click()
    page.locator("[data-h66-next]").click()
    page.locator("[data-h66-choose]").click()
    rows = page.locator("[data-h66-rows]")
    rows.locator("[data-habit='walk_work']").click()
    rows.locator("[data-habit='run20']").click()                       # same area: swaps
    expect(rows.locator("[data-habit='walk_work']")).to_have_attribute("aria-pressed", "false")
    expect(page.locator("[data-h66-review]")).to_be_disabled()
    rows.locator("[data-habit='protein_goal']").click()
    rows.locator("[data-habit='prayer']").scroll_into_view_if_needed()
    rows.locator("[data-habit='prayer']").click()
    expect(page.locator("[data-h66-legend]")).to_contain_text("Daily prayer")
    no_overflow(page, "choose habits")
    shot(page, "habits-choose", full=True)
    page.locator("[data-h66-review]").click()
    expect(page.locator("[data-h66-chosen] li")).to_have_count(3)
    page.locator("[data-h66-commit]").click()
    expect(page.locator("[data-h66-card]")).to_contain_text("Day 1 starts today")
    shot(page, "habits-card")
    page.locator("[data-h66-continue]").click()
    page.locator("[data-h66-time]").fill("21:30")
    page.locator("[data-h66-remind-save]").click()
    expect(page.locator("[data-h66-day='1']")).to_be_visible()
    run = json.loads(sql(f"select json_build_object('picks', picks, 'remind', to_char(remind_at, 'HH24:MI')) from challenge_runs where member_id = '{ROHIT}' and code = 'habits66'"))
    assert run == {"picks": ["run20", "protein_goal", "prayer"], "remind": "21:30"}, run
    for c in ("run20", "protein_goal", "prayer"):
        page.locator(f"[data-h66-habit='{c}']").click()
        expect(page.locator(f"[data-h66-habit='{c}']")).to_have_attribute("aria-pressed", "true")
    expect(page.get_by_text("Day 1 done. See you tomorrow.").first).to_be_visible()
    expect(page.locator("[data-h66-remind-open]")).to_contain_text("Reminder: 21:30")
    no_overflow(page, "habits today")
    shot(page, "habits-today", full=True)
    page.locator("[data-h66-progress]").click()
    expect(page.locator("[data-h66-dots] [data-dot]")).to_have_count(66)
    expect(page.locator("[data-h66-dots] [data-dot='full']")).to_have_count(1)
    shot(page, "habits-progress", full=True)

    # The hybrid plan, from the folder.
    page.goto(BASE + "/app/challenges/66-days")
    page.locator("[data-c66-plan='hybrid66']").click()
    page.wait_for_url("**/app/challenges/66-days/hybrid")

    # The plan before starting: what it takes, the habits, the weeks.
    intro = page.locator("[data-c66-intro]")
    expect(intro).to_contain_text("66 days of strength, Olympic lifting and conditioning")
    expect(intro).to_contain_text("Walk before work")
    expect(page.locator("[data-c66-meta]")).to_contain_text("Advanced")
    weeks = page.locator("[data-c66-weeks]")
    expect(weeks.locator("[data-week]")).to_have_count(10)
    expect(weeks.locator("[data-c66-card]")).to_have_count(7)
    expect(weeks.locator("[data-c66-card='1']")).to_contain_text("Day 1 · Push")
    expect(weeks.locator("[data-c66-card='1']")).to_contain_text("Upper push")
    expect(weeks.locator("[data-c66-card='7']")).to_contain_text("Day 7 · Mobility")
    weeks.locator("[data-week='10']").click()
    expect(weeks.locator("[data-c66-card]")).to_have_count(3)
    expect(weeks.locator("[data-c66-card='66']")).to_contain_text("Day 66 · Olympic lifting")
    weeks.locator("[data-week='1']").click()
    expect(page.locator("[data-c66-board] [data-c66-day]")).to_have_count(66)
    no_overflow(page, "overview")
    shot(page, "intro", full=True)

    # Start.
    page.locator("[data-c66-start]").click()
    expect(page.locator("[data-c66-next='1']")).to_be_visible()
    habits = page.locator("[data-c66-habits]")
    habits.locator("[data-habit='walk']").click()
    expect(habits.locator("[data-habit='walk']")).to_have_attribute("aria-pressed", "true")
    run = json.loads(sql(f"select row_to_json(c) from challenge_runs c where member_id = '{ROHIT}' and code = 'hybrid66'"))
    assert run["code"] == "hybrid66" and any("walk" in v for v in run["habits"].values()), run
    shot(page, "started", full=True)

    # Day 2: the max test, then kg for every %.
    page.locator("[data-c66-card='2']").click()
    page.wait_for_url("**/app/challenges/66-days/hybrid/2")
    expect(page.get_by_role("heading", name="Day 2 · Back squat")).to_be_visible()
    test = page.locator("[data-c66-test='squat']")
    test.locator("input").fill("100")
    test.get_by_role("button", name="Save").click()
    backoff = page.locator("[data-c66-block='backoff']")
    expect(backoff).to_contain_text("50% ≈ 50 kg")
    expect(backoff).to_contain_text("65% ≈ 65 kg")
    expect(backoff).to_contain_text("75% ≈ 75 kg")
    expect(page.locator("[data-c66-block='metcon']")).to_contain_text("2 × 7-min AMRAP")
    expect(page.locator("[data-howto='reverse-lunge']")).to_be_visible()
    no_overflow(page, "day 2")
    shot(page, "day2", full=True)
    page.locator("[data-c66-done]").click()
    expect(page.locator("[data-c66-undo]")).to_be_visible()
    assert sql(f"select days_done from challenge_runs where member_id = '{ROHIT}' and code = 'hybrid66'") == "1"

    # Day 4: no snatch max yet, so the app asks for one.
    page.goto(BASE + "/app/66-day/4")                    # the old address still works
    page.wait_for_url("**/app/challenges/66-days/hybrid/4")
    snatch = page.locator("[data-c66-item='Snatch']").first
    expect(snatch).to_contain_text("75%")
    snatch.locator("[data-add-max='snatch']").click()
    page.locator("[data-max='snatch'] input").fill("60")
    page.locator("[data-max='snatch']").get_by_role("button", name="Save").click()
    expect(snatch).to_contain_text("75% ≈ 45 kg")
    shot(page, "day4")

    # Day 6: an easier option for ring muscle-ups.
    page.goto(BASE + "/app/challenges/66-days/hybrid/6")
    expect(page.locator("[data-c66-item='Ring Muscle-Ups'] [data-easy]")).to_contain_text("Easier: jumping muscle-ups")
    expect(page.locator("[data-c66-item='Double Unders'] [data-easy]")).to_contain_text("twice as many single unders")

    # Logging sets from Day 1.
    page.goto(BASE + "/app/challenges/66-days/hybrid/1")
    page.locator("[data-log='DB Military Press']").click()
    expect(page.get_by_role("dialog")).to_contain_text("DB Military Press")
    page.keyboard.press("Escape")

    # Finished: all 66 days, with the retest.
    sql(f"update challenge_runs set done = (select jsonb_object_agg(d::text, now()::text) from generate_series(1, 65) d), days_done = 65, "
        f"maxes = maxes || '{{\"squat_retest\": 110}}' where member_id = '{ROHIT}' and code = 'hybrid66'")
    page.goto(BASE + "/app/challenges/66-days/hybrid/66")
    page.locator("[data-c66-done]").click()
    expect(page.locator("[data-c66-undo]")).to_be_visible()
    page.goto(BASE + "/app/challenges/66-days/hybrid")
    fin = page.locator("[data-c66-finished]")
    expect(fin).to_contain_text("You finished the 66-Day Hybrid Challenge")
    expect(fin).to_contain_text("Back squat: 100 kg → 110 kg")
    shot(page, "finished")
    page.goto(BASE + "/app/challenges/66-days/hybrid/65")
    expect(page.locator("[data-c66-test='squat_retest']")).to_contain_text("+10 kg since Day 2")

    # In Telugu.
    page.evaluate("localStorage.setItem('sf.lang', 'te')")
    page.goto(BASE + "/app/challenges/66-days/hybrid/2")
    expect(page.get_by_role("heading", name="2వ రోజు · బ్యాక్ స్క్వాట్")).to_be_visible(timeout=15000)
    expect(page.locator("[data-c66-block='backoff']")).to_contain_text("బ్యాక్-ఆఫ్ సెట్లు")
    shot(page, "day2-telugu")
    page.evaluate("localStorage.setItem('sf.lang', 'en')")

    # A free app member: the folder is locked; the plan shows its outline but no sessions.
    sql("select public.app_signup('{\"first_name\": \"Free\", \"email\": \"free.member@example.com\", \"password\": \"strongpass1\", \"country\": \"GB\"}'::jsonb)")
    sql("insert into client_briefs (member_id, studio_id, checked_at, risk) select id, studio_id, now(), 'low' from members where email = 'free.member@example.com' "
        "on conflict (member_id) do update set checked_at = now()")
    free = new_page(browser, {"width": 390, "height": 844})
    free.goto(BASE + "/login")
    free.fill("#email", "free.member@example.com")
    free.fill("#password", "strongpass1")
    free.get_by_role("button", name="Sign in").click()
    free.wait_for_url("**/app", timeout=20000)
    expect(free.locator("[data-c66-home='invite']")).to_contain_text("App Premium", timeout=15000)
    free.goto(BASE + "/app/challenges")
    free.locator("[data-c66-folder]").click()
    expect(free.locator("[data-c66-lock]")).to_contain_text("£4.99", timeout=15000)
    shot(free, "folder-locked")
    free.locator("[data-c66-habits-card]").click()
    expect(free.locator("[data-c66-get-premium]")).to_be_visible()
    expect(free.locator("[data-h66-next]")).to_have_count(0)
    free.goto(BASE + "/app/challenges/66-days/hybrid/1")
    expect(free.locator("[data-c66-day-outline]")).to_contain_text("DB Military Press")
    expect(free.get_by_text("3 × 8–10")).to_have_count(0)
    free.locator("[data-c66-get-premium]").click()
    free.wait_for_url("**/app/upgrade")
    shot(free, "upgrade-from-lock")

    # The join page lists the challenge under App Premium (Kuwait: dinars).
    join = new_page(browser, {"width": 390, "height": 844})
    join.goto(BASE + "/workouts")
    expect(join.locator("[data-wa-premium]")).to_contain_text("The 66 Days Challenge", timeout=15000)
    expect(join.locator("[data-wa-price]")).to_have_text("KWD 1.49 a month or KWD 11.99 a year")
    shot(join, "join-kuwait")

    # The owner sees who started.
    owner = new_page(browser, {"width": 1280, "height": 900})
    owner.goto(BASE + "/login")
    owner.fill("#email", "shaanfitnessgym@gmail.com")
    owner.fill("#password", "local-test")
    owner.get_by_role("button", name="Sign in").click()
    owner.wait_for_url("**/dashboard")
    owner.goto(BASE + "/premium")
    stats = owner.locator("[data-challenge-stats]")
    expect(stats).to_contain_text("1 started", timeout=15000)
    expect(stats.locator("[data-habits-stats]")).to_contain_text("1 joined")
    expect(stats).to_contain_text("1 finished")
    expect(stats).to_contain_text("Rohit")
    expect(owner.locator("[data-tier-row]")).to_have_count(13)
    shot(owner, "owner-stats")
    browser.close()

assert not errors, "\n".join(errors)
print("challenge: ok")
