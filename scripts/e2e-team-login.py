"""Click-through of part 85's team logins and staff times on the local test stack.
 - Forgot password for a team member with no login says the owner sets it up.
 - The owner gives a trainer (also on the staff, as Pavithra) a login from Trainers › Actions › Give a Login.
 - She signs in at once with her mobile number, and with her email.
 - The desk taps Check In late, then adds the real time by hand: the list shows the real time.
Usage: python3 scripts/e2e-team-login.py <base-url> <out-dir>"""
import re
import subprocess
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "/tmp/shots-team-login")
OUT.mkdir(parents=True, exist_ok=True)
STUDIO = "00000000-0000-4000-8000-000000000001"
errors: list[str] = []
step = 0
IST = timezone(timedelta(hours=5, minutes=30))


def sql(q: str) -> str:
    return subprocess.check_output(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-Atc", q]).decode().strip()


def shot(page, name):
    global step
    step += 1
    page.screenshot(path=str(OUT / f"{step:02d}-{name}.png"), full_page=True)


def watch(pg, allow=()):
    pg.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    pg.on("response", lambda r: r.status >= 400 and "booking_track" not in r.url and not any(a in r.url for a in allow)
          and errors.append(f"{r.status} {r.request.method} {r.url[:160]}"))


def login(page, who, password):
    page.route("**/rpc/booking_track", lambda r: r.fulfill(status=200, body="null", content_type="application/json"))
    page.goto(BASE + "/login")
    page.fill("#email", who)
    page.fill("#password", password)
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url(lambda u: "/login" not in u, timeout=20000)


sql("delete from staff where email in ('pavithra.e2e@example.com', 'nologin.e2e@example.com')")
sql("delete from auth.users where email = 'pavithra.e2e@example.com'")
sql(f"insert into staff (studio_id, role, first_name, last_name, email, phone, active, employee_type) values "
    f"('{STUDIO}', 'coach', 'Gangada', 'Pavithra', 'pavithra.e2e@example.com', '8688600002', true, 'General Trainer'), "
    f"('{STUDIO}', 'front_desk', 'Gangada', 'Pavithra', 'pavithra.e2e@example.com', '8688600002', true, null), "
    f"('{STUDIO}', 'coach', 'NoLogin', 'Test', 'nologin.e2e@example.com', '8688600003', true, 'General Trainer')")


def run(p):
    browser = p.chromium.launch()

    # 1. Forgot password, no login yet.
    c = browser.new_context(viewport={"width": 390, "height": 844}, timezone_id="Asia/Kolkata")
    pg = c.new_page()
    watch(pg, allow=("password_reset_start",))
    pg.goto(BASE + "/forgot-password")
    pg.fill("#femail", "8688600003")
    pg.get_by_role("button", name="Send link").click()
    expect(pg.get_by_text("Your login isn’t set up yet", exact=False).or_(pg.get_by_text("login isn't set up yet", exact=False))).to_be_visible(timeout=10000)
    shot(pg, "forgot-no-login")
    c.close()

    # 2. The owner gives her a login.
    own = browser.new_context(viewport={"width": 1280, "height": 900}, timezone_id="Asia/Kolkata")
    op = own.new_page()
    watch(op)
    login(op, "shaanfitnessgym@gmail.com", "local-test")
    op.goto(BASE + "/trainers")
    row = op.locator("tr", has_text="Gangada Pavithra")
    expect(row).to_be_visible(timeout=20000)
    row.get_by_role("button", name="Actions").click()
    op.get_by_role("menuitem", name="Give a Login").click()
    form = op.locator("[data-pw-form]")
    form.locator("#spw").fill("Pavithra@25")
    shot(op, "give-login")
    form.get_by_role("button", name="Set password").click()
    done = op.locator("[data-pw-done]")
    expect(done).to_contain_text("8688600002 or pavithra.e2e@example.com", timeout=10000)
    shot(op, "login-given")
    op.keyboard.press("Escape")
    assert sql("select count(distinct user_id) || '|' || count(user_id) from staff where email = 'pavithra.e2e@example.com'") == "1|2"

    # 3. She signs in with her mobile number, and with her email.
    for who in ("8688600002", "pavithra.e2e@example.com"):
        t = browser.new_context(viewport={"width": 390, "height": 844}, timezone_id="Asia/Kolkata")
        tp = t.new_page()
        watch(tp, allow=("/auth/v1/token",))
        login(tp, who, "Pavithra@25")
        shot(tp, f"signed-in-{'mobile' if who[0].isdigit() else 'email'}")
        t.close()

    # 4. Check In tapped late, then the real time added by hand.
    op.goto(BASE + "/trainers")
    row = op.locator("tr", has_text="Gangada Pavithra")
    row.get_by_role("button", name="Actions").click()
    op.get_by_role("menuitem", name="Check In").click()
    expect(row).to_contain_text("In since", timeout=10000)
    came = datetime.now(IST) - timedelta(minutes=70)
    row.get_by_role("button", name="Actions").click()
    op.get_by_role("menuitem", name="Add Time").click()
    op.locator("#tin").fill(came.strftime("%Y-%m-%dT%H:%M"))
    op.get_by_role("button", name="Confirm").click()
    label = came.strftime("%I:%M %p").lstrip("0")
    expect(row).to_contain_text(re.compile(f"In since {re.escape(label)}", re.I), timeout=10000)
    shot(op, "real-time")
    assert sql("select count(*) from staff_attendance a join staff s on s.id = a.staff_id where s.email = 'pavithra.e2e@example.com' and s.role = 'coach' and a.check_out is null") == "1"
    own.close()
    browser.close()


with sync_playwright() as p:
    run(p)
if errors:
    print("\n".join(errors))
    sys.exit(1)
print("team-login: ok")
