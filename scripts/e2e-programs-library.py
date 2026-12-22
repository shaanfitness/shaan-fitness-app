"""Click-through of the coach's own programs (part 79) on the local test stack (fresh stack): Your programs lists Coach
Sabir's two programs (for women, for men) and who has them; the coach makes a new program for men from a copy of the
fat-loss one, changes an exercise, and assigns it to Rohit from the editor; Rohit's program is named for him and has
the change. Phone and computer.
Usage: python3 scripts/e2e-programs-library.py <base-url> <out-dir>"""
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "/tmp/shots-library")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []
step = 0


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
    page.goto(BASE + "/login")
    page.fill("#email", email)
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url("**" + home)


ROHIT = sql("select id from members where email = 'member@example.com'")


with sync_playwright() as p:
    b = p.chromium.launch()
    for vp, label in (({"width": 1280, "height": 900}, "computer"), ({"width": 390, "height": 844}, "phone")):
        sql(f"delete from program_runs where member_id = '{ROHIT}'; delete from program_library where name like '%for Men%'")
        ctx = b.new_context(viewport=vp)
        page = ctx.new_page()
        watch(page)
        login(page, "shaanfitnessgym@gmail.com", "/dashboard")
        page.goto(BASE + "/coach/programs")
        lst = page.locator("[data-programs]")
        expect(lst.locator('[data-library-card="ffl8"]')).to_contain_text("For women", timeout=15000)
        expect(lst.locator('[data-library-card="ffl8"]')).to_contain_text("Made by Coach Sabir")
        expect(lst.locator('[data-library-card="aes6"]')).to_contain_text("For men")
        shot(page, f"{label}-your-programs")
        # A new program for men, from Rohit's Program tab, as a copy of the fat-loss program.
        page.goto(f"{BASE}/coach/clients/{ROHIT}?tab=program")
        page.locator("[data-program-assign] [data-new-program]").click()
        form = page.locator("[data-new-program-form]")
        form.locator("[data-np-name]").fill("8-Week Fat Loss for Men")
        expect(form.locator('[data-np-audience="men"]')).to_have_attribute("aria-checked", "true")   # Rohit is a man
        form.locator('[data-np-from="ffl8"]').check()
        shot(page, f"{label}-new-program")
        form.locator("[data-np-make]").click()
        ed = page.locator("[data-program-editor]")
        expect(ed.locator("[data-lib-day='2']")).to_contain_text("Squat", timeout=15000)
        ed.locator("[data-lib-day='2'] [data-lib-edit='f2-squat']").click()
        page.locator("[data-item-editor] [data-ed-sets]").fill("5")
        page.locator("[data-item-editor] [data-ed-save]").click()
        expect(ed.locator("[data-lib-item='f2-squat']")).to_contain_text("5 sets", timeout=10000)
        shot(page, f"{label}-editor")
        # Assign to Rohit: his own copy, named for him, with the change.
        ed.locator("[data-assign-to] [data-assign-now]").click()
        send = page.locator("[data-program-send]")
        expect(send).to_contain_text("8-Week Fat Loss for Men for Rohit", timeout=15000)
        send.locator("[data-send-program]").click()
        expect(page.locator("[data-program-run=ffl8] h2").first).to_contain_text("Rohit’s 8-Week Fat Loss for Men", timeout=15000)
        got = sql(f"""select (select (i->>'sets') from jsonb_array_elements(program->'days'->1->'items') i where i->>'key' = 'f2-squat') || '|' ||
          (select name from program_library where id = library_id) from program_runs where member_id = '{ROHIT}' and status = 'active'""")
        assert got == "5|8-Week Fat Loss for Men", got
        # Your programs shows who is on it.
        page.goto(BASE + "/coach/programs")
        expect(page.locator("[data-programs]")).to_contain_text("On it: Rohit")
        shot(page, f"{label}-on-it")
        ctx.close()
    b.close()

bad = [e for e in errors if "favicon" not in e]
if bad:
    print("\n".join(bad[:20]))
    sys.exit(1)
print("e2e-programs-library: all good")
