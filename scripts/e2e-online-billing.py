"""Click-through of part 90 on the local test stack: online training in billing, and the app for online clients.
 - The desk bills an online plan from the client's profile (Add Subscription): a coach, no batch; online training starts.
 - Online Training shows each client's bill; online training from before part 90 gets its bill with one tap.
 - The client's app is the online app: their coaching on Home, the weekly check-in in the middle of the tab bar,
   nothing about coming to the studio, and "Train at the studio" to ask for a studio plan.
 - Billed a studio plan, the app is the studio app again.
Usage: python3 scripts/e2e-online-billing.py <base-url> <out-dir>"""
import re
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "/tmp/shots-online-billing")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []
step = 0
STUDIO = "00000000-0000-4000-8000-000000000001"
COACH = "00000000-0000-4000-8000-0000000000a2"
GROUP_PLAN = "00000000-0000-4000-8000-0000000000b1"
RIYA_USER = "20000000-0000-4000-8000-000000000095"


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


# A fresh stack loads the studio after the migrations: part 84 adds its starter packages (part 90 makes them plans).
for f in ("20261224000103_online_training.sql", "20261227000109_online_billing.sql"):
    subprocess.run(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-q", "-f", f"supabase/migrations/{f}"], check=True, capture_output=True)
sql(f"update studios set settings = jsonb_set(settings, '{{app,is_online_training}}', 'true'::jsonb) where id = '{STUDIO}'")
sql(f"update online_packages set prices = '{{\"INR\": 4999}}' where studio_id = '{STUDIO}' and weeks = 4")
PLAN4 = sql(f"select p.id from plans p join online_packages k on k.id = p.online_package_id where k.studio_id = '{STUDIO}' and k.weeks = 4")
assert sql(f"select price::int from plans where id = '{PLAN4}'") == "4999", "the package's price is on its plan"
sql(f"insert into auth.users (id, email) values ('{RIYA_USER}', 'riya@example.com') on conflict do nothing")
sql("insert into members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date, user_id, terms_agreed_at) "
    f"values ('{STUDIO}', 'enquiry', 'Riya', 'Online', '9703100095', 'Other', current_date, '{RIYA_USER}', now())")
RIYA = sql("select id from members where phone = '9703100095'")
# Online training from before part 90: running, paid by UPI, no bill.
sql(f"insert into members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date) values ('{STUDIO}', 'member', 'Kiran', 'Earlier', '9703100094', 'Other', current_date)")
KIRAN = sql("select id from members where phone = '9703100094'")
sql("insert into online_clients (studio_id, member_id, package_id, package_name, weeks, status, start_date, end_date, amount, currency, method, coach_id, paid_at) "
    f"select '{STUDIO}', '{KIRAN}', id, name, 4, 'active', current_date - 3, current_date + 24, 4999, 'INR', 'upi', '{COACH}', now() - interval '3 days' "
    f"from online_packages where studio_id = '{STUDIO}' and weeks = 4")


def run(p):
    browser = p.chromium.launch()
    desk = browser.new_context(viewport={"width": 1280, "height": 900})
    dp = desk.new_page()
    watch(dp)
    login(dp, "shaanfitnessgym@gmail.com", "/dashboard")

    # 1. Billing: Add Subscription lists the online plan; choosing it asks for the coach, not a batch.
    dp.goto(BASE + f"/clients/{RIYA}?action=add")
    dlg = dp.locator("dialog[open]")
    expect(dlg).to_contain_text("Add Subscription", timeout=20000)
    expect(dlg.locator("#plan-1 option", has_text="Online Coaching · 4 weeks")).to_have_count(1)
    expect(dlg.locator("#batches")).to_be_visible()
    dlg.locator("#plan-1").select_option(PLAN4)
    expect(dlg.locator("[data-online-plan-note]")).to_be_visible()
    expect(dlg.locator("#online-coach")).to_be_visible()
    expect(dlg.locator("#batches")).to_have_count(0)
    expect(dlg.locator("#price-1")).to_have_value("4999")
    dlg.locator("#online-coach").select_option(COACH)
    shot(dp, "add-online-plan")
    dlg.get_by_role("button", name="Add Subscription").click()
    dp.wait_for_url(f"**/clients/{RIYA}/payments/**", timeout=20000)
    expect(dp.get_by_text("online training started in their app")).to_be_visible()
    shot(dp, "bill")
    got = sql(f"select status || '|' || method || '|' || (coach_id = '{COACH}') || '|' || (subscription_id is not null) || '|' || (end_date - start_date) from online_clients where member_id = '{RIYA}'")
    assert got == "active|bill|true|true|27", got
    assert sql(f"select kind from members where id = '{RIYA}'") == "member"

    # 2. Online Training: the bill on each client; Kiran's from before gets one.
    dp.goto(BASE + "/online")
    riya = dp.locator("tr", has_text="Riya Online")
    expect(riya.locator("[data-online-bill]")).to_be_visible(timeout=20000)
    expect(riya).to_contain_text("Billed at the desk")
    kiran = dp.locator("tr", has_text="Kiran Earlier")
    expect(kiran.locator("[data-online-nobill]")).to_be_visible()
    shot(dp, "online-clients")
    kiran.get_by_role("button", name="Actions").click()
    dp.get_by_role("menuitem", name="Make the bill").click()
    expect(kiran.locator("[data-online-bill]")).to_be_visible(timeout=10000)
    expect(kiran.locator("[data-online-nobill]")).to_have_count(0)
    paid = sql(f"select s.selling_price::int || '|' || y.mode || '|' || (s.invoice_date = current_date - 3) from online_clients c join subscriptions s on s.id = c.subscription_id "
               f"join payments y on y.subscription_id = s.id where c.member_id = '{KIRAN}'")
    assert paid == "4999|UPI|true", paid
    riya.get_by_role("button", name="Actions").click()
    expect(dp.get_by_role("menuitem", name="Renew (makes a bill)")).to_be_visible()
    dp.keyboard.press("Escape")
    shot(dp, "online-clients-billed")

    # 3. Riya's app: the online app.
    mem = browser.new_context(viewport={"width": 390, "height": 844})
    mp = mem.new_page()
    watch(mp)
    login(mp, "riya@example.com", "/app")
    expect(mp.locator("[data-online-hi]")).to_have_text("Hi Riya", timeout=20000)
    home = mp.locator("[data-online-home]")
    expect(home).to_contain_text("Online Coaching · 4 weeks")
    expect(home).to_contain_text("Week 1 of 4")
    expect(home.locator("[data-online-checkin-open]")).to_be_visible()
    expect(mp.get_by_role("button", name="Scan the door QR to check in")).to_have_count(0)
    expect(mp.locator("[data-studio-card]")).to_be_visible()
    shot(mp, "app-online-home")
    mp.locator("[data-tab-checkin]:visible").click()
    mp.wait_for_url("**/app/online**")
    sheet = mp.locator("dialog[open]")
    expect(sheet.locator("[data-online-step='weight']")).to_be_visible(timeout=20000)
    shot(mp, "app-checkin-from-tab")
    mp.keyboard.press("Escape")
    expect(mp.locator("dialog[open]")).to_have_count(0)
    assert "checkin" not in mp.url, mp.url

    # Profile: online training first, nothing about coming to the studio, and the way to the studio.
    mp.goto(BASE + "/app/profile")
    nav = mp.get_by_role("navigation", name="More")
    expect(nav.get_by_role("link", name="Online training")).to_be_visible(timeout=20000)
    expect(nav.get_by_role("link", name="Train at the studio")).to_be_visible()
    expect(nav.locator("a[href='/app/book']")).to_have_count(0)
    shot(mp, "app-online-profile")
    nav.get_by_role("link", name="Train at the studio").click()
    choice = mp.locator("dialog[open] [data-studio-choice]")
    expect(choice).to_be_visible(timeout=20000)
    expect(choice.locator("[data-coaching-plan]").first).to_be_visible()
    expect(choice.locator("[data-book]")).to_have_count(0)        # signed in, the website's booking isn't open to them: the desk calls
    shot(mp, "app-studio-choice")
    choice.locator("[data-studio-ask]").click()
    expect(choice).to_contain_text("Thanks! The front desk has your request", timeout=10000)
    shot(mp, "app-studio-asked")

    # 4. The desk bills a studio plan: her app is the studio app again.
    dp.goto(BASE + f"/clients/{RIYA}?action=add")
    dlg = dp.locator("dialog[open]")
    expect(dlg).to_contain_text("Add Subscription", timeout=20000)
    dlg.locator("#plan-1").select_option(GROUP_PLAN)
    expect(dlg.locator("#online-coach")).to_have_count(0)
    expect(dlg.locator("#batches")).to_be_visible()
    dlg.get_by_role("button", name="Add Subscription").click()
    dp.wait_for_url(f"**/clients/{RIYA}/payments/**", timeout=20000)
    assert sql(f"select app.training_mode('{RIYA}')") == "studio"
    mp.goto(BASE + "/app")
    expect(mp.get_by_role("navigation", name="App").last).to_be_visible(timeout=20000)
    mp.wait_for_timeout(1500)
    expect(mp.locator("[data-online-home]")).to_have_count(0)
    expect(mp.locator("[data-tab-checkin]")).to_have_count(0)
    expect(mp.locator("[data-studio-card]")).to_have_count(0)
    shot(mp, "app-studio-home")
    mem.close()
    desk.close()
    browser.close()


with sync_playwright() as p:
    run(p)
assert not errors, errors
print("online billing e2e: ok")
