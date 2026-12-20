"""The 5AM Club tab in the booking pop-up (part 58), against the local test stack (fresh stack): on Day Club's times a
5AM Club option sits at the top; tapping it opens the 5AM Club tab with every length's actual and offered price; a
length is chosen from the list and the 5:00 AM time shows that price. Phone and computer; English and Telugu.
Usage: python3 scripts/e2e-five.py <base-url> <out-dir>"""
import re
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-five")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []
step = 0
PRICES = [("1d", "1 day", "₹659", "₹439"), ("1w", "1 week", "₹1,349", "₹899"), ("1m", "1 month", "₹2,999", "₹1,999"),
          ("3m", "3 months", "₹7,999", "₹4,999"), ("6m", "6 months", "₹12,999", "₹8,999"), ("12m", "12 months", "₹20,999", "₹14,999")]


def shot(page, name):
    global step
    step += 1
    page.screenshot(path=str(OUT / f"{step:02d}-{name}.png"))


def new_page(browser, size):
    ctx = browser.new_context(viewport=size, locale="en-IN", timezone_id="Asia/Kolkata", reduced_motion="reduce")
    ctx.route("**/rpc/booking_track", lambda r: r.fulfill(status=200, body="null", content_type="application/json"))
    page = ctx.new_page()
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and errors.append(f"console: {m.text[:200]}"))
    page.on("response", lambda r: r.status >= 400 and errors.append(f"{r.status} {r.request.method} {r.url[:140]}"))
    return page


# The local stack makes the gym after the migrations run, so part 58 is applied here, as on a live database.
ROOT = Path(__file__).resolve().parent.parent
subprocess.run(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-q", "-v", "ON_ERROR_STOP=1",
                "-f", str(ROOT / "supabase/migrations/20261213000072_five_am_club.sql")], check=True)

with sync_playwright() as p:
    browser = p.chromium.launch()
    page = new_page(browser, {"width": 390, "height": 844})
    page.goto(BASE + "/day-club?utm_source=instagram")
    dialog = page.locator(".sf-bk-flow")
    expect(dialog.locator("[data-bk-tab='dayclub']")).to_have_attribute("aria-selected", "true", timeout=15000)
    five_tab = dialog.locator("[data-bk-tab='club5am']")
    expect(five_tab).to_have_text("5AM Club")
    expect(five_tab).to_have_attribute("aria-selected", "false")
    cta = dialog.locator("[data-five-am-cta]")
    expect(cta).to_contain_text("Up before sunrise?")
    expect(cta).to_contain_text("from ₹1,999 a month")
    box = dialog.locator("[role=tablist]").bounding_box()
    assert box and box["x"] >= 0 and box["x"] + box["width"] <= 390, f"the three tabs fit a phone: {box}"
    shot(page, "dayclub-with-5am")

    # The option opens the 5AM Club tab with its prices.
    cta.click()
    expect(five_tab).to_have_attribute("aria-selected", "true")
    expect(dialog.locator(".sf-show-name")).to_have_text("5AM Club")
    rows = dialog.locator("[data-price-row]")
    expect(rows).to_have_count(6)
    for code, label, was, now in PRICES:
        row = dialog.locator(f"[data-price-row='{code}']")
        expect(row).to_contain_text(label)
        expect(row.locator("s")).to_have_text(was)
        expect(row.locator(".sf-5am-now")).to_have_text(now)
    expect(dialog.locator("[data-price-row='6m']")).to_contain_text("31% off")
    shot(page, "5am-prices")

    # Choosing 6 months: the 5:00 AM time shows ₹8,999, and paying is for that.
    dialog.locator("[data-price-row='6m']").click()
    expect(dialog.locator("[data-price-row='6m']")).to_have_attribute("aria-pressed", "true")
    tk = dialog.locator(".sf-ticket", has=page.locator(".sf-ticket-time", has_text=re.compile(r"^5:00 AM$")))
    expect(tk).to_contain_text("₹8,999", timeout=15000)
    tk.click()
    expect(dialog.locator(".sf-bk-go")).to_contain_text("₹8,999")
    expect(dialog.locator(".sf-bk-foot")).to_contain_text("6 months")
    shot(page, "5am-6-months")

    # Back to Day Club by its tab; the coaching tab still works.
    dialog.locator("[data-bk-tab='dayclub']").click()
    expect(dialog.locator(".sf-show-name")).to_have_text("Day Club")
    expect(dialog.locator("[data-price-list]")).to_have_count(0)
    dialog.locator("[role=tab]", has_text="Coaching plans").click()
    expect(dialog.locator("[data-bk-tab='club5am']")).to_have_attribute("aria-selected", "false")

    # A link straight to the 5AM Club, on a computer.
    big = new_page(browser, {"width": 1280, "height": 860})
    big.goto(BASE + "/book?program=club5am&length=12m")
    d2 = big.locator(".sf-bk-flow")
    expect(d2.locator("[data-bk-tab='club5am']")).to_have_attribute("aria-selected", "true", timeout=15000)
    expect(d2.locator("[data-price-row='12m']")).to_have_attribute("aria-pressed", "true")
    shot(big, "5am-desktop")

    # In Telugu.
    te = new_page(browser, {"width": 390, "height": 844})
    te.goto(BASE + "/")
    te.evaluate("localStorage.setItem('sf.lang', 'te')")
    te.goto(BASE + "/day-club?utm_source=instagram")
    d3 = te.locator(".sf-bk-flow")
    expect(d3.locator("[data-bk-tab='club5am']")).to_have_text("5AM క్లబ్", timeout=15000)
    expect(d3.locator("[data-five-am-cta]")).to_contain_text("సూర్యోదయానికి ముందే లేస్తారా?")
    d3.locator("[data-five-am-cta]").click()
    expect(d3.locator("[data-price-list] h3")).to_contain_text("ధరలు")
    expect(d3.locator("[data-price-row]")).to_have_count(6)
    shot(te, "5am-telugu")
    browser.close()

assert not errors, "\n".join(errors)
print("five: ok")
