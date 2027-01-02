"""Click-through of the client app's looks (Dawn and Night) against the local test stack (fresh stack): off until chosen,
the print and the numbers on Home checked against the database, the one next step in each situation, the looks on every
client page (phone and computer: page errors, anything wider than the screen), the owner's starting look, Telugu, and the
coach's side: what clients just did, plans ending, and the client's print. The website never wears a look.
Usage: python3 scripts/e2e-client-looks.py <base-url> <out-dir>"""
import atexit
import subprocess
import sys
from pathlib import Path

from contrast import JS as CONTRAST
from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-client-looks")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []
atexit.register(lambda: [print("PROBLEM", e) for e in dict.fromkeys(errors)])


def sql(q: str) -> str:
    return subprocess.check_output(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-v", "ON_ERROR_STOP=1", "-Atc", q]).decode().strip()


ROHIT = sql("select id from members where email = 'member@example.com'")
STUDIO = sql(f"select studio_id from members where id = '{ROHIT}'")
TODAY = sql("select (now() at time zone 'Asia/Kolkata')::date")
# The places on each background that are hardest to read on.
GROUND = {"dawn": ["#BCE1DD", "#F8CDB8"], "night": ["#15384A", "#070C13"]}
WIDE = "() => document.documentElement.scrollWidth - document.documentElement.clientWidth"


def watch(pg):
    pg.on("pageerror", lambda e: errors.append(f"pageerror {pg.url}: {e}"))
    pg.on("console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and errors.append(f"console {pg.url}: {m.text[:200]}"))
    pg.on("response", lambda r: r.status >= 400 and errors.append(f"{r.status} {r.request.method} {r.url[:160]}"))


def login(pg, email, home):
    pg.goto(BASE + "/login")
    pg.fill("#email", email)
    pg.fill("#password", "local-test")
    pg.get_by_role("button", name="Sign in").click()
    pg.wait_for_url("**" + home)


def attend(offsets):
    """This client's check-ins, and nothing else: one on each of these days before today."""
    sql(f"delete from workout_logs where member_id = '{ROHIT}'")
    sql(f"delete from attendance where member_id = '{ROHIT}'")
    for o in offsets:
        sql(f"insert into attendance (studio_id, member_id, date, check_in, source) values ('{STUDIO}', '{ROHIT}', date '{TODAY}' - {o}, ((date '{TODAY}' - {o}) + time '06:05') at time zone 'Asia/Kolkata', 'qr')")


PAGES = ["", "/book", "/plan", "/plan?tab=progress", "/community", "/community/me", "/chat", "/profile", "/track", "/diary", "/health-check", "/tools", "/library", "/recipes", "/articles", "/attendance", "/memberships", "/details",
         "/coaches", "/challenges", "/challenges/66-days", "/store", "/wallet", "/appointments", "/refer", "/notifications", "/analysis", "/free-plans", "/feedback", "/contact", "/results", "/traffic", "/plans", "/upgrade"]

with sync_playwright() as p:
    b = p.chromium.launch()
    cx = b.new_context(viewport={"width": 390, "height": 844}, device_scale_factor=2)
    pg = cx.new_page()
    watch(pg)
    gaps = [70, 69, 67, 66, 65, 63, 62, 60, 59, 50, 49, 48, 46, 45, 42, 41, 39, 38, 36, 35, 32, 31, 30, 28, 27, 25, 24, 21, 20, 18, 17, 14, 13, 11, 10, 7, 6, 4, 3, 1]
    attend(gaps)
    login(pg, "member@example.com", "/app")
    pg.wait_for_load_state("networkidle")
    assert pg.evaluate("document.documentElement.dataset.look") is None, "a client's app changed before they chose"
    assert pg.locator("[data-spot-home]").count() == 0
    # The client picks Dawn in Profile.
    pg.goto(BASE + "/app/profile")
    pg.locator("[data-client-look=dawn]").click()
    expect(pg.locator("html")).to_have_attribute("data-look", "dawn")
    pg.goto(BASE + "/app")
    expect(pg.locator("[data-spot-count]")).to_have_text(str(len(gaps)), timeout=8000)
    assert pg.locator("[data-print]").get_attribute("data-print") == str(len(gaps)) == sql(f"select count(distinct date) from attendance where member_id = '{ROHIT}'")
    week = sql(f"select count(distinct date) from attendance where member_id = '{ROHIT}' and date >= date_trunc('week', date '{TODAY}')::date")
    assert pg.locator("[data-spot-week]").get_attribute("data-spot-week") == week
    pg.wait_for_timeout(1800)
    pg.screenshot(path=str(OUT / "01-dawn-home.png"), full_page=True)
    pg.screenshot(path=str(OUT / "01-dawn-home-top.png"))
    pg.goto(BASE + "/app/profile")
    pg.locator("[data-client-look=night]").click()
    pg.goto(BASE + "/app")
    pg.wait_for_timeout(2500)
    pg.screenshot(path=str(OUT / "02-night-home-top.png"))
    pg.screenshot(path=str(OUT / "02-night-home.png"), full_page=True)

    def step(offsets, want, name):
        attend(offsets)
        pg.goto(BASE + "/app")
        pg.wait_for_selector("[data-spot-home] [data-print]")
        pg.wait_for_load_state("networkidle")
        if want:
            got = pg.locator("[data-spot-step]").get_attribute("data-spot-step")
            assert got in want, f"{name}: {got}, wanted {want}"
        pg.wait_for_timeout(1200)
        pg.screenshot(path=str(OUT / f"03-{name}.png"))

    sql(f"delete from batch_members where member_id = '{ROHIT}'")
    step([9, 11], ("away",), "away")
    assert "9 days ago" in pg.locator("[data-spot-step]").inner_text()
    step([0, 2], ("done", "on"), "done")
    step([], ("free",), "empty")
    expect(pg.locator("[data-spot-count]")).to_have_text("0")
    # 72 check-ins use up this client's sessions, so there is no current plan and no next step: the print is still there.
    step(list(range(1, 73)), (), "full")
    expect(pg.locator("[data-spot-print]")).to_contain_text("This print is full")
    step(list(range(1, 76)), (), "second")
    expect(pg.locator("[data-spot-count]")).to_have_text("3")
    assert pg.locator("[data-print]").get_attribute("data-print-no") == "2"
    attend(gaps)

    for look in ("dawn", "night"):
        pg.goto(BASE + "/app/profile")
        pg.locator(f"[data-client-look={look}]").click()
        for w in (390, 1280):
            pg.set_viewport_size({"width": w, "height": 844})
            for path in PAGES:
                pg.goto(BASE + "/app" + path)
                pg.wait_for_load_state("networkidle")
                over = pg.evaluate(WIDE)
                if over > 1:
                    errors.append(f"{look} {w}px {path or '/'}: {over}px wider than the screen")
                if w == 390:
                    for ratio, text, key in pg.evaluate(CONTRAST, GROUND[look]):
                        errors.append(f"{look} contrast {ratio} on {path or '/'}: {text!r} ({key})")
                if w == 390 or path in ("", "/plan", "/track"):
                    pg.screenshot(path=str(OUT / f"p-{look}-{w}-{(path.strip('/') or 'home').replace('/', '_').replace('?', '_')}.png"))
        pg.set_viewport_size({"width": 390, "height": 844})
    # Telugu
    pg.goto(BASE + "/app/profile")
    pg.get_by_role("radio", name="తెలుగు").click()
    pg.goto(BASE + "/app")
    expect(pg.locator("[data-spot-home]")).to_contain_text("మీ ముద్ర", timeout=8000)
    pg.wait_for_timeout(1800)
    pg.screenshot(path=str(OUT / "04-telugu.png"), full_page=True)
    assert pg.evaluate(WIDE) <= 1
    # When their days can't load, the home says so; it never says 0.
    pg.route("**/rest/v1/attendance*", lambda r: r.abort())
    pg.goto(BASE + "/app")
    expect(pg.locator("[data-spot-home] [role=alert]")).to_be_visible(timeout=30000)
    assert pg.locator("[data-spot-count]").count() == 0
    # The website never wears a look.
    cx.close()
    cx = b.new_context(viewport={"width": 390, "height": 844})
    cx.add_init_script("localStorage.setItem('sf.look.client', 'night')")
    pg = cx.new_page()
    pg.goto(BASE + "/")
    pg.wait_for_timeout(1500)
    assert pg.evaluate("document.documentElement.dataset.look") is None, "the website wore a look"
    cx.close()

    # The owner sets what clients start with; a client who never picked gets it.
    cx = b.new_context(viewport={"width": 1280, "height": 900})
    pg = cx.new_page()
    watch(pg)
    login(pg, "shaanfitnessgym@gmail.com", "/dashboard")
    pg.goto(BASE + "/more")
    pg.select_option("#def-client", "dawn")
    expect(pg.locator('div[aria-live="polite"]').filter(has_text="Client app look saved").first).to_be_visible(timeout=8000)
    assert sql(f"select settings->>'client_look' from studios where id = '{STUDIO}'") == "dawn"
    assert sql(f"select settings ? 'themes' from studios where id = '{STUDIO}'") == "t", "the other settings were lost"
    cx.close()
    cx = b.new_context(viewport={"width": 390, "height": 844})
    pg = cx.new_page()
    watch(pg)
    login(pg, "member@example.com", "/app")
    expect(pg.locator("html")).to_have_attribute("data-look", "dawn", timeout=8000)
    cx.close()
    sql(f"update studios set settings = settings - 'client_look' where id = '{STUDIO}'")

    # The coach: what clients just did, from the same records.
    coach = sql("select p.id from auth.users u join profiles p on p.id = u.id where u.email = 'coach@example.com'")
    staff = sql(f"select id from staff where user_id = '{coach}' limit 1")
    sql(f"update members set trainer_id = '{staff}' where id = '{ROHIT}'")
    attend([0, 2, 3])
    sql(f"insert into food_logs (studio_id, member_id, date, meal, name, calories) values ('{STUDIO}', '{ROHIT}', '{TODAY}', 'Breakfast', 'Idli', 120), ('{STUDIO}', '{ROHIT}', '{TODAY}', 'Breakfast', 'Sambar', 90)")
    sql(f"insert into measurements (studio_id, member_id, measured_on, weight_kg) values ('{STUDIO}', '{ROHIT}', '{TODAY}', 71.4)")
    # A workout this coach made for the client that ends in three days shows under "Plans ending", and opens their workout.
    sql(f"update member_workouts set expires_on = date '{TODAY}' + 3, assigned_by = '{staff}' where member_id = '{ROHIT}' and active")
    for w in (390, 1280):
        cx = b.new_context(viewport={"width": w, "height": 900})
        pg = cx.new_page()
        watch(pg)
        login(pg, "coach@example.com", "/coach")
        feed = pg.locator("[data-client-feed]")
        expect(feed.locator("[data-feed=food]").first).to_contain_text("logged 2 foods, 210 kcal", timeout=10000)
        expect(feed.locator("[data-feed=weight]").first).to_contain_text("weighed 71.4 kg")
        expect(feed.locator("[data-feed=in]").first).to_contain_text("checked in")
        ending = pg.locator("[data-plans-ending] a").filter(has_text="Workout ends")
        expect(ending.first).to_be_visible(timeout=8000)
        assert ending.first.get_attribute("href") == f"/coach/clients/{ROHIT}?tab=workout"
        pg.wait_for_timeout(600)
        assert pg.evaluate(WIDE) <= 1
        pg.screenshot(path=str(OUT / f"05-coach-{w}.png"), full_page=True)
        pg.goto(BASE + f"/coach/clients/{ROHIT}")
        expect(pg.locator("[data-coach-print]")).to_have_attribute("data-coach-print", "3", timeout=8000)
        pg.wait_for_timeout(400)
        pg.screenshot(path=str(OUT / f"06-coach-client-{w}.png"))
        cx.close()
    b.close()

print("client looks:", "FAILED" if errors else "all good")
sys.exit(1 if errors else 0)
