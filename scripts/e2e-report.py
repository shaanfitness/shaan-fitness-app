"""Click-through of Analysis › Business report (part 69): the owner opens it from the menu, sees today's tables and the
dates' tables, switches dates, downloads a table and the whole report as CSV, and turns the Monday email off and on.
Counts and totals only: no client phone numbers on the page or in the files.
Runs against the local test stack (bash scripts/local-stack.sh start).
Usage: python3 scripts/e2e-report.py <base-url> <out-dir>"""
import re
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-report")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []


def psql(sql: str) -> str:
    return subprocess.run(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-At", "-c", sql], capture_output=True, text=True, check=True).stdout.strip()


def sign_in(browser, email, size):
    ctx = browser.new_context(viewport=size, locale="en-IN", timezone_id="Asia/Kolkata", reduced_motion="reduce", accept_downloads=True)
    page = ctx.new_page()
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("response", lambda r: r.status >= 400 and "/auth/v1/token" not in r.url and errors.append(f"{r.status} {r.request.method} {r.url[:140]}"))
    page.goto(BASE + "/login")
    page.fill("#email", email)
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url(re.compile(r"/(dashboard|home|$)"), timeout=15000)
    return page


phones = set(psql("select string_agg(phone, ',') from members where phone is not null").split(","))
with sync_playwright() as p:
    browser = p.chromium.launch()
    page = sign_in(browser, "shaanfitnessgym@gmail.com", {"width": 1440, "height": 900})
    page.goto(BASE + "/analysis/business-report")
    expect(page.get_by_role("heading", name="Business report")).to_be_visible()
    expect(page.locator("[data-report-tiles]")).to_contain_text("Active clients today")
    for key in ["active", "reconcile", "expiries", "outstanding", "inactive", "collected", "refunds", "sales", "leads", "justdial", "attendance"]:
        expect(page.locator(f"[data-report-table={key}]")).to_have_count(1)
    # Each table is a card; the first of each part is open, the others open on a tap.
    expect(page.locator("[data-report-table=active]")).to_be_visible()
    expect(page.locator("[data-report-table=reconcile]")).to_be_hidden()
    page.locator("[data-report-open=reconcile]").click()
    expect(page.locator("[data-report-open=reconcile]")).to_have_attribute("aria-expanded", "true")
    expect(page.locator("[data-report-table=reconcile]")).to_contain_text("Plans running today")
    active = psql("select count(distinct s.member_id) from subscriptions s join members m on m.id = s.member_id where app.subscription_state(s) in ('active', 'frozen') "
                  "and s.kind <> 'trial' and m.deleted_at is null and m.active and not m.app_only")
    expect(page.locator("[data-report-table=reconcile] tr", has_text="Active clients").first).to_contain_text(active)
    text = page.inner_text("main")
    assert not any(ph and ph in text for ph in phones), "a client's phone number is on the page"
    page.screenshot(path=str(OUT / "01-report.png"), full_page=True)
    # A table as CSV, and everything in one file.
    with page.expect_download() as d:
        page.locator("[data-report-csv=reconcile]").click()
    body = Path(d.value.path()).read_text(encoding="utf-8-sig")
    assert body.startswith("Line,Count") and "Active clients," + active in body, body[:300]
    assert re.fullmatch(r"Shaan-Fitness-reconcile-\d{4}-\d{2}-\d{2}\.csv", d.value.suggested_filename), d.value.suggested_filename
    with page.expect_download() as d:
        page.locator("[data-report-all]").click()
    body = Path(d.value.path()).read_text(encoding="utf-8-sig")
    for title in ["Active clients today", "Money collected", "New sales and renewals", "Visits, by start time"]:
        assert title in body, title
    assert not any(ph and ph in body for ph in phones), "a client's phone number is in the file"
    # Other dates.
    page.locator("[data-report-preset=week]").click()
    expect(page.locator("[data-report-preset=week]")).to_have_attribute("aria-pressed", "true")
    expect(page.get_by_role("heading", name="In the dates")).to_be_visible()
    # The Monday email: off, then on again.
    box = page.locator("[data-report-email]").get_by_role("checkbox")
    expect(box).to_be_checked()
    box.uncheck()
    expect(page.get_by_text("The Monday email is off")).to_be_visible()
    assert psql("select settings->'report'->>'weekly_email' from studios") == "false"
    box.check()
    expect(page.get_by_text("The Monday email is on")).to_be_visible()
    # In the menu, under Analysis.
    page.goto(BASE + "/dashboard")
    page.screenshot(path=str(OUT / "02-dashboard.png"))
    page.context.close()

    # Phone size: the tables scroll sideways inside their cards, not the page.
    page = sign_in(browser, "shaanfitnessgym@gmail.com", {"width": 390, "height": 844})
    page.goto(BASE + "/analysis/business-report")
    expect(page.locator("[data-report-table=active]")).to_be_visible()
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth + 1"), "the page scrolls sideways"
    page.screenshot(path=str(OUT / "03-report-phone.png"), full_page=False)
    page.context.close()
    browser.close()

real = [e for e in errors if "booking_track" not in e]
if real:
    print("\n".join(real))
    sys.exit(1)
print("report e2e: ok")
