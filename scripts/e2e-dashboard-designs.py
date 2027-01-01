"""Click-through of Fitness Center Settings › Dashboard Homepage Design (part 73): the owner picks each of the nine
designs, saves, and the dashboard changes to it (its own parts, in its order), on a computer and a phone.
Runs against the local test stack (bash scripts/local-stack.sh start).
Usage: python3 scripts/e2e-dashboard-designs.py <base-url> <out-dir>"""
import re
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-designs")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []

# What each design must show, and what it must not.
DESIGNS = {
    "Old UI/Default UI": (["Studio numbers", "Expected payments", "My follow ups", "Expired subscriptions"], ["Missed follow-ups", "Trends"]),
    "Old UI/Default UI- with Missed Follow-ups": (["Studio numbers", "Expected payments", "Missed follow-ups"], ["Trends"]),
    "New UI": (["Today", "My follow ups", "Upcoming renewals"], ["Expected payments", "Trends"]),
    "New UI with Summaries": (["Today", "This month so far", "Trends", "Collected, last 6 months"], ["Expected payments"]),
    "New UI with Summaries Type 2": (["Money", "Members", "Enquiries", "Attendance", "Missed follow-ups"], ["Expected payments", "Studio numbers"]),
    "UI with Enquiry,Tasks,Transaction,FollowUP": (["My tasks", "Payments", "Missed follow-ups"], ["Expected payments", "Studio numbers"]),
    "UI with Prospects,Trials,Paid Clients": (["From enquiry to paid client", "Prospects to call", "New paid clients"], ["Expected payments", "Studio numbers"]),
    "Pilates UI": (["Appointments today", "In the studio", "Today's batches"], ["Expected payments", "Studio numbers"]),
    "New Dashboard Design": (["To do", "Plans ending in the next", "Studio numbers"], ["Expected payments", "Missed follow-ups"]),
    "Growth (Shaan Fitness)": (["Growth", "Money that can still come in this month", "Today's moves, by money", "Coaching", "Empty coaching seats today",
                                "Where paying clients come from", "Clients at risk"], ["Expected payments", "Studio numbers"]),
}


def sign_in(browser, email, size):
    ctx = browser.new_context(viewport=size, locale="en-IN", timezone_id="Asia/Kolkata", reduced_motion="reduce")
    ctx.add_init_script("localStorage.setItem('sf.look', 'classic')")  # the designs are the Classic look's pages
    page = ctx.new_page()
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("response", lambda r: r.status >= 400 and "/auth/v1/token" not in r.url and errors.append(f"{r.status} {r.request.method} {r.url[:140]}"))
    page.on("console", lambda m: m.type == "error" and errors.append(f"console: {m.text[:200]}"))
    page.goto(BASE + "/login")
    page.fill("#email", email)
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url(re.compile(r"/(dashboard|home|$)"), timeout=15000)
    return page


def pick(page, label):
    page.goto(BASE + "/centers/settings")
    sel = page.get_by_label("Design", exact=True)
    expect(sel).to_be_visible()
    sel.select_option(label=label)
    page.get_by_role("button", name="Save").first.click()
    expect(page.get_by_text("Fitness Center Settings saved")).to_be_visible()


def has_text(page, t):
    """A part of the page: its heading, its label, or text in it."""
    return page.locator(f'main [aria-label="{t}"], main h2:has-text("{t}"), main h3:has-text("{t}"), main .kpi-label:has-text("{t}"), main span:has-text("{t}")').first


with sync_playwright() as p:
    browser = p.chromium.launch()
    page = sign_in(browser, "shaanfitnessgym@gmail.com", {"width": 1440, "height": 900})
    for i, (label, (want, nope)) in enumerate(DESIGNS.items(), 1):
        pick(page, label)
        page.goto(BASE + "/dashboard")
        expect(page.get_by_role("link", name=f"Design: {label}")).to_be_visible(timeout=15000)
        for t in want:
            expect(has_text(page, t)).to_be_visible(timeout=15000)
        for t in nope:
            assert page.locator(f'main [aria-label="{t}"], main h2, main h3').filter(has_text=re.compile(rf"^{re.escape(t)}")).count() == 0 \
                and page.locator(f'main [aria-label="{t}"]').count() == 0, f"{label}: {t} shouldn't show"
        page.wait_for_timeout(400)
        page.screenshot(path=str(OUT / f"{i:02d}-desktop.png"), full_page=True)
        print("ok", label)
    # A phone, on two of them.
    phone = sign_in(browser, "shaanfitnessgym@gmail.com", {"width": 390, "height": 844})
    for label in ["New Dashboard Design", "UI with Enquiry,Tasks,Transaction,FollowUP", "Growth (Shaan Fitness)"]:
        pick(phone, label)
        phone.goto(BASE + "/dashboard")
        expect(has_text(phone, DESIGNS[label][0][0])).to_be_visible(timeout=15000)
        width = phone.evaluate("document.documentElement.scrollWidth")
        assert width <= 392, f"{label}: the page scrolls sideways on a phone ({width}px)"
        phone.screenshot(path=str(OUT / f"phone-{label[:10].replace(' ', '-').replace('/', '-')}.png"), full_page=True)
    # Back to the default.
    pick(page, "Old UI/Default UI- with Missed Follow-ups")
    browser.close()

if errors:
    print("ERRORS:\n" + "\n".join(errors[:20]))
    sys.exit(1)
print("all designs ok")
