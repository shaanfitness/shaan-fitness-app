"""Click-through of clients at risk (part 77) on the local test stack (fresh stack): Rohit, on a running plan, has been
away 3 training days; the morning check flags him; the owner sees him on the dashboard with the reason and the alert on
the bell, notes "Talked to them"; the coach (Ravi, his trainer) sees him on the coach home; he comes back and "Check now"
takes him off, as a win. Phone and computer.
Usage: python3 scripts/e2e-atrisk.py <base-url> <out-dir>"""
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "/tmp/shots-atrisk")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []
step = 0
STUDIO = "00000000-0000-4000-8000-000000000001"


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
COACH = sql("select id from staff where lower(email) = 'coach@example.com' and role = 'coach'")   # Ravi Teja
# Rohit: one running plan for 30 days, Ravi as his trainer, last came with exactly 3 training days missed.
SUB = sql(f"""select s.id from subscriptions s where s.member_id = '{ROHIT}' and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
  order by s.end_date desc limit 1""")
assert SUB, "Rohit needs a running plan in the seed"
sql(f"update subscriptions set cancelled_at = now() where member_id = '{ROHIT}' and id <> '{SUB}' and cancelled_at is null")
sql(f"update subscriptions set start_date = app.today('{STUDIO}') - 30, base_end_date = app.today('{STUDIO}') + 27, batch_id = null where id = '{SUB}'")
assert sql(f"select app.subscription_state(s) from subscriptions s where id = '{SUB}'") == "active"
sql(f"update members set trainer_id = '{COACH}', absence_from = null where id = '{ROHIT}'")
sql(f"update studios set settings = jsonb_set(settings, '{{door}}', coalesce(settings->'door', '{{}}') || jsonb_build_object('miss_you_from', app.today('{STUDIO}') - 60)) where id = '{STUDIO}'")
sql(f"delete from attendance where member_id = '{ROHIT}'; delete from client_risk; delete from staff_alerts where kind = 'risk'")
sql(f"""insert into attendance (studio_id, member_id, date, check_in, source, status)
  select '{STUDIO}', '{ROHIT}', d::date, d, 'manual', 'present' from generate_series(app.today('{STUDIO}') - 12, app.today('{STUDIO}') - 1, interval '1 day') g(d)
  where app.missed_days('{STUDIO}', '{{1,2,3,4,5,6}}', d::date, app.today('{STUDIO}')) = 3 and extract(isodow from d) <> 7 order by g.d desc limit 1""")
assert sql("select app.run_risk_check()") != "0"
assert sql(f"select reasons->0->>'code' from client_risk where member_id = '{ROHIT}' and resolved_at is null") == "away"

with sync_playwright() as p:
    b = p.chromium.launch()
    for vp, label in (({"width": 1280, "height": 900}, "computer"), ({"width": 390, "height": 844}, "phone")):
        ctx = b.new_context(viewport=vp)
        page = ctx.new_page()
        watch(page)
        login(page, "shaanfitnessgym@gmail.com", "/dashboard")
        panel = page.locator("[data-at-risk]").first
        expect(panel).to_be_visible(timeout=15000)
        card = panel.locator(f'[data-risk="{ROHIT}"]')
        expect(card).to_contain_text("Away 3 training days")
        expect(card).to_contain_text("At risk")
        card.scroll_into_view_if_needed()
        shot(page, f"{label}-dashboard")
        if label == "computer":
            # The bell has the alert.
            assert sql(f"select count(*) from staff_alerts where member_id = '{ROHIT}' and kind = 'risk' and done_at is null") == "1"
            page.goto(BASE + "/notifications")
            expect(page.locator("main")).to_contain_text("At risk: Rohit")
            page.goto(BASE + "/dashboard")
            card = page.locator(f'[data-at-risk] [data-risk="{ROHIT}"]')
            card.locator("[data-risk-talked]").click()
            page.locator("[data-risk-note]").fill("Back on Monday at 7:30")
            shot(page, f"{label}-talked")
            page.get_by_role("button", name="Save").click()
            expect(card).to_contain_text("Back on Monday at 7:30")
            assert sql(f"select count(*) from staff_alerts where member_id = '{ROHIT}' and kind = 'risk' and done_at is null") == "0"
        ctx.close()

        # The coach (Ravi, his trainer): Rohit on the coach home.
        ctx = b.new_context(viewport=vp)
        page = ctx.new_page()
        watch(page)
        login(page, "coach@example.com", "/coach")
        cp = page.locator("[data-at-risk]")
        expect(cp).to_contain_text("Your clients at risk", timeout=15000)
        expect(cp.locator(f'[data-risk="{ROHIT}"]')).to_be_visible()
        cp.scroll_into_view_if_needed()
        shot(page, f"{label}-coach")
        ctx.close()

    # He comes back: Check now takes him off, as a win.
    sql(f"insert into attendance (studio_id, member_id, date, check_in, source, status) values ('{STUDIO}', '{ROHIT}', app.today('{STUDIO}'), now(), 'manual', 'present')")
    ctx = b.new_context(viewport={"width": 390, "height": 844})
    page = ctx.new_page()
    watch(page)
    login(page, "shaanfitnessgym@gmail.com", "/dashboard")
    panel = page.locator("[data-at-risk]").first
    expect(panel.locator(f'[data-risk="{ROHIT}"]')).to_be_visible(timeout=15000)
    panel.locator("[data-risk-check]").click()
    expect(panel.locator(f'[data-risk="{ROHIT}"]')).to_have_count(0, timeout=10000)
    expect(panel).to_contain_text("back in the last 2 weeks")
    panel.scroll_into_view_if_needed()
    shot(page, "phone-came-back")
    assert sql(f"select resolved_how from client_risk where member_id = '{ROHIT}' order by resolved_at desc nulls last limit 1") == "came back"
    ctx.close()
    b.close()

bad = [e for e in errors if "favicon" not in e]
if bad:
    print("\n".join(bad[:20]))
    sys.exit(1)
print("e2e-atrisk: all good")
