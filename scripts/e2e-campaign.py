"""Click-through of a campaign link (Youga's, /youga): /book?plan=advanced&length=12w&start=<a Monday>&utm_medium=referral.
The questions (how they train is already chosen, so that one is skipped), their WhatsApp number before the plan (a lead
for the front desk), the plan with the new group's start, the start times with the length and start date fixed, and
paying online: the subscription is billed on the day they pay and starts on the campaign's date. Youga, a local
partner, gets each person as their referral (Client Referrals).
Runs against the local test stack (bash scripts/local-stack.sh start), which has the Razorpay stand-in and test keys.
Usage: python3 scripts/e2e-campaign.py <base-url> <out-dir>"""
import datetime as dt
import json
import re
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-campaign")
OUT.mkdir(parents=True, exist_ok=True)
SECRET = "local_mock_secret_0123456789"
PHONE = {"width": 390, "height": 844}
errors: list[str] = []

# Razorpay's checkout, paying at once (signing order_id|payment_id with the local test secret), as in e2e-booking.
FAKE_CHECKOUT = """
window.Razorpay = function (o) {
  this.on = function () {};
  this.open = async function () {
    window.__rzpLast = { amount: o.amount, prefill: o.prefill };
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


def tap(page, text):
    page.locator("label.sf-opt", has_text=text).first.click()


with sync_playwright() as p:
    # The studio's clock reads 4 AM for this run, so no time has started yet today, whatever hour the test runs at.
    psql("create or replace function app.now_time(p_studio uuid) returns time language sql stable security definer set search_path = '' as $$ select time '04:00' $$")
    win = json.loads(psql("select app.booking_window(s.id, app.booking_program(app.booking_settings(s.id), 'advanced'), app.booking_settings(s.id)) from studios s where slug = 'shaan-fitness'"))
    lo, hi = dt.date.fromisoformat(win["min"]), dt.date.fromisoformat(win["max"])
    # The campaign's start (Mon 4 Jan 2027 on the live link): here a Monday a week or more ahead, inside the booking window.
    start = lo + dt.timedelta(days=7 + (7 - (lo + dt.timedelta(days=7)).weekday()) % 7)
    assert start <= hi and start.weekday() == 0, (lo, hi, start)
    long = f"{start:%A}, {start.day} {start:%B}"
    short = f"{start:%a}, {start.day} {start:%b}"
    end = start + dt.timedelta(days=83)

    browser = p.chromium.launch()
    ctx = browser.new_context(viewport=PHONE, locale="en-IN", timezone_id="Asia/Kolkata", reduced_motion="reduce")
    ctx.route("https://checkout.razorpay.com/**", lambda route: route.fulfill(status=200, content_type="application/javascript", body=FAKE_CHECKOUT))
    page = ctx.new_page()
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and errors.append(f"console: {m.text}"))
    page.on("response", lambda r: r.status >= 400 and errors.append(f"{r.status} {r.request.method} {r.url[:140]}"))

    page.goto(BASE + f"/book?plan=advanced&length=12w&start={start}&utm_source=youga&utm_medium=referral&utm_campaign=advanced-12w-jan-2027")
    dialog = page.locator("dialog.sf-bk")
    expect(dialog).to_be_visible()
    expect(page.locator(".sf-camp-kicker")).to_have_text(f"New group · 12 weeks from {long}")
    expect(page.locator(".sf-bk-tabs")).to_have_count(0)                     # no detour to Day Club or the 5AM Club
    assert "₹" not in dialog.inner_text(), "no prices before the consultation"
    page.screenshot(path=str(OUT / "01-first-question.png"))

    # The questions; "how do you want to train" is skipped (the link chose Advanced Training).
    page.fill("#sf-q-name", "Lakshmi")
    dialog.get_by_role("button", name="Next").click()
    expect(page.locator(".sf-bk-label")).to_have_text("Question 1 of 5")
    tap(page, "Lose fat")
    tap(page, "Trained before")
    tap(page, "Nothing")
    dialog.get_by_role("button", name="Next").click()
    tap(page, "Staying consistent")
    dialog.get_by_role("button", name="Next").click()
    expect(dialog.get_by_role("heading", name="When can you train?")).to_be_visible()
    tap(page, "6–10 AM")

    # Their WhatsApp number before the plan: a lead for the front desk.
    expect(dialog.get_by_role("heading", name="Lakshmi, your plan is ready")).to_be_visible()
    expect(page.locator(".sf-camp-lead")).to_contain_text(f"settle your start on {long}")
    expect(page.locator("#sf-camp-name")).to_have_count(0)                  # the name came with the first question
    dialog.get_by_role("button", name="Show my plan").click()
    expect(page.locator("#sf-camp-err")).to_have_text("Enter a 10-digit mobile number.")
    page.fill("#sf-camp-phone", "97031 55588")
    page.screenshot(path=str(OUT / "02-whatsapp-number.png"))
    dialog.get_by_role("button", name="Show my plan").click()

    expect(page.locator(".sf-rec-name")).to_have_text("Advanced Training")
    assert psql("select count(*) from follow_ups f join members m on m.id = f.member_id where m.phone = '9703155588' "
                "and f.notes like 'Asked for their plan on WhatsApp: Advanced Training%'") == "1", "the lead reached the front desk"
    seats = psql("select max(capacity) from online_slots where program = 'advanced' and active")
    expect(page.locator(".sf-camp-together")).to_have_text(
        f"A new group starts together on {short}, so you begin on day one with everyone else. Each time has only {seats} seats, so pre-book yours now.")
    # Youga is a local partner: everyone who leaves their details through the link is Youga's referral (part 88).
    assert psql("select third_party_referral from members where phone = '9703155588'") == "Youga", "the lead is Youga's referral"
    assert psql("select referral_from || '|' || referral_from_type from referral_overview where phone = '9703155588'") == "Youga|Third party", "listed in Client Referrals"
    expect(page.locator(".sf-planlead-done")).to_have_text("Your plan is on its way to your WhatsApp.")
    expect(page.locator(".sf-rec-alt")).to_have_count(0)
    page.screenshot(path=str(OUT / "03-plan.png"), full_page=True)
    dialog.get_by_role("button", name=f"Book my seat for {short}").click()

    # Start times: only 12 weeks, and the start date fixed.
    expect(page.locator(".sf-show-name")).to_have_text("Advanced Training")
    expect(page.locator(".sf-seg")).to_have_count(1)
    expect(page.locator(".sf-seg")).to_contain_text("12 weeks")
    expect(page.locator(".sf-seg input")).to_be_checked()
    expect(page.locator(".sf-show-dates")).to_have_count(0)
    fixed = page.locator(".sf-show-fixed")
    expect(fixed).to_contain_text(f"Starts {long}")
    expect(fixed).to_contain_text(f"12 weeks: {start.day} {start:%b} to {end.day} {end:%b} {end.year}")
    expect(fixed).to_contain_text(f"You pay today. Your first class is on {short}.")
    open_ticket = page.locator(".sf-ticket:not(.is-sold)").first
    open_ticket.click()
    page.screenshot(path=str(OUT / "04-times.png"))
    dialog.get_by_role("button", name=re.compile(r"^Continue · ₹")).click()

    # Details: the name and number they gave are filled in; pay.
    expect(dialog.get_by_role("heading", name="Your details")).to_be_visible()
    expect(page.locator("#sf-p-name")).to_have_value("Lakshmi")
    expect(page.locator("#sf-p-phone")).to_have_value("9703155588")
    page.fill("#sf-p-name", "Lakshmi Devi")
    page.locator("#sf-p-agree").check()
    page.get_by_role("button", name=re.compile(r"^Pay ₹")).click()
    page.wait_for_url(re.compile(r"/booking/receipt/[0-9a-f]{32}$"), timeout=30000)
    expect(page.get_by_role("heading", name="You are in, Lakshmi.")).to_be_visible()
    page.screenshot(path=str(OUT / "05-receipt.png"))

    token = page.url.rsplit("/", 1)[1]
    row = psql(f"select status || '|' || program || '|' || term || '|' || start_date || '|' || app.source_name(source) from online_bookings where token = '{token}'")
    assert row == f"paid|advanced|12w|{start}|youga", row
    # Billed the day they paid; the subscription starts on the campaign's date and runs 12 weeks.
    sub = psql("select s.invoice_date = app.today(s.studio_id), s.start_date, s.base_end_date, p.receipt_date = app.today(p.studio_id), p.status "
               "from subscriptions s join members m on m.id = s.member_id join payments p on p.subscription_id = s.id "
               "where m.phone = '9703155588' order by s.created_at desc limit 1")
    assert sub == f"t|{start}|{end}|t|paid", sub
    assert psql("select kind || '|' || third_party_referral from members where phone = '9703155588'") == "member|Youga", "a client now, still Youga's referral"
    assert not errors, errors
    browser.close()
print(json.dumps({"start": str(start), "errors": errors}, indent=1))
print(f"campaign e2e: ok (screenshots in {OUT})")
