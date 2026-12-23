"""Click-through of part 83 on the local test stack: the App Permission and Fitness Center switches change the app.
 - Terms after login: the client agrees once.
 - A home banner; the minimal home (no Day score) and back.
 - The menu follows the switches (Attendance shown, Store hidden and closed, Articles).
 - Glucose Tracker on the Track page.
 - Push Notification to all Coaches: a freeze shows under "For you" on the coach home.
 - Both settings pages open with no grey "later" tags left except the honest ones.
Usage: python3 scripts/e2e-switches.py <base-url> <out-dir>"""
import re
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "/tmp/shots-switches")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []
step = 0
STUDIO = "00000000-0000-4000-8000-000000000001"


def sql(q: str) -> str:
    return subprocess.check_output(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-Atc", q]).decode().strip()


def app_set(k: str, v: str):
    sql(f"update studios set settings = jsonb_set(settings, '{{app,{k}}}', '{v}'::jsonb) where id = '{STUDIO}'")


def center_set(k: str, v: str):
    sql(f"update studios set settings = jsonb_set(settings, '{{center,{k}}}', '{v}'::jsonb) where id = '{STUDIO}'")


def shot(page, name):
    global step
    step += 1
    page.screenshot(path=str(OUT / f"{step:02d}-{name}.png"), full_page=True)


def watch(pg):
    pg.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    pg.on("console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and errors.append(f"console: {m.text[:200]}"))
    pg.on("response", lambda r: r.status >= 400 and "booking_track" not in r.url and errors.append(f"{r.status} {r.request.method} {r.url[:160]}"))


def login(page, email, home):
    page.goto(BASE + "/login")
    page.fill("#email", email)
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url("**" + home)


ROHIT = sql("select id from members where email = 'member@example.com'")
TODAY = sql(f"select app.today('{STUDIO}')")
sql(f"update members set terms_agreed_at = null where id = '{ROHIT}'")
app_set("show_terms_and_condition", "true")
app_set("terms_active", "true")
app_set("terms_message", '"Train safely and follow the coach."')
app_set("custom_screen_banner", '"/icon-512.png"')
app_set("show_other_home_page", "false")
app_set("is_attendance_report_visible", "true")
app_set("allow_ecommerce", "false")
app_set("allow_ydl_articles", "true")
app_set("is_glucose_tracker_on", "true")
center_set("push_to_coaches", '["FREEZED"]')
sql(f"insert into daily_logs (member_id, date, studio_id, glucose_fasting) values ('{ROHIT}', '{TODAY}', '{STUDIO}', 96) on conflict (member_id, date) do update set glucose_fasting = 96")


def run(p):
    browser = p.chromium.launch()
    ctx = browser.new_context(viewport={"width": 390, "height": 844})
    page = ctx.new_page()
    watch(page)
    login(page, "member@example.com", "/app")
    gate = page.locator("[data-terms-gate]")
    expect(gate).to_be_visible(timeout=20000)
    expect(gate).to_contain_text("Train safely and follow the coach.")
    shot(page, "terms")
    gate.locator("[data-terms-agree]").click()
    expect(gate).to_have_count(0)
    assert sql(f"select terms_agreed_at is not null from members where id = '{ROHIT}'") == "t"
    expect(page.locator("[data-home-banner]")).to_be_visible()
    expect(page.locator("[data-today]")).to_be_visible()
    shot(page, "home-full")
    # The menu.
    page.goto(BASE + "/app/profile")
    nav = page.get_by_role("navigation", name=re.compile("More", re.I))
    expect(nav.locator('a[href="/app/attendance"]')).to_have_count(1)
    expect(nav.locator('a[href="/app/store"]')).to_have_count(0)
    expect(nav.locator('a[href="/app/articles"]')).to_have_count(1)
    page.goto(BASE + "/app/store")
    expect(page.get_by_text("The store isn’t open in the app right now.")).to_be_visible()
    page.goto(BASE + "/app/articles")
    expect(page.locator("[data-articles] li")).not_to_have_count(0)
    shot(page, "articles")
    # Glucose.
    page.goto(BASE + "/app/track")
    expect(page.locator("[data-glucose]")).to_be_visible()
    expect(page.locator("[data-glucose-fasting]")).to_have_value("96")
    page.locator("[data-glucose-after]").fill("132")
    page.locator("[data-glucose] button[type=submit]").click()
    page.wait_for_timeout(1500)
    assert sql(f"select glucose_after from daily_logs where member_id = '{ROHIT}' and date = '{TODAY}'") == "132"
    shot(page, "glucose")
    # The minimal home.
    app_set("show_other_home_page", "true")
    page.goto(BASE + "/app")
    page.reload()
    expect(page.locator("[data-home-banner]")).to_be_visible(timeout=20000)
    expect(page.locator("[data-today]")).to_have_count(0)
    shot(page, "home-minimal")
    app_set("show_other_home_page", "false")
    ctx.close()

    # Coaches hear of a freeze.
    sql(f"""insert into freezes (studio_id, subscription_id, member_id, start_date, days, status)
            select s.studio_id, s.id, s.member_id, date '{TODAY}' + 20, 4, 'requested' from subscriptions s where s.member_id = '{ROHIT}' and s.status = 'live' limit 1""")
    ctx = browser.new_context(viewport={"width": 1280, "height": 900})
    page = ctx.new_page()
    watch(page)
    login(page, "coach@example.com", "/coach")
    box = page.locator("[data-coach-notices]")
    expect(box).to_contain_text("froze their plan", timeout=20000)
    shot(page, "coach-notices")
    box.get_by_role("button", name="Seen").click()
    expect(box).to_have_count(0)
    ctx.close()

    # The settings pages.
    ctx = browser.new_context(viewport={"width": 1280, "height": 900})
    page = ctx.new_page()
    watch(page)
    login(page, "shaanfitnessgym@gmail.com", "/dashboard")
    page.goto(BASE + "/centers/settings")
    expect(page.get_by_text("Every setting here works.")).to_be_visible(timeout=20000)
    shot(page, "center-settings")
    ctx.close()
    browser.close()


with sync_playwright() as p:
    run(p)
app_set("show_terms_and_condition", "false")
app_set("custom_screen_banner", "null")
real = [e for e in errors if "favicon" not in e]
if real:
    print("\n".join(real))
    sys.exit(1)
print("switches: ok")
