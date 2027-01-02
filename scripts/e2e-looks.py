"""The dashboard's looks (src/looks), against the local test stack: the owner opens on Glass with the day's real numbers,
slides the lens, plays the day, steps through the people to call, goes to billing, and switches to Classic and back.
The front desk keeps Classic. No check-ins, and no batches, say so plainly. On a phone nothing runs off the side.
Usage: python3 scripts/e2e-looks.py <base-url> <out-dir>"""
import datetime as dt
import re
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-looks")
OUT.mkdir(parents=True, exist_ok=True)
STUDIO = "00000000-0000-4000-8000-000000000001"
IST = dt.timezone(dt.timedelta(hours=5, minutes=30))
errors: list[str] = []


def sql(q: str) -> str:
    return subprocess.check_output(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-v", "ON_ERROR_STOP=1", "-Atc", q]).decode().strip()


def at(hour: int, minute: int = 0) -> dt.datetime:
    return dt.datetime.now(IST).replace(hour=hour, minute=minute, second=0, microsecond=0)


def open_as(browser, email: str, when: dt.datetime, size=(1440, 1000), still=True, look=None):
    ctx = browser.new_context(viewport={"width": size[0], "height": size[1]}, locale="en-IN", timezone_id="Asia/Kolkata", reduced_motion="reduce" if still else "no-preference")
    if look:
        ctx.add_init_script(f"if (!localStorage.getItem('sf.look')) localStorage.setItem('sf.look', '{look}')")
    page = ctx.new_page()
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and errors.append(f"console: {m.text[:200]}"))
    page.on("response", lambda r: r.status >= 400 and "/auth/v1/token" not in r.url and errors.append(f"{r.status} {r.request.method} {r.url[:160]}"))
    page.goto(BASE + "/login")
    page.fill("#email", email)
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url("**/dashboard")
    page.clock.set_fixed_time(when) if still else None
    page.goto(BASE + "/dashboard")
    return page


# Every batch runs every day, holds 4 to 10 active clients, and some of them came this morning.
sql("update batches set days = '{1,2,3,4,5,6,7}'")
sql(f"""insert into batch_members (batch_id, member_id, studio_id)
  select b.id, m.id, '{STUDIO}' from (select id, row_number() over (order by start_time) n from batches) b
  join (select id, row_number() over (order by id) k from member_overview where live_status = 'active') m on m.k <= 4 + (b.n * 5) % 7 on conflict do nothing""")
TODAY = at(12).date().isoformat()
WANT = {r.split("|")[0]: int(r.split("|")[1]) for r in sql(f"select start_time, active_members from batch_attendance_summary('{STUDIO}', '{TODAY}', '{TODAY}')").splitlines()}
assert len(WANT) == 8, WANT
sql(f"delete from attendance where date = '{TODAY}'")

