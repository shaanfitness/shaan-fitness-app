"""Click-through of part 81 on the local test stack (fresh stack): a client who lives in the UK gives their details before
training: the address card takes a country (United Kingdom), a postcode in place of the PIN code, no Kakinada filled
in; the emergency contact's number goes with +44; the app then opens. Phone and computer.
Usage: python3 scripts/e2e-details-abroad.py <base-url> <out-dir>"""
import re
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "/tmp/shots-abroad")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []
step = 0


def sql(q: str) -> str:
    return subprocess.check_output(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-Atc", q]).decode().strip()


def shot(page, name):
    global step
    step += 1
    page.screenshot(path=str(OUT / f"{step:02d}-{name}.png"), full_page=False)


def watch(pg):
    pg.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    pg.on("console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and errors.append(f"console: {m.text[:200]}"))
    pg.on("response", lambda r: r.status >= 400 and "booking_track" not in r.url and errors.append(f"{r.status} {r.request.method} {r.url[:160]}"))


ROHIT = sql("select id from members where email = 'member@example.com'")
STUDIO = sql(f"select studio_id from members where id = '{ROHIT}'")
sql(f"insert into client_briefs (member_id, studio_id, checked_at, risk) values ('{ROHIT}', '{STUDIO}', now(), 'low') on conflict do nothing")

with sync_playwright() as p:
    b = p.chromium.launch()
    for vp, label in (({"width": 390, "height": 844}, "phone"), ({"width": 1280, "height": 900}, "computer")):
        sql(f"""update members set photo_url = '{STUDIO}/{ROHIT}/selfie-1.jpg', date_of_birth = '1990-05-01', gender = 'male', street1 = null, street2 = null,
          city = null, state = null, country = null, pincode = null, emergency_first_name = null, emergency_phone = null, emergency_relationship = null where id = '{ROHIT}'""")
        ctx = b.new_context(viewport=vp)
        page = ctx.new_page()
        watch(page)
        page.goto(BASE + "/login")
        page.fill("#email", "member@example.com")
        page.fill("#password", "local-test")
        page.get_by_role("button", name="Sign in").click()
        page.wait_for_url(re.compile(r"/app$"), timeout=20000)
        # In straight away; Home's "Finish setting up" card opens the details.
        page.locator("[data-setup-card] [data-setup=details]").click()
        page.wait_for_url(re.compile(r"/app/details\?next="), timeout=20000)
        # The first card still needed: where they live.
        expect(page.locator("#det-country")).to_be_visible(timeout=15000)
        expect(page.locator("#det-city")).to_have_value("Kakinada")
        page.select_option("#det-country", "United Kingdom")
        expect(page.locator("#det-city")).to_have_value("")
        expect(page.get_by_label("Postcode")).to_be_visible()
        expect(page.get_by_label("County, state or province (optional)")).to_have_value("")
        page.fill("#det-st1", "221B Baker Street")
        page.fill("#det-city", "London")
        page.fill("#det-pin", "nw1 6xe")
        shot(page, f"{label}-address-uk")
        page.locator("[data-deck-next]").click()
        # The emergency number goes with +44.
        expect(page.locator("#det-emcc")).to_have_value("+44", timeout=10000)
        page.fill("#det-emn", "Priya")
        page.fill("#det-emp", "1234")
        page.get_by_role("radio", name="Spouse").click()
        page.get_by_role("button", name="Save and continue").click()
        expect(page.get_by_text("with the right country code")).to_be_visible()
        page.fill("#det-emp", "07700 900123")
        shot(page, f"{label}-emergency-uk")
        page.get_by_role("button", name="Save and continue").click()
        expect(page.locator(".deck-done")).to_be_visible(timeout=15000)
        page.wait_for_url(re.compile(r"/app$"), timeout=15000)
        got = sql(f"select country || '|' || pincode || '|' || city || '|' || emergency_phone from members where id = '{ROHIT}'")
        assert got == "United Kingdom|NW1 6XE|London|+447700900123", got
        ctx.close()
    b.close()

bad = [e for e in errors if "favicon" not in e and "save_my_details" not in e]
if bad:
    print("\n".join(bad[:20]))
    sys.exit(1)
print("e2e-details-abroad: all good")
