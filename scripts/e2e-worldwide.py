"""The app worldwide (part 59) against the local test stack (fresh stack): someone in Dubai opens /workouts, sees App
Premium in UAE dirhams, makes a free account in one step and lands in the app (health check first), sees their free
workouts and Premium at their price, and buys a year in dirhams (Razorpay's stand-in). The owner changes the tiers and
sees app members by country. Also India (rupees, gym plans link) and Telugu.
Usage: python3 scripts/e2e-worldwide.py <base-url> <out-dir>"""
import json
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-worldwide")
OUT.mkdir(parents=True, exist_ok=True)
SECRET = "local_mock_secret_0123456789"
errors: list[str] = []
step = 0
FAKE_CHECKOUT = """
window.Razorpay = function (o) {
  this.o = o; this.on = function () {};
  this.open = async function () {
    window.__rzpLast = { amount: o.amount, currency: o.currency, order_id: o.order_id, description: o.description };
    var pay = 'pay_E2E' + Math.random().toString(36).slice(2, 10).toUpperCase();
    var key = await crypto.subtle.importKey('raw', new TextEncoder().encode('%s'), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
    var sig = await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(o.order_id + '|' + pay));
    var hex = Array.from(new Uint8Array(sig)).map(function (b) { return b.toString(16).padStart(2, '0'); }).join('');
    setTimeout(function () { o.handler({ razorpay_payment_id: pay, razorpay_order_id: o.order_id, razorpay_signature: hex }); }, 60);
  };
};
""" % SECRET


def sql(q: str) -> str:
    return subprocess.check_output(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-Atc", q]).decode().strip()


def shot(page, name):
    global step
    step += 1
    page.screenshot(path=str(OUT / f"{step:02d}-{name}.png"))


def new_page(browser, size, country):
    ctx = browser.new_context(viewport=size, locale="en-AE", timezone_id="Asia/Dubai", reduced_motion="reduce")
    ctx.route("**/net", lambda r: r.fulfill(status=200, content_type="application/json", body=json.dumps({"country": country})))
    ctx.route("https://checkout.razorpay.com/**", lambda r: r.fulfill(status=200, content_type="application/javascript", body=FAKE_CHECKOUT))
    ctx.route("**/rpc/booking_track", lambda r: r.fulfill(status=200, body="null", content_type="application/json"))
    page = ctx.new_page()
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and errors.append(f"console: {m.text[:200]}"))
    return page


