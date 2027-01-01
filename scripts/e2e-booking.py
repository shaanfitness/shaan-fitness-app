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
# pays at once (signing order_id|payment_id with the test secret) or, with window.__rzpDismiss, closes the window; with
# window.__rzpFail, the bank stops the payment the way SBI did on 10 Dec ("declined ... due to a security reason").
FAKE_CHECKOUT = """
window.Razorpay = function (o) {
  this.o = o; this.cbs = {}; this.on = function (ev, cb) { this.cbs[ev] = cb; };
  this.open = async function () {
    window.__rzpOpened = (window.__rzpOpened || 0) + 1;
    window.__rzpLast = { key: o.key, amount: o.amount, order_id: o.order_id, prefill: o.prefill, description: o.description };
    // Like Razorpay: a full-screen layer added to the page. It must be what a tap in the middle of the screen reaches.
    var layer = document.createElement('div');
    layer.id = 'rzp-fake'; layer.style.cssText = 'position:fixed;inset:0;z-index:2147483647;background:rgba(0,0,0,.4)';
    document.body.appendChild(layer);
    window.__rzpOnTop = document.elementFromPoint(innerWidth / 2, innerHeight / 2) === layer;
    var close = function () { layer.remove(); };
    if (window.__rzpDismiss) { window.__rzpDismiss = false; setTimeout(function () { close(); o.modal.ondismiss(); }, 50); return; }
    if (window.__rzpFail) {
      window.__rzpFail = false; var cbs = this.cbs;
      setTimeout(function () {
        if (cbs['payment.failed']) cbs['payment.failed']({ error: { code: 'BAD_REQUEST_ERROR', source: 'bank', step: 'payment_authorization', reason: 'payment_risk_check_failed',
          description: 'Your payment has been declined by your bank due to a security reason. Please try a different payment method.' } });
        setTimeout(function () { close(); o.modal.ondismiss(); }, 50);
      }, 50);
      return;
    }
    var pay = 'pay_E2E' + Math.random().toString(36).slice(2, 10).toUpperCase();
    var key = await crypto.subtle.importKey('raw', new TextEncoder().encode('%s'), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
    var sig = await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(o.order_id + '|' + pay));
    var hex = Array.from(new Uint8Array(sig)).map(function (b) { return b.toString(16).padStart(2, '0'); }).join('');
    setTimeout(function () { close(); o.handler({ razorpay_payment_id: pay, razorpay_order_id: o.order_id, razorpay_signature: hex }); }, 80);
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
    # (Some answers are faked on purpose, to test an older database: those don't count.)
    FAKED = ("/rpc/client_login_link_send", "/rpc/otp_send", "/rpc/password_reset_start")
    page.on("response", lambda r: r.status >= 400 and not r.url.endswith(FAKED) and errors.append(f"{r.status} {r.request.method} {r.url[:140]}"))


# Meta's pixel, as far as the website uses it: every fbq(...) call is kept (in sessionStorage too, so a reload keeps the
# list) and nothing goes to Meta. The page's base code leaves an fbq that is already there alone.
FAKE_FBQ = """
window.__fbq = JSON.parse(sessionStorage.getItem('__fbq') || '[]');
window.fbq = function () { window.__fbq.push(Array.prototype.slice.call(arguments)); try { sessionStorage.setItem('__fbq', JSON.stringify(window.__fbq)); } catch (e) {} };
"""


def pixel_calls(page, name):
    return [c for c in page.evaluate("window.__fbq || []") if c[0] == "track" and c[1] == name]


def new_page(browser, size):
    ctx = browser.new_context(viewport=size, locale="en-IN", timezone_id="Asia/Kolkata", reduced_motion="reduce")
    ctx.route("https://checkout.razorpay.com/**", lambda route: route.fulfill(status=200, content_type="application/javascript", body=FAKE_CHECKOUT))
    ctx.add_init_script(FAKE_FBQ)
    page = ctx.new_page()
    watch(page)
    return page


def tap(page, text):
    page.locator("label.sf-opt", has_text=text).first.click()


def ticket(page, time):
    """A start time by its clock time (not "till …")."""
    return page.locator(".sf-ticket", has=page.locator(".sf-ticket-time", has_text=re.compile(f"^{re.escape(time)}$")))


def answer(page, name, goal, level, body, blockers, style, when, phone="97031 55519"):
    """Their name and WhatsApp number first (part 91: the lead), then the consultation in the pop-up."""
    page.fill("#sf-q-name", name or "Guest Visitor")
    page.get_by_role("button", name="Next").click()
    page.fill("#sf-camp-phone", phone)
    page.locator(".sf-bk").get_by_role("button", name="Next").click()
    tap(page, goal)
    tap(page, level)
    # 31 Dec: the website names no health conditions; the details go in the app's questions, after booking.
    bk = page.locator(".sf-bk")
    expect(bk).to_contain_text("Anything your coach should know before you train?")
    expect(bk).to_contain_text("Something else")
    said = bk.inner_text()
    assert not re.search(r"thyroid|PCOS|pregnan|medical|surgery|doctor", said, re.I) and not re.search(r"\bBP\b", said), said
    for x in body:
        tap(page, x)
    page.locator(".sf-bk").get_by_role("button", name="Next").click()
    for x in blockers:
        tap(page, x)
    page.locator(".sf-bk").get_by_role("button", name="Next").click()
    tap(page, style)
    tap(page, when)


# A small real JPEG (a grey square) for the client's photo.
def _jpeg() -> bytes:
    import io
    from PIL import Image
    b = io.BytesIO(); Image.new("RGB", (64, 64), (120, 120, 130)).save(b, "JPEG"); return b.getvalue()
JPEG = _jpeg()

def connect_channels(on: bool):
    """The gym's WhatsApp and email "connected" (codes and messages go to app.e2e_sent), or back to not connected."""
    if on:
        psql("create table if not exists app.e2e_sent (id bigserial primary key, channel text, to_address text, body text)")
        psql("create or replace function app.channel_ready(p_studio uuid, p_channel text) returns boolean language sql stable as $$ select p_channel in ('whatsapp', 'email') $$")
        psql("create or replace function app.deliver_whatsapp(x public.messages) returns jsonb language plpgsql volatile security definer set search_path = '' as $$ "
             "begin insert into app.e2e_sent (channel, to_address, body) values ('whatsapp', x.to_address, x.body); return jsonb_build_object('ok', true, 'id', 'E2E'); end $$")
    else:
        psql("create or replace function app.channel_ready(p_studio uuid, p_channel text) returns boolean language sql stable security definer set search_path = '' as $$ "
             "select coalesce((app.channel_state(p_studio)->>p_channel)::boolean, false) $$")

def last_code(phone: str) -> str:
    return psql(f"select substring(body from '^([0-9]{{6}}) is your') from app.e2e_sent where to_address = '{phone}' order by id desc limit 1")

