"""Click-through of part 84's online training on the local test stack.
 - The owner sets a price on a package (Online Training › Packages).
 - The client opens Online training in the app and asks about the package with no price.
 - The desk starts it from the request: package chosen, paid by UPI, a coach.
 - The client checks in, one question at a time; the coach's answer comes back to the app.
 - The desk ends it; the client buys the 4-week package in the app (Razorpay's stand-in).
 - A coach opens Online Training and sees no Packages tab.
Usage: python3 scripts/e2e-online.py <base-url> <out-dir>"""
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "/tmp/shots-online")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []
step = 0
STUDIO = "00000000-0000-4000-8000-000000000001"
SECRET = "local_mock_secret_0123456789"
FAKE_CHECKOUT = """
window.Razorpay = function (o) {
  this.o = o; this.on = function () {};
  this.open = async function () {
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
    page.screenshot(path=str(OUT / f"{step:02d}-{name}.png"), full_page=True)


def watch(pg):
    pg.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    pg.on("console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and errors.append(f"console: {m.text[:200]}"))
    pg.on("response", lambda r: r.status >= 400 and "booking_track" not in r.url and errors.append(f"{r.status} {r.request.method} {r.url[:160]}"))


def login(page, email, home):
    page.route("**/rpc/booking_track", lambda r: r.fulfill(status=200, body="null", content_type="application/json"))
    page.goto(BASE + "/login")
    page.fill("#email", email)
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url("**" + home)


# A fresh stack loads the studio after the migrations: part 84 again adds its two starter packages.
# Part 90 again after it, so its functions (online training billed) are the ones running.
for f in ("20261224000103_online_training.sql", "20261227000109_online_billing.sql"):
    subprocess.run(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-q", "-f", f"supabase/migrations/{f}"], check=True, capture_output=True)
ROHIT = sql("select id from members where email = 'member@example.com'")
sql(f"update studios set settings = jsonb_set(settings, '{{app,is_online_training}}', 'true'::jsonb) where id = '{STUDIO}'")
sql(f"update members set terms_agreed_at = now() where id = '{ROHIT}'")
sql(f"delete from online_clients where member_id = '{ROHIT}'")
sql(f"update online_packages set prices = '{{}}' where studio_id = '{STUDIO}'")


def run(p):
    browser = p.chromium.launch()

    # 1. The owner sets the 4-week package's price.
    desk = browser.new_context(viewport={"width": 1280, "height": 900})
    dp = desk.new_page()
    watch(dp)
    login(dp, "shaanfitnessgym@gmail.com", "/dashboard")
    dp.goto(BASE + "/online/packages")
    pk = dp.locator("[data-online-package='Online Coaching · 4 weeks']")
    expect(pk).to_contain_text("No price yet", timeout=20000)
    shot(dp, "packages")
    pk.locator("[data-online-pkg-edit]").click()
    form = dp.locator("[data-online-pkg-form]")
    form.get_by_label("Price in INR").fill("4999")
    form.get_by_label("Price in USD").fill("79")
    shot(dp, "package-edit")
    form.get_by_role("button", name="Save package").click()
    expect(pk.locator("[data-online-prices]")).to_contain_text("4,999", timeout=10000)
    assert sql(f"select prices->>'INR' from online_packages where studio_id = '{STUDIO}' and weeks = 4") == "4999"

    # 2. The client asks about it in the app.
    mem = browser.new_context(viewport={"width": 390, "height": 844})
    mem.route("https://checkout.razorpay.com/**", lambda r: r.fulfill(status=200, content_type="application/javascript", body=FAKE_CHECKOUT))
    mp = mem.new_page()
    watch(mp)
    login(mp, "member@example.com", "/app")
    mp.goto(BASE + "/app/profile")
    mp.get_by_role("link", name="Online training").first.click()
    offer = mp.locator("[data-online-offer-pkg='Online Coaching · 4 weeks']")
    expect(offer).to_contain_text("4,999", timeout=20000)
    expect(offer.locator("[data-online-buy='pay']")).to_be_visible()
    shot(mp, "app-offer")
    twelve = mp.locator("[data-online-offer-pkg='Online Coaching · 12 weeks']")
    expect(twelve.locator("[data-online-buy='ask']")).to_have_text("Ask the price")
    twelve.locator("[data-online-buy]").click()
    expect(mp.get_by_text("The gym has your request")).to_be_visible(timeout=10000)
    shot(mp, "app-asked")
    assert sql(f"select status || ' ' || weeks from online_clients where member_id = '{ROHIT}'") == "requested 12"

    # 3. The desk starts it from the request.
    dp.goto(BASE + "/online")
    expect(dp.locator("[data-online-stat='asks']")).to_have_text("1", timeout=20000)
    row = dp.locator("tr", has_text="Rohit Sharma")
    expect(row.locator("[data-online-status='requested']")).to_be_visible()
    shot(dp, "clients-request")
    row.get_by_role("button", name="Actions").click()
    dp.get_by_role("menuitem", name="Start it (they paid)").click()
    sf = dp.locator("[data-online-start-form]")
    expect(sf).to_have_attribute("data-step", "1")
    expect(sf.locator("[data-online-pkg='Online Coaching · 12 weeks']")).to_have_attribute("aria-pressed", "true")
    sf.get_by_role("button", name="Next").click()
    sf.get_by_label("Amount paid").fill("12999")
    sf.get_by_role("button", name="Next").click()
    shot(dp, "start-last-step")
    sf.locator("[data-online-go]").click()
    expect(row.locator("[data-online-status='active']")).to_be_visible(timeout=10000)
    assert sql(f"select status || ' ' || method || ' ' || amount::int from online_clients where member_id = '{ROHIT}'") == "active upi 12999"
    # Part 90: started at the desk, it's billed: the agreed price and a UPI receipt.
    assert sql(f"select s.selling_price::int || ' ' || y.mode from online_clients c join subscriptions s on s.id = c.subscription_id join payments y on y.subscription_id = s.id "
               f"where c.member_id = '{ROHIT}' and c.status = 'active'") == "12999 UPI"
    shot(dp, "clients-active")

    # 4. The client checks in, one question at a time.
    mp.goto(BASE + "/app/online")
    expect(mp.locator("[data-online-week]")).to_have_text("Week 1 of 12", timeout=20000)
    shot(mp, "app-mine")
    mp.locator("[data-online-checkin-open]").click()
    sh = mp.locator("dialog[open]")
    expect(sh.locator("[data-online-step='weight']")).to_be_visible()
    sh.locator("input").fill("80.5")
    shot(mp, "checkin-weight")
    sh.locator("[data-online-next]").click()
    expect(sh.locator("[data-online-step='waist']")).to_be_visible()
    sh.locator("[data-online-next]").click()  # skip
    sh.get_by_role("button", name="3", exact=True).click()
    sh.locator("[data-online-next]").click()
    sh.locator("[data-online-next]").click()  # skip sleep
    sh.get_by_role("button", name="4", exact=True).click()
    shot(mp, "checkin-energy")
    sh.locator("[data-online-next]").click()
    sh.get_by_role("button", name="4", exact=True).click()
    sh.locator("[data-online-next]").click()
    sh.locator("textarea").fill("Hit every workout.")
    sh.locator("[data-online-next]").click()
    sh.locator("[data-online-next]").click()  # skip struggles
    expect(sh.locator("[data-online-step='question']")).to_be_visible()
    sh.locator("textarea").fill("Should I add more protein?")
    sh.locator("[data-online-next]").click()
    expect(mp.locator("[data-online-checked]")).to_be_visible(timeout=10000)
    assert sql(f"select weight || ' ' || workouts_done || ' ' || energy from online_checkins where member_id = '{ROHIT}'") == "80.5 3 4"

    # 5. The answer.
    dp.goto(BASE + "/online/checkins")
    card = dp.locator("[data-online-checkin]").first
    expect(card).to_contain_text("Should I add more protein?", timeout=20000)
    shot(dp, "checkins")
    card.locator("[data-online-answer]").click()
    rf = dp.locator("[data-online-reply]")
    rf.locator("textarea").fill("Great week. Add a scoop of whey after training.")
    shot(dp, "reply")
    rf.get_by_role("button", name="Send answer").click()
    expect(dp.get_by_text("Every check-in has an answer.")).to_be_visible(timeout=10000)
    mp.reload()
    expect(mp.locator("[data-online-reply-text]")).to_contain_text("whey", timeout=20000)
    shot(mp, "app-answer")

    # 6. The desk ends it; the client buys four weeks in the app.
    dp.goto(BASE + "/online")
    row = dp.locator("tr", has_text="Rohit Sharma")
    row.get_by_role("button", name="Actions").click()
    dp.get_by_role("menuitem", name="End it now").click()
    expect(dp.locator("tr", has_text="Rohit Sharma")).to_have_count(0, timeout=10000)
    mp.goto(BASE + "/app/online")
    buy = mp.locator("[data-online-offer-pkg='Online Coaching · 4 weeks'] [data-online-buy='pay']")
    expect(buy).to_have_text("Start now", timeout=20000)
    buy.click()
    expect(mp.locator("[data-online-week]")).to_have_text("Week 1 of 4", timeout=20000)
    shot(mp, "app-bought")
    assert sql(f"select count(*) from online_clients where member_id = '{ROHIT}' and status = 'active' and method = 'razorpay' and amount = 4999") == "1"
    # Part 90: bought in the app, it's billed too, with its Razorpay receipt.
    assert sql(f"select y.mode || ' ' || y.amount::int from online_clients c join payments y on y.subscription_id = c.subscription_id "
               f"where c.member_id = '{ROHIT}' and c.status = 'active'") == "RazorPay 4999"
    mem.close()
    desk.close()

    # 7. A coach: their online clients and check-ins, no packages.
    co = browser.new_context(viewport={"width": 1280, "height": 900})
    cp = co.new_page()
    watch(cp)
    login(cp, "coach@example.com", "/coach")
    cp.goto(BASE + "/online")
    expect(cp.locator("[data-online-page]")).to_be_visible(timeout=20000)
    expect(cp.locator("[data-online-tab='packages']")).to_have_count(0)
    shot(cp, "coach-online")
    co.close()
    browser.close()


with sync_playwright() as p:
    run(p)
real = [e for e in errors if "favicon" not in e]
if real:
    print("\n".join(real))
    sys.exit(1)
print("online: ok")
