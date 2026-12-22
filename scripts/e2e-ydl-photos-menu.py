"""Click-through of the YDL-style top menu (Left Align the menu bar: No puts the menu across the top on a computer,
Yes on the left) and of Move from YDL › Photos (a ZIP laid out like "YDL photos ….zip": clients/SF-…, staff/YDL-…,
trainers/SFT-…; each photo goes on the record with that code; one unknown code is listed). Fresh local stack.
Usage: python3 scripts/e2e-ydl-photos-menu.py <base-url> <out-dir>"""
import io
import subprocess
import sys
import zipfile
from pathlib import Path

from PIL import Image
from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "/tmp/shots-photos")
OUT.mkdir(parents=True, exist_ok=True)
STUDIO = "00000000-0000-4000-8000-000000000001"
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


def jpeg(color):
    b = io.BytesIO()
    Image.new("RGB", (300, 300), color).save(b, "JPEG", quality=85)
    return b.getvalue()


ROHIT = sql("select id from members where email = 'member@example.com'")
sql(f"update members set member_code = 'SF-370422154', photo_url = null where id = '{ROHIT}'")
DESK = sql(f"select id from staff where studio_id = '{STUDIO}' and role = 'front_desk' and deleted_at is null order by created_at limit 1")
COACH = sql(f"select id from staff where studio_id = '{STUDIO}' and role = 'coach' and deleted_at is null and email = 'coach@example.com'")
sql(f"update staff set staff_code = 'YDL-4973706', photo_url = null where id = '{DESK}'; update staff set staff_code = 'SFT-31345', photo_url = null where id = '{COACH}'")
zpath = OUT / "YDL photos 2026-12-22.zip"
with zipfile.ZipFile(zpath, "w", zipfile.ZIP_STORED) as z:
    z.writestr("clients/SF-370422154.jpg", jpeg((200, 80, 60)))
    z.writestr("clients/SF-999999999.jpg", jpeg((60, 80, 200)))
    z.writestr("staff/YDL-4973706.jpg", jpeg((60, 160, 90)))
    z.writestr("trainers/SFT-31345.jpg", jpeg((180, 160, 40)))
    z.writestr("manifest.csv", "kind,code,ydl_file\n")

with sync_playwright() as p:
    b = p.chromium.launch()
    ctx = b.new_context(viewport={"width": 1366, "height": 900})
    page = ctx.new_page()
    watch(page)
    sql(f"update studios set settings = settings #- '{{center,nav_left_align}}' where id = '{STUDIO}'")
    page.goto(BASE + "/login")
    page.fill("#email", "shaanfitnessgym@gmail.com")
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url("**/dashboard")
    # Not set (or No): the menu is across the top, as in YDL.
    expect(page.locator("[data-menu-layout=top]")).to_be_visible(timeout=15000)
    expect(page.locator("[data-top-header]")).to_be_visible()
    expect(page.locator("aside")).to_have_count(0)
    menu = page.locator("[data-top-menu]")
    expect(menu.locator("[data-top-group='Members']")).to_be_visible()
    menu.locator("[data-top-group='Members']").click()
    drop = page.locator("[data-top-drop='Members']")
    expect(drop.get_by_role("menuitem", name="My Members")).to_be_visible()
    shot(page, "top-menu-members")
    menu.locator("[data-top-group='Accounts']").click()
    expect(page.locator("[data-top-drop='Members']")).to_have_count(0)
    expect(page.locator("[data-top-drop='Accounts']")).to_be_visible()
    shot(page, "top-menu-accounts")
    page.keyboard.press("Escape")
    expect(page.locator("[data-top-drop='Accounts']")).to_have_count(0)
    menu.locator("[data-top-group='Members']").click()
    page.locator("[data-top-drop='Members']").get_by_role("menuitem", name="My Members").click()
    page.wait_for_url("**/members")
    expect(page.locator("[data-top-drop='Members']")).to_have_count(0)
    # Yes: the menu on the left.
    sql(f"update studios set settings = jsonb_set(settings, '{{center,nav_left_align}}', 'true') where id = '{STUDIO}'")
    page.goto(BASE + "/dashboard")
    expect(page.locator("[data-menu-layout=left]")).to_be_visible(timeout=15000)
    expect(page.locator("aside nav[aria-label=Main]")).to_be_visible()
    expect(page.locator("[data-top-header]")).to_have_count(0)
    shot(page, "left-menu")
    sql(f"update studios set settings = jsonb_set(settings, '{{center,nav_left_align}}', 'false') where id = '{STUDIO}'")
    # Photos from YDL.
    page.goto(BASE + "/migrate")
    card = page.locator("[data-ydl-photos]")
    expect(card).to_be_visible(timeout=15000)
    expect(page.locator("[data-menu-layout=top]")).to_be_visible()
    card.get_by_label("Photos ZIP file").set_input_files(str(zpath))
    expect(card).to_contain_text("2 client, 1 staff and 1 trainer photos")
    card.locator("[data-send-photos]").click()
    expect(card).to_contain_text("3 photos added", timeout=30000)
    expect(card).to_contain_text("SF-999999999")
    shot(page, "photos-done")
    got = sql(f"select (select photo_url is not null from members where id = '{ROHIT}') || '|' || (select photo_url is not null from staff where id = '{DESK}') || '|' || (select photo_url is not null from staff where id = '{COACH}')")
    assert got == "true|true|true", got
    # Again: the photos already there are kept.
    card.get_by_label("Photos ZIP file").set_input_files(str(zpath))
    card.locator("[data-send-photos]").click()
    expect(card).to_contain_text("0 photos added, 3 kept", timeout=30000)
    # Phone: the bottom bar as before, no top header.
    ph = b.new_context(viewport={"width": 390, "height": 844}, storage_state=ctx.storage_state())
    pp = ph.new_page()
    watch(pp)
    pp.goto(BASE + "/dashboard")
    expect(pp.locator("nav.fixed[aria-label=Main]")).to_be_visible(timeout=15000)
    expect(pp.locator("[data-top-header]")).to_be_hidden()
    shot(pp, "phone")
    b.close()

bad = [e for e in errors if "favicon" not in e]
if bad:
    print("\n".join(bad[:20]))
    sys.exit(1)
print("e2e-ydl-photos-menu: all good")
