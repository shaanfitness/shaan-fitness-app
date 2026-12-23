"""Click-through of YDL Fitness Center and App Settings (part 5), and what members see from them,
against the local test stack (fresh stack).
Usage: python3 scripts/e2e-center.py <base-url> <out-dir>"""
import base64
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-center")
OUT.mkdir(parents=True, exist_ok=True)
API = "http://127.0.0.1:54321"
IMG = OUT / "banner.png"
IMG.write_bytes(base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAFklEQVR42mP8z8Dwn4GBgYGJAQoAADwAA/2l3Q8AAAAASUVORK5CYII="))
errors: list[str] = []
step = 0


def sql(q: str) -> str:
    return subprocess.check_output(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-Atc", q]).decode().strip()


def shot(page, name, full=True):
    global step
    step += 1
    page.screenshot(path=str(OUT / f"{step:02d}-{name}.png"), full_page=full)


def toast(page, text):
    expect(page.get_by_text(text, exact=False).first).to_be_visible(timeout=8000)


def watch(page):
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("console", lambda m: m.type == "error" and "ERR_TUNNEL" not in m.text and "Failed to load resource" not in m.text and errors.append(f"console: {m.text}"))
    page.on("response", lambda r: r.status >= 400 and "/auth/v1/token" not in r.url and errors.append(f"{r.status} {r.request.method} {r.url[:140]}"))


def sign_in(page, email, password="local-test"):
    page.goto(BASE + "/login")
    page.fill("#email", email)
    page.fill("#password", password)
    page.get_by_role("button", name="Sign in").click()


def row_action(page, row_text, action):
    page.get_by_role("row").filter(has_text=row_text).first.get_by_role("button", name="Actions").click()
    page.get_by_role("menuitem", name=action).click()


with sync_playwright() as p:
    browser = p.chromium.launch()
    ctx = browser.new_context(viewport={"width": 1440, "height": 900})
    page = ctx.new_page()
    watch(page)
    sign_in(page, "shaanfitnessgym@gmail.com")
    page.wait_for_url("**/dashboard")

    # My Fitness Centers and the four-step profile ----------------------------------------------------------
    page.goto(BASE + "/centers")
    expect(page.get_by_role("heading", name="My Fitness Centers Listing")).to_be_visible()
    shot(page, "centers")
    page.get_by_role("main").get_by_role("link", name="Edit").first.click()
    expect(page.get_by_role("button", name="Step 1 Basic Information")).to_be_visible()
    page.fill("#c-cap", "20")
    page.get_by_role("button", name="Save & Next").click()
    toast(page, "Fitness center saved")
    expect(page.locator("#a-street1")).to_have_value("Dr No. 3-17-32/9/FF, PNR Enclave, 5th Floor")
    shot(page, "center-address")
    page.get_by_role("button", name="Save & Next").click()
    expect(page.locator("#s-from-0")).to_have_value("05:00")
    page.get_by_role("button", name="Save & Next").click()
    expect(page.get_by_text("Only you (the owner) can see this step")).to_be_visible(timeout=8000)
    page.fill("#b-co", "Shaan Fitness Gym")
    page.fill("#b-support-email", "shaanfitnessgym@gmail.com")
    page.get_by_role("button", name="Save", exact=True).click()
    toast(page, "Fitness center saved")
    shot(page, "center-billing")

    # Fitness Center Settings, Invoice Settings, Currency ------------------------------------------------------
    page.goto(BASE + "/centers/settings")
    expect(page.get_by_role("heading", name="Fitness Center Settings")).to_be_visible()
    page.get_by_role("radiogroup", name="Freeze Memberships").get_by_label("No").check()
    page.get_by_role("button", name="Save").first.click()
    toast(page, "Fitness Center Settings saved")
    shot(page, "center-settings")
    page.get_by_role("radiogroup", name="Freeze Memberships").get_by_label("Yes").check()
    page.get_by_role("button", name="Save").first.click()
    page.goto(BASE + "/centers/invoice-settings")
    expect(page.get_by_text("SFG/00001/25-26")).to_be_visible()
    page.fill("#inv-suffix", "/26-27")
    expect(page.get_by_text("SFG/00001/26-27")).to_be_visible()
    page.get_by_role("button", name="Save", exact=True).click()
    toast(page, "Invoice settings saved")
    shot(page, "invoice-settings")
    page.goto(BASE + "/centers/currency")
    page.get_by_role("button", name="Apply Currency").click()
    toast(page, "Currency applied")

    # Holidays, notices, rules, equipment -------------------------------------------------------------------------
    page.goto(BASE + "/centers/holidays")
    page.get_by_role("button", name="Add Holiday").click()
    dlg = page.get_by_role("dialog")
    dlg.locator("#cf-holidays-event_date").fill("2027-01-14")
    dlg.locator("#cf-holidays-title").fill("Sankranti")
    dlg.get_by_role("group", name="Declared Holiday *").get_by_label("Yes").check()
    dlg.get_by_role("group", name="Send Wish *").get_by_label("Yes").check()
    dlg.locator("#cf-holidays-wish_text").fill("Happy Sankranti from Shaan Fitness!")
    dlg.get_by_role("button", name="Add Holiday").click()
    toast(page, "Holiday added")
    page.get_by_role("checkbox", name="Select row").first.check()
    page.get_by_role("button", name="Send Notification").click()
    toast(page, "in the app")
    shot(page, "holidays")
    page.goto(BASE + "/centers/notices")
    expect(page.get_by_text("No Holiday on Ugadi & Ramadhan").first).to_be_visible()
    page.get_by_role("button", name="Add Notice").first.click()
    dlg = page.get_by_role("dialog")
    dlg.locator("#cf-notices-title").fill("Diwali timings")
    dlg.locator("#cf-notices-description").fill("Open 5 AM to 1 PM on Diwali.")
    dlg.get_by_role("button", name="Add Notice").click()
    toast(page, "Notice added")
    shot(page, "notices")
    page.goto(BASE + "/centers/rules")
    page.get_by_role("button", name="Add rule").click()
    dlg = page.get_by_role("dialog")
    dlg.locator("#cf-rules-title").fill("Re-rack your weights")
    dlg.locator("#cf-rules-description").fill("Put dumbbells and plates back after each set.")
    dlg.get_by_role("button", name="Add Rule").click()
    toast(page, "Rule added")
    page.goto(BASE + "/centers/equipment")
    page.get_by_role("button", name="Add Equipment").click()
    dlg = page.get_by_role("dialog")
    dlg.locator("#cf-equipment-name").fill("Treadmill")
    dlg.locator("#cf-equipment-serial_number").fill("TM-001")
    dlg.locator("#cf-equipment-purchase_date").fill("2024-03-01")
    dlg.get_by_role("button", name="Add Equipment").click()
    toast(page, "Equipment added")
    shot(page, "equipment")

    # Biometric and email ------------------------------------------------------------------------------------------
    page.goto(BASE + "/centers/biometric-extended")
    expect(page.get_by_text("CUB7235300639").first).to_be_visible()
    page.get_by_role("button", name="Biometric Device Operations").click()
    dlg = page.get_by_role("dialog")
    dlg.locator("#op-dev").select_option(index=1)
    dlg.locator("#op-op").select_option("restart")
    dlg.get_by_role("button", name="Perform Operations On Device").click()
    toast(page, "Operation queued")
    expect(page.locator('.chip:text-is("Waiting for device"):visible').first).to_be_visible()
    shot(page, "biometric")
    page.goto(BASE + "/centers/email")
    expect(page.locator("#email-host")).to_have_value("smtp.gmail.com")
    page.fill("#sec-smtp_password", "an-app-password")
    page.get_by_role("button", name="Save sender password").click()
    toast(page, "Sender password saved")
    expect(page.locator("#sec-smtp_password")).to_have_value("")
    shot(page, "email-manager")

    # App Settings ----------------------------------------------------------------------------------------------
    page.goto(BASE + "/app-settings/permissions")
    page.get_by_role("radiogroup", name="Can Sign Up").get_by_label("No").check()
    page.get_by_role("button", name="Save").first.click()
    toast(page, "App Permission Basic Information saved")
    shot(page, "app-permissions")
    page.goto(BASE + "/membership-plans")
    expect(page.get_by_role("heading", name="Subscriptions and fees")).to_be_visible()
    expect(page.get_by_role("link", name="Join online")).to_have_count(0)
    page.goto(BASE + "/app-settings/permissions")
    page.get_by_role("radiogroup", name="Can Sign Up").get_by_label("Yes").check()
    page.get_by_role("button", name="Save").first.click()
    toast(page, "App Permission Basic Information saved")
    page.goto(BASE + "/app-settings/services")
    expect(page.get_by_role("heading", name="Service Listing")).to_be_visible()
    page.get_by_role("row").filter(has_text="Cardio").first.get_by_role("button", name="Edit").click()
    page.get_by_role("dialog").locator("#sv-custom").fill("Cardio Zone")
    page.get_by_role("dialog").get_by_role("button", name="Save Changes").click()
    toast(page, "Service saved")
    shot(page, "services")
    page.goto(BASE + "/app-settings/actions")
    expect(page.get_by_text("Premium Free Trail").first).to_be_visible()
    shot(page, "actions")
    page.goto(BASE + "/app-settings/actions/new")
    page.fill("#cf-app_actions-name", "Notices")
    page.select_option("#cf-app_actions-icon", "posture_reminder")
    page.select_option("#cf-app_actions-link", "FITNESS_NOTICES")
    page.get_by_role("button", name="Save", exact=True).click()
    page.wait_for_url("**/app-settings/actions")
    toast(page, "Action added")
    page.goto(BASE + "/app-settings/banners/new")
    page.fill("#cf-app_banners-name", "Diwali Offer")
    page.locator("#cf-app_banners-image_url").set_input_files(str(IMG))
    page.get_by_role("button", name="Category").click()
    page.get_by_role("checkbox", name="Top Sponsored").check()
    page.keyboard.press("Escape")
    page.get_by_role("button", name="Save", exact=True).click()
    page.wait_for_url("**/app-settings/banners")
    toast(page, "Banner added")
    shot(page, "banners")
    page.goto(BASE + "/app-settings/social")
    expect(page.locator("#so-instagram")).to_have_value("https://www.instagram.com/shaanfitness.in")
    expect(page.get_by_role("img", name="QR code for http://localhost:5173/join")).to_be_visible()
    shot(page, "social-qr")
    page.goto(BASE + "/app-settings/measurements")
    page.get_by_label("Trunk Fat").check()
    page.get_by_role("button", name="Save").first.click()
    toast(page, "Measurement settings saved")
    page.goto(BASE + "/gym-timings")
    expect(page.locator(".sf-foot address")).to_contain_text("Near D-Mart")
    expect(page.locator(".sf-hours").get_by_text("5:00 AM – 1:00 PM").first).to_be_visible()
    shot(page, "website-hours")
    ctx.close()

    # A member: joins, sees app shortcuts, banner, notices, sends feedback --------------------------------------
    ctx = browser.new_context(viewport={"width": 390, "height": 844}, is_mobile=True, has_touch=True)
    page = ctx.new_page()
    watch(page)
    page.goto(BASE + "/join")
    for sel, val in (("#jfirst", "Ravi"), ("#jmobile", "9848011111"), ("#jemail", "ravi.app@example.com"), ("#jpass", "strongpass1")):
        page.fill(sel, val)
        page.locator("[data-deck-next]").click()
    page.get_by_role("button", name="Skip").click()
    page.locator("#jconsent").check()
    page.get_by_role("button", name="Send my code").click()
    expect(page.get_by_role("heading", name="Check your email")).to_be_visible()
    page.request.post(API + "/auth/v1/_test/confirm", data={"email": "ravi.app@example.com"})
    sign_in(page, "ravi.app@example.com", "strongpass1")
    # A new client goes straight in; Home asks for the health check (part 51); here it's marked done to look at the rest.
    expect(page.locator("[data-setup-card] [data-setup=health]")).to_be_visible(timeout=15000)
    sql("insert into client_briefs (member_id, studio_id, checked_at, risk) select id, studio_id, now(), 'low' from members where email = 'ravi.app@example.com' "
        "on conflict (member_id) do update set checked_at = now()")
    page.goto(BASE + "/app")
    page.reload()
    expect(page.get_by_role("img", name="Diwali Offer")).to_be_visible()
    expect(page.get_by_role("button", name="Our Trainers")).to_be_visible()
    expect(page.get_by_role("button", name="Track Diet")).to_be_visible()          # the diet plan is in the app since part 7a
    expect(page.get_by_role("button", name="Friend Requests")).to_have_count(0)    # no link set: hidden
    shot(page, "member-home")
    page.get_by_role("button", name="Notices").click()
    page.wait_for_url("**/app/notices")
    expect(page.get_by_text("Diwali timings").first).to_be_visible()
    shot(page, "member-notices")
    page.goto(BASE + "/app/profile")
    page.get_by_role("link", name="Send feedback").click()
    page.fill("#fb", "Please add more dumbbells.")
    page.get_by_role("button", name="Send", exact=True).click()
    expect(page.get_by_text("Your feedback reached the team")).to_be_visible()
    ctx.close()

    # Owner reads the feedback; the front desk executive's limits ---------------------------------------------
    ctx = browser.new_context(viewport={"width": 1440, "height": 900})
    page = ctx.new_page()
    watch(page)
    sign_in(page, "shaanfitnessgym@gmail.com")
    page.wait_for_url("**/dashboard")
    page.goto(BASE + "/centers/feedback")
    expect(page.get_by_text("Please add more dumbbells.").first).to_be_visible(timeout=8000)
    shot(page, "feedback")
    ctx.close()
    ctx = browser.new_context(viewport={"width": 1440, "height": 900})
    page = ctx.new_page()
    watch(page)
    sign_in(page, "desk@example.com")
    page.wait_for_url("**/dashboard")
    page.goto(BASE + "/centers")
    expect(page.get_by_role("heading", name="My Fitness Centers Listing")).to_be_visible(timeout=8000)
    page.goto(BASE + "/app-settings/permissions")
    expect(page.get_by_text("doesn’t have access to this page")).to_be_visible(timeout=8000)
    page.goto(BASE + "/centers/otp")
    page.wait_for_url("**/dashboard")
    browser.close()

print("\n".join(errors) if errors else "no console errors")
print("e2e passed")
