"""Click-through of referral partners (part 88) and the group calendar the coaching pop-up sells (part 89).
Youga, an influencer, has a client account and a link to the coaching pop-up (/book?ref=youga). Advanced Training runs in
groups of 12 weeks; the first starts on a Monday ahead. A visitor from the link chooses a small group, then one of the
group's times, gives a WhatsApp number before the plan, and books 12 weeks from the group's first day (4 weeks only at a
block, no day or week before the group begins): billed the day they pay, starting on the group's day, and Youga's
referral. A second visitor for whom none of the group times fits is pointed to Elite Coaching, and is Youga's too. Youga
signs in and sees the influencer dashboard (no one's mobile); the owner sees and adds partners in Online booking.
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


def ptab(page, name):
    """A tab of the partner app: "" (home), share, people or you."""
    path = "/partner" + (f"/{name}" if name else "")
    page.locator(f"nav a[href='{path}']:visible").first.click()
    page.wait_for_url("**" + path)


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
    # Advanced Training's first group: a Monday a week or more ahead (Mon 4 Jan 2027 on the live site), a week between
    # groups, and 1 day, 1 week and own lengths (as part 89 sets live).
    win = json.loads(psql("select app.booking_window(s.id, app.booking_program(app.booking_settings(s.id), 'advanced'), app.booking_settings(s.id)) from studios s where slug = 'shaan-fitness'"))
    lo, hi = dt.date.fromisoformat(win["min"]), dt.date.fromisoformat(win["max"])
    start = lo + dt.timedelta(days=7 + (7 - (lo + dt.timedelta(days=7)).weekday()) % 7)
    assert start <= hi and start.weekday() == 0, (lo, hi, start)
    group = {"first": str(start), "gap_weeks": 1}
    short = [{"code": "1d", "label": "1 day", "days": 1, "sessions": 1, "extension_days": 0, "sale": "on", "auto": True},
             {"code": "1w", "label": "1 week", "days": 7, "extension_days": 0, "sale": "on", "auto": True}]
    psql("update studios set settings = jsonb_set(settings, '{booking,programs}', (select jsonb_agg(case when p->>'code' = 'advanced' then p || "
         f"jsonb_build_object('group', '{json.dumps(group)}'::jsonb, 'flexible', true, 'pricing', '{{\"day\": 0.16, \"week\": 0.4}}'::jsonb, "
         f"'terms', '{json.dumps(short)}'::jsonb || (p->'terms')) else p end) from jsonb_array_elements(app.booking_settings(id)->'programs') p)) where slug = 'shaan-fitness'")
    times = psql("select string_agg(distinct to_char(start_time, 'HH24:MI'), ',') from online_slots where program = 'advanced' and active").split(",")
    times.sort()
    clock = lambda t: f"{(int(t[:2]) + 11) % 12 + 1}:{t[3:]} {'AM' if int(t[:2]) < 12 else 'PM'}"
    pick = times[0]
    long = f"{start:%A}, {start.day} {start:%B}"
    short = f"{start:%a}, {start.day} {start:%b}"
    end = start + dt.timedelta(days=83)
    # Youga: a client account with an app login, and an influencer partner with the code "youga".
    psql("insert into auth.users (id, email) values ('20000000-0000-4000-8000-000000000093', 'youga@example.com') on conflict do nothing")
    psql("insert into members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date, user_id) "
         "select id, 'enquiry', 'Youga', 'Kakinada', '9703155590', 'Other', current_date, '20000000-0000-4000-8000-000000000093' from studios where slug = 'shaan-fitness'")
    psql("insert into referral_partners (studio_id, member_id, code, kind, profile) select studio_id, id, 'youga', 'influencer', '{\"handle\": \"kakinadaautographs\"}' from members where phone = '9703155590'")
    # Part 92: a short code from the name, and the Instagram handle as the Source of Promotion.
    assert psql("select promo_code || '|' || source_label from referral_partners where code = 'youga'") == "YOUGAFIT|@kakinadaautographs"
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
    # Her WhatsApp number next (part 91): a lead for the front desk and Youga's referral at once, before the questions.
    expect(dialog.get_by_role("heading", name="Thanks, Lakshmi. Your WhatsApp number?")).to_be_visible()
    page.fill("#sf-camp-phone", "97031 55588")
    page.screenshot(path=str(OUT / "02-whatsapp-number.png"))
    dialog.get_by_role("button", name="Next").click()
    expect(dialog.get_by_role("heading", name="Lakshmi, what do you want from the next 12 weeks?")).to_be_visible()
    assert psql(f"select kind || '|' || (referred_by_member_id = '{YOUGA}')::text from members where phone = '9703155588'") == "enquiry|true", "a lead and Youga's referral from the start"
    tap(page, "Lose fat")
    tap(page, "Trained before")
    tap(page, "Nothing")
    dialog.get_by_role("button", name="Next").click()
    tap(page, "Staying consistent")
    dialog.get_by_role("button", name="Next").click()
    tap(page, "In a small group")                                           # how they train: their answer, not the link's
    # In a small group, the time question offers the group's own times, and "None of these times".
    expect(page.locator("[data-group-times] label.sf-opt")).to_have_count(len(times) + 1)
    for t in times:
        expect(page.locator("[data-group-times]")).to_contain_text(clock(t))
    expect(page.locator("[data-group-times]")).to_contain_text("None of these times")
    expect(page.locator(".sf-q-sub")).to_have_text("The group times, Monday to Saturday.")
    page.screenshot(path=str(OUT / "01b-group-times.png"))
    tap(page, clock(pick))

    expect(page.locator(".sf-rec-name")).to_have_text("Advanced Training")
    assert psql(f"select referred_by_member_id = '{YOUGA}' and referral_partner_id is not null from members where phone = '9703155588'") == "t", "Lakshmi is Youga's referral"
    assert psql("select referral_via || '|' || source_promotion from members where phone = '9703155588'") == "link|@kakinadaautographs", "through the link; Source of Promotion: his handle"
    assert psql("select referral_from from referral_overview where phone = '9703155588'") == "Youga Kakinada", "listed in Client Referrals under Youga"
    seats = psql("select max(capacity) from online_slots where program = 'advanced' and active")
    expect(page.locator(".sf-camp-together")).to_have_text(
        f"A new group starts together on {short}, so you begin on day one with everyone else. Each time has only {seats} seats, so pre-book yours now.")
    expect(page.locator(".sf-planlead-done")).to_have_text("Your plan is on its way to your WhatsApp.")
    expect(page.locator(".sf-rec-alt")).to_have_count(0)
    page.screenshot(path=str(OUT / "03-plan.png"))
    dialog.get_by_role("button", name=f"Book my seat for {short}").click()

    # Start times: 12 weeks chosen, from the group's first day only; the group time they chose is chosen.
    expect(page.locator(".sf-show-name")).to_have_text("Advanced Training")
    expect(page.locator(".sf-show-dates")).to_have_count(0)
    expect(page.locator(".sf-seg", has_text="12 weeks").locator("input")).to_be_checked()
    expect(page.locator(".sf-seg", has_text="1 day")).to_have_count(0)        # a day or a week only once the group has begun
    expect(page.locator(".sf-seg", has_text="1 week")).to_have_count(0)
    expect(page.locator(".sf-ticket.is-chosen")).to_contain_text(clock(pick))
    # 4 weeks: only at a 4-week block of the group.
    page.locator(".sf-seg", has_text="4 weeks").click()
    wmax = dt.date.fromisoformat(json.loads(psql("select app.booking_window(s.id, app.booking_program(app.booking_settings(s.id), 'advanced'), app.booking_settings(s.id)) from studios s where slug = 'shaan-fitness'"))["max"])
    blocks = [start + dt.timedelta(days=28 * j) for j in range(3) if start + dt.timedelta(days=28 * j) <= wmax]
    expect(page.locator(".sf-show-dates label.sf-day")).to_have_count(len(blocks))
    expect(page.locator(".sf-day.is-other")).to_have_count(0)
    page.screenshot(path=str(OUT / "04a-four-weeks.png"))
    page.locator(".sf-seg", has_text="12 weeks").click()
    fixed = page.locator(".sf-show-fixed")
    expect(fixed).to_contain_text(f"Starts {long}")
    expect(fixed).to_contain_text(f"12 weeks: {start.day} {start:%b} to {end.day} {end:%b} {end.year}")
    expect(fixed).to_contain_text(f"You pay today. Your first class is on {short}.")
    if not page.locator(".sf-ticket.is-chosen").count():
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

    # A second visitor from the link: a small group, but none of the group times fits, so Elite Coaching. Still Youga's ---
    page = new_page(browser, PHONE)
    page.goto(BASE + LINK)
    page.fill("#sf-q-name", "Ravi")
    page.locator("dialog.sf-bk").get_by_role("button", name="Next").click()
    page.fill("#sf-camp-phone", "97031 55587")
    page.locator("dialog.sf-bk").get_by_role("button", name="Next").click()
    tap(page, "Lose fat")
    tap(page, "Trained before")
    tap(page, "Nothing")
    page.locator("dialog.sf-bk").get_by_role("button", name="Next").click()
    tap(page, "Staying consistent")
    page.locator("dialog.sf-bk").get_by_role("button", name="Next").click()
    tap(page, "In a small group")
    tap(page, "None of these times")
    expect(page.locator(".sf-rec-name")).to_have_text("Elite Coaching")
    expect(page.locator(".sf-reasons")).to_contain_text("None of the group times fits you, so a coach trains beside you at a time that suits you.")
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
    page.wait_for_url("**/partner")
    expect(page.get_by_text("Hi Youga")).to_be_visible()
    expect(page.locator("[data-partner-link]")).to_contain_text("/book?ref=youga&utm_source=youga&utm_medium=referral")
    expect(page.locator("[data-stat=opened] strong")).to_have_text("2")
    expect(page.locator("[data-stat=came] strong")).to_have_text("2")
    expect(page.locator("[data-stat=pending] strong")).to_have_text("1")
    expect(page.locator("[data-stat=paid] strong")).to_have_text("1")
    ptab(page, "share")
    now = page.locator("[data-partner-now]")
    expect(now.locator("[data-partner-now-text]")).to_contain_text(f"starts {start:%A}")
    expect(now.locator("[data-partner-now-text]")).to_contain_text(f"{start.day} {start:%B}")
    expect(now.locator("[data-partner-caption]")).to_have_count(3)
    expect(now.locator("[data-partner-caption]").first).to_contain_text("/book?ref=youga&utm_source=youga&utm_medium=referral")
    expect(page.locator("[data-partner-refer]")).to_have_count(0)        # creators share; they don't refer by number
    ptab(page, "people")
    lakshmi = page.locator("[data-referral]", has_text="Lakshmi")      # first name and initial; she gave only her first name
    expect(lakshmi).to_contain_text("Paid")
    expect(lakshmi).to_contain_text(f"from {start.day} {start:%b} {start.year}")
    expect(page.locator("[data-referral]", has_text="Ravi")).to_contain_text("Pending")
    text = page.locator("[data-partner-dashboard]").inner_text()
    assert not re.search(r"97031|9703155|@example", text), "no one's mobile or email on Youga's dashboard"
    page.screenshot(path=str(OUT / "05-influencer-dashboard.png"), full_page=True)
    page.context.close()

    # The owner: the Partners menu ------------------------------------------------------------------------------------
    page = new_page(browser, DESKTOP)
    page.route("**/rpc/booking_track", lambda r: r.fulfill(status=200, body="null", content_type="application/json"))
    login(page, "shaanfitnessgym@gmail.com", "/dashboard")
    # Online booking points to the Partners menu; the menu has a page for each type.
    page.goto(BASE + "/settings/online-booking")
    expect(page.locator("[data-partner-links]")).to_have_count(0)
    page.locator("[data-partners-moved]").get_by_role("link", name="Open Partners").click()
    page.wait_for_url("**/partners")
    page.locator("[data-top-group=Partners]").click()
    drop = page.locator("[data-top-drop=Partners]")
    assert drop.get_by_role("menuitem").all_inner_texts() == ["All Partners", "Influencers", "Doctors & Therapists", "Coaches & Companies", "Partner Referrals"], drop.get_by_role("menuitem").all_inner_texts()
    page.screenshot(path=str(OUT / "06a-partners-menu.png"))
    page.locator("[data-top-group=Partners]").click()
    expect(page.locator("[data-partners-tab=all]")).to_have_attribute("aria-selected", "true")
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
    page.fill("#pt-specialty", "Orthopaedics")
    page.fill("#pt-practice", "Varma Clinic")
    card.get_by_role("button", name="Add partner").click()
    rrow = card.locator("[data-partner=ramesh]")
    expect(rrow).to_contain_text("Doctor")
    expect(rrow).to_contain_text("Orthopaedics · Varma Clinic")
    expect(rrow).to_contain_text("No app login yet")
    # Next, their app login: the card opens by itself; a password link for WhatsApp.
    login_card = card.locator("[data-partner-login=ramesh]")
    expect(login_card.locator("[data-login-status]")).to_contain_text("No app login yet")
    login_card.get_by_role("button", name="Password link").click()
    expect(login_card.locator("[data-login-link]")).to_contain_text("/set-password/")
    card.scroll_into_view_if_needed()
    page.screenshot(path=str(OUT / "06-owner-partners.png"))
    assert psql("select kind || '|' || full_name from members where phone = '9703155586'") == "enquiry|Ramesh Varma", "the partner's client account"
    assert psql("select kind || '|' || (profile->>'specialty') from referral_partners where code = 'ramesh'") == "doctor|Orthopaedics"
    # Each type on its own tab: Youga under Influencers, Dr. Ramesh under Doctors & therapists.
    page.locator("[data-partners-tab=influencers]").click()
    page.wait_for_url("**/partners/influencers")
    expect(card.locator("[data-partner=youga]")).to_be_visible()
    expect(card.locator("[data-partner=ramesh]")).to_have_count(0)
    expect(page.locator("#pt-kind option")).to_have_text(["Influencer or creator"])
    page.locator("[data-partners-tab=clinical]").click()
    page.wait_for_url("**/partners/clinical")
    expect(card.locator("[data-partner=ramesh]")).to_be_visible()
    expect(card.locator("[data-partner=youga]")).to_have_count(0)
    page.locator("[data-partners-tab=others]").click()
    expect(card).to_contain_text("No partners yet.")
    page.screenshot(path=str(OUT / "06b-partners-clinical.png"))
    page.context.close()

    # Dr. Ramesh's dashboard: refer a patient, one question at a time ---------------------------------------------------
    psql("insert into auth.users (id, email) values ('20000000-0000-4000-8000-000000000094', 'ramesh@example.com') on conflict do nothing")
    psql("update members set user_id = '20000000-0000-4000-8000-000000000094' where phone = '9703155586'")
    RAMESH = psql("select id from members where phone = '9703155586'")
    page = new_page(browser, PHONE)
    page.route("**/rpc/booking_track", lambda r: r.fulfill(status=200, body="null", content_type="application/json"))
    login(page, "ramesh@example.com", "/app")
    page.locator("[data-partner-card]", has_text="Doctor dashboard").click()
    page.wait_for_url("**/partner")
    expect(page.locator("[data-partner-style=clinical]")).to_be_visible()
    expect(page.get_by_text("Hi Ramesh")).to_be_visible()
    ptab(page, "you")
    expect(page.locator("[data-profile-field=specialty]")).to_contain_text("Orthopaedics")
    ptab(page, "people")
    expect(page.locator("[data-partner-list]")).to_have_count(0)
    def refer(name, phone, note, share):
        ptab(page, "share")
        page.locator("[data-partner-refer]").click()
        sheet = page.locator("dialog[open]")
        expect(sheet.locator("[data-refer-step=name]")).to_contain_text("Question 1 of 4")
        sheet.get_by_role("button", name="Next").click()
        expect(sheet).to_contain_text("Enter their name.")
        sheet.locator("#pr-name").fill(name)
        sheet.get_by_role("button", name="Next").click()
        sheet.locator("#pr-phone").fill("123")
        sheet.get_by_role("button", name="Next").click()
        expect(sheet).to_contain_text("Enter a 10-digit mobile number.")
        sheet.locator("#pr-phone").fill(phone)
        sheet.get_by_role("button", name="Next").click()
        expect(sheet.locator("[data-refer-step=note]")).to_contain_text("What should the coach know?")
        if note:
            sheet.locator("#pr-note").fill(note)
            sheet.get_by_role("button", name="Next").click()
        else:
            sheet.get_by_role("button", name="Skip").click()
        expect(sheet.locator("[data-refer-step=share]")).to_contain_text("Can we show you how regularly they train?")
        if name.startswith("Sita"):
            page.screenshot(path=str(OUT / "07-doctor-refer.png"))
        sheet.locator(f"[data-share={'yes' if share else 'no'}]").click()
        expect(page.locator("dialog[open]")).to_have_count(0)
        expect(page.get_by_text(f"Thank you! The front desk will call {name.split()[0]}.")).to_be_visible()
        ptab(page, "people")
    refer("Sita Lakshmi", "97031 55580", "Post knee arthroscopy, cleared for exercise. No deep squats.", True)
    sita = page.locator("[data-referral]", has_text="Sita L.")
    expect(sita).to_contain_text("You referred them")
    expect(sita.locator("[data-referral-note]")).to_have_text("You told the coach: Post knee arthroscopy, cleared for exercise. No deep squats.")
    expect(sita.locator("[data-referral-training]")).to_have_text("No training in the last 30 days")
    refer("Ravi Teja", "9703155581", "", False)
    expect(page.locator("[data-referral]", has_text="Ravi T.").locator("[data-referral-training]")).to_have_text("They chose to keep their training private")
    assert psql(f"select string_agg(kind || '|' || (referred_by_member_id = '{RAMESH}')::text || '|' || (referral_partner_id is not null)::text, ',' order by phone) "
                "from members where phone in ('9703155580', '9703155581')") == "enquiry|true|true,enquiry|true|true", "both patients: enquiries and the doctor's referrals"
    assert psql("select count(*) from follow_ups f join members m on m.id = f.member_id where m.phone = '9703155580' and f.type = 'Referral' "
                "and f.notes like '%What the coach should know: Post knee arthroscopy%'") == "1", "the desk's follow-up carries what the coach should know"
    # Sita trains twice; the doctor sees it because she agreed. Ravi trains too; nothing shows.
    psql("insert into attendance (studio_id, member_id, date, source, status) select studio_id, id, current_date - d, 'manual', 'present' "
         "from members, generate_series(1, 2) d where phone in ('9703155580', '9703155581')")
    page.reload()
    expect(page.locator("[data-referral]", has_text="Sita L.").locator("[data-referral-training]")).to_contain_text("Trained 2 times in the last 30 days")
    expect(page.locator("[data-referral]", has_text="Ravi T.").locator("[data-referral-training]")).to_have_text("They chose to keep their training private")
    ptab(page, "")
    expect(page.locator("[data-stat=came] strong")).to_have_text("2")
    expect(page.locator("[data-stat=pending] strong")).to_have_text("2")
    ptab(page, "you")
    # Their profile, one question at a time.
    page.locator("[data-profile-edit]").click()
    sheet = page.locator("dialog[open]")
    expect(sheet.locator("#pf-specialty")).to_have_value("Orthopaedics")
    sheet.get_by_role("button", name="Next").click()
    expect(sheet.locator("#pf-practice")).to_have_value("Varma Clinic")
    sheet.get_by_role("button", name="Next").click()
    sheet.locator("#pf-registration").fill("APMC 45210")
    sheet.get_by_role("button", name="Next").click()
    sheet.locator("#pf-city").fill("Kakinada")
    sheet.get_by_role("button", name="Next").click()
    sheet.get_by_role("button", name="Save profile").click()
    expect(page.get_by_text("Profile saved")).to_be_visible()
    expect(page.locator("[data-profile-field=registration]")).to_contain_text("APMC 45210")
    expect(page.locator("[data-profile-field=city]")).to_contain_text("Kakinada")
    assert psql("select profile->>'practice' || '|' || (profile->>'city') from referral_partners where code = 'ramesh'") == "Varma Clinic|Kakinada"
    # The clinic poster: a print-size PNG.
    ptab(page, "share")
    with page.expect_download() as dl:
        page.locator("[data-partner-poster]").get_by_role("button", name="Download poster").click()
    poster = OUT / "08-clinic-poster.png"
    dl.value.save_as(str(poster))
    head = poster.read_bytes()[:24]
    assert head[:8] == b"\x89PNG\r\n\x1a\n" and int.from_bytes(head[16:20], "big") == 1240 and int.from_bytes(head[20:24], "big") == 1754, "an A4-shaped PNG poster"
    text = page.locator("[data-partner-dashboard]").inner_text()
    assert not re.search(r"97031|9703155|@example", text), "no one's mobile or email on the doctor's dashboard"
    page.screenshot(path=str(OUT / "09-doctor-dashboard.png"), full_page=True)
    page.context.close()

    # A link straight to a coaching program's 12 weeks (Youga's first link): name and number first, then the times ----
    page = new_page(browser, PHONE)
    page.goto(BASE + "/book?program=advanced&length=12w&utm_source=youga&utm_medium=referral&utm_campaign=advanced-12w-jan-2027")
    dialog = page.locator("dialog.sf-bk")
    expect(dialog.get_by_role("heading", name="First, what’s your name?")).to_be_visible()
    page.fill("#sf-q-name", "Old Link Visitor")
    dialog.get_by_role("button", name="Next").click()
    page.fill("#sf-camp-phone", "97031 55585")
    dialog.get_by_role("button", name="Next").click()
    expect(page.locator(".sf-show-name")).to_have_text("Advanced Training")
    expect(page.locator(".sf-show-fixed")).to_contain_text(long)                    # only the group's first day
    page.screenshot(path=str(OUT / "10-old-link-times.png"))
    assert psql("select kind || '|' || first_name || ' ' || last_name from members where phone = '9703155585'") == "enquiry|Old Link Visitor", "a lead before the times"
    page.context.close()

    # The website live before part 91's SQL: the number step doesn't stop anyone; the number is kept with their plan.
    psql("alter function public.booking_start_lead(jsonb) rename to booking_start_lead_off")
    try:
        page = new_page(browser, PHONE)
        page.goto(BASE + LINK)
        dialog = page.locator("dialog.sf-bk")
        page.fill("#sf-q-name", "Early Visitor")
        dialog.get_by_role("button", name="Next").click()
        page.fill("#sf-camp-phone", "97031 55584")
        dialog.get_by_role("button", name="Next").click()
        expect(dialog.get_by_role("heading", name="Early, what do you want from the next 12 weeks?")).to_be_visible()
        expect(page.locator("#sf-camp-err")).to_have_count(0)
    finally:
        psql("alter function public.booking_start_lead_off(jsonb) rename to booking_start_lead")
    errors[:] = [e for e in errors if "booking_start_lead" not in e]          # the missing function's 404, on purpose

    # Part 92: someone who heard of Youga but didn't come through his link types his code on the website --------------
    page = new_page(browser, PHONE)
    page.goto(BASE + "/book")
    dialog = page.locator("dialog.sf-bk")
    page.fill("#sf-q-name", "Code Typer")
    dialog.get_by_role("button", name="Next").click()
    page.fill("#sf-camp-phone", "97031 55583")
    dialog.locator("[data-code-ask]").click()
    page.fill("#sf-camp-code", "nope99")
    dialog.get_by_role("button", name="Next").click()
    expect(page.locator("#sf-camp-code-err")).to_have_text("We couldn’t find that code. Check it, or leave it empty.")
    page.fill("#sf-camp-code", "yougafit")
    page.screenshot(path=str(OUT / "11-code-on-website.png"))
    dialog.get_by_role("button", name="Next").click()
    expect(dialog.get_by_role("heading", name="Code, what do you want from the next 12 weeks?")).to_be_visible()
    assert psql(f"select (referral_partner_id is not null)::text || '|' || referral_via || '|' || source_promotion from members where phone = '9703155583'") == "true|code|@kakinadaautographs", "his code typed: his referral"
    page.context.close()

    # A walk-in at the studio: the desk types his code on the new enquiry -----------------------------------------------
    page = new_page(browser, DESKTOP)
    page.route("**/rpc/booking_track", lambda r: r.fulfill(status=200, body="null", content_type="application/json"))
    login(page, "shaanfitnessgym@gmail.com", "/dashboard")
    page.goto(BASE + "/enquiries/new")
    page.fill("#first", "Walk In")
    page.fill("#last", "Visitor")
    page.fill("#mobile", "9703155582")
    page.locator("label", has_text="Female").first.click()
    page.fill("#refcode", "yougafit")
    page.locator("[data-apply-code]").click()
    expect(page.locator("#sp")).to_have_value("@kakinadaautographs")
    expect(page.get_by_text("Youga Kakinada’s code: Source of Promotion is @kakinadaautographs")).to_be_visible()
    page.screenshot(path=str(OUT / "12-desk-code.png"))
    page.get_by_role("button", name="Save", exact=True).click()
    page.wait_for_timeout(1500)
    for _ in range(20):
        if psql("select count(*) from members where phone = '9703155582'") == "1":
            break
        page.wait_for_timeout(250)
    assert psql("select referral_via || '|' || source_promotion || '|' || (referred_by_member_id = (select id from members where phone = '9703155590'))::text from members where phone = '9703155582'") == "studio|@kakinadaautographs|true", "a walk-in with his code: his referral"
    # The owner's card shows his code and label.
    page.goto(BASE + "/partners/influencers")
    yrow = page.locator("[data-partner-links] [data-partner=youga]")
    expect(yrow.locator("[data-partner-code]")).to_have_text("Code YOUGAFIT")
    expect(yrow.locator("[data-partner-source]")).to_have_text("Source of Promotion: @kakinadaautographs")
    # Partner referrals: everyone partners brought, and how each came.
    page.goto(BASE + "/partners/referrals")
    refs = page.locator("[data-partner-referrals]")
    expect(refs.locator("tr", has_text="Code Typer").locator("[data-referral-via]")).to_have_text("Their code")
    expect(refs.locator("tr", has_text="Walk In").locator("[data-referral-via]")).to_have_text("At the studio")
    expect(refs.locator("tr", has_text="Code Typer")).to_contain_text("Youga Kakinada")
    expect(refs.locator("tr", has_text="Code Typer")).to_contain_text("@kakinadaautographs")
    page.get_by_label("How they came").select_option("studio")
    expect(refs.locator("tr", has_text="Code Typer")).to_have_count(0)
    expect(refs.locator("tr", has_text="Walk In")).to_have_count(1)
    page.screenshot(path=str(OUT / "12b-partner-referrals.png"), full_page=True)
    page.context.close()

    # Youga's dashboard: his code, and how each person came --------------------------------------------------------------
    page = new_page(browser, PHONE)
    page.route("**/rpc/booking_track", lambda r: r.fulfill(status=200, body="null", content_type="application/json"))
    login(page, "youga@example.com", "/app")
    page.goto(BASE + "/app/partner")
    expect(page.locator("[data-partner-promo-code]")).to_have_text("YOUGAFIT")
    expect(page.locator("[data-partner-source]").first).to_contain_text("@kakinadaautographs")
    ptab(page, "people")
    expect(page.locator("[data-referral]", has_text="Code T.").locator("[data-referral-via]")).to_contain_text("Your code")
    expect(page.locator("[data-referral]", has_text="Walk In V.").locator("[data-referral-via]")).to_contain_text("At the studio")
    expect(page.locator("[data-referral]", has_text="Lakshmi").locator("[data-referral-via]")).to_contain_text("Your link")
    ptab(page, "share")
    expect(page.locator("[data-partner-caption]").first).to_contain_text("Or give my code YOUGAFIT at the studio.")
    text = page.locator("[data-partner-dashboard]").inner_text()
    assert not re.search(r"97031|9703155|@example", text), "no one's mobile or email on Youga's dashboard"
    page.screenshot(path=str(OUT / "13-youga-code-dashboard.png"), full_page=True)
    assert not errors, errors
    browser.close()
print(json.dumps({"start": str(start), "errors": errors}, indent=1))
print(f"referral e2e: ok (screenshots in {OUT})")