with sync_playwright() as p:
    browser = p.chromium.launch()
    # The door QR is on, with the studio's eSSL device.
    DOOR = "e2edoorcode0123456789"
    psql(f"update studios set settings = jsonb_set(settings, '{{door}}', coalesce(settings->'door', '{{}}') || '{{\"code\": \"{DOOR}\"}}') where slug = 'shaan-fitness'")
    psql("insert into biometric_devices (studio_id, serial, name, last_seen_at) select id, 'E2EDOOR1', 'Entrance', now() from studios where slug = 'shaan-fitness' on conflict do nothing")
    # Day Club on sale now, for this run (on the real site it opens on its date).
    psql("update studios set settings = jsonb_set(settings, '{booking,programs}', (select jsonb_agg(case when p->>'code' = 'dayclub' then p || '{\"sale_from\": null}'::jsonb else p end) from jsonb_array_elements(app.booking_settings(id)->'programs') p)) where slug = 'shaan-fitness'")
    # The studio's clock reads 4 AM for this run, so no time has started yet today, whatever hour the test runs at.
    psql("create or replace function app.now_time(p_studio uuid) returns time language sql stable security definer set search_path = '' as $$ select time '04:00' $$")

    # A link straight to Advanced Training, before any question is answered: 12 weeks is chosen and recommended -------
    first = new_page(browser, PHONE)
    first.goto(BASE + "/book?program=advanced&utm_source=youga&utm_medium=referral")
    # A coaching program's link asks for their name and WhatsApp number first too (part 91), then its times.
    expect(first.get_by_role("heading", name="First, what’s your name?")).to_be_visible()
    first.fill("#sf-q-name", "Asha Rao")
    first.locator("dialog.sf-bk").get_by_role("button", name="Next").click()
    first.fill("#sf-camp-phone", "97031 55520")
    first.locator("dialog.sf-bk").get_by_role("button", name="Next").click()
    expect(first.locator(".sf-show-name")).to_have_text("Advanced Training")
    expect(first.locator(".sf-seg", has_text="12 weeks").locator("input")).to_be_checked()
    expect(first.locator(".sf-seg", has_text="12 weeks")).to_contain_text("Recommended")
    expect(first.locator(".sf-seg", has_text="4 weeks").locator(".sf-seg-tag")).to_have_count(0)
    # Meta (part 94): one Lead from the pixel, under the database's own Lead ID, with the plan they came for.
    ld = pixel_calls(first, "Lead")
    srv = psql("select event_id || '|' || (payload->'custom_data'->>'content_name') from meta_events where event_name = 'Lead' "
               "and payload->'user_data'->'ph'->>0 = encode(sha256(convert_to('919703155520', 'UTF8')), 'hex') order by id desc limit 1")
    assert len(ld) == 1 and srv == f"{ld[0][3]['eventID']}|Advanced Training", (ld, srv)
    assert ld[0][2] == {"lead_type": "booking_start", "content_name": "Advanced Training", "content_category": "advanced"}, ld
    first.context.close()

    # Desktop, from a page of the website: the button opens the pop-up there ----------------------------------------
    page = new_page(browser, DESKTOP)
    page.goto(BASE + "/membership-plans?utm_source=instagram&utm_campaign=dec-reel")
    page.locator(".sf-head").get_by_role("link", name="Book your plan").click()
    dialog = page.locator("dialog.sf-bk")
    expect(dialog).to_be_visible()
    expect(page).to_have_url(re.compile(r"/membership-plans\?.*booking=q0"))
    expect(dialog.get_by_role("heading", name="First, what’s your name?")).to_be_visible()
    assert "₹" not in dialog.inner_text(), "no prices before the consultation"
    shot(page, "popup-first-question", full=False)
    dialog.get_by_role("button", name="Next").click()
    expect(page.locator("#sf-q-name-err")).to_have_text("Enter your name to begin.")
    page.fill("#sf-q-name", "Ravi Kumar")
    dialog.get_by_role("button", name="Next").click()
    # Their WhatsApp number next (part 91): kept at once as a lead for the front desk, before any other question.
    expect(dialog.get_by_role("heading", name="Thanks, Ravi. Your WhatsApp number?")).to_be_visible()
    expect(page.locator(".sf-camp-lead")).to_contain_text("Your plan comes here once you’ve answered a few quick questions")
    shot(page, "popup-whatsapp-first", full=False)
    dialog.get_by_role("button", name="Next").click()
    expect(page.locator("#sf-camp-err")).to_have_text("Enter a 10-digit mobile number.")
    page.fill("#sf-camp-phone", "97031 55509")
    dialog.get_by_role("button", name="Next").click()
    # Kept at once, before any other question: an enquiry with their full name and a follow-up to call them.
    expect(dialog.get_by_role("heading", name="Ravi, what do you want from the next 12 weeks?")).to_be_visible()
    assert psql("select m.kind || '|' || m.first_name || ' ' || m.last_name || '|' || f.type from members m join follow_ups f on f.member_id = m.id "
                "where m.phone = '9703155509' and f.status = 'open' and f.notes like 'Started the coaching questions%'") == "enquiry|Ravi Kumar|Enquiry"
    expect(dialog.get_by_role("heading", name="Ravi, what do you want from the next 12 weeks?")).to_be_visible()
    tap(page, "Lose fat")
    expect(dialog.get_by_role("heading", name="Where are you starting from?")).to_be_visible()
    expect(page.locator(".sf-bk-trail")).to_contain_text("Lose fat")
    # The browser's Back goes back a question, inside the pop-up.
    page.go_back()
    expect(dialog.get_by_role("heading", name="Ravi, what do you want from the next 12 weeks?")).to_be_visible()
    tap(page, "Lose fat")
    tap(page, "Trained before")
    tap(page, "Knee")
    tap(page, "Lower back")
    tap(page, "Nothing")       # "nothing" clears the others …
    expect(page.locator("label.sf-opt:has(input:checked)")).to_have_count(1)
    tap(page, "Knee")          # … and they clear "nothing"
    expect(page.locator("label.sf-opt:has(input:checked)")).to_have_count(1)
    shot(page, "popup-question-body", full=False)
    dialog.get_by_role("button", name="Next").click()
    tap(page, "Staying consistent")
    tap(page, "Finding time")
    tap(page, "Crowded gyms")  # at most two: the first goes
    expect(page.locator("label.sf-opt:has(input:checked)")).to_have_count(2)
    dialog.get_by_role("button", name="Next").click()
    tap(page, "Not sure")
    tap(page, "5–7:30 PM")
    expect(page.locator(".sf-rec-name")).to_have_text("Elite Coaching")
    reasons = page.locator(".sf-reasons li").all_inner_texts()
    assert any("knee" in r for r in reasons) and len(reasons) == 4, reasons
    expect(page.locator(".sf-stamp")).to_have_text("Elite Coaching")
    expect(page.locator(".sf-rec-alt")).to_contain_text("Advanced Training")
    assert "₹" not in page.locator(".sf-rec").inner_text(), "the recommendation is about fit, not price"
    shot(page, "popup-recommendation", full=False)
    expect(page.locator(".sf-planlead-done")).to_have_text("Your plan is on its way to your WhatsApp.")
    # Their plan goes to the number they gave at the start, and its follow-up takes over from the first one.
    for _ in range(40):
        if psql("select count(*) from follow_ups f join members m on m.id = f.member_id where m.phone = '9703155509' and f.notes like 'Asked for their plan on WhatsApp: Elite Coaching%'") == "1":
            break
        page.wait_for_timeout(250)
    assert psql("select count(*) from follow_ups f join members m on m.id = f.member_id where m.phone = '9703155509' and f.notes like 'Asked for their plan on WhatsApp: Elite Coaching%'") == "1"
    assert psql("select count(*) from follow_ups f join members m on m.id = f.member_id where m.phone = '9703155509' and f.status = 'open' and f.notes like 'Started the coaching questions%'") == "0"

    dialog.get_by_role("button", name="See times and prices").click()
    expect(page.locator(".sf-show-name")).to_have_text("Elite Coaching")
    expect(page.locator(".sf-seg")).to_have_count(2)
    expect(page.locator(".sf-seg", has_text="12 weeks")).to_contain_text("Suggested for your goal")
    expect(page.locator(".sf-seg", has_text="12 weeks")).to_contain_text("Save ₹1,998")
    page.locator(".sf-seg", has_text="4 weeks").click()
    expect(page.locator(".sf-ticket")).to_have_count(6)
    expect(page.locator(".sf-ticket-best")).to_have_count(0)   # one price for every window: no "best price"
    evening = ticket(page, "5:00 PM")
    expect(evening).to_contain_text("₹7,999")
    expect(evening).to_have_class(re.compile("is-green"))
    expect(dialog.get_by_role("button", name="Continue")).to_be_disabled()
    evening.click()
    expect(page.locator(".sf-bk-foot.is-bar")).to_contain_text("5:00 PM")
    shot(page, "popup-times-elite", full=False)
    dialog.get_by_role("button", name="Continue · ₹7,999").click()

    expect(dialog.get_by_role("heading", name="Your details")).to_be_visible()
    expect(page.locator("#sf-p-name")).to_have_value("Ravi Kumar")       # the name they gave at the start, in full
    expect(page.locator("#sf-p-phone")).to_have_value("9703155509")      # the number they gave for their plan
    page.fill("#sf-p-phone", "")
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
    shot(page, "popup-pay", full=False)
    page.locator("#sf-p-agree").check()
    with page.expect_download(timeout=30000) as auto:
        page.get_by_role("button", name="Pay ₹7,999").click()
        page.wait_for_url(re.compile(r"/booking/receipt/[0-9a-f]{32}$"))
        expect(page.get_by_role("heading", name="You are in, Ravi.")).to_be_visible()
    pdf = auto.value
    assert re.fullmatch(r"Shaan-Fitness-receipt-SFG-R-\d{5}-\d{2}-\d{2}\.pdf", pdf.suggested_filename), pdf.suggested_filename
    pdf_path = OUT / "receipt-desktop.pdf"
    pdf.save_as(pdf_path)
    head = pdf_path.read_bytes()
    assert head[:5] == b"%PDF-" and len(head) > 40000, f"the receipt PDF is a real PDF ({len(head)} bytes)"
    expect(page.locator(".sf-paper-signname")).to_have_text("Website Enrolled")
    expect(page.locator("body")).to_contain_text("Before it, answer your coach’s questions in the app.")
    expect(page.get_by_role("button", name="Download receipt (PDF)")).to_be_visible()
    expect(page.locator(".sf-lede")).to_have_text("Payment received. Your receipt is below: download it as a PDF.")   # nothing connected yet: no "sent" claim
    acct = page.locator("dialog.sf-pw")
    expect(acct).to_be_visible(timeout=8000)                       # the app login was made when they paid: choose its password
    expect(acct.get_by_role("heading", name="Create your password")).to_be_visible()
    expect(acct).to_contain_text("Sign in with your mobile number 97••••••01")
    page.wait_for_timeout(700)    # the pop-up has settled
    shot(page, "receipt-account-popup", full=False)
    acct.get_by_role("button", name="Not now").click()
    expect(acct).to_be_hidden()
    expect(page.get_by_role("button", name="Create your app password")).to_be_visible()
    expect(page.locator("dialog.sf-bk[open]")).to_have_count(0)
    assert page.evaluate("window.__rzpOnTop") is True, "Razorpay's checkout opened behind the booking pop-up"
    last = page.evaluate("window.__rzpLast")
    assert last["amount"] == 799900 and last["prefill"]["contact"] == "+919703155501", last
    expect(page.locator(".sf-paper")).to_contain_text("₹7,999")
    token = page.url.rsplit("/", 1)[1]
    row = psql(f"select status || '|' || paid_via || '|' || recommended || '|' || app.source_name(source) || '|' || (consult->>'summary') from online_bookings where token = '{token}'")
    assert row.startswith("paid|checkout|elite|instagram|Goal: Lose fat and feel lighter. Starting: Trained before, then stopped. Mentions: knee."), row
    sess = psql(f"select session from online_bookings where token = '{token}'")
    steps = psql(f"select string_agg(event, ',' order by id) from booking_events where session = '{sess}'")
    assert steps == "open,lead,consult,times,slot,details,pay,paid", steps
    # Meta (part 94): the lead at the start, once, no plan yet (they hadn't chosen one), the same ID as the database's.
    ld = pixel_calls(page, "Lead")
    srv = psql("select string_agg(event_id, ',') from meta_events where event_name = 'Lead' "
               "and payload->'user_data'->'ph'->>0 = encode(sha256(convert_to('919703155509', 'UTF8')), 'hex')")
    assert len(ld) == 1 and srv == ld[0][3]["eventID"] and "content_name" not in ld[0][2], (ld, srv)
    # Meta (part 93): the pixel sent InitiateCheckout when Razorpay opened and Purchase once paid, each once, under the
    # IDs the database's Conversions API events carry, so Meta counts them once.
    import hashlib
    h = hashlib.sha256(token.encode()).hexdigest()[:32]
    receipt_no = psql(f"select receipt_no from online_bookings where token = '{token}'")
    ic, pu = pixel_calls(page, "InitiateCheckout"), pixel_calls(page, "Purchase")
    assert len(ic) == 1 and len(pu) == 1, (ic, pu)
    assert ic[0][3] == {"eventID": f"checkout-{h}"}, ic
    assert pu[0][3] == {"eventID": f"purchase-{h}"}, pu
    assert ic[0][2]["value"] == 7999 and ic[0][2]["currency"] == "INR" and ic[0][2]["content_ids"] == [psql(f"select program || '-' || term from online_bookings where token = '{token}'")], ic
    assert pu[0][2]["value"] == 7999 and pu[0][2]["currency"] == "INR" and pu[0][2]["order_id"] == receipt_no, pu
    assert pu[0][2]["content_name"] == psql(f"select program_name || ' · ' || term_label from online_bookings where token = '{token}'"), pu
    server = psql(f"select string_agg(event_name || '=' || event_id || '=' || (e.payload->'custom_data'->>'value'), ',' order by e.id) from meta_events e join online_bookings b on b.id = e.booking_id where b.token = '{token}'")
    assert server == f"InitiateCheckout=checkout-{h}=7999.00,Purchase=purchase-{h}=7999.00", server
    page.reload()
    expect(page.get_by_role("heading", name="You are in, Ravi.")).to_be_visible()
    page.wait_for_timeout(1500)
    assert len(pixel_calls(page, "Purchase")) == 1, "a refresh sends no second Purchase"
    shot(page, "receipt-desktop")
    page.close()

    # Phone: Day Club, the ticket counter: colours by seats left, the price on every time ------------------------------
    sid = psql("select id from online_slots where program = 'dayclub' and start_time = '10:30'")
    sid2 = psql("select id from online_slots where program = 'dayclub' and start_time = '17:30'")
    win = psql("select (app.booking_window(s.id, app.booking_program(app.booking_settings(s.id), 'dayclub'), app.booking_settings(s.id))->>'min') from studios s where slug = 'shaan-fitness'")
    # 10:30 AM nearly full (8 of 10 held), 5:30 PM full (10 of 10) on the first date.
    psql(f"insert into online_bookings (studio_id, slot_id, program, term, program_name, term_label, slot_text, start_date, end_date, amount, name, phone, status, hold_until) "
         f"select s.studio_id, s.id, 'dayclub', '1m', 'Day Club', '1 month', 'x', '{win}', date '{win}' + 27, 999, 'Seat ' || g, '97031' || lpad((70000 + g + n)::text, 5, '0'), 'held', now() + interval '1 hour' "
         f"from online_slots s, generate_series(1, 10) g, (values ('{sid}', 8, 0), ('{sid2}', 10, 100)) v(slot, cnt, n) where s.id = v.slot::uuid and g <= v.cnt")
    page = new_page(browser, PHONE)
    page.goto(BASE + "/book")
    dialog = page.locator("dialog.sf-bk")
    expect(dialog).to_be_visible()
    shot(page, "popup-phone-first", full=False)
    answer(page, "", "Get fitter", "I train regularly", ["Nothing"], ["Crowded gyms"], "On my own", "10 AM–5 PM")
    expect(page.locator(".sf-rec-name")).to_have_text("Day Club")
    dialog.get_by_role("button", name="See times and prices").click()
    expect(page.locator(".sf-ticket")).to_have_count(20)
    expect(page.locator(".sf-show-g")).to_have_text(["Morning", "Afternoon", "Evening", "Night"])
    expect(ticket(page, "6:15 AM")).to_have_class(re.compile("is-sold"))
    expect(ticket(page, "6:15 AM").locator("input")).to_be_disabled()
    expect(ticket(page, "6:15 AM")).to_contain_text("₹2,999")
    expect(ticket(page, "10:00 AM")).to_contain_text("50% off")
    expect(ticket(page, "10:30 AM")).to_have_class(re.compile("is-red"))
    expect(ticket(page, "10:30 AM")).to_contain_text("2 left")
    expect(ticket(page, "5:30 PM")).to_have_class(re.compile("is-sold"))
    expect(ticket(page, "5:30 PM").locator("input")).to_be_disabled()
    expect(ticket(page, "11:30 AM")).to_contain_text("Best price")
    expect(ticket(page, "4:00 PM")).to_contain_text("₹1,499")
    expect(ticket(page, "6:00 PM")).to_contain_text("₹2,999")
    page.locator(".sf-seg", has_text="3 months").click()
    t11 = ticket(page, "11:00 AM")
    expect(t11).to_contain_text("₹7,999")       # the general price, struck through
    expect(t11).to_contain_text("₹3,199")
    expect(t11).to_have_class(re.compile("is-green"))
    shot(page, "popup-phone-times", full=False)
    t11.click()
    dialog.get_by_role("button", name="Continue · ₹3,199").click()
    page.fill("#sf-p-name", "Lakshmi Devi")
    page.fill("#sf-p-phone", "9703155502")
    page.locator("#sf-p-agree").check()
    page.evaluate("window.__rzpDismiss = true")
    page.get_by_role("button", name="Pay ₹3,199").click()
    expect(page.locator(".sf-form-err")).to_contain_text("Payment window closed. Nothing was paid and the seat is open again.")
    expect(page.locator(".sf-hold")).to_have_count(0)
    for _ in range(20):
        if psql("select (hold_until < now())::text from online_bookings where phone = '9703155502'") == "true":
            break
        page.wait_for_timeout(250)
    assert psql("select status || '|' || (hold_until < now())::text from online_bookings where phone = '9703155502'") == "held|true", "closing checkout gave the seat back"
    shot(page, "popup-phone-dismissed", full=False)
    assert page.evaluate("document.querySelector('dialog.sf-bk').matches(':modal')"), "the pop-up is back on top after checkout closed"
    page.get_by_role("button", name="Pay ₹3,199").click()
    page.wait_for_url(re.compile(r"/booking/receipt/[0-9a-f]{32}$"))
    expect(page.get_by_role("heading", name="You are in, Lakshmi.")).to_be_visible()
    assert psql("select count(*) from online_bookings where phone = '9703155502'") == "1", "paying again used the same booking and order"
    expect(page.locator(".sf-paper")).to_contain_text("3 months · 84 days")
    expect(page.locator("dialog.sf-pw")).to_be_visible(timeout=8000)
    page.wait_for_timeout(700)    # the pop-up has settled
    shot(page, "receipt-phone-account-popup", full=False)
    page.locator("dialog.sf-pw").get_by_role("button", name="Not now").click()
    fit = page.evaluate("[document.documentElement.scrollWidth, innerWidth, Math.round(document.querySelector('.sf-paper').getBoundingClientRect().right)]")
    assert fit[0] <= fit[1] and fit[2] <= fit[1], f"the receipt fits the phone's screen {fit}"
    page.wait_for_timeout(1500)    # the automatic copy has saved
    with page.expect_download(timeout=30000) as dl:
        page.get_by_role("button", name="Download receipt (PDF)").click()
    assert dl.value.suggested_filename.endswith(".pdf")
    shot(page, "receipt-phone")

    # The bank stops a payment (part 53): calm help, the seat kept, the desk told; pay at the studio, or another way -------
    def to_pay(phone):
        page.goto(BASE + "/book?program=dayclub")
        expect(page.locator(".sf-show-name")).to_have_text("Day Club")
        page.locator(".sf-seg", has_text="1 month").click()
        ticket(page, "4:00 PM").click()
        dialog.get_by_role("button", name=re.compile("^Continue")).click()
        page.fill("#sf-p-name", "Sunitha Rao")
        page.fill("#sf-p-phone", phone)
        page.locator("#sf-p-agree").check()
        page.evaluate("window.__rzpFail = true")
        page.get_by_role("button", name=re.compile(r"^Pay ₹")).click()
    to_pay("9703155503")
    fail = page.locator("[data-pay-failed=bank]")
    expect(fail).to_contain_text("Your bank stopped this payment")
    expect(fail).to_contain_text("did not receive this payment")
    expect(fail).to_contain_text("within 30 minutes and at most 72 hours")
    expect(page.locator(".sf-form-err")).to_have_count(0)
    expect(page.get_by_role("button", name=re.compile(r"^Pay another way · ₹"))).to_be_visible()
    expect(page.locator(".sf-hold")).to_contain_text("Your seat is held")
    page.wait_for_timeout(600)
    row = psql("select status || '|' || fail_count || '|' || (hold_until > now() + interval '10 minutes')::text || '|' || (last_error like '%security reason%[payment_risk_check_failed]')::text "
               "from online_bookings where phone = '9703155503'")
    assert row == "held|1|true|true", row
    assert psql("select count(*) from staff_alerts where kind = 'booking' and title = 'Sunitha Rao''s bank stopped the payment for Day Club' and done_at is null") == "1"
    shot(page, "popup-phone-bank-stopped", full=False)
    page.locator("[data-pay-later]").click()
    done = page.locator("[data-pay-later-done]")
    expect(done).to_contain_text("We keep your seat until")
    expect(done).to_contain_text("9703155503")
    expect(page.get_by_role("heading", name="Your seat is kept")).to_be_visible()
    assert psql("select status || '|' || (pay_later_at is not null)::text || '|' || (hold_until > now() + interval '23 hours')::text from online_bookings where phone = '9703155503'") == "held|true|true"
    shot(page, "popup-phone-pay-later", full=False)
    # Another client tries a card instead: it goes through, and the desk's alert about the failed try closes.
    to_pay("9703155504")
    expect(page.locator("[data-pay-failed=bank]")).to_be_visible()
    page.get_by_role("button", name=re.compile(r"^Pay another way · ₹")).click()
    page.wait_for_url(re.compile(r"/booking/receipt/[0-9a-f]{32}$"))
    expect(page.get_by_role("heading", name="You are in, Sunitha.")).to_be_visible()
    assert psql("select count(*) from online_bookings where phone = '9703155504'") == "1", "the second try used the same booking"
    assert psql("select count(*) from staff_alerts a join online_bookings b on b.id = a.ref_id where b.phone = '9703155504' and a.title like '%bank stopped%' and a.done_at is null") == "0"
    page.locator("dialog.sf-pw").get_by_role("button", name="Not now").click(timeout=10000)

    # Closing the pop-up returns to the page; a program from a card opens straight at its times ------------------------
    page.goto(BASE + "/gym-timings")
    page.locator("main").get_by_role("link", name="Book your plan").first.click()
    expect(dialog).to_be_visible()
    dialog.get_by_role("button", name="Close").click()
    expect(page.locator("dialog.sf-bk[open]")).to_have_count(0)
    expect(page).to_have_url(re.compile(r"/gym-timings$"))
    page.goto(BASE + "/book?program=dayclub")
    expect(page.locator(".sf-show-name")).to_have_text("Day Club")

    # Lengths: 6 and 12 months shown but not sold; a day pass, a week and the client's own length, priced by the system --
    expect(page.locator(".sf-seg", has_text="6 months")).to_contain_text("Not available now")
    expect(page.locator(".sf-seg", has_text="6 months").locator("input")).to_be_disabled()
    expect(page.locator(".sf-seg", has_text="12 months").locator("input")).to_be_disabled()
    page.locator(".sf-seg", has_text="1 day").click()
    expect(ticket(page, "4:00 PM")).to_contain_text("₹329")        # 22% of ₹1,499, ending in 9
    page.locator(".sf-seg", has_text="1 week").click()
    expect(ticket(page, "4:00 PM")).to_contain_text("₹679")        # 45%
    page.locator(".sf-seg", has_text="Your own length").click()
    expect(page.locator(".sf-flex output")).to_have_text("10 days")
    expect(ticket(page, "4:00 PM")).to_contain_text("₹799")        # between the week and the month
    page.locator(".sf-flex-range").fill("24")
    expect(page.locator(".sf-flex output")).to_have_text("24 days")
    ticket(page, "4:00 PM").click()
    expect(ticket(page, "4:00 PM")).to_contain_text("₹1,349")
    upsell = page.locator(".sf-flex-note").get_by_role("button", name="For ₹150 more, take 1 month")
    expect(upsell).to_be_visible()
    shot(page, "popup-phone-own-length", full=False)
    upsell.click()
    expect(page.locator(".sf-seg", has_text="1 month").locator("input")).to_be_checked()
    page.locator(".sf-seg", has_text="Your own length").click()
    expect(page.locator(".sf-flex output")).to_have_text("24 days")   # remembers the last length chosen
    page.locator(".sf-flex").get_by_role("button", name="Months").click()
    expect(page.locator(".sf-flex output")).to_have_text("1 month")
    page.locator(".sf-flex").get_by_role("button", name="More").click()
    expect(page.locator(".sf-flex output")).to_have_text("2 months")
    page.locator(".sf-flex").get_by_role("button", name="Days").click()
    page.locator(".sf-flex-range").fill("10")
    ticket(page, "4:00 PM").click()
    dialog.get_by_role("button", name="Continue · ₹799").click()
    expect(page.locator(".sf-bk-body")).to_contain_text("10 days")
    expect(page.get_by_role("button", name="Pay ₹799")).to_be_visible()
    shot(page, "popup-phone-own-length-pay", full=False)
    page.go_back()                                                  # back to the times; 1 month again for what follows
    page.locator(".sf-seg", has_text="1 month").click()
    dialog.get_by_role("button", name="Close").click()

    # Shared links open straight on a length (the dashboard's "Links to share and for ads") ---------------------------
    page.goto(BASE + "/day-club?length=1w")
    expect(page.locator(".sf-seg", has_text="1 week").locator("input")).to_be_checked()
    page.goto(BASE + "/book?program=dayclub&length=own")
    expect(page.locator(".sf-flex output")).to_have_text("10 days")
    page.goto(BASE + "/book?program=dayclub&length=1m")
    expect(page.locator(".sf-seg", has_text="1 month").locator("input")).to_be_checked()
    expect(page).not_to_have_url(re.compile(r"length="))                # the link's length is used once, not kept
    dialog.get_by_role("button", name="Close").click()

    # The Day Club tab: the ad link opens straight on the times; the filled times can't be chosen ------------------------
    # From here the gym's WhatsApp and email are "connected": codes and messages go to a table instead.
    connect_channels(True)
    page.goto(BASE + "/day-club?utm_source=instagram&utm_campaign=dayclub-999&ref=sunitha")
    expect(dialog).to_be_visible()
    expect(page.locator(".sf-show-name")).to_have_text("Day Club")
    expect(page.locator(".sf-bk-tabs [aria-selected='true']")).to_have_text("Day Club")
    expect(page.locator(".sf-show-offer")).to_have_count(0)
    for t in ["6:15 AM", "7:30 AM", "8:45 AM", "6:30 PM", "7:00 PM", "7:30 PM"]:
        expect(ticket(page, t)).to_have_class(re.compile("is-sold"))
    expect(dialog.locator(".sf-founding")).to_have_count(0)      # no founding-member offer
    ticket(page, "12:00 PM").click()
    dialog.get_by_role("button", name="Continue · ₹999").click()
    page.fill("#sf-p-name", "Suresh Babu")
    page.fill("#sf-p-phone", "9703155577")
    page.fill("#sf-p-email", "suresh@example.com")
    page.locator("#sf-p-agree").check()
    # The mobile number is confirmed with a code on WhatsApp before paying.
    page.get_by_role("button", name="Pay ₹999").click()
    expect(page.locator("#sf-p-err")).to_have_text("Confirm your mobile number: tap “Send code on WhatsApp”.")
    page.get_by_role("button", name="Send code on WhatsApp").click()
    expect(page.get_by_text("Enter the 6-digit code sent to 97••••••77")).to_be_visible()
    page.fill("#sf-otp-whatsapp", "000000")
    page.locator("[data-otp=whatsapp]").get_by_role("button", name="Confirm").click()
    expect(page.locator("[data-otp=whatsapp] .sf-field-err")).to_contain_text("That code is wrong")
    page.fill("#sf-otp-whatsapp", last_code("9703155577"))
    page.locator("[data-otp=whatsapp]").get_by_role("button", name="Confirm").click()
    expect(page.get_by_text("Mobile number confirmed")).to_be_visible()
    shot(page, "popup-phone-dayclub-pay", full=False)
    page.get_by_role("button", name="Pay ₹999").click()
    page.wait_for_url(re.compile(r"/booking/receipt/[0-9a-f]{32}$"))
    expect(page.get_by_role("heading", name="You are in, Suresh.")).to_be_visible()
    expect(page.locator(".sf-paper-founding")).to_have_count(0)
    expect(page.locator(".sf-paper-signname")).to_have_text("Sunitha Rao")
    assert psql("select st.ref_code || '|' || s.bill_rep_id::text || '|' || p.added_by::text from online_bookings b join staff st on st.id = b.staff_id join subscriptions s on s.id = b.subscription_id join payments p on p.id = b.payment_id where b.phone = '9703155577'") == \
        "sunitha|00000000-0000-4000-8000-0000000000d3|00000000-0000-4000-8000-0000000000d3", "the sale is credited to the team member whose link it was"
    assert psql("select status || '|' || amount || '|' || founding::text || '|' || (source->>'utm_campaign') from online_bookings where phone = '9703155577'") == "paid|999.00|false|dayclub-999"
    assert psql("select count(*) from messages m join members x on x.id = m.member_id where x.phone = '9703155577' and m.source = 'bill' and m.scope = 'website'") == "2", "receipt on WhatsApp and by email"
    suresh_receipt = page.url

    # The client's app: choose a password after paying, and the app opens on their purchases ---------------------------
    acct = page.locator("dialog.sf-pw")
    expect(acct).to_be_visible(timeout=8000)
    acct.locator("#sf-pw-input").fill("short")
    acct.get_by_role("button", name="Create password and open my app").click()
    expect(acct.locator(".sf-form-err")).to_have_text("Use at least 8 characters.")
    acct.locator("#sf-pw-input").fill("Suresh-pass-1")
    acct.get_by_role("button", name="Show password").click()
    expect(acct.locator("#sf-pw-input")).to_have_attribute("type", "text")
    acct.get_by_role("button", name="Create password and open my app").click()
    page.wait_for_url(re.compile(r"/app/memberships\?receipt=[0-9a-f-]{36}$"), timeout=20000)
    # The app opens on that receipt: download, print, or go on to the app.
    sheet = page.get_by_role("dialog", name="Your receipt")
    expect(sheet).to_be_visible()
    expect(sheet.locator(".print-page")).to_contain_text("Sunitha Rao")
    shot(page, "app-receipt-popup", full=False)
    with page.expect_download(timeout=30000) as dl:
        sheet.get_by_role("button", name="Download PDF").click()
    assert dl.value.suggested_filename.endswith(".pdf")
    expect(page.get_by_role("heading", name="My memberships")).to_be_attached()
    assert psql("select phone_verified_at is not null from members where phone = '9703155577'") == "t", "the confirmed mobile number is on the client's record"
    sheet.get_by_role("button", name="Go to my app").click()
    # In the app straight away; Home's "Finish setting up" card: the details, then the health check.
    page.wait_for_url(re.compile(r"/app$"), timeout=15000)
    expect(page.locator("[data-setup-card] [data-setup=health]")).to_be_visible(timeout=15000)
    page.locator("[data-setup-card] [data-setup=details]").click()
    page.wait_for_url(re.compile(r"/app/details\?next="), timeout=15000)
    expect(page.get_by_role("heading", name="Your details")).to_be_visible()
    # One card at a time, from the photo: each card says what it still needs.
    page.locator("[data-deck-next]").click()
    expect(page.get_by_text("Add your photo to go on.")).to_be_visible()
    page.set_input_files("[data-photo-input]", files=[{"name": "me.jpg", "mimeType": "image/jpeg", "buffer": JPEG}])
    expect(page.get_by_role("button", name="Change photo")).to_be_visible(timeout=15000)
    shot(page, "app-details-photo", full=False)
    page.locator("[data-deck-next]").click()
    page.fill("#det-dob", "1994-03-12")
    expect(page.get_by_text("years young")).to_be_visible()
    page.keyboard.press("Enter")
    page.get_by_role("radio", name="Male", exact=True).click()
    page.locator("[data-deck-next]").click()
    page.fill("#det-st1", "Flat 4, Sai Residency, Main Road")
    page.fill("#det-pin", "53300")
    page.locator("[data-deck-next]").click()
    expect(page.get_by_text("6-digit PIN code")).to_be_visible()
    page.fill("#det-pin", "533003")
    page.locator("[data-deck-next]").click()
    page.fill("#det-emn", "Lalitha")
    page.fill("#det-emp", "97031 55578")
    page.get_by_role("radio", name="Spouse").click()
    assert page.evaluate("document.querySelector('.deck-card').scrollLeft") == 0, "the card never scrolls sideways"
    shot(page, "app-details", full=False)
    page.get_by_role("button", name="Save and continue").click()
    expect(page.locator(".deck-done")).to_be_visible(timeout=15000)
    page.wait_for_url(re.compile(r"/app/health-check\?next="), timeout=15000)
    assert psql("select pincode || '|' || emergency_phone || '|' || (photo_url like '%/selfie-%.jpg')::text from members where phone = '9703155577'") == "533003|9703155578|true"
    # Then straight on to the health check (part 51); marked done here to look at the rest.
    expect(page.get_by_role("heading", name="Your health check")).to_be_visible()
    psql("insert into client_briefs (member_id, studio_id, checked_at, risk) select id, studio_id, now(), 'low' from members where phone = '9703155577' "
         "on conflict (member_id) do update set checked_at = now()")

    # The door QR: scanned, checked in, the device opens the door ------------------------------------------------------
    # (On a Sunday the gym is closed, so a plan bought today starts tomorrow: start it today for this check.)
    psql("update subscriptions s set start_date = (now() at time zone 'Asia/Kolkata')::date from members m where m.id = s.member_id and m.first_name = 'Suresh' "
         "and s.start_date = (now() at time zone 'Asia/Kolkata')::date + 1 and extract(dow from (now() at time zone 'Asia/Kolkata')::date) = 0")
    page.goto(BASE + f"/door/{DOOR}")
    expect(page.get_by_role("heading", name="Welcome, Suresh! Asking the door to open…")).to_be_visible(timeout=15000)
    assert psql("select count(*) || '|' || min(source) from attendance a join members m on m.id = a.member_id where m.phone = '9703155577' and a.date = (now() at time zone 'Asia/Kolkata')::date") == "1|qr"
    poll = psql("select public.device_poll('E2EDOOR1', '{}')")
    assert "AC_UNLOCK" in poll, poll
    cmd = psql("select cmd_no from device_operations where operation = 'open_door' and status = 'sent' order by created_at desc limit 1")
    psql(f"select public.device_report('E2EDOOR1', 'ID={cmd}&Return=0&CMD=CONTROL')")
    expect(page.get_by_role("heading", name="The door is open. Have a great session!")).to_be_visible(timeout=10000)
    shot(page, "door-open", full=False)
    page.goto(BASE + "/app")
    expect(page.locator("[data-session]")).to_contain_text("You’re checked in")
    expect(page.locator("[data-session]")).to_contain_text("Session ends at")
    shot(page, "app-home-session", full=False)
    assert psql("select au.email || '|' || (au.encrypted_password like '$2%')::text from members m join auth.users au on au.id = m.user_id where m.phone = '9703155577'") == \
        "9703155577@mobile.shaanfitness.com|true", "the client's login is their mobile number, with the password they chose"
    assert page.evaluate("localStorage.getItem('sf.app')") == "member"
    # Signed in, the website opens the app instead; the receipt link still opens, now with "Open my app".
    for path in ["/", "/day-club", "/membership-plans"]:
        page.goto(BASE + path)
        page.wait_for_url(re.compile(r"/app$"), timeout=15000)
    page.goto(suresh_receipt)
    expect(page.get_by_role("heading", name="You are in, Suresh.")).to_be_visible()
    expect(page.get_by_role("button", name="Open my app")).to_be_visible()
    expect(page.locator("dialog.sf-pw")).to_have_count(0)
    # A receipt from the app downloads as a PDF.
    page.goto(BASE + "/app/memberships")
    with page.expect_popup() as pop:
        page.get_by_role("link", name="Receipt").first.click()
    bill = pop.value
    expect(bill.get_by_text("Authorised signature")).to_be_visible()
    expect(bill.locator(".print-page")).to_contain_text("Sunitha Rao")
    with bill.expect_download(timeout=30000) as dl:
        bill.get_by_role("button", name="Download PDF").click()
    assert dl.value.suggested_filename.startswith("Shaan-Fitness-receipt-") and dl.value.suggested_filename.endswith(".pdf"), dl.value.suggested_filename
    bill.close()
    # Signing out: the website again.
    page.goto(BASE + "/app/profile")
    page.get_by_role("button", name="Sign out").click()
    page.wait_for_url(re.compile(re.escape(BASE) + r"/$"), timeout=15000)
    expect(page.locator("#sf-h1")).to_be_visible()
    assert page.evaluate("localStorage.getItem('sf.app')") is None
    # Forgot password: a code on WhatsApp, a new password, signed in.
    page.goto(BASE + "/forgot-password")
    page.fill("#femail", "97031 55577")
    page.locator("form button[type=submit]").click()
    expect(page.get_by_text("We sent a code to WhatsApp 97••••••77.")).to_be_visible()
    page.fill("#fcode", last_code("9703155577"))
    page.fill("#fpass", "Suresh-new-22")
    page.get_by_role("button", name="Save and sign in").click()
    page.wait_for_url(re.compile(r"/app$"), timeout=15000)
    page.goto(BASE + "/app/profile")
    page.get_by_role("button", name="Sign out").click()
    page.wait_for_url(re.compile(re.escape(BASE) + r"/$"), timeout=15000)
    # Signing in with the mobile number.
    page.goto(BASE + "/login")
    page.fill("#email", "+91 97031 55577")
    page.fill("#password", "wrong-pass-0")
    page.locator("form button[type=submit]").click()
    expect(page.get_by_text("That mobile number or email and password don’t match.")).to_be_visible()
    page.fill("#password", "Suresh-new-22")
    page.locator("form button[type=submit]").click()
    page.wait_for_url(re.compile(r"/app$"), timeout=15000)
    page.goto(BASE + "/app/profile")
    page.get_by_role("button", name="Sign out").click()
    page.wait_for_url(re.compile(re.escape(BASE) + r"/$"), timeout=15000)

    # The gym's WhatsApp can't send (Green API's free plan used up, as on 9 Dec) ---------------------------------------
    psql("create or replace function app.deliver_whatsapp(x public.messages) returns jsonb language plpgsql volatile security definer set search_path = '' as $$ "
         "begin return jsonb_build_object('ok', false, 'error', 'Green API 466: {\"invokeStatus\":{\"method\":\"sendmessage\",\"status\":\"QUOTE_EXCEEDED\"}}'); end $$")
    psql("create or replace function app.deliver_email(x public.messages) returns jsonb language plpgsql volatile security definer set search_path = '' as $$ "
         "begin insert into app.e2e_sent (channel, to_address, body) values ('email', x.to_address, x.body); return jsonb_build_object('ok', true, 'id', 'E2E'); end $$")
    psql("delete from app.channel_faults")
    # A password reset goes by email instead, with no Green API details.
    page.goto(BASE + "/forgot-password")
    page.fill("#femail", "97031 55577")
    page.locator("form button[type=submit]").click()
    expect(page.get_by_text(re.compile(r"We sent a code to email s.*@example\.com"))).to_be_visible()
    expect(page.get_by_text("Green API")).to_have_count(0)
    # An older database answered with the error: the front desk on WhatsApp, with the message ready.
    page.route("**/rpc/password_reset_start", lambda r: r.fulfill(status=400, content_type="application/json",
        body='{"code":"P0001","message":"The code couldn\'t be sent on WhatsApp: Green API 466: {\\"invokeStatus\\":{}}"}'))
    page.goto(BASE + "/forgot-password")
    page.fill("#femail", "97031 55588")
    page.locator("form button[type=submit]").click()
    expect(page.get_by_text("Message the front desk on WhatsApp")).to_be_visible()
    expect(page.locator("[data-desk-wa]")).to_have_attribute("href", re.compile(r"^https://wa\.me/\d+\?text=Hi%20Shaan%20Fitness%2C%20please%20send%20me%20a%20link.*97031%2055588"))
    expect(page.get_by_text("Green API")).to_have_count(0)
    page.unroute("**/rpc/password_reset_start")
    shot(page, "reset-whatsapp-down", full=False)
    # Booking with an older database: the code is still asked for, so the client is offered WhatsApp to book.
    assert psql("select count(*) from app.channel_faults") == "1", "the reset noted that WhatsApp is down"
    psql("delete from app.channel_faults")
    page.route("**/rpc/otp_send", lambda r: r.fulfill(status=400, content_type="application/json",
        body='{"code":"P0001","message":"The code couldn\'t be sent on WhatsApp: Green API 466"}'))
    page.goto(BASE + "/day-club?utm_source=instagram")
    ticket(page, "12:00 PM").click()
    dialog.get_by_role("button", name="Continue · ₹999").click()
    page.fill("#sf-p-name", "Kiran Kumar")
    page.fill("#sf-p-phone", "9703155588")
    page.locator("#sf-p-agree").check()
    page.get_by_role("button", name="Send code on WhatsApp").click()
    expect(page.locator("[data-wa-down]")).to_contain_text("We couldn’t send a code on WhatsApp just now.")
    expect(page.locator("[data-wa-down] a")).to_have_attribute("href", re.compile(r"^https://wa\.me/\d+\?text=Hi%20Shaan%20Fitness"))
    expect(page.get_by_text("Green API")).to_have_count(0)
    page.unroute("**/rpc/otp_send")
    dialog.get_by_role("button", name="Close").click()
    # With part 36: the booking stops asking for the code, and the client pays.
    psql("delete from app.channel_faults")
    page.goto(BASE + "/day-club?utm_source=instagram")
    ticket(page, "12:00 PM").click()
    dialog.get_by_role("button", name="Continue · ₹999").click()
    page.fill("#sf-p-name", "Kiran Kumar")
    page.fill("#sf-p-phone", "9703155588")
    page.locator("#sf-p-agree").check()
    page.get_by_role("button", name="Send code on WhatsApp").click()
    expect(page.locator("[data-wa-down]")).to_have_text("WhatsApp codes aren’t working just now, so you can book without one. We’ll confirm your number when you come in.")
    expect(page.locator("[data-otp=whatsapp]")).to_have_count(0)
    shot(page, "booking-whatsapp-down", full=False)
    page.get_by_role("button", name="Pay ₹999").click()
    page.wait_for_url(re.compile(r"/booking/receipt/[0-9a-f]{32}$"))
    expect(page.get_by_role("heading", name="You are in, Kiran.")).to_be_visible()
    assert psql("select status from online_bookings where phone = '9703155588'") == "paid"
    # The owner sees why on the WhatsApp page (checked in the dashboard part below); WhatsApp works again from here.
    connect_channels(True)
    psql("delete from app.channel_faults")
    connect_channels(False)
    page.goto(BASE + "/day-club?utm_source=instagram")
    dialog.get_by_role("tab", name="Coaching plans").click()
    expect(page.locator(".sf-q-title")).to_be_visible()
    dialog.get_by_role("button", name="Close").click()
    expect(page.locator("main h1")).to_have_text("Day Club")
    # From the site's own menu or footer (no ad, QR or team link), the page opens without the pop-up and says how long
    # each time is: the early-morning hours are 1 hour, the rest 90 minutes.
    page.goto(BASE + "/day-club")
    expect(page.locator(".sf-dc-row")).to_have_count(20)
    expect(dialog).not_to_be_visible()
    expect(page.locator(".sf-book-facts")).to_contain_text("90 minutes from your start time (60 minutes at 6:15 AM, 7:30 AM and 8:45 AM)")
    expect(page.get_by_text("Every time is 90 minutes")).to_have_count(0)
    expect(page.locator(".sf-dc-row")).to_have_count(20)
    expect(page.locator(".sf-dc-row.is-full")).to_have_count(6)
    expect(page.locator("a.sf-dc-row")).to_have_count(14)
    shot(page, "day-club-page")

    # Telugu ----------------------------------------------------------------------------------------------------------------
    page.evaluate("localStorage.setItem('sf.lang', 'te')")
    page.goto(BASE + "/book?booking=q1")
    expect(dialog).to_be_visible()
    shot(page, "popup-telugu", full=False)
    page.close()

    # The website never shows a price before the booking flow ----------------------------------------------------------
    page = new_page(browser, DESKTOP)
    for path in ["/", "/membership-plans", "/personal-training-kakinada", "/group-training-kakinada", "/gym-timings"]:
        page.goto(BASE + path)
        page.wait_for_timeout(600)
        found = re.findall(r"₹\s?[\d,]{3,}", page.locator("main").inner_text())
        assert not [f for f in found if not any(x in f for x in ("53,000", "29,000", "24,000", "16,252"))], (path, found)
        assert page.evaluate("getComputedStyle(document.querySelector('.sf p')).fontFamily").startswith("Garet"), path
    page.goto(BASE + "/membership-plans")
    first = page.locator(".sf-sub footer a").first
    expect(first).to_have_attribute("href", re.compile(r"/book\?plan=(advanced|elite|vip)$"))
    first.click()
    expect(page.locator("dialog.sf-bk")).to_be_visible()
    page.close()

    # The dashboard: settings, the bookings list and the funnel ------------------------------------------------------
    page = new_page(browser, DESKTOP)
    page.goto(BASE + "/login")
    page.fill("#email", "shaanfitnessgym@gmail.com")
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url(re.compile(r"/(dashboard|home|$)"), timeout=15000)
    page.goto(BASE + "/settings/online-booking")
    expect(page.get_by_text("Online payments are on, in test mode")).to_be_visible()
    assert "local_mock_secret" not in page.content(), "the secret never reaches the browser"
    vip = page.locator(".card", has_text="VIP Coaching").last
    vip.locator("tr:has(input[aria-label='Starts'][value='19:30'])").get_by_label("Seats").fill("3")
    page.get_by_role("button", name="Save start times").click()
    expect(page.get_by_text("Start times saved")).to_be_visible()
    assert psql("select capacity from online_slots where program = 'vip' and start_time = '19:30'") == "3"
    expect(page.locator("[data-golive]")).to_contain_text("Razorpay live Key Id")
    share = page.get_by_role("table", name="Links to share")
    expect(share).to_contain_text("/day-club?length=1m")
    expect(share).to_contain_text("/day-club?length=own")
    expect(share).to_contain_text("/day-club?length=6m")                    # shown, not sold: a link, marked
    expect(share.locator("tr", has_text="Day Club · 6 months")).to_contain_text("Not on sale now")
    expect(share).to_contain_text("/book?program=advanced&length=12w")      # coaching lengths too
    expect(share).to_contain_text("/book?program=advanced")
    links = page.get_by_role("table", name="Team booking links")
    expect(links).to_contain_text("Sunitha Rao")
    expect(links).to_contain_text(BASE + "/book?ref=sunitha")
    with page.expect_download() as qr:
        page.get_by_role("button", name="Download Sunitha Rao's QR").click()
    assert qr.value.suggested_filename == "shaan-fitness-booking-sunitha.png", qr.value.suggested_filename
    links.scroll_into_view_if_needed()
    shot(page, "dashboard-team-links", full=False)
    day = page.locator(".card", has_text="Day Club").last
    row = day.locator("tr:has(input[aria-label='Starts'][value='19:30'])")
    row.get_by_label("19:30 filled").uncheck()
    row.get_by_label("19:30 1 month actual price").fill("3499")
    page.get_by_role("button", name="Save start times").click()
    for _ in range(40):   # the first save's message may still be showing: wait for the database
        if psql("select restricted::text || '|' || (list_prices->>'1m') from online_slots where program = 'dayclub' and start_time = '19:30'") == "false|3499": break
        page.wait_for_timeout(250)
    assert psql("select restricted::text || '|' || (list_prices->>'1m') from online_slots where program = 'dayclub' and start_time = '19:30'") == "false|3499"
    assert psql("select count(*) from online_slots where program = 'dayclub' and restricted") == "5", "the others stay filled"
    # Justdial: the owner makes the gym's lead link, sends a test lead through it, and a real lead becomes an enquiry.
    page.reload()
    jd = page.locator("[data-justdial]")
    jd.scroll_into_view_if_needed()
    jd.get_by_role("button", name="Make our Justdial link").click()
    expect(jd.locator("[data-jd-link]")).to_contain_text("https://www.shaanfitness.com/justdial/lead?key=", timeout=8000)
    # Part 87: the key lives in studio_secrets, never in the settings clients can read.
    key = psql("select value from studio_secrets where key = 'justdial_key' and studio_id = (select id from studios order by created_at limit 1)")
    assert psql("select count(*) from studios where settings->'justdial' ? 'key'") == "0", "no key in the settings"
    assert len(key) == 64, key
    expect(jd.locator("[data-jd-link]")).to_have_text(f"https://www.shaanfitness.com/justdial/lead?key={key}")
    expect(jd.locator("[data-jd-message]")).to_contain_text(f"Push URL (HTTPS, GET or POST):\nhttps://www.shaanfitness.com/justdial/lead?key={key}")
    # Locally there's no website worker: the test lead goes straight to the database, as the worker would send it.
    def jd_relay(route):
        from urllib.parse import urlparse, parse_qs
        q = {k: v[0] for k, v in parse_qs(urlparse(route.request.url).query).items()}
        k = q.pop("key", "")
        import json as _json
        word = psql(f"select public.justdial_lead('{k}', '{_json.dumps(q)}'::jsonb)")
        route.fulfill(status=200, content_type="text/plain", body=word)
    page.route("**/justdial/lead?**", jd_relay)
    jd.get_by_role("button", name="Send a test lead").click()
    expect(page.get_by_text("Test lead received").first).to_be_visible(timeout=8000)
    page.unroute("**/justdial/lead?**")
    psql(f"""select public.justdial_lead('{key}', '{{"leadid": "JD-E2E-1", "prefix": "Ms", "name": "Lavanya Devi", "mobile": "919703155566", "category": "Gyms", "area": "Gandhi Nagar", "city": "Kakinada", "requirement": "Weight loss, mornings"}}')""")
    # The same mobile again under another lead id and other field names (part 65): listed as sent again, no second call.
    psql(f"""select public.justdial_lead('{key}', '{{"lead_id": "JD-E2E-2", "customer_name": "Lavanya", "mobile_no": "9703155566", "service": "Gyms"}}')""")
    page.reload()
    jd.scroll_into_view_if_needed()
    leads = jd.locator("[data-jd-leads]")
    expect(leads).to_contain_text("Lavanya Devi", timeout=8000)
    expect(leads.locator("tr", has_text="Lavanya Devi")).to_contain_text("New enquiry")
    expect(leads.locator("tr", has_text="Lavanya Devi").locator("[data-jd-wrote]")).to_have_text("“Weight loss, mornings”")
    expect(leads.locator("tr", has_text="Sent again")).to_contain_text("Lavanya")
    expect(leads.locator("tr", has_text="Test Lead")).to_contain_text("Test")
    jd.screenshot(path=str(OUT / "justdial-card.png"))
    assert psql("select source_promotion || '|' || kind from members where phone = '9703155566'") == "Just Dial|enquiry"
    assert psql("select count(*) from staff_alerts where kind = 'lead' and title = 'New Justdial lead: Lavanya Devi'") == "1"
    page.goto(BASE + "/online-bookings")
    expect(page.locator("table").get_by_text("Ravi Kumar")).to_be_visible()
    page.get_by_role("tab", name="Website enquiries").click()
    expect(page.get_by_role("table", name="Website enquiries")).to_contain_text("Asked for their plan on WhatsApp")
    expect(page.locator(".sf-funnel, [data-funnel]").first).to_be_visible()
    expect(page.locator("[data-funnel]")).to_contain_text("instagram")
    shot(page, "dashboard-bookings")
    # A client's app login: Lakshmi put the password off; the desk sends her a link.
    lakshmi = psql("select id from members where phone = '9703155502'")
    page.goto(BASE + f"/clients/{lakshmi}")
    card = page.locator("[aria-labelledby='client-login-h']")
    expect(card.locator("[data-login-status]")).to_have_text("Login: mobile 97031 55502. Waiting for Lakshmi to choose a password.")
    card.get_by_role("button", name="Password link").click()
    expect(card.locator("[data-login-link]")).to_contain_text("/set-password/")
    # Sent through the gym's WhatsApp; here it isn't connected, so WhatsApp on this device opens with the message (nothing queued).
    page.evaluate("window.open = (u) => { window.__opened = u; return null }")
    card.get_by_role("button", name="Send on WhatsApp").click()
    expect(page.get_by_text("The gym’s WhatsApp isn’t connected")).to_be_visible()
    assert re.match(r"^https://wa\.me/919703155502\?text=Hi%20Lakshmi", page.evaluate("window.__opened") or ""), "opens WhatsApp with the message"
    assert psql(f"select count(*) from messages where member_id = '{lakshmi}' and channel = 'whatsapp' and body like '%/set-password/%'") == "0", "not queued twice"
    expect(card.locator("[data-send-here] a")).to_have_attribute("href", re.compile(r"^https://wa\.me/919703155502\?text=Hi%20Lakshmi"))
    # A database without the sending function yet (as live was on 9 Dec): no raw error, WhatsApp on this device instead.
    page.route("**/rpc/client_login_link_send", lambda r: r.fulfill(status=404, content_type="application/json",
        body='{"code":"PGRST202","message":"Could not find the function public.client_login_link_send(p_member, p_site, p_token) in the schema cache"}'))
    page.evaluate("window.__opened = null")
    card.get_by_role("button", name="Send on WhatsApp").click()
    expect(card.get_by_text("the database update isn’t in")).to_be_visible()
    expect(card.get_by_text("schema cache")).to_have_count(0)
    assert (page.evaluate("window.__opened") or "").startswith("https://wa.me/919703155502"), "opens WhatsApp on this device"
    page.unroute("**/rpc/client_login_link_send")
    card.scroll_into_view_if_needed()
    shot(page, "dashboard-client-login", full=False)
    link = card.locator("[data-login-link]").inner_text().replace("http://127.0.0.1:5173", BASE)
    suresh = psql("select id from members where phone = '9703155577'")
    page.goto(BASE + f"/clients/{suresh}")
    expect(page.locator("[aria-labelledby='client-login-h'] [data-login-status]")).to_contain_text("Signs in with mobile 97031 55577. Password chosen")
    lp = new_page(browser, PHONE)
    lp.goto(link)
    expect(lp.get_by_role("heading", name="Create your password")).to_be_visible()
    expect(lp.get_by_text("For Lakshmi, mobile 97••••••02.", exact=False)).to_be_visible()
    lp.fill("#lp", "Lakshmi-pass-1")
    lp.get_by_role("button", name="Save and open my app").click()
    lp.wait_for_url(re.compile(r"/app$"), timeout=15000)
    lp.goto(link)
    expect(lp.get_by_text("This link has expired or was already used.")).to_be_visible()
    lp.close()
    # The door QR in Biometric Manager: the QR, the openings, a test from the dashboard.
    page.goto(BASE + "/centers/biometric")
    door = page.locator("[aria-labelledby='door-h']")
    expect(door.locator("[data-door-url]")).to_contain_text("/door/e2edoorcode0123456789")
    expect(door.locator("[data-door-recent]")).to_contain_text("Suresh Babu")
    # The card says where the device is, and follows the opening: waiting, collected, the device's OK.
    psql("update biometric_devices set last_seen_at = now() where serial = 'E2EDOOR1'")
    expect(door.locator("[data-door-device]")).to_have_attribute("data-door-device", "online", timeout=15000)
    door.get_by_role("button", name="Open the door now").click()
    expect(door.locator("[data-door-recent]")).to_contain_text("Test from the dashboard", timeout=15000)
    expect(door.locator("[data-door-status]")).to_have_attribute("data-door-status", "wait")
    poll = psql("select public.device_poll('E2EDOOR1', '{}')")
    cmd = re.search(r"C:(\d+):", poll).group(1)
    expect(door.locator("[data-door-status]")).to_have_attribute("data-door-status", "sent", timeout=10000)
    psql(f"select public.device_report('E2EDOOR1', 'ID={cmd}&Return=0&CMD=CONTROL')")
    expect(door.locator("[data-door-status]")).to_have_attribute("data-door-status", "ok", timeout=10000)
    expect(door.locator("[data-door-status]")).to_contain_text("The device said OK")
    # A device that stopped checking in: the card says so, and an opening it never collected says why.
    psql("update biometric_devices set last_seen_at = now() - interval '2 hours' where serial = 'E2EDOOR1'")
    psql("update device_operations set created_at = created_at - interval '20 seconds' where operation = 'open_door'")   # one opening per person every 15 s
    door.get_by_role("button", name="Open the door now").click()
    expect(door.locator("[data-door-device]")).to_have_attribute("data-door-device", "offline", timeout=10000)
    expect(door.locator("[data-door-status]")).to_contain_text("probably off or without internet", timeout=10000)
    # What the device's next check-in does to an opening older than a minute.
    psql("update device_operations set status = 'failed', done_at = now(), result = 'Not sent: the device didn''t ask within a minute' where operation = 'open_door' and status = 'queued'")
    expect(door.locator("[data-door-status]")).to_have_attribute("data-door-status", "missed", timeout=10000)
    expect(door.locator("[data-door-status]")).to_contain_text("never got the command")
    door.scroll_into_view_if_needed()
    shot(page, "dashboard-door-qr", full=False)
    # The desk sets a client's app password.
    ravi = psql("select id from members where phone = '9703155501'")
    page.goto(BASE + f"/clients/{ravi}")
    card = page.locator("[aria-labelledby='client-login-h']")
    card.get_by_role("button", name="Set password").click()
    card.locator("#cl-pw").fill("Ravi-desk-pass1")
    card.get_by_role("button", name="Save password").click()
    expect(card.locator("[data-login-status]")).to_contain_text("Signs in with mobile 97031 55501", timeout=10000)
    assert psql("select encrypted_password = extensions.crypt('Ravi-desk-pass1', encrypted_password) from auth.users where email = '9703155501@mobile.shaanfitness.com'") == "t"
    page.close()
    browser.close()

real = [e for e in errors if "checkout.razorpay.com" not in e]
# Answers of 400 the test asks for on purpose, once each: the wrong password (signing in with the mobile number), the
# wrong WhatsApp code, and saving the details form empty.
for part in ["/auth/v1/token?grant_type=password", "/rest/v1/rpc/otp_verify", "/rest/v1/rpc/save_my_details"]:
    wrong = [e for e in real if e.startswith("400 POST") and part in e]
    assert len(wrong) <= 1, wrong
    real = [e for e in real if e not in wrong]
print(json.dumps({"errors": real}, indent=1))
print("booking e2e:", "FAILED" if real else "ok", f"({step} screenshots in {OUT})")
sys.exit(1 if real else 0)
