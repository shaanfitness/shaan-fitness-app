"""Start times, against the local test stack (fresh stack): a client scanning the door QR outside their start time
gets a buzzing pop-up to call the front desk; the desk sees them at the bottom of the dashboard and lets them in, and
the client's phone shows it. From the pop-up, "Change my start time" opens the app's sheet of times with the same price;
the client moves. The owner's Door QR card has the start time settings.
Usage: python3 scripts/e2e-times.py <base-url> <out-dir>"""
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-times")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []
step = 0
STUDIO = "00000000-0000-4000-8000-000000000001"
DOOR = "e2edoortimes0123456789"
ANDROID = "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"


def sql(q: str) -> str:
    return subprocess.check_output(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-Atc", q]).decode().strip()


def shot(page, name):
    global step
    step += 1
    page.screenshot(path=str(OUT / f"{step:02d}-{name}.png"), full_page=False)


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
sql(f"update studios set settings = jsonb_set(settings, '{{door}}', coalesce(settings->'door', '{{}}') || '{{\"code\": \"{DOOR}\", \"near_meters\": null}}') where id = '{STUDIO}'")
SLOTS = dict(r.split("|") for r in sql(f"select to_char(start_time, 'HH24:MI'), app.slot_batch(id) || ',' || id from online_slots "
                                        f"where studio_id = '{STUDIO}' and program = 'dayclub' and start_time in ('11:30', '12:00', '14:00') order by 1").splitlines())
OPTS = ",".join(v.split(",")[1] for v in SLOTS.values())
# Rohit's plan: a start time 2 hours from now (every day), for 28 days, that can move to the ₹999 times.
sql("insert into batches (studio_id, name, start_time, end_time, days, capacity) "
    f"select '{STUDIO}', 'E2E later', ((now() at time zone 'Asia/Kolkata')::time + interval '2 hours')::time(0), "
    "least(((now() at time zone 'Asia/Kolkata')::time + interval '3 hours')::time(0), '23:59'), '{1,2,3,4,5,6,7}', 10 "
    "where not exists (select 1 from batches where name = 'E2E later')")
BATCH = sql("select id from batches where name = 'E2E later'")
sql(f"update subscriptions set start_date = app.today('{STUDIO}'), base_end_date = app.today('{STUDIO}') + 27, batch_id = '{BATCH}', "
    f"time_options = '{{{OPTS}}}' where id = '{SUB}'")
sql(f"delete from attendance where member_id = '{ROHIT}' and date = app.today('{STUDIO}')")
START = sql(f"select app.clock_text(start_time) from batches where id = '{BATCH}'")
# The full home with the start-time card (App Permission › Minimalistic HomePage UI: No, Batch Information: Yes).
sql(f"update studios set settings = jsonb_set(jsonb_set(settings, '{{app,show_other_home_page}}', 'false'), '{{app,is_show_batchInfo}}', 'true') where id = '{STUDIO}'")

with sync_playwright() as p:
    browser = p.chromium.launch()
    phone = browser.new_context(viewport={"width": 390, "height": 844}, user_agent=ANDROID, is_mobile=True, has_touch=True)
    phone.add_init_script("window.__vib = []; navigator.vibrate = (x) => { window.__vib.push(x); return true }")
    member = phone.new_page()
    watch(member)
    login(member, "member@example.com", "/app")

    # The start time card on home.
    card = member.locator("[data-times]")
    expect(card).to_contain_text("Your start time")
    expect(card).to_contain_text(START)

    # Outside the start time: the device's answer as its screen shows it (red ✗, "Invalid time period"), then the pop-up.
    member.goto(BASE + f"/door/{DOOR}")
    verdict = member.locator("[data-verdict='time']")
    expect(verdict).to_contain_text("Verify : QR", timeout=15000)
    expect(verdict).to_contain_text("Error! Invalid time period")
    expect(verdict).to_contain_text("Failed to verify.")
    code = sql(f"select app.device_pin(m) from members m where m.id = '{ROHIT}'")
    expect(verdict).to_contain_text(f"User ID : {code}")
    shot(member, "door-device-answer")
    gate = member.locator("dialog[open][data-gate='time']")
    expect(gate).to_be_visible(timeout=15000)
    expect(gate.get_by_role("heading", name="Not your start time")).to_be_visible()
    expect(gate).to_contain_text(f"Your start time is {START}.")
    expect(gate.get_by_role("link", name="Call the front desk")).to_have_attribute("href", "tel:+919642467896")
    expect(gate.locator("[data-answer='waiting']")).to_contain_text("Waiting for the front desk")
    assert member.evaluate("window.__vib.length") >= 1, "the phone buzzes"  # twice in development (React strict mode)
    shot(member, "door-not-your-time")
    # No message on the device's screen: the door just stays shut.
    assert sql("select count(*) from device_operations where operation = 'message'") == "0", "nothing on the device's screen"
    assert sql(f"select count(*) from attendance where member_id = '{ROHIT}' and date = app.today('{STUDIO}')") == "0"

    # The front desk (owner here) sees Rohit at the bottom of the dashboard and lets him in.
    desk_ctx = browser.new_context(viewport={"width": 1440, "height": 900})
    desk = desk_ctx.new_page()
    watch(desk)
    login(desk, "shaanfitnessgym@gmail.com", "/dashboard")
    banner = desk.locator("[data-door-waiting]")
    expect(banner).to_contain_text("Rohit", timeout=15000)
    expect(banner).to_contain_text("is at the door")
    expect(banner).to_contain_text(f"Their start time is {START}")
    shot(desk, "desk-at-the-door")
    banner.get_by_role("button", name="Let in").click()
    expect(banner).to_have_count(0, timeout=15000)

    # Rohit's phone sees it.
    expect(member.get_by_role("heading", name="Welcome, Rohit! Asking the door to open…")).to_be_visible(timeout=15000)
    expect(member.locator("[data-verdict='ok']")).to_contain_text("Verified. Welcome, Rohit")
    expect(member.locator("[data-by-desk]")).to_have_text("The front desk let you in.")
    expect(member.locator("dialog[open]")).to_have_count(0)
    shot(member, "door-let-in")
    assert sql("select count(*) from device_operations where operation = 'message'") == "0", "still nothing on the screen"
    desk.goto(BASE + "/centers/biometric")
    expect(desk.get_by_text("Open the door for Rohit").first).to_be_visible(timeout=15000)
    assert sql(f"select string_agg(source, ',') from attendance where member_id = '{ROHIT}' and date = app.today('{STUDIO}')") == "manual"

    # Again tomorrow-like (attendance cleared): from the pop-up, change the start time.
    sql(f"delete from attendance where member_id = '{ROHIT}' and date = app.today('{STUDIO}')")
    sql("update device_operations set created_at = created_at - interval '1 minute' where operation = 'open_door'")
    member.goto(BASE + f"/door/{DOOR}")
    gate = member.locator("dialog[open][data-gate='time']")
    expect(gate).to_be_visible(timeout=15000)
    gate.get_by_role("link", name="Change my start time").click()
    member.wait_for_url("**/app?times=1")
    sheet = member.locator("[data-times-sheet]")
    expect(sheet).to_be_visible(timeout=15000)
    expect(sheet.locator("[data-time]")).to_have_count(3)
    expect(sheet.locator("[data-time='12:00']")).to_contain_text("10 seats left")
    shot(member, "times-sheet")
    sheet.get_by_role("button", name="Move to 12:00 PM").click()
    expect(sheet.get_by_text("Your start time is now 12:00 PM.")).to_be_visible(timeout=15000)
    expect(sheet.locator("[data-time='12:00']")).to_contain_text("Your time")
    shot(member, "times-moved")
    assert sql(f"select batch_id from subscriptions where id = '{SUB}'") == SLOTS["12:00"].split(",")[0]
    member.keyboard.press("Escape")
    expect(member.locator("[data-times]")).to_contain_text("12:00 PM")

    # The owner's Door QR card: the start time settings.
    desk.goto(BASE + "/centers/biometric")
    times = desk.locator("[data-door-times]")
    expect(times).to_be_visible(timeout=15000)
    expect(times).to_contain_text("A 30-minute window.")
    times.locator("#door-early").fill("10")
    times.locator("#door-early").blur()
    expect(times).to_contain_text("A 25-minute window.", timeout=10000)
    assert sql(f"select settings->'door'->>'early_minutes' from studios where id = '{STUDIO}'") == "10"
    times.scroll_into_view_if_needed()
    shot(desk, "door-card-times")

    # The desk moves Rohit to a time with another price (part 41): Client profile › Start time.
    TEN = sql(f"select id from online_slots where studio_id = '{STUDIO}' and program = 'dayclub' and start_time = '10:00'")
    sql(f"update online_slots set active = true, restricted = false, capacity = 10 where id = '{TEN}'")
    desk.goto(BASE + f"/clients/{ROHIT}")
    box = desk.locator("[data-desk-time]")
    expect(box.locator("[data-desk-time-now]")).to_contain_text("12:00 PM", timeout=15000)
    box.locator("[data-desk-time-open]").click()
    opt = desk.locator("[data-desk-time-option='10:00']")
    expect(opt).to_be_enabled(timeout=10000)
    expect(desk.locator("[data-desk-time-option='12:00']")).to_contain_text("Their time now")
    shot(desk, "desk-time-options")
    opt.click()
    expect(desk.locator("[data-desk-time-confirm]")).to_contain_text("from 12:00 PM to 10:00 AM")
    desk.fill("#desk-time-note", "Paid the difference")
    shot(desk, "desk-time-confirm")
    desk.locator("[data-desk-time-move]").click()
    expect(box.locator("[data-desk-time-now]")).to_contain_text("10:00 AM", timeout=15000)
    assert sql(f"select batch_id from subscriptions where id = '{SUB}'") == sql(f"select batch_id from online_slots where id = '{TEN}'"), "Rohit is on the 10 AM batch"
    assert sql(f"select note from time_changes where member_id = '{ROHIT}' order by created_at desc limit 1") == "Paid the difference"
    assert sql(f"select count(*) from notifications where member_id = '{ROHIT}' and title = 'Your start time changed'") == "1"
    shot(desk, "desk-time-moved")
    browser.close()

if errors:
    print("\n".join(errors))
    sys.exit(1)
print("e2e-times: all good")
