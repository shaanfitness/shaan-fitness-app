"""Click-through of booking online: the consultation, the recommendation and its reasons, live times and prices, paying
with Razorpay (a stand-in checkout that signs like Razorpay does, with the local test secret), the receipt page, a
closed payment window, a program not on sale yet, and the website pages carrying no prices. Phone and desktop sizes.
Runs against the local test stack (bash scripts/local-stack.sh start), which has the Razorpay stand-in and test keys.
Usage: python3 scripts/e2e-booking.py <base-url> <out-dir>"""
import json
import re
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-booking")
OUT.mkdir(parents=True, exist_ok=True)
SECRET = "local_mock_secret_0123456789"
errors: list[str] = []
step = 0
PHONE = {"width": 390, "height": 844}
DESKTOP = {"width": 1440, "height": 900}

# Razorpay's checkout, as far as the website uses it: new Razorpay(options).open(); on("payment.failed"). The stand-in
# pays at once (signing order_id|payment_id with the test secret) or, with window.__rzpDismiss, closes the window.
FAKE_CHECKOUT = """
window.Razorpay = function (o) {
  this.o = o; this.on = function () {};
  this.open = async function () {
    window.__rzpOpened = (window.__rzpOpened || 0) + 1;
    window.__rzpLast = { key: o.key, amount: o.amount, order_id: o.order_id, prefill: o.prefill, description: o.description };
    if (window.__rzpDismiss) { window.__rzpDismiss = false; setTimeout(function () { o.modal.ondismiss(); }, 50); return; }
    var pay = 'pay_E2E' + Math.random().toString(36).slice(2, 10).toUpperCase();
    var key = await crypto.subtle.importKey('raw', new TextEncoder().encode('%s'), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
    var sig = await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(o.order_id + '|' + pay));
    var hex = Array.from(new Uint8Array(sig)).map(function (b) { return b.toString(16).padStart(2, '0'); }).join('');
    setTimeout(function () { o.handler({ razorpay_payment_id: pay, razorpay_order_id: o.order_id, razorpay_signature: hex }); }, 80);
  };
};
""" % SECRET


def psql(sql: str) -> str:
    return subprocess.run(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-At", "-c", sql],
                          capture_output=True, text=True, check=True).stdout.strip()


def shot(page, name, full=True):
    global step
    step += 1
    page.screenshot(path=str(OUT / f"{step:02d}-{name}.png"), full_page=full)


def watch(page):
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and errors.append(f"console: {m.text}"))
    page.on("response", lambda r: r.status >= 400 and errors.append(f"{r.status} {r.request.method} {r.url[:140]}"))


def new_page(browser, size):
    ctx = browser.new_context(viewport=size, locale="en-IN", timezone_id="Asia/Kolkata", reduced_motion="reduce")
    ctx.route("https://checkout.razorpay.com/**", lambda route: route.fulfill(status=200, content_type="application/javascript", body=FAKE_CHECKOUT))
    page = ctx.new_page()
    watch(page)
    return page


def tap(page, text):
    page.locator("label.sf-opt", has_text=text).first.click()


