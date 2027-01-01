"""Click-through of part 95's Control Room on the local test stack.
 - Sabir (the provider's team) opens the Control Room: makes a plan, adds a gym with its owner's login, records a payment.
 - The new gym's owner signs in with their mobile number: only the plan's modules show; a page outside the plan says
   Feature locked; My Subscription shows the plan; the Control Room isn't theirs.
 - Five days before the end date: the warning banner. Past the grace days: the lock screen, and the database refuses.
 - Shaan Fitness's own owner and desk are untouched; the desk never sees the Control Room.
Usage: python3 scripts/e2e-control-room.py <base-url> <out-dir>"""
import subprocess
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "/tmp/shots-control-room")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []
step = 0
IST = timezone(timedelta(hours=5, minutes=30))
TODAY = datetime.now(IST).date()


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


# The test stack's migrations run before its seed, so the provider's team is added here (production has the login first).
sql("insert into platform_admins (user_id) select id from auth.users where email = 'shaanfitnessgym@gmail.com' on conflict do nothing")
sql("insert into studio_subscriptions (studio_id, status, notes) select id, 'lifetime', 'The provider''s own gym.' from studios on conflict do nothing")
sql("delete from studios where slug like 'iron-den%'")
sql("delete from auth.users where email = '9703100011@mobile.shaanfitness.com'")
sql("delete from platform_plans where name like 'E2E %'")


