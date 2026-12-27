"""Click-through of referral partners (part 88) and the new group the coaching pop-up sells.
Youga, an influencer, has a client account and a link to the coaching pop-up (/book?ref=youga). Advanced Training has a
new group: its "Earliest start" is a Monday ahead, so the pop-up leads with it and the start is fixed. A visitor from the
link answers the questions, gives a WhatsApp number before the plan, books and pays: billed the day they pay, starting on
the group's day, and Youga's referral. A second visitor whose answers point to Elite Coaching is Youga's too. Youga signs
in and sees the influencer dashboard (no one's mobile); the owner sees and adds partners in Online booking.
Runs against the local test stack (bash scripts/local-stack.sh start), which has the Razorpay stand-in and test keys.
Usage: python3 scripts/e2e-referral.py <base-url> <out-dir>"""
import datetime as dt
import json
import re
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-referral")
OUT.mkdir(parents=True, exist_ok=True)
SECRET = "local_mock_secret_0123456789"
PHONE = {"width": 390, "height": 844}
DESKTOP = {"width": 1440, "height": 900}
LINK = "/book?ref=youga&utm_source=youga&utm_medium=referral"
errors: list[str] = []

# Razorpay's checkout, paying at once (signing order_id|payment_id with the local test secret), as in e2e-booking.
FAKE_CHECKOUT = """
window.Razorpay = function (o) {
  this.on = function () {};
  this.open = async function () {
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


def new_page(browser, size):
    ctx = browser.new_context(viewport=size, locale="en-IN", timezone_id="Asia/Kolkata", reduced_motion="reduce")
    ctx.route("https://checkout.razorpay.com/**", lambda route: route.fulfill(status=200, content_type="application/javascript", body=FAKE_CHECKOUT))
    page = ctx.new_page()
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and errors.append(f"console: {m.text[:200]}"))
    page.on("response", lambda r: r.status >= 400 and errors.append(f"{r.status} {r.request.method} {r.url[:140]}"))
    return page


def login(page, email, home):
    page.goto(BASE + "/login")
    page.fill("#email", email)
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url("**" + home)


def tap(page, text):
    page.locator("label.sf-opt", has_text=text).first.click()


with sync_playwright() as p:
    # The studio's clock reads 4 AM for this run, so no time has started yet today, whatever hour the test runs at.
    psql("create or replace function app.now_time(p_studio uuid) returns time language sql stable security definer set search_path = '' as $$ select time '04:00' $$")
    # Advanced Training's new group: a Monday a week or more ahead (Mon 4 Jan 2027 on the live site).
    win = json.loads(psql("select app.booking_window(s.id, app.booking_program(app.booking_settings(s.id), 'advanced'), app.booking_settings(s.id)) from studios s where slug = 'shaan-fitness'"))
    lo, hi = dt.date.fromisoformat(win["min"]), dt.date.fromisoformat(win["max"])
    start = lo + dt.timedelta(days=7 + (7 - (lo + dt.timedelta(days=7)).weekday()) % 7)
    assert start <= hi and start.weekday() == 0, (lo, hi, start)
    psql("update studios set settings = jsonb_set(settings, '{booking,programs}', (select jsonb_agg(case when p->>'code' = 'advanced' "
         f"then p || '{{\"start_from\": \"{start}\"}}'::jsonb else p end) from jsonb_array_elements(app.booking_settings(id)->'programs') p)) where slug = 'shaan-fitness'")
    long = f"{start:%A}, {start.day} {start:%B}"
    short = f"{start:%a}, {start.day} {start:%b}"
    end = start + dt.timedelta(days=83)
    # Youga: a client account with an app login, and an influencer partner with the code "youga".
    psql("insert into auth.users (id, email) values ('20000000-0000-4000-8000-000000000093', 'youga@example.com') on conflict do nothing")
    psql("insert into members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date, user_id) "
         "select id, 'enquiry', 'Youga', 'Kakinada', '9703155590', 'Other', current_date, '20000000-0000-4000-8000-000000000093' from studios where slug = 'shaan-fitness'")
    psql("insert into referral_partners (studio_id, member_id, code, kind) select studio_id, id, 'youga', 'influencer' from members where phone = '9703155590'")
    YOUGA = psql("select id from members where phone = '9703155590'")

    browser = p.chromium.launch()

    # A visitor from Youga's link: the questions decide (Advanced Training, a small group), then the new group ---------
    page = new_page(browser, PHONE)
    page.goto(BASE + LINK)
    dialog = page.locator("dialog.sf-bk")
    expect(dialog).to_be_visible()
    expect(page.locator(".sf-camp-kicker")).to_have_text(f"New group · 12 weeks from {long}")
    expect(page.locator(".sf-bk-tabs")).to_be_visible()                    # Day Club and the 5AM Club are a tab away, as always
    assert "₹" not in dialog.inner_text(), "no prices before the consultation"
    page.screenshot(path=str(OUT / "01-first-question.png"))
    page.fill("#sf-q-name", "Lakshmi")
    dialog.get_by_role("button", name="Next").click()
    tap(page, "Lose fat")
    tap(page, "Trained before")
    tap(page, "Nothing")
    dialog.get_by_role("button", name="Next").click()
    tap(page, "Staying consistent")
    dialog.get_by_role("button", name="Next").click()
    tap(page, "In a small group")                                           # how they train: their answer, not the link's
    tap(page, "6–10 AM")

    # Their WhatsApp number before the plan: a lead for the front desk, and Youga's referral.
    expect(dialog.get_by_role("heading", name="Lakshmi, your plan is ready")).to_be_visible()
    expect(page.locator(".sf-camp-lead")).to_contain_text(f"settle your start on {long}")
    page.fill("#sf-camp-phone", "97031 55588")
    page.screenshot(path=str(OUT / "02-whatsapp-number.png"))
    dialog.get_by_role("button", name="Show my plan").click()
    expect(page.locator(".sf-rec-name")).to_have_text("Advanced Training")
    assert psql(f"select referred_by_member_id = '{YOUGA}' and referral_partner_id is not null from members where phone = '9703155588'") == "t", "Lakshmi is Youga's referral"
    assert psql("select referral_from from referral_overview where phone = '9703155588'") == "Youga Kakinada", "listed in Client Referrals under Youga"
    seats = psql("select max(capacity) from online_slots where program = 'advanced' and active")
    expect(page.locator(".sf-camp-together")).to_have_text(
        f"A new group starts together on {short}, so you begin on day one with everyone else. Each time has only {seats} seats, so pre-book yours now.")
    expect(page.locator(".sf-planlead-done")).to_have_text("Your plan is on its way to your WhatsApp.")
    expect(page.locator(".sf-rec-alt")).to_have_count(0)
    page.screenshot(path=str(OUT / "03-plan.png"))
    dialog.get_by_role("button", name=f"Book my seat for {short}").click()

    # Start times: the start fixed on the group's day, 12 weeks chosen.
    expect(page.locator(".sf-show-name")).to_have_text("Advanced Training")
    expect(page.locator(".sf-show-dates")).to_have_count(0)
    expect(page.locator(".sf-seg", has_text="12 weeks").locator("input")).to_be_checked()
    fixed = page.locator(".sf-show-fixed")
    expect(fixed).to_contain_text(f"Starts {long}")
    expect(fixed).to_contain_text(f"12 weeks: {start.day} {start:%b} to {end.day} {end:%b} {end.year}")
    expect(fixed).to_contain_text(f"You pay today. Your first class is on {short}.")
    page.locator(".sf-ticket:not(.is-sold)").first.click()
    page.screenshot(path=str(OUT / "04-times.png"))
    dialog.get_by_role("button", name=re.compile(r"^Continue · ₹")).click()

    expect(dialog.get_by_role("heading", name="Your details")).to_be_visible()
    expect(page.locator("#sf-p-phone")).to_have_value("9703155588")
    page.fill("#sf-p-name", "Lakshmi Devi")
    page.locator("#sf-p-agree").check()
    page.get_by_role("button", name=re.compile(r"^Pay ₹")).click()
    page.wait_for_url(re.compile(r"/booking/receipt/[0-9a-f]{32}$"), timeout=30000)
    expect(page.get_by_role("heading", name="You are in, Lakshmi.")).to_be_visible()
    token = page.url.rsplit("/", 1)[1]
    assert psql(f"select status || '|' || program || '|' || term || '|' || start_date || '|' || (source->>'staff') from online_bookings where token = '{token}'") == f"paid|advanced|12w|{start}|youga"
    sub = psql("select s.invoice_date = app.today(s.studio_id), s.start_date, s.base_end_date, p.receipt_date = app.today(p.studio_id) "
               "from subscriptions s join members m on m.id = s.member_id join payments p on p.subscription_id = s.id where m.phone = '9703155588' order by s.created_at desc limit 1")
    assert sub == f"t|{start}|{end}|t", sub                                   # billed the day they paid; starts on the group's day
    page.context.close()

    # A second visitor from the link: a recent surgery, so the questions suggest Elite Coaching. Still Youga's --------------
    page = new_page(browser, PHONE)
    page.goto(BASE + LINK)
    page.fill("#sf-q-name", "Ravi")
    page.locator("dialog.sf-bk").get_by_role("button", name="Next").click()
    tap(page, "Look after my health")
    tap(page, "New to training")
    tap(page, "A recent surgery")
    page.locator("dialog.sf-bk").get_by_role("button", name="Next").click()
    tap(page, "Not knowing what to do")
    page.locator("dialog.sf-bk").get_by_role("button", name="Next").click()
    tap(page, "Not sure")
    tap(page, "5–7:30 PM")
    expect(page.locator(".sf-camp-lead")).to_contain_text("A coach will also call to help you pick a time.")
    page.fill("#sf-camp-phone", "97031 55587")
    page.locator("dialog.sf-bk").get_by_role("button", name="Show my plan").click()
    expect(page.locator(".sf-rec-name")).not_to_have_text("Advanced Training")
    expect(page.locator(".sf-camp-together")).to_have_count(0)
    assert psql(f"select referred_by_member_id = '{YOUGA}' from members where phone = '9703155587'") == "t", "Elite or VIP suggested: still Youga's referral"
    page.context.close()

    # Youga's influencer dashboard in the app ----------------------------------------------------------------------------
    page = new_page(browser, PHONE)
    page.route("**/rpc/booking_track", lambda r: r.fulfill(status=200, body="null", content_type="application/json"))
    login(page, "youga@example.com", "/app")
    card = page.locator("[data-partner-card]")
    expect(card).to_contain_text("Influencer dashboard")
    card.click()
    page.wait_for_url("**/app/partner")
    expect(page.get_by_role("heading", name="Hi Youga")).to_be_visible()
    expect(page.locator("[data-partner-link]")).to_contain_text("/book?ref=youga&utm_source=youga&utm_medium=referral")
    expect(page.locator("[data-stat=opened] strong")).to_have_text("2")
    expect(page.locator("[data-stat=came] strong")).to_have_text("2")
    expect(page.locator("[data-stat=pending] strong")).to_have_text("1")
    expect(page.locator("[data-stat=paid] strong")).to_have_text("1")
    lakshmi = page.locator("[data-referral]", has_text="Lakshmi")      # first name and initial; she gave only her first name
    expect(lakshmi).to_contain_text("Paid")
    expect(lakshmi).to_contain_text(f"from {start.day} {start:%b} {start.year}")
    expect(page.locator("[data-referral]", has_text="Ravi")).to_contain_text("Pending")
    text = page.locator("[data-partner-dashboard]").inner_text()
    assert not re.search(r"97031|9703155|@example", text), "no one's mobile or email on Youga's dashboard"
    page.screenshot(path=str(OUT / "05-influencer-dashboard.png"), full_page=True)
    page.context.close()

    # The owner: Online booking › Referral partners -------------------------------------------------------------------------
    page = new_page(browser, DESKTOP)
    page.route("**/rpc/booking_track", lambda r: r.fulfill(status=200, body="null", content_type="application/json"))
    login(page, "shaanfitnessgym@gmail.com", "/dashboard")
    page.goto(BASE + "/settings/online-booking")
    card = page.locator("[data-partner-links]")
    yrow = card.locator("[data-partner=youga]")
    expect(yrow).to_contain_text("Youga Kakinada")
    expect(yrow).to_contain_text("Influencer")
    expect(yrow).to_contain_text("App login")
    expect(yrow.locator("td").nth(2)).to_have_text("2")
    page.fill("#pt-name", "Ramesh Varma")
    expect(page.locator("#pt-code")).to_have_value("ramesh")
    page.fill("#pt-phone", "97031 55586")
    page.select_option("#pt-kind", "doctor")
    card.get_by_role("button", name="Add partner").click()
    expect(card.locator("[data-partner=ramesh]")).to_contain_text("Doctor")
    expect(card.locator("[data-partner=ramesh]")).to_contain_text("No app login yet")
    card.scroll_into_view_if_needed()
    page.screenshot(path=str(OUT / "06-owner-partners.png"))
    assert psql("select kind || '|' || full_name from members where phone = '9703155586'") == "enquiry|Ramesh Varma", "the partner's client account"
    assert not errors, errors
    browser.close()
print(json.dumps({"start": str(start), "errors": errors}, indent=1))
print(f"referral e2e: ok (screenshots in {OUT})")
