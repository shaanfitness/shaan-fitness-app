"""Click-through of paying part now to hold a seat (part 68): Advanced Training's payment step offers the deposit or the
full price, Razorpay is asked for the deposit, the receipt shows the balance and its date, the bill is for the whole
plan with the rest in the Balance Due Register, and the owner edits the deposits in the dashboard. Phone and desktop.
Runs against the local test stack (bash scripts/local-stack.sh start), with the Razorpay stand-in and test keys.
Usage: python3 scripts/e2e-deposit.py <base-url> <out-dir>"""
import datetime as dt
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-deposit")
OUT.mkdir(parents=True, exist_ok=True)
sys.argv = [sys.argv[0], BASE, str(OUT)]
# The booking test's helpers (its stand-in checkout, psql, pages), without running it.
src = (Path(__file__).parent / "e2e-booking.py").read_text()
exec(src[:src.index("with sync_playwright() as p:")])
_page = new_page


def new_page(browser, size):
    page = _page(browser, size)
    page.route("**/rpc/booking_track", lambda r: r.fulfill(status=200, body="null", content_type="application/json"))
    return page

today = dt.date.fromisoformat(psql("select app.today(id)::text from studios where slug = 'shaan-fitness'"))
start = today + dt.timedelta(days=10)
while start.isoweekday() == 7:
    start += dt.timedelta(days=1)
due = start - dt.timedelta(days=4)
# Advanced Training starts in 10 days; the deposit rule covers it, with the rest due 4 days before.
psql("update studios set settings = jsonb_set(settings, '{booking,programs}', (select jsonb_agg(case when p->>'code' = 'advanced' "
     f"then p || '{{\"start_from\": \"{start}\"}}'::jsonb else p end) from jsonb_array_elements(app.booking_settings(id)->'programs') p)) where slug = 'shaan-fitness'")
psql("update studios set settings = jsonb_set(settings, '{booking,deposits}', jsonb_build_array(jsonb_build_object('program', 'advanced', 'term', '4w', "
     f"'amount', 2000, 'due', '{due}', 'from', '{today}', 'to', '{today + dt.timedelta(days=40)}', 'active', true))) where slug = 'shaan-fitness'")
psql("create or replace function app.now_time(p_studio uuid) returns time language sql stable security definer set search_path = '' as $$ select time '04:00' $$")
due_long = f"{due.strftime('%a')}, {due.day} {due.strftime('%B')}"


def lead_first(page, name, phone):
    """A coaching program's link asks for their name and WhatsApp number first (part 91)."""
    dialog = page.locator("dialog.sf-bk")
    page.fill("#sf-q-name", name)
    dialog.get_by_role("button", name="Next").click()
    page.fill("#sf-camp-phone", phone)
    dialog.get_by_role("button", name="Next").click()