with sync_playwright() as p:
    browser = p.chromium.launch()
    page = new_page(browser, {"width": 390, "height": 844}, "AE")

    # The sign-up page from Dubai: Premium in dirhams (part 60: a price per country).
    page.goto(BASE + "/workouts")
    expect(page.get_by_role("heading", name="Train with Shaan Fitness, anywhere")).to_be_visible(timeout=15000)
    expect(page.locator("[data-wa-price]")).to_have_text("AED 19.99 a month or AED 149 a year")
    expect(page.locator("[data-wa-country]")).to_contain_text("Prices for United Arab Emirates")
    shot(page, "join-dubai")
    form = page.locator("[data-deck=workouts-join]")
    form.locator("[data-deck-next]").click()                                 # one card at a time: the name first
    expect(form).to_contain_text("Enter your first name")
    form.locator("#wfirst").fill("Arjun")
    form.locator("#wlast").fill("Rao")
    form.locator("[data-deck-next]").click()
    expect(form).to_have_attribute("data-deck-at", "email")
    form.locator("#wemail").fill("arjun.dubai@example.com")
    form.locator("[data-deck-next]").click()
    expect(form).to_have_attribute("data-deck-at", "password")
    form.locator("#wpass").fill("strongpass1")
    form.locator("[data-deck-next]").click()
    expect(form).to_have_attribute("data-deck-at", "agree")
    form.get_by_role("button", name="Create free account").click()
    expect(form).to_contain_text("Please agree to the privacy policy.")
    form.locator("#wconsent").check()
    form.get_by_role("button", name="Create free account").click()

    # Signed in at once, straight into the app (part 83: the health check waits until they open their plans).
    page.wait_for_url("**/app", timeout=20000)
    row = json.loads(sql("select json_build_object('app_only', app_only, 'country', app_country, 'kind', kind, 'user', user_id is not null) from members where email = 'arjun.dubai@example.com'"))
    assert row == {"app_only": True, "country": "AE", "kind": "member", "user": True}, row
    sql("insert into client_briefs (member_id, studio_id, checked_at, risk) select id, studio_id, now(), 'low' from members where email = 'arjun.dubai@example.com' "
        "on conflict (member_id) do update set checked_at = now()")

    # Home: free workouts, and Premium at his price (no gym trial or call-me buttons).
    page.goto(BASE + "/app")
    welcome = page.locator("[data-app-welcome]")
    expect(welcome).to_contain_text("Your free workouts")
    expect(page.locator("[data-app-premium-card]")).to_contain_text("Go Premium from AED 19.99 a month")
    expect(page.get_by_role("button", name="Book a free trial")).to_have_count(0)
    expect(page.locator("nav.fixed .tab-scan")).to_have_count(0)          # no gym door to scan
    expect(page.get_by_text("Browse Plans")).to_have_count(0)            # no gym-only shortcuts
    assert page.locator("[data-app-welcome]").bounding_box()["y"] < 844, "the free workouts are on the first screen"
    shot(page, "home-app-member")

    # Premium in dirhams; coaching points to chat; a year bought through Razorpay in AED.
    page.locator("[data-app-premium-card]").click()
    page.wait_for_url("**/app/upgrade")
    terms = page.locator("[data-premium-terms]")
    expect(terms.locator("[data-premium-term='1m']")).to_contain_text("AED 19.99")
    expect(terms.locator("[data-premium-term='12m']")).to_contain_text("AED 149")
    expect(terms.locator("[data-premium-term='3m']")).to_have_count(0)
    expect(page.locator("[data-want='coaching-chat']")).to_have_attribute("href", "/app/chat")
    shot(page, "premium-dirhams")
    page.locator("[data-buy-premium='12m']").click()
    expect(page.locator("[data-premium-until]")).to_be_visible(timeout=15000)
    last = page.evaluate("window.__rzpLast")
    assert last["currency"] == "AED" and last["amount"] == 14900, last
    paid = sql("select currency || ' ' || amount || ' ' || status || ' ' || country from app_premium where member_id = (select id from members where email = 'arjun.dubai@example.com') and status = 'paid'")
    assert paid == "AED 149.00 paid AE", paid
    shot(page, "premium-paid")

    # India: rupees, and the gym's plans one tap away.
    ind = new_page(browser, {"width": 390, "height": 844}, "IN")
    ind.goto(BASE + "/workouts")
    expect(ind.locator("[data-wa-price]")).to_contain_text("₹499 a month", timeout=15000)
    expect(ind.locator("[data-wa-country]")).to_contain_text("India")
    expect(ind.locator("[data-wa-country] a")).to_have_text("See gym plans")
    # The sign-in page's "Create account" leads here.
    ind.goto(BASE + "/login")
    ind.get_by_role("link", name="Create an account").click()
    ind.wait_for_url("**/workouts")

    # In Telugu.
    te = new_page(browser, {"width": 390, "height": 844}, "US")
    te.goto(BASE + "/")
    te.evaluate("localStorage.setItem('sf.lang', 'te')")
    te.goto(BASE + "/workouts")
    expect(te.get_by_role("heading", name="ఎక్కడ ఉన్నా షాన్ ఫిట్‌నెస్‌తో ట్రైన్ అవ్వండి")).to_be_visible(timeout=15000)
    expect(te.locator("[data-wa-price]")).to_contain_text("నెలకు $5.99")
    shot(te, "join-telugu")

    # The owner: app members by country, and a Gulf tier in dirhams.
    owner = new_page(browser, {"width": 1280, "height": 900}, "IN")
    owner.goto(BASE + "/login")
    owner.fill("#email", "shaanfitnessgym@gmail.com")
    owner.fill("#password", "local-test")
    owner.get_by_role("button", name="Sign in").click()
    owner.wait_for_url("**/dashboard")
    owner.goto(BASE + "/premium")
    expect(owner.locator("[data-app-members]")).to_have_text("1", timeout=15000)
    expect(owner.locator("[data-app-countries]")).to_contain_text("United Arab Emirates · 1")
    ws = owner.locator("[data-worldwide-settings]")
    expect(ws.locator("[data-tier-row]")).to_have_count(13)
    ws.get_by_role("button", name="Add a tier").click()
    new = ws.locator("[data-tier-row]").last
    new.get_by_label("Tier name").fill("Gulf")
    new.get_by_label("Currency").select_option("AED")
    new.get_by_label("Monthly price").fill("29")
    new.get_by_label("Yearly price").fill("199")
    new.get_by_label("Countries in Gulf").fill("AE, SA, QA")
    ws.locator("[data-worldwide-save]").click()
    expect(owner.get_by_text("AE is in two tiers")).to_be_visible()
    new.get_by_role("button", name="Remove Gulf").click()
    ae = ws.locator("[data-tier-row='ae']")
    ae.get_by_label("Monthly price").fill("29")
    ae.get_by_label("Yearly price").fill("199")
    ws.locator("[data-worldwide-save]").click()
    expect(owner.get_by_text("Worldwide prices saved")).to_be_visible()
    expect(owner.locator("[data-premium-admin]")).to_contain_text("AED 149")
    shot(owner, "owner-worldwide")
    browser.close()

offer = json.loads(sql("select public.app_offer(null, 'AE')->'offer'"))
assert offer["currency"] == "AED" and offer["terms"][0]["price"] == 29, offer
assert not errors, "\n".join(errors)
print("worldwide: ok")
