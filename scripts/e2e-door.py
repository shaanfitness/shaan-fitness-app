"""The door QR when the owner limits it to phones at the gym, against the local test stack (fresh stack): the pop-up
that asks for the location before the phone does, then the door opening; a phone far away; a vague location (precise
location off); a VPN; location blocked and switched off, with the steps for Android and iPhone; Telugu. Then the
owner's Door QR card: the gym's place pasted from Google Maps, a short link, a rough device location, the distance.
Usage: python3 scripts/e2e-door.py <base-url> <out-dir>"""
import json
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-door")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []
step = 0
STUDIO = "00000000-0000-4000-8000-000000000001"
DOOR = "e2edoorplace0123456789"
EXIT = "e2edoorexit01234567890"
GYM = {"latitude": 16.98765, "longitude": 82.24567}
FAR = {"latitude": 17.10000, "longitude": 82.30000}   # about 14 km away
ANDROID = "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"
IPHONE = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Mobile/15E148 Safari/604.1"


def sql(q: str) -> str:
    return subprocess.check_output(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-Atc", q]).decode().strip()


def shot(page, name):
    global step
    step += 1
    page.screenshot(path=str(OUT / f"{step:02d}-{name}.png"), full_page=False)


def watch(pg):
    pg.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    pg.on("console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and errors.append(f"console: {m.text[:200]}"))
    pg.on("response", lambda r: r.status >= 400 and "/auth/v1/token" not in r.url and errors.append(f"{r.status} {r.request.method} {r.url[:160]}"))


def login(page, email, home):
    page.goto(BASE + "/login")
    page.fill("#email", email)
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url("**" + home)


def network(page, country, org):
    page.unroute("**/net")
    page.route("**/net", lambda r: r.fulfill(status=200, content_type="application/json", body=json.dumps({"country": country, "org": org})))


def permit(ctx, page, setting):
    """Set the site's location permission as the phone's settings would (granted, denied or prompt)."""
    cdp = ctx.new_cdp_session(page)
    bc = cdp.send("Target.getTargetInfo")["targetInfo"]["browserContextId"]
    cdp.send("Browser.setPermission", {"permission": {"name": "geolocation"}, "setting": setting, "origin": BASE, "browserContextId": bc})


def gate(page, kind):
    d = page.locator(f"dialog[open][data-gate='{kind}']")
    expect(d).to_be_visible(timeout=15000)
    return d


ROHIT = sql("select id from members where email = 'member@example.com'")
sql(f"update members set photo_url = coalesce(photo_url, studio_id || '/' || id || '/selfie-1.jpg'), date_of_birth = coalesce(date_of_birth, date '1992-06-01'), "
    f"gender = coalesce(gender, 'male'), street1 = coalesce(street1, '5 Temple Street'), city = coalesce(city, 'Kakinada'), pincode = coalesce(pincode, '533001'), "
    f"emergency_first_name = coalesce(emergency_first_name, 'Anil'), emergency_phone = coalesce(emergency_phone, '9848000111'), "
    f"emergency_relationship = coalesce(emergency_relationship, 'Brother') where id = '{ROHIT}'")
sql(f"update studios set settings = jsonb_set(settings, '{{door}}', coalesce(settings->'door', '{{}}') || "
    f"'{{\"code\": \"{DOOR}\", \"exit_code\": \"{EXIT}\", \"near_meters\": 150, \"lat\": {GYM['latitude']}, \"lng\": {GYM['longitude']}}}') where id = '{STUDIO}'")
assert sql(f"select public.door_info('{DOOR}')->>'near'") == "true"
WELCOME = "Welcome, Rohit! Asking the door to open…"


with sync_playwright() as p:
    browser = p.chromium.launch()

    # Android: the pop-up first, then the phone's own question ------------------------------------------------------------
    ctx = browser.new_context(viewport={"width": 390, "height": 844}, user_agent=ANDROID, is_mobile=True, has_touch=True)
    page = ctx.new_page()
    watch(page)
    login(page, "member@example.com", "/app")
    network(page, "IN", "Reliance Jio Infocomm Limited")
    page.goto(BASE + f"/door/{DOOR}")
    d = gate(page, "ask")
    expect(d.get_by_role("heading", name="Allow your location")).to_be_visible()
    expect(d.locator("[data-pick]")).to_have_text("“Allow while visiting the site”, so you aren’t asked again, or “Allow this time”.")
    expect(d.get_by_role("link", name="Open the app")).to_have_count(0)   # no way round it: allow, or the door stays shut
    page.keyboard.press("Escape")
    expect(d).to_be_visible()
    shot(page, "door-ask-android")
    ctx.grant_permissions(["geolocation"], origin=BASE)
    ctx.set_geolocation({**GYM, "accuracy": 15})
    d.get_by_role("button", name="Allow location").click()
    expect(page.get_by_role("heading", name=WELCOME)).to_be_visible(timeout=15000)
    expect(page.locator("dialog[open]")).to_have_count(0)
    assert sql(f"select count(*) from attendance where member_id = '{ROHIT}' and date = app.today('{STUDIO}') and source = 'qr'") == "1"
    shot(page, "door-open-at-gym")

    # Allowed already: no pop-up, straight in.
    page.goto(BASE + f"/door/{DOOR}")
    expect(page.get_by_role("heading", name=WELCOME)).to_be_visible(timeout=15000)

    # The entrance QR never checks out: an hour later it just opens the door again.
    today = f"member_id = '{ROHIT}' and date = app.today('{STUDIO}')"
    sql(f"update attendance set check_in = now() - interval '65 minutes' where {today}")
    page.goto(BASE + f"/door/{DOOR}")
    expect(page.get_by_role("heading", name=WELCOME)).to_be_visible(timeout=15000)
    assert sql(f"select count(*) from attendance where {today} and check_out is null") == "1"
    # The exit QR (part 55): checks him out with his minutes and opens the door. Nothing is asked.
    page.goto(BASE + f"/door/{EXIT}")
    out = page.locator("[data-door-out]")
    expect(out.get_by_role("heading", name="See you, Rohit!")).to_be_visible(timeout=15000)
    expect(out.locator("[data-out-time]")).to_contain_text("65 minutes in the gym today")
    expect(page.locator("[data-verdict=ok]")).to_contain_text("Verified. Goodbye, Rohit")
    assert sql(f"select check_out_source from attendance where {today} order by check_in desc limit 1") == "qr"
    assert sql("select payload->>'action' from device_operations where operation = 'open_door' order by created_at desc limit 1") == "out"
    shot(page, "door-check-out")
    # Closed by the hourly auto check-out while he trained on: the exit QR still checks him out at once, with the real time.
    sql(f"update attendance set check_out = null, check_out_source = null, check_in = now() - interval '2 hours' where {today}")
    sql(f"select app.auto_checkout('{STUDIO}')")
    sql("update device_operations set created_at = now() - interval '1 minute' where operation = 'open_door'")
    page.goto(BASE + f"/door/{EXIT}")
    expect(page.locator("[data-door-out]").get_by_role("heading", name="See you, Rohit!")).to_be_visible(timeout=15000)
    expect(page.locator("[data-out-time]")).to_contain_text("120 minutes in the gym today")
    expect(page.locator("[data-door-which]")).to_have_count(0)
    assert sql(f"select check_out_source from attendance where {today} order by check_in desc limit 1") == "qr"
    sql(f"delete from attendance where {today}")

    # Far away, with an exact location: not at the gym. No pop-up.
    ctx.set_geolocation({**FAR, "accuracy": 20})
    page.goto(BASE + f"/door/{DOOR}")
    expect(page.get_by_text("You need to be at the gym to open the door.")).to_be_visible(timeout=15000)
    expect(page.locator("dialog[open]")).to_have_count(0)

    # Far away and vague (approximate location): turn on precise location.
    ctx.set_geolocation({**FAR, "accuracy": 3000})
    page.goto(BASE + f"/door/{DOOR}")
    d = gate(page, "precise")
    expect(d.get_by_role("heading", name="Turn on precise location")).to_be_visible()
    expect(d.locator("[data-steps] li")).to_have_text(["Phone Settings › Apps › Chrome › Permissions › Location.", "Turn on Use precise location.", "Using a VPN? Turn it off."])
    shot(page, "door-precise")

    # Vague and on a VPN (another country's network): turn the VPN off; then it opens.
    network(page, "NL", "Datacamp Limited")
    page.goto(BASE + f"/door/{DOOR}")
    d = gate(page, "vpn")
    expect(d.get_by_role("heading", name="Turn off your VPN")).to_be_visible()
    expect(d.locator("[data-steps] li").first).to_have_text("Turn the VPN off in its app, or in Settings › VPN.")
    shot(page, "door-vpn")
    network(page, "IN", "Bharti Airtel Ltd.")
    ctx.set_geolocation({**GYM, "accuracy": 25})
    d.get_by_role("button", name="Done, try again").click()
    expect(page.get_by_role("heading", name=WELCOME)).to_be_visible(timeout=15000)

    # A VPN in India on a hosting network counts too (vague location, location found nowhere near).
    network(page, "IN", "DigitalOcean, LLC")
    ctx.set_geolocation({**FAR, "accuracy": 5000})
    page.goto(BASE + f"/door/{DOOR}")
    gate(page, "vpn")

    # Blocked for the site: the steps for Chrome on Android; Escape doesn't close it.
    network(page, "IN", "Reliance Jio Infocomm Limited")
    permit(ctx, page, "denied")
    page.goto(BASE + f"/door/{DOOR}")
    d = gate(page, "blocked")
    expect(d.get_by_role("heading", name="Location is blocked")).to_be_visible()
    expect(d.locator("[data-steps] li").first).to_have_text("Open Chrome’s ⋮ menu › Settings › Site settings › Location.")
    page.keyboard.press("Escape")
    expect(d).to_be_visible()
    shot(page, "door-blocked-android")
    # Turned back on in the phone's settings: "Done, try again" opens the door.
    permit(ctx, page, "granted")
    ctx.set_geolocation({**GYM, "accuracy": 10})
    d.get_by_role("button", name="Done, try again").click()
    expect(page.get_by_role("heading", name=WELCOME)).to_be_visible(timeout=15000)
    page.close()

    # The phone's location switched off (no position at all): turn it on; with a VPN, the VPN pop-up instead.
    off = ctx.new_page()
    watch(off)
    off.add_init_script("""(() => { const g = navigator.geolocation;
      g.getCurrentPosition = (ok, no) => setTimeout(() => no({ code: 2, message: 'off', PERMISSION_DENIED: 1, POSITION_UNAVAILABLE: 2, TIMEOUT: 3 }), 50) })()""")
    network(off, "IN", "Reliance Jio Infocomm Limited")
    ctx.grant_permissions(["geolocation"], origin=BASE)
    off.goto(BASE + f"/door/{DOOR}")
    d = gate(off, "off")
    expect(d.get_by_role("heading", name="Turn on your phone’s location")).to_be_visible()
    expect(d.locator("[data-steps] li").first).to_have_text("Swipe down from the top of the screen and tap Location to turn it on.")
    shot(off, "door-off-android")
    network(off, "US", "Proton AG")
    d.get_by_role("button", name="Done, try again").click()
    gate(off, "vpn")
    off.close()
    ctx.close()

    # iPhone (Safari): the same pop-ups with the iPhone's steps, and in Telugu ---------------------------------------------
    ctx = browser.new_context(viewport={"width": 390, "height": 844}, user_agent=IPHONE, is_mobile=True, has_touch=True)
    page = ctx.new_page()
    watch(page)
    login(page, "member@example.com", "/app")
    network(page, "IN", "Reliance Jio Infocomm Limited")
    page.goto(BASE + f"/door/{DOOR}")
    d = gate(page, "ask")
    expect(d.locator("[data-pick]")).to_have_text("“Allow”.")
    permit(ctx, page, "denied")
    d.get_by_role("button", name="Allow location").click()
    d = gate(page, "blocked")
    expect(d.locator("[data-steps] li")).to_have_text([
        "Tap aA (or ⋯) next to the web address › Website Settings › Location › Allow.",
        "Still blocked? iPhone Settings › Privacy & Security › Location Services: On, then Safari Websites › While Using the App."])
    shot(page, "door-blocked-iphone")
    page.evaluate("localStorage.setItem('sf.lang', 'te')")
    page.reload()
    d = gate(page, "blocked")
    expect(d.get_by_role("heading", name="లొకేషన్ బ్లాక్ అయింది")).to_be_visible()
    expect(d.get_by_role("button", name="అయింది, మళ్ళీ ప్రయత్నించండి")).to_be_visible()
    shot(page, "door-blocked-iphone-te")
    page.evaluate("localStorage.removeItem('sf.lang')")
    ctx.close()

    # The owner's Door QR card: the gym's place ------------------------------------------------------------------------
    ctx = browser.new_context(viewport={"width": 1440, "height": 900})
    page = ctx.new_page()
    watch(page)
    login(page, "shaanfitnessgym@gmail.com", "/dashboard")
    page.goto(BASE + "/centers/biometric")
    card = page.locator("[aria-labelledby='door-h']")
    # Two QRs, each with its own poster (part 55).
    expect(card.locator("[data-door-qr=entrance]")).to_be_visible()
    expect(card.locator("[data-door-qr=exit]")).to_be_visible()
    expect(card.locator("[data-door-url]")).to_contain_text(f"/door/{DOOR}")
    expect(card.locator("[data-door-exit-url]")).to_contain_text(f"/door/{EXIT}")
    expect(card.get_by_role("button", name="Print entrance poster")).to_be_visible()
    expect(card.get_by_role("button", name="Print exit poster")).to_be_visible()
    card.scroll_into_view_if_needed()
    shot(page, "door-two-qrs")
    place = card.locator("[data-door-place]")
    expect(place).to_contain_text("The door opens for phones within 150 m of the gym’s place")
    expect(place.locator("[data-door-at]")).to_have_text("16.98765, 82.24567")
    expect(place.get_by_role("link", name="see it on Google Maps")).to_have_attribute("href", "https://www.google.com/maps?q=16.98765,82.24567")
    # A short share link has no place in it.
    place.locator("#door-place").fill("https://maps.app.goo.gl/AbCdEf123")
    place.get_by_role("button", name="Save this place").click()
    expect(place.get_by_text("A short share link doesn’t include the place.", exact=False)).to_be_visible()
    # A full Google Maps link: the place's own pin.
    place.locator("#door-place").fill("https://www.google.com/maps/place/Shaan+Fitness/@16.9870,82.2450,17z/data=!3m1!4b1!4m6!3m5!1s0x0:0x0!8m2!3d16.988123!4d82.246789")
    place.get_by_role("button", name="Save this place").click()
    expect(place.locator("[data-door-at]")).to_have_text("16.988123, 82.246789", timeout=10000)
    assert sql(f"select (settings->'door'->>'lat') || ',' || (settings->'door'->>'lng') from studios where id = '{STUDIO}'") == "16.988123,82.246789"
    # The numbers on their own.
    place.locator("#door-place").fill("16.98765, 82.24567")
    place.get_by_role("button", name="Save this place").click()
    expect(place.locator("[data-door-at]")).to_have_text("16.98765, 82.24567", timeout=10000)
    expect(place.locator("#door-place")).to_have_value("")
    # The distance.
    place.locator("#door-near").fill("200")
    place.locator("#door-near").blur()
    expect(place).to_contain_text("within 200 m", timeout=10000)
    assert sql(f"select settings->'door'->>'near_meters' from studios where id = '{STUDIO}'") == "200"
    # A computer's rough location isn't saved.
    ctx.grant_permissions(["geolocation"], origin=BASE)
    ctx.set_geolocation({"latitude": 16.95, "longitude": 82.20, "accuracy": 2400})
    place.get_by_role("button", name="Use this device’s location").click()
    expect(place.get_by_text("This device knows its place only to about 2,400 m, too rough for the door.", exact=False)).to_be_visible()
    expect(place.locator("[data-door-at]")).to_have_text("16.98765, 82.24567")
    place.scroll_into_view_if_needed()
    shot(page, "dashboard-door-place")
    # A phone at the gym: saved.
    ctx.set_geolocation({"latitude": 16.987701, "longitude": 82.245702, "accuracy": 12})
    place.get_by_role("button", name="Use this device’s location").click()
    expect(place.locator("[data-door-at]")).to_have_text("16.987701, 82.245702", timeout=10000)
    # Off, and on again from scratch: the box asks for the place first.
    place.get_by_text("Only phones at the gym (uses the phone’s location)").click()
    expect(place).not_to_contain_text("The door opens for phones within", timeout=10000)
    assert sql(f"select settings->'door'->>'near_meters' from studios where id = '{STUDIO}'") == ""
    assert sql(f"select public.door_info('{DOOR}')->>'near'") == "false"
    ctx.set_geolocation({"latitude": 16.95, "longitude": 82.20, "accuracy": 900})
    place.get_by_text("Only phones at the gym (uses the phone’s location)").click()
    expect(place.get_by_text("too rough for the door", exact=False)).to_be_visible()
    expect(place.get_by_text("Save the gym’s place to turn this on.")).to_be_visible()
    place.locator("#door-place").fill("16.98765 82.24567")
    place.get_by_role("button", name="Save this place").click()
    expect(place).to_contain_text("within 150 m", timeout=10000)
    assert sql(f"select public.door_info('{DOOR}')->>'near'") == "true"
    ctx.close()
    browser.close()

if errors:
    print("\n".join(errors))
    sys.exit(1)
print("e2e-door: all good")