with sync_playwright() as p:
    browser = p.chromium.launch()
    # No check-ins yet: it says so, and never says people didn't come.
    page = open_as(browser, "shaanfitnessgym@gmail.com", at(17, 10))
    expect(page.locator("[data-look-page=glass]")).to_be_visible(timeout=15000)
    expect(page.get_by_text("No check-ins recorded today yet.")).to_be_visible(timeout=15000)
    assert "didn’t come" not in page.locator("[data-look-page=glass]").inner_text()
    print("ok no check-ins")

    came = sql(f"""with x as (insert into attendance (studio_id, member_id, batch_id, date, check_in, check_out, status, source)
      select '{STUDIO}', bm.member_id, b.id, '{TODAY}', ('{TODAY} ' || b.start_time || '+05:30')::timestamptz, ('{TODAY} ' || b.end_time || '+05:30')::timestamptz, 'present', 'manual'
      from (select distinct on (k.member_id) k.member_id, k.batch_id from batch_members k join batches z on z.id = k.batch_id where z.start_time < '17:00' order by k.member_id, md5(k.batch_id::text || k.member_id::text)) bm
      join batches b on b.id = bm.batch_id returning 1) select count(*) from x""")
    assert int(came) >= 8, came
    rows = {r.split("|")[0]: [int(v) for v in r.split("|")[1:]] for r in sql(f"select start_time, greatest(active_members, check_ins), check_ins from batch_attendance_summary('{STUDIO}', '{TODAY}', '{TODAY}')").splitlines()}

    page.reload()
    head, lens, rng = page.locator("[data-glass-headline]"), page.locator("[data-glass-lens]"), page.locator("[data-glass-range]")
    expect(page.locator("[data-glass-strip]")).to_be_visible(timeout=15000)
    page.evaluate("document.fonts.ready")
    page.wait_for_timeout(800)
    page.screenshot(path=str(OUT / "1-glass-5pm.png"), full_page=True)
    # The lens reads each start time as the database has it.
    for n, (time, (expected, came_n)) in enumerate(rows.items()):
        rng.focus()
        rng.press("Home")
        for _ in range(n):
            rng.press("ArrowRight")
        done = int(time[:2]) < 17
        expect(lens).to_contain_text(str(came_n if done else expected))
        expect(head).to_contain_text(f"{came_n} of {expected} came" if done else "expected at")
    page.screenshot(path=str(OUT / "2-glass-evening.png"))
    page.get_by_role("button", name="Back to now").click()
    expect(page.get_by_role("button", name="Back to now")).to_have_count(0)
    print("ok lens")
    # The people to call, one at a time, and the month's money.
    nxt = page.locator("[data-glass-next]")
    expect(nxt).to_be_visible()
    if page.locator("[data-next-person]").count():
        first = nxt.locator("h2").inner_text()
        page.locator("[data-next-person]").click()
        assert nxt.locator("h2").inner_text() != first or "2 of" in nxt.inner_text()
    collected = sql(f"select coalesce(sum(case when kind = 'refund' then -amount else amount end), 0)::bigint from payments where studio_id = '{STUDIO}' and status = 'paid' and kind in ('payment','refund') and receipt_date between date_trunc('month', date '{TODAY}') and '{TODAY}'")
    money = re.sub(r"[^\d]", "", page.locator("[data-glass-money] p").first.inner_text())
    assert money == collected, (money, collected)
    page.get_by_role("link", name="Take a payment").click()
    page.wait_for_url("**/quick-billing")
    page.go_back()
    expect(page.locator("[data-glass-strip]")).to_be_visible(timeout=15000)
    # The rest of the dashboard is under it, and its pop-ups aren't see-through.
    expect(page.get_by_role("region", name="Studio numbers")).to_be_visible()
    page.get_by_role("button", name="Quick follow up").click()
    alpha = page.locator("dialog[open]").evaluate("e => getComputedStyle(e).backgroundColor")
    assert "rgba" not in alpha, alpha
    page.keyboard.press("Escape")
    print("ok next, money, the rest")
    # Classic and back; the choice stays.
    page.locator("main [data-look-button]:visible, header [data-look-button]:visible").first.click()
    page.screenshot(path=str(OUT / "3-picker.png"))
    page.locator("[data-look-pick=classic]").click()
    expect(page.locator("[data-look-page=glass]")).to_have_count(0)
    assert page.locator("#page-backdrop > *").count() == 0
    page.reload()
    expect(page.get_by_role("heading", name="Dashboard")).to_be_visible(timeout=15000)
    expect(page.locator("[data-look-page=glass]")).to_have_count(0)
    page.locator("main [data-look-button]:visible, header [data-look-button]:visible").first.click()
    page.locator("[data-look-pick=glass]").click()
    expect(page.locator("[data-look-page=glass]")).to_be_visible(timeout=15000)
    # Leaving the dashboard takes the sea away.
    page.goto(BASE + "/members")
    assert page.locator("#page-backdrop > *").count() == 0
    # Every other page wears the look too: its menu hides what's under it, and the choice can be changed from there.
    for path in ("/members", "/enquiries", "/plans", "/analysis/collection", "/batches", "/more", "/chat"):
        page.goto(BASE + path)
        expect(page.locator("[data-backdrop=glass]")).to_be_visible(timeout=15000)
        assert page.evaluate("document.documentElement.dataset.look") == "glass", path
    page.goto(BASE + "/enquiries")
    page.locator("[data-top-group=Members]").click()
    drop = page.locator("[data-top-drop=Members]")
    assert "rgba" not in drop.evaluate("e => getComputedStyle(e).backgroundColor")
    page.screenshot(path=str(OUT / "3-menu-open.png"))
    drop.get_by_role("menuitem", name="Client DataBase").click()
    page.wait_for_url("**/clients")
    assert page.evaluate("document.documentElement.dataset.look") == "glass"
    page.locator("main [data-look-button]:visible, header [data-look-button]:visible").first.click()
    page.locator("[data-look-pick=pulse]").click()
    expect(page.locator("[data-backdrop=pulse]")).to_be_visible()
    page.locator("main [data-look-button]:visible, header [data-look-button]:visible").first.click()
    page.locator("[data-look-pick=classic]").click()
    assert page.evaluate("document.documentElement.dataset.look ?? ''") == ""
    page.goto(BASE + "/more")
    page.locator("[data-more-look]").get_by_role("button", name="Change").click()
    page.locator("[data-look-pick=glass]").click()
    expect(page.locator("[data-backdrop=glass]")).to_be_visible()
    # The coach app opened by the owner wears it; the website doesn't.
    page.goto(BASE + "/more")
    page.get_by_role("button", name="Open as Coach").click()
    page.wait_for_url("**/coach")
    assert page.evaluate("document.documentElement.dataset.look") == "glass"
    page.screenshot(path=str(OUT / "3-coach.png"))
    page.goto(BASE + "/more")
    page.get_by_role("button", name="Open as Owner").click()
    page.wait_for_url("**/dashboard")
    page.goto(BASE + "/terms")
    expect(page.locator("h1").first).to_be_visible(timeout=15000)
    assert page.evaluate("document.documentElement.dataset.look ?? ''") == ""
    print("ok switching")
    page.context.close()

    # Morning and night skies, and phones.
    for name, when, size in [("4-morning", at(7, 20), (1440, 1000)), ("5-night", at(21, 45), (1440, 1000)), ("6-phone", at(17, 10), (390, 844)), ("7-phone-small", at(10, 30), (340, 700))]:
        pg = open_as(browser, "shaanfitnessgym@gmail.com", when, size)
        expect(pg.locator("[data-glass-strip]")).to_be_visible(timeout=15000)
        pg.wait_for_timeout(700)
        wide = pg.evaluate("document.documentElement.scrollWidth")
        assert wide <= size[0] + 1, f"{name}: {wide}px wide"
        small = pg.evaluate("[...document.querySelectorAll('.gl-pane a, .gl-pane button')].filter(e => e.getBoundingClientRect().height < 30 && !e.closest('h2')).map(e => e.textContent)")
        assert not small, small
        pg.screenshot(path=str(OUT / f"{name}.png"), full_page=size[0] < 500)
        pg.context.close()
    print("ok skies and phones")

    # With motion on: Play goes through the day and comes back to now.
    pg = open_as(browser, "shaanfitnessgym@gmail.com", at(17), still=False)
    expect(pg.locator("[data-glass-strip]")).to_be_visible(timeout=15000)
    pg.locator("[data-glass-play]").click()
    pg.wait_for_timeout(900)
    expect(pg.locator("[data-glass-play]")).to_have_text("Stop")
    expect(pg.locator("[data-glass-play]")).to_have_text("Play the day", timeout=9000)
    pg.mouse.move(300, 300)
    pg.context.close()
    print("ok play")

    # Pulse and Muggu, on the same numbers.
    evening = [r for r in rows.items() if int(r[0][:2]) >= 17]
    for look, ground in (("pulse", "rgb(12, 11, 10)"), ("muggu", "rgb(124, 31, 23)")):
        for name, when, size in [("desktop", at(17, 10), (1440, 1000)), ("phone", at(7, 20), (390, 844)), ("small", at(21, 45), (340, 700))]:
            pg = open_as(browser, "shaanfitnessgym@gmail.com", when, size, look=look)
            box = pg.locator(f"[data-look-page={look}]")
            expect(box).to_be_visible(timeout=15000)
            expect(box.locator("[data-look-money]")).to_be_visible(timeout=15000)
            assert pg.locator(f"[data-backdrop={look}]").evaluate("e => getComputedStyle(e).backgroundColor") == ground
            pg.evaluate("document.fonts.ready")
            pg.wait_for_timeout(700)
            wide = pg.evaluate("document.documentElement.scrollWidth")
            assert wide <= size[0] + 1, f"{look} {name}: {wide}px wide"
            pg.screenshot(path=str(OUT / f"{look}-{name}.png"), full_page=size[0] < 500)
            if name == "desktop":
                text = re.sub(r"[^\d]", "", box.locator("[data-look-money] p").first.inner_text())
                assert text == collected, (look, text, collected)
                box.locator("[data-look-next]").get_by_role("button", name="Next (").click()
                if look == "pulse":
                    expect(box.locator("[data-look-headline]")).to_contain_text(f"{sum(v[0] for _, v in evening)} still to come")
                    assert box.locator("[data-pulse-ring] .pu-dot").count() == sum(v[0] for v in rows.values())
                    assert box.locator("[data-pulse-ring] .pu-dot[rx='1']").count() == sum(v[0] - v[1] for t, v in rows.items() if int(t[:2]) < 17)
                else:
                    expect(box.locator("[data-look-headline]")).to_contain_text(f"{came} people have drawn")
                    for n, (t, v) in enumerate(rows.items()):
                        box.get_by_role("group", name="Start times").get_by_role("button").nth(n).click()
                        expect(box.locator("[data-muggu-line]")).to_contain_text(f"{v[1]} of {v[0]} came" if int(t[:2]) < 17 else "due")
                    expect(box.locator("[data-muggu-week]")).to_contain_text(f"{came} came")
                pg.get_by_role("button", name="Quick follow up").click()
                assert "rgba" not in pg.locator("dialog[open]").evaluate("e => getComputedStyle(e).backgroundColor")
            pg.context.close()
        print("ok", look)

    # The front desk keeps the dashboard it knows, and can pick Glass.
    desk = sql("select u.email from auth.users u join staff s on s.user_id = u.id where s.role = 'front_desk' and s.active limit 1")
    if desk:
        pg = open_as(browser, desk, at(17, 10))
        expect(pg.get_by_role("heading", name="Dashboard")).to_be_visible(timeout=15000)
        expect(pg.locator("[data-look-page=glass]")).to_have_count(0)
        errors_before = len(errors)
        pg.locator("main [data-look-button]:visible, header [data-look-button]:visible").first.click()
        pg.locator("[data-look-pick=glass]").click()
        expect(pg.locator("[data-glass-strip]")).to_be_visible(timeout=15000)
        pg.screenshot(path=str(OUT / "8-desk.png"))
        assert len(errors) == errors_before, errors[errors_before:]
        pg.context.close()
        print("ok front desk")

    # A day with nobody down to train.
    sql("update batches set active = false")
    pg = open_as(browser, "shaanfitnessgym@gmail.com", at(11))
    expect(pg.get_by_text("No one is down to train today.")).to_be_visible(timeout=15000)
    expect(pg.locator("[data-glass-strip]")).to_have_count(0)
    pg.screenshot(path=str(OUT / "9-empty.png"))
    sql("update batches set active = true")
    browser.close()

if errors:
    print("ERRORS:\n" + "\n".join(errors[:20]))
    sys.exit(1)
print("looks ok")
