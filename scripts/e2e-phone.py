"""Phone checks (part 50) against the local test stack: the owner, who is also a coach, switches to the coach app from the
phone's Menu tab and back to the dashboard; fields are 16 px on a phone (so an iPhone doesn't zoom in and stay zoomed);
the bottom bar labels fit a 320 px phone; a missing database part shows a plain message and tells the owner.
Usage: python3 scripts/e2e-phone.py <base-url> <out-dir>"""
import re
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-phone")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []


def watch(pg):
    pg.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    pg.route("**/rpc/booking_track", lambda r: r.fulfill(status=200, body="null", headers={"content-type": "application/json"}))


def login(page, email, home):
    page.goto(BASE + "/login")
    page.fill("#email", email)
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url("**" + home)


def run(p):
    browser = p.chromium.launch()
    ctx = browser.new_context(viewport={"width": 360, "height": 780}, is_mobile=True, has_touch=True, device_scale_factor=2)
    page = ctx.new_page()
    watch(page)
    # The iPhone status bar is solid, so pages start below it.
    page.goto(BASE + "/login")
    assert page.locator('meta[name="apple-mobile-web-app-status-bar-style"]').get_attribute("content") == "black"
    assert page.locator("#email").evaluate("e => getComputedStyle(e).fontSize") == "16px", "fields are 16 px on a phone"
    login(page, "shaanfitnessgym@gmail.com", "/dashboard")

    # Menu tab: the account, and switching to the coach app ------------------------------------------------------------
    page.locator('nav[aria-label="Main"] a[href="/menu"]:visible').click()
    page.wait_for_url("**/menu")
    expect(page.locator("[data-menu-account]")).to_contain_text("settings and sign out")
    expect(page.get_by_role("button", name="Sign out")).to_be_visible()
    switch = page.locator('[data-switch-to="coach"]')
    expect(switch).to_contain_text("Switch to the coach app")
    page.screenshot(path=str(OUT / "01-menu-owner.png"), full_page=True)
    switch.click()
    page.wait_for_url("**/coach")
    expect(page.locator('nav[aria-label="Main"] a[href="/coach/clients"]:visible')).to_be_visible()
    page.locator('nav[aria-label="Main"] a[href="/menu"]:visible').click()
    page.wait_for_url("**/menu")
    back = page.locator('[data-switch-to="owner"]')
    expect(back).to_contain_text("Switch to the dashboard")
    page.screenshot(path=str(OUT / "02-menu-coach.png"), full_page=True)
    back.click()
    page.wait_for_url("**/dashboard")
    expect(page.locator('nav[aria-label="Main"] a[href="/enquiries"]:visible')).to_be_visible()

    # A part the database doesn't have yet: a plain message, and the owner is told what to do ------------------------------
    page.route("**/rest/v1/rpc/device_summary", lambda r: r.fulfill(status=404, headers={"content-type": "application/json"},
               body='{"code":"PGRST202","message":"Could not find the function public.device_summary(p_studio) in the schema cache"}'))
    page.goto(BASE + "/centers/biometric")
    expect(page.locator("[data-db-behind]")).to_contain_text("Database update SQL")
    page.screenshot(path=str(OUT / "03-db-behind.png"), full_page=False)
    page.locator("[data-db-behind]").get_by_role("button", name="Hide").click()
    expect(page.locator("[data-db-behind]")).to_have_count(0)
    page.unroute("**/rest/v1/rpc/device_summary")
    ctx.close()

    # The member app's bottom bar on a 320 px phone ----------------------------------------------------------------------
    ctx = browser.new_context(viewport={"width": 320, "height": 640}, is_mobile=True, has_touch=True, device_scale_factor=2)
    page = ctx.new_page()
    watch(page)
    login(page, "member@example.com", "/app")
    labels = page.locator('nav[aria-label="App"] .tab-label:visible')
    expect(labels.first).to_be_visible(timeout=15000)
    assert labels.count() == 6, f"{labels.count()} labels"
    spill = labels.evaluate_all("els => els.filter(e => e.scrollWidth > e.clientWidth + 1).map(e => e.textContent)")
    assert not spill, f"labels cut off: {spill}"
    wide = page.evaluate("() => document.documentElement.scrollWidth")
    assert wide <= 320, f"page is {wide}px wide"
    page.goto(BASE + "/app/community")
    expect(page.locator("h1")).to_be_visible()
    w2 = page.evaluate("() => document.documentElement.scrollWidth")
    assert w2 <= 320, f"community is {w2}px wide"
    page.screenshot(path=str(OUT / "04-member-320.png"))
    ctx.close()
    browser.close()


with sync_playwright() as p:
    try:
        run(p)
    except Exception as e:  # noqa: BLE001
        print("FAILED:", e)
        errors.append(f"failed: {e}")
print("errors:", len(errors))
for e in errors[:10]:
    print(" ", e)
sys.exit(1 if errors else 0)