with sync_playwright() as p:
    browser = p.chromium.launch()

    # Desktop: knee pain, wants to lose fat, not sure how to train → Elite Coaching, paid -------------------------------
    page = new_page(browser, DESKTOP)
    page.goto(BASE + "/book")
    expect(page.get_by_role("heading", level=1)).to_have_text("Find the right way for you to train")
    expect(page.locator(".sf-book-renew-list .sf-pill")).to_have_count(6)
    assert "₹" not in page.locator(".sf-book").inner_text(), "no prices before the consultation"
    shot(page, "intro-desktop", full=False)
    page.get_by_role("button", name="Start", exact=True).click()
    expect(page.get_by_role("heading", name="First, what should we call you?")).to_be_visible()
    page.fill("#sf-q-name", "Ravi Kumar")
    page.get_by_role("button", name="Next").click()
    expect(page.get_by_role("heading", name="Ravi, what do you want from the next 12 weeks?")).to_be_visible()
    shot(page, "question-goal", full=False)
    tap(page, "Lose fat")
    expect(page.get_by_role("heading", name="Where are you starting from?")).to_be_visible()
    expect(page.locator(".sf-notes-card dd").first).to_have_text("Ravi")
    tap(page, "Trained before")
    expect(page.get_by_role("heading", name="Anything your coach should know about?")).to_be_visible()
    tap(page, "Knee")
    tap(page, "Lower back")
    tap(page, "Nothing")       # "nothing" clears the others …
    expect(page.locator("label.sf-opt:has(input:checked)")).to_have_count(1)
    tap(page, "Knee")          # … and they clear "nothing"
    expect(page.locator("label.sf-opt:has(input:checked)")).to_have_count(1)
    shot(page, "question-body", full=False)
    page.get_by_role("button", name="Next").click()
    tap(page, "Staying consistent")
    tap(page, "Finding time")
    tap(page, "Crowded gyms")  # at most two: the first goes
    expect(page.locator("label.sf-opt:has(input:checked)")).to_have_count(2)
    page.get_by_role("button", name="Next").click()
    tap(page, "Not sure")
    tap(page, "5–7:30 PM")
    expect(page.locator(".sf-rec-name")).to_have_text("Elite Coaching")
    expect(page.locator(".sf-rec-kicker")).to_have_text("Ravi, we recommend")
    reasons = page.locator(".sf-reasons li").all_inner_texts()
    assert any("knee" in r for r in reasons), reasons
    assert len(reasons) == 4, reasons
    expect(page.locator(".sf-stamp")).to_have_text("Elite Coaching")
    expect(page.locator(".sf-rec-alt")).to_contain_text("Advanced Training")
    assert "₹" not in page.locator(".sf-rec").inner_text(), "the recommendation is about fit, not price"
    shot(page, "recommendation-desktop")

    page.get_by_role("button", name="See times and prices").click()
    expect(page.locator(".sf-times-name")).to_have_text("Elite Coaching")
    expect(page.locator(".sf-term")).to_have_count(2)
    expect(page.locator(".sf-term", has_text="12 weeks")).to_contain_text("Suggested for your goal")
    expect(page.locator(".sf-term", has_text="12 weeks")).to_contain_text("Save ₹1,998")
    expect(page.locator(".sf-term:has(input:checked)")).to_contain_text("12 weeks")
    page.locator(".sf-term", has_text="4 weeks").click()
    expect(page.locator(".sf-bslot")).to_have_count(6)
    evening = page.locator(".sf-bslot", has_text="Evening")
    expect(evening).to_contain_text("₹7,999")
    expect(evening).to_contain_text("About ₹667 a session")
    expect(evening).to_contain_text("4 of 4 seats left")
    expect(page.get_by_role("button", name="Continue")).to_be_disabled()
    evening.click()
    expect(page.locator(".sf-times-go")).to_contain_text("Elite Coaching · 4 weeks · 5:00 PM · ₹7,999")
    shot(page, "times-desktop")
    page.get_by_role("button", name="Continue").click()

    expect(page.get_by_role("heading", name="Your details")).to_be_visible()
    expect(page.locator("#sf-p-name")).to_have_value("Ravi")
    expect(page.locator(".sf-summary")).to_contain_text("₹7,999")
    expect(page.locator(".sf-rules")).to_contain_text("Your 12 sessions are used within 28 days, with up to 14 more days")
    expect(page.locator(".sf-test-mode")).to_have_text("Test mode: no real money is taken.")
    page.get_by_role("button", name="Pay ₹7,999").click()
    expect(page.locator("#sf-p-err")).to_have_text("Enter a 10-digit mobile number.")
    page.fill("#sf-p-name", "Ravi Kumar")
    page.fill("#sf-p-phone", "97031 55501")
    page.fill("#sf-p-email", "ravi@example.com")
    page.get_by_role("button", name="Pay ₹7,999").click()
    expect(page.locator("#sf-p-err")).to_have_text("Please read and accept the membership rules.")
    shot(page, "pay-desktop")
    page.locator("#sf-p-agree").check()
    page.get_by_role("button", name="Pay ₹7,999").click()
    page.wait_for_url(re.compile(r"/booking/receipt/[0-9a-f]{32}$"))
    expect(page.get_by_role("heading", name="You are in, Ravi.")).to_be_visible()
    last = page.evaluate("window.__rzpLast")
    assert last["amount"] == 799900 and last["prefill"]["contact"] == "+919703155501", last
    expect(page.locator(".sf-paper")).to_contain_text("Elite Coaching")
    expect(page.locator(".sf-paper")).to_contain_text("₹7,999")
    expect(page.locator(".sf-paper")).to_contain_text("97••••••01")
    token = page.url.rsplit("/", 1)[1]
    row = psql(f"select status || '|' || paid_via || '|' || (receipt_no is not null) || '|' || recommended || '|' || (consult->>'summary') from online_bookings where token = '{token}'")
    assert row.startswith("paid|checkout|true|elite|Goal: Lose fat and feel lighter. Starting: trained before. Mentions: knee."), row
    assert psql("select kind || '|' || email from members where phone = '9703155501'") == "member|ravi@example.com"
    assert psql(f"select count(*) from messages m join members x on x.id = m.member_id where x.phone = '9703155501' and m.body like '%/booking/receipt/{token}%'") == "2"
    shot(page, "receipt-desktop")
    page.emulate_media(media="print")
    shot(page, "receipt-print")
    page.emulate_media(media="screen")
    page.close()

    # Phone: trains regularly, on their own, daytime → SF Day Club (not on sale yet); then the evening, 3 months ---------
    page = new_page(browser, PHONE)
    page.goto(BASE + "/book")
    shot(page, "intro-phone", full=False)
    page.get_by_role("button", name="Start", exact=True).click()
    page.get_by_role("button", name="Skip").click()
    expect(page.get_by_role("heading", name="What do you want from the next 12 weeks?")).to_be_visible()
    tap(page, "Get fitter")
    tap(page, "I train regularly")
    tap(page, "Nothing")
    page.get_by_role("button", name="Next").click()
    tap(page, "Nothing")
    page.get_by_role("button", name="Next").click()
    shot(page, "question-style-phone", full=False)
    tap(page, "On my own")
    tap(page, "10 AM–5 PM")
    expect(page.locator(".sf-rec-name")).to_have_text("SF Day Club")
    shot(page, "recommendation-phone")
    page.get_by_role("button", name="See times and prices").click()
    sale_open = psql("select (app.booking_window(s.id, app.booking_program(app.booking_settings(s.id), 'dayclub'), app.booking_settings(s.id))->>'open') from studios s where slug = 'shaan-fitness'")
    if sale_open == "false":
        expect(page.locator(".sf-book-note")).to_contain_text("Booking for SF Day Club opens on")
        shot(page, "dayclub-not-yet-phone")
    page.get_by_role("button", name="Change program").click()
    page.get_by_role("button", name="See every program").click()
    page.locator(".sf-rec-all .sf-pill", has_text="Evening").click()
    expect(page.locator(".sf-times-name")).to_have_text("Evening")
    expect(page.locator(".sf-date:has(input:checked)")).to_be_visible()
    page.locator(".sf-term", has_text="3 months").click()
    five30 = page.locator(".sf-bslot", has_text="5:30 PM")
    expect(five30).to_contain_text("₹7,999")       # the general price, struck through
    expect(five30).to_contain_text("₹6,499")
    expect(five30).to_contain_text("₹2,166 a month")
    expect(five30).to_contain_text("6 of 6 seats left")
    five30.click()
    shot(page, "times-phone")
    page.get_by_role("button", name="Continue").click()
    page.fill("#sf-p-name", "Lakshmi Devi")
    page.fill("#sf-p-phone", "9703155502")
    page.locator("#sf-p-agree").check()
    page.evaluate("window.__rzpDismiss = true")
    page.get_by_role("button", name="Pay ₹6,499").click()
    expect(page.locator(".sf-form-err")).to_contain_text("Payment window closed")
    expect(page.locator(".sf-hold")).to_contain_text("Your seat is held for")
    shot(page, "pay-dismissed-phone")
    held = psql("select count(*) from online_bookings where phone = '9703155502' and status = 'held'")
    assert held == "1", held
    page.get_by_role("button", name="Pay ₹6,499").click()
    page.wait_for_url(re.compile(r"/booking/receipt/[0-9a-f]{32}$"))
    expect(page.get_by_role("heading", name="You are in, Lakshmi.")).to_be_visible()
    assert page.evaluate("window.__rzpOpened") == 2
    assert psql("select count(*) from online_bookings where phone = '9703155502'") == "1", "paying again used the same booking and order"
    expect(page.locator(".sf-paper")).to_contain_text("3 months · 84 days")
    shot(page, "receipt-phone")

    # Seats are live: the 5:30 PM slot now shows one fewer -------------------------------------------------------------
    page.goto(BASE + "/book")
    page.locator(".sf-book-renew-list .sf-pill", has_text="Evening").click()
    page.locator(".sf-term", has_text="3 months").click()
    expect(page.locator(".sf-bslot", has_text="5:30 PM")).to_contain_text("5 of 6 seats left")

    # Telugu ----------------------------------------------------------------------------------------------------------------
    page.goto(BASE + "/book?step=q1")
    page.evaluate("localStorage.setItem('sf.lang', 'te')")
    page.reload()
    shot(page, "question-telugu-phone", full=False)
    page.close()

    # The website never shows a price before the booking flow ----------------------------------------------------------
    page = new_page(browser, DESKTOP)
    for path in ["/", "/membership-plans", "/personal-training-kakinada", "/group-training-kakinada", "/gym-timings"]:
        page.goto(BASE + path)
        page.wait_for_timeout(600)
        text = page.locator("main").inner_text()
        found = re.findall(r"₹\s?[\d,]{3,}", text)
        assert not [f for f in found if not any(x in f for x in ("53,000", "29,000", "24,000", "16,252"))], (path, found)
    page.goto(BASE + "/membership-plans")
    first = page.locator(".sf-sub footer a").first
    expect(first).to_have_attribute("href", re.compile(r"/book\?plan=(advanced|elite|vip)$"))
    first.click()
    expect(page).to_have_url(re.compile(r"/book\?plan="))
    shot(page, "plans-page-no-prices", full=False)
    expect(page.locator(".sf-head").get_by_role("link", name="Book your plan")).to_have_attribute("href", "/book")
    page.close()

    # The dashboard: the owner's settings and the bookings list -----------------------------------------------------
    page = new_page(browser, DESKTOP)
    page.goto(BASE + "/login")
    page.fill("#email", "shaanfitnessgym@gmail.com")
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url(re.compile(r"/(dashboard|home|$)"), timeout=15000)
    page.goto(BASE + "/settings/online-booking")
    expect(page.get_by_text("Online payments are on, in test mode")).to_be_visible()
    expect(page.locator("#rzp-key")).to_have_value("rzp_test_LOCALMOCK123")
    assert "local_mock_secret" not in page.content(), "the secret never reaches the browser"
    evening_row = page.locator(".card", has_text="Evening").locator("tr:has(input[aria-label='Starts'][value='17:30'])").last
    expect(evening_row).to_contain_text("1/6")
    shot(page, "dashboard-settings")
    # Raise the Night VIP seats from 2 to 3 and save.
    vip = page.locator(".card", has_text="VIP Coaching").last
    vip.locator("tr:has(input[aria-label='Starts'][value='19:30'])").get_by_label("Seats").fill("3")
    page.get_by_role("button", name="Save start times").click()
    expect(page.get_by_text("Start times saved")).to_be_visible()
    assert psql("select capacity from online_slots where program = 'vip' and start_time = '19:30'") == "3"
    page.goto(BASE + "/online-bookings")
    expect(page.locator("table").get_by_text("Ravi Kumar")).to_be_visible()
    expect(page.locator("table").get_by_text("Goal: Lose fat and feel lighter", exact=False)).to_be_visible()
    shot(page, "dashboard-bookings")
    page.close()
    browser.close()

real = [e for e in errors if "checkout.razorpay.com" not in e]
print(json.dumps({"errors": real}, indent=1))
print("booking e2e:", "FAILED" if real else "ok", f"({step} screenshots in {OUT})")
sys.exit(1 if real else 0)