with sync_playwright() as p:
    browser = p.chromium.launch()
    for size, phone, label in ((PHONE, "9703155581", "phone"), (DESKTOP, "9703155582", "desktop")):
        page = new_page(browser, size)
        page.goto(BASE + "/book?program=advanced&length=4w")
        dialog = page.locator("dialog.sf-bk")
        lead_first(page, f"Deposit {label.title()}", phone)
        expect(page.locator(".sf-show-name")).to_have_text("Advanced Training")
        ticket(page, "6:15 AM").click()
        dialog.get_by_role("button", name="Continue · ₹4,999").click()
        expect(dialog.get_by_role("heading", name="Your details")).to_be_visible()
        part = page.locator("[data-deposit]")
        expect(part).to_contain_text("How would you like to pay?")
        expect(part.locator("[data-deposit-opt=part]")).to_contain_text("Pay ₹2,000 now")
        expect(part.locator("[data-deposit-opt=part]")).to_contain_text(f"The other ₹2,999 is due by {due_long}, at the front desk.")
        expect(part.locator("[data-deposit-opt=full]")).to_contain_text("Pay ₹4,999 in full")
        expect(part.locator("[data-deposit-opt=part] input")).to_be_checked()
        expect(page.locator("[data-deposit-summary]")).to_contain_text("₹2,000")
        expect(page.locator("[data-deposit-summary]")).to_contain_text("₹2,999")
        expect(page.locator(".sf-summary-total")).to_contain_text("₹4,999")
        expect(dialog.get_by_role("button", name="Pay ₹2,000")).to_be_visible()
        part.locator("[data-deposit-opt=full]").click()
        expect(dialog.get_by_role("button", name="Pay ₹4,999")).to_be_visible()
        expect(page.locator("[data-deposit-summary]")).to_have_count(0)
        part.locator("[data-deposit-opt=part]").click()
        page.fill("#sf-p-name", f"Deposit {label.title()}")
        page.fill("#sf-p-phone", phone)
        page.locator("#sf-p-agree").check()
        part.scroll_into_view_if_needed()
        shot(page, f"{label}-pay-part", full=False)
        dialog.get_by_role("button", name="Pay ₹2,000").click()
        page.wait_for_url(re.compile(r"/booking/receipt/[0-9a-f]{32}$"), timeout=20000)
        expect(page.locator(".sf-lede")).to_contain_text("Deposit received: your seat is held.")
        assert page.evaluate("window.__rzpLast")["amount"] == 200000, page.evaluate("window.__rzpLast")
        paper = page.locator(".sf-paper")
        expect(paper).to_contain_text("Plan price")
        expect(paper).to_contain_text("₹4,999")
        expect(paper).to_contain_text(f"Balance due by {due.day} {due.strftime('%B')} {due.year}")
        expect(paper.locator(".sf-paper-total")).to_contain_text("Deposit paid")
        expect(paper.locator(".sf-paper-total")).to_contain_text("₹2,000")
        acct = page.locator("dialog.sf-pw")
        if acct.is_visible(timeout=6000):
            acct.get_by_role("button", name="Not now").click()
        shot(page, f"{label}-receipt-deposit")
        row = psql(f"select b.amount || '|' || b.full_price || '|' || s.total_amount || '|' || o.balance_amount || '|' || s.balance_due_date from online_bookings b "
                   f"join subscriptions s on s.id = b.subscription_id join subscription_overview o on o.id = s.id where b.phone = '{phone}' and b.status = 'paid'")
        assert row == f"2000.00|4999.00|4999.00|2999.00|{due}", row
        # Meta (part 93): the purchase's value is what was paid now, the deposit, from the pixel and the database alike.
        pu = pixel_calls(page, "Purchase")
        assert len(pu) == 1 and pu[0][2]["value"] == 2000 and pu[0][2]["currency"] == "INR", pu
        assert psql(f"select e.payload->'custom_data'->>'value' from meta_events e join online_bookings b on b.id = e.booking_id "
                    f"where b.phone = '{phone}' and b.status = 'paid' and e.event_name = 'Purchase'") == "2000.00"
        fu = psql(f"select count(*) from follow_ups f join online_bookings b on b.subscription_id = f.subscription_id where b.phone = '{phone}' and f.type = 'Balance due' and f.status = 'open'")
        assert fu == "1", fu
        page.close()

    # The dashboard: the deposits card, the balance in the bookings list, the Balance Due Register ---------------------
    page = new_page(browser, DESKTOP)
    page.goto(BASE + "/login")
    page.fill("#email", "shaanfitnessgym@gmail.com")
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url(re.compile(r"/(dashboard|home|$)"), timeout=15000)
    page.goto(BASE + "/online-bookings")
    bal = page.locator("[data-booking-balance]").first
    expect(bal).to_contain_text("Deposit of ₹4,999")
    expect(bal).to_contain_text(f"₹2,999 due by {due.day} {due.strftime('%b')}")
    shot(page, "dashboard-bookings-balance", full=False)
    page.goto(BASE + "/registers/balance-due")
    expect(page.get_by_text("Deposit Phone").first).to_be_visible(timeout=15000)
    expect(page.get_by_text("Deposit Desktop").first).to_be_visible()
    shot(page, "dashboard-balance-due", full=False)
    page.goto(BASE + "/settings/online-booking#deposits")
    card = page.locator("[data-deposits]")
    expect(card.locator("[data-deposit-row]")).to_have_count(1)
    row = card.locator("[data-deposit-row='0']")
    expect(row.get_by_label("Pay now (₹)")).to_have_value("2000")
    expect(row).to_contain_text("Balance ₹2,999")
    card.scroll_into_view_if_needed()
    shot(page, "dashboard-deposits", full=False)
    row.get_by_label("Pay now (₹)").fill("2500")
    expect(row).to_contain_text("Balance ₹2,499")
    card.locator("[data-deposits-save]").click()
    expect(page.get_by_text("Deposits saved")).to_be_visible()
    assert psql("select settings->'booking'->'deposits'->0->>'amount' from studios where slug = 'shaan-fitness'") == "2500"
    # A wrong rule says why it wasn't saved.
    row.get_by_label("Pay now (₹)").fill("")
    card.locator("[data-deposits-save]").click()
    expect(card.get_by_text("Not saved: A deposit must be more than 0")).to_be_visible()
    row.get_by_label("Pay now (₹)").fill("2000")
    card.locator("[data-deposits-save]").click()
    expect(card.get_by_text("Not saved:")).to_have_count(0)
    for _ in range(40):
        if psql("select settings->'booking'->'deposits'->0->>'amount' from studios where slug = 'shaan-fitness'") == "2000": break
        page.wait_for_timeout(250)
    # Removing every rule: everything is paid in full again.
    card.get_by_role("button", name="Remove").click()
    expect(card).to_contain_text("No deposits: every booking is paid in full.")
    card.locator("[data-deposits-save]").click()
    for _ in range(40):
        if psql("select jsonb_array_length(settings->'booking'->'deposits') from studios where slug = 'shaan-fitness'") == "0": break
        page.wait_for_timeout(250)
    assert psql("select jsonb_array_length(settings->'booking'->'deposits') from studios where slug = 'shaan-fitness'") == "0"
    expect(card.locator("[data-deposits-save]")).to_be_disabled()      # saved: nothing left to save
    page.close()

    # With no deposit offered, the payment step has no choice ----------------------------------------------------------
    page = new_page(browser, PHONE)
    page.goto(BASE + "/book?program=advanced&length=4w")
    lead_first(page, "No Deposit", "9703155583")
    ticket(page, "6:15 AM").click()
    page.locator("dialog.sf-bk").get_by_role("button", name="Continue · ₹4,999").click()
    expect(page.get_by_role("button", name="Pay ₹4,999")).to_be_visible()
    expect(page.locator("[data-deposit]")).to_have_count(0)
    page.close()
    browser.close()

# The one refused save above, on purpose.
expected = "400 POST http://127.0.0.1:54321/rest/v1/rpc/save_booking_settings"
if expected in errors: errors.remove(expected)
if errors:
    print("\n".join(errors))
    sys.exit(1)
print("deposit e2e: ok")
