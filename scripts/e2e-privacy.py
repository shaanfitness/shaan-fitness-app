"""Click-through of part 87 against the local test stack (fresh stack): the owner records a client's medical answers and
sees them; the front desk sees only that answers are on file; the owner's privacy card says who reads them and asks for
a reason before letting the desk read them; then the desk sees them.
Usage: python3 scripts/e2e-privacy.py <base-url> <out-dir>"""
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "/tmp/shots-privacy")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []


def sql(q: str) -> str:
    return subprocess.check_output(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-Atc", q]).decode().strip()


def login(page, email: str) -> None:
    page.goto(BASE + "/login")
    page.fill("#email", email)
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url("**/dashboard")


member = sql("select id from public.members where first_name = 'Rohit' and deleted_at is null limit 1")
sql(f"delete from public.member_medical where member_id = '{member}'")

with sync_playwright() as p:
    browser = p.chromium.launch()
    for who in ("owner", "desk", "owner2", "desk2"):
        ctx = browser.new_context(viewport={"width": 1440, "height": 900})
        page = ctx.new_page()
        page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
        if who.startswith("owner"):
            login(page, "shaanfitnessgym@gmail.com")
        else:
            login(page, "desk@example.com")
        page.goto(f"{BASE}/clients/{member}")
        card = page.locator(".card", has=page.get_by_role("heading", name="Medical History"))
        if who == "owner":
            # 1. The owner records and reads the answers.
            page.get_by_role("button", name="Edit Medical Details").click()
            dlg = page.get_by_role("dialog")
            for radio in dlg.get_by_role("radio", name="No").all():
                radio.check()
            dlg.get_by_role("radio", name="Yes").first.check()
            dlg.locator("#mnote").fill("Knee surgery 2024")
            dlg.get_by_role("button", name="Save").click()
            expect(card.get_by_text("Knee surgery 2024")).to_be_visible()
            page.screenshot(path=str(OUT / "owner-profile.png"))
            # The privacy card on Fitness Center Settings.
            page.goto(BASE + "/centers/settings")
            privacy = page.locator("section", has=page.get_by_role("heading", name="Privacy · Medical details"))
            expect(privacy.get_by_text("read only by you")).to_be_visible()
            page.screenshot(path=str(OUT / "owner-privacy-card.png"))
        elif who == "desk":
            # 2. The front desk is told answers are on file, never what they are, and can't edit them.
            expect(card.get_by_text("Medical answers are on file")).to_be_visible()
            expect(card.get_by_text("Knee surgery 2024")).to_have_count(0)
            expect(page.get_by_role("button", name="Edit Medical Details")).to_have_count(0)
            expect(page.get_by_role("button", name="Record Medical Details")).to_have_count(0)
            page.screenshot(path=str(OUT / "desk-profile.png"))
        elif who == "owner2":
            # 3. Letting the desk read them needs a reason.
            page.goto(BASE + "/centers/settings")
            privacy = page.locator("section", has=page.get_by_role("heading", name="Privacy · Medical details"))
            privacy.get_by_role("button", name="Change").click()
            dlg = page.get_by_role("dialog")
            dlg.get_by_role("button", name="Yes, the desk needs them").click()
            expect(dlg.get_by_role("button", name="Save")).to_be_disabled()
            dlg.locator("#privacy-reason").fill("Front desk runs the PAR-Q screening at joining")
            dlg.get_by_role("button", name="Save").click()
            expect(privacy.get_by_text("Front desk runs the PAR-Q screening at joining")).to_be_visible()
            page.screenshot(path=str(OUT / "owner-privacy-on.png"))
        else:
            # 4. With the owner's reasoned decision, the desk reads them.
            expect(card.get_by_text("Knee surgery 2024")).to_be_visible()
        ctx.close()
    browser.close()

sql("update public.studios set settings = settings #- '{privacy}'")
bad = [e for e in errors if "favicon" not in e]
if bad:
    print("\n".join(bad))
    sys.exit(1)
print("privacy: all good")