def run(p):
    browser = p.chromium.launch()

    # 1. Sabir: the Control Room is in his menu.
    own = browser.new_context(viewport={"width": 1366, "height": 900}, timezone_id="Asia/Kolkata")
    op = own.new_page()
    watch(op)
    login(op, "shaanfitnessgym@gmail.com", "local-test")
    op.goto(BASE + "/control-room")
    expect(op.get_by_role("heading", name="Control Room")).to_be_visible(timeout=20000)
    expect(op.locator("[data-cr-stats]")).to_be_visible()
    expect(op.locator("[data-gym-status='lifetime']").first).to_be_visible(timeout=15000)
    shot(op, "control-room")

    # 2. A plan.
    op.locator("[data-cr-tab='plans']").click()
    op.locator("[data-plan-add]").click()
    op.fill("#pl-name", "E2E Starter")
    op.fill("#pl-trial", "14")
    op.fill("#pl-month", "1499")
    op.fill("#pl-year", "14990")
    form = op.locator("[data-plan-form]")
    for label in ("Batches, classes and appointments", "WhatsApp, SMS and email", "Client app and training"):
        form.get_by_label(label).check()
    op.fill("#lim-staff", "5")
    shot(op, "plan-form")
    form.get_by_role("button", name="Save plan").click()
    card = op.locator("[data-plan='E2E Starter']")
    expect(card).to_be_visible(timeout=15000)
    expect(card).to_contain_text("14-day trial")
    expect(card).to_contain_text("5 team")
    shot(op, "plans")

    # 3. A new gym, its owner's login and a 14-day trial.
    op.locator("[data-cr-tab='gyms']").click()
    op.locator("[data-gym-add]").click()
    op.fill("#ng-name", "Iron Den")
    op.fill("#ng-city", "Rajahmundry")
    op.fill("#ng-first", "Ravi")
    op.fill("#ng-last", "Teja")
    op.fill("#ng-phone", "97031 00011")
    op.fill("#ng-pass", "iron-den-2027")
    op.select_option("#ng-plan", label="E2E Starter")
    shot(op, "new-gym")
    op.get_by_role("button", name="Add the gym").click()
    expect(op.get_by_text("The owner signs in with 9703100011")).to_be_visible(timeout=15000)
    row = op.locator("tr", has_text="Iron Den")
    expect(row).to_contain_text("Trial")
    expect(row).to_contain_text("14 days left")

    # 4. A payment for 12 months: active, a year from today.
    row.get_by_role("button", name="Open").click()
    sheet = op.locator("[data-gym-sheet]")
    expect(sheet).to_be_visible()
    op.fill("#gp-amount", "14990")
    op.fill("#gp-ref", "UPI-E2E-1")
    sheet.locator("[data-pay-add]").click()
    expect(op.get_by_text("Payment saved. Now ends")).to_be_visible(timeout=15000)
    expect(sheet.locator("[data-gym-payments]")).to_contain_text("UPI-E2E-1")
    shot(op, "gym-sheet-paid")
    op.keyboard.press("Escape")
    expect(op.locator("tr", has_text="Iron Den")).to_contain_text("Active", timeout=15000)
    gym = sql("select id from studios where slug like 'iron-den%'")
    assert sql(f"select status || '|' || (ends_on = (app.today_ist() + interval '12 months')::date) from studio_subscriptions where studio_id = '{gym}'") == "active|true", "paid: a year from today"

    # 5. The new gym's owner, with their mobile number.
    g = browser.new_context(viewport={"width": 1366, "height": 900}, timezone_id="Asia/Kolkata")
    gp = g.new_page()
    watch(gp, allow=("my_access",))
    login(gp, "9703100011", "iron-den-2027")
    gp.goto(BASE + "/subscription")
    box = gp.locator("[data-my-subscription]")
    expect(box).to_contain_text("E2E Starter", timeout=20000)
    expect(box).to_contain_text("Active")
    expect(gp.locator("[data-module='classes']")).to_have_attribute("data-on", "true")
    expect(gp.locator("[data-module='analysis']")).to_have_attribute("data-on", "false")
    shot(gp, "gym-owner-subscription")
    gp.goto(BASE + "/analysis/business-report")
    expect(gp.locator("[data-feature-locked='analysis']")).to_be_visible(timeout=20000)
    expect(gp.get_by_text("Analysis reports isn’t in your gym’s plan (E2E Starter)")).to_be_visible()
    shot(gp, "feature-locked")
    menu = gp.locator("[data-top-header], aside").first
    expect(menu.get_by_text("Analysis", exact=True)).to_have_count(0)
    expect(menu.get_by_text("Batches & Classes", exact=True)).to_be_visible()
    expect(menu.get_by_text("Control Room", exact=True)).to_have_count(0)
    gp.goto(BASE + "/control-room")
    expect(gp.get_by_text("doesn’t have access to this page")).to_be_visible(timeout=15000)
    assert sql(f"select count(*) from staff where studio_id = '{gym}'") == "1", "their owner record"

    # 6. Five days before the end: the warning banner.
    sql(f"update studio_subscriptions set ends_on = '{(TODAY + timedelta(days=5)).isoformat()}' where studio_id = '{gym}'")
    gp.reload()
    gp.goto(BASE + "/dashboard")
    banner = gp.locator("[data-plan-banner]")
    expect(banner).to_contain_text("5 days left", timeout=20000)
    shot(gp, "banner-5-days")

    # 7. Sabir sets an end date in the past beyond the grace days, from the Control Room: the lock screen.
    op.reload()
    op.locator("tr", has_text="Iron Den").get_by_role("button", name="Open").click()
    op.fill("#gs-ends", (TODAY - timedelta(days=10)).isoformat())
    op.locator("[data-gym-save]").click()
    expect(op.get_by_text("Saved: Expired, locked")).to_be_visible(timeout=15000)
    op.keyboard.press("Escape")
    expect(op.locator("tr", has_text="Iron Den")).to_contain_text("Expired, locked", timeout=15000)
    shot(op, "gym-expired")
    gp.goto(BASE + "/dashboard")
    gp.reload()
    lock = gp.locator("[data-gym-locked]")
    expect(lock).to_contain_text("Your gym’s app is locked", timeout=20000)
    expect(lock).to_contain_text("Your clients, plans and records are kept safe")
    shot(gp, "gym-locked")

    # 8. Reopened: it works again.
    op.locator("tr", has_text="Iron Den").get_by_role("button", name="Open").click()
    op.fill("#gs-ends", (TODAY + timedelta(days=60)).isoformat())
    op.locator("[data-gym-save]").click()
    expect(op.get_by_text("Saved: Active")).to_be_visible(timeout=15000)
    op.keyboard.press("Escape")
    gp.reload()
    expect(gp.locator("[data-gym-locked]")).to_have_count(0, timeout=20000)
    g.close()

    # 9. Shaan Fitness is untouched; its desk never sees the Control Room.
    op.goto(BASE + "/dashboard")
    expect(op.locator("[data-gym-locked], [data-plan-banner], [data-feature-locked]")).to_have_count(0)
    menu = op.locator("[data-top-header], aside").first
    expect(menu.get_by_text("Control Room", exact=True)).to_be_visible(timeout=15000)
    op.goto(BASE + "/analysis/business-report")
    expect(op.locator("[data-feature-locked]")).to_have_count(0)
    own.close()
    d = browser.new_context(viewport={"width": 1366, "height": 900}, timezone_id="Asia/Kolkata")
    dp = d.new_page()
    watch(dp, allow=("platform_me",))
    login(dp, "desk@example.com", "local-test")
    dp.goto(BASE + "/dashboard")
    expect(dp.locator("[data-top-header], aside").first.get_by_text("Enquiry", exact=True)).to_be_visible(timeout=20000)
    expect(dp.get_by_text("Control Room", exact=True)).to_have_count(0)
    dp.goto(BASE + "/control-room")
    dp.wait_for_url(lambda u: "/control-room" not in u, timeout=15000)   # owners only: the desk goes back to its home
    expect(dp.locator("[data-cr-stats]")).to_have_count(0)
    d.close()

    # 10. On a phone.
    m = browser.new_context(viewport={"width": 390, "height": 844}, timezone_id="Asia/Kolkata")
    mp = m.new_page()
    watch(mp)
    login(mp, "shaanfitnessgym@gmail.com", "local-test")
    mp.goto(BASE + "/control-room")
    expect(mp.locator("[data-gym-open]:visible").first).to_be_visible(timeout=20000)
    shot(mp, "control-room-phone")
    m.close()
    browser.close()


with sync_playwright() as p:
    run(p)

if errors:
    print("\n".join(errors))
    sys.exit(1)
print("control room e2e: ok")
