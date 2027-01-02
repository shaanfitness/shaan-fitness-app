"""Click-through of the doctor, physiotherapist, dietitian and partner apps (part 96) against the local test stack (fresh stack).
A client reports pain; the physio answers it and sets a limit; the coach's maker leaves those moves out; the client ticks their
home exercise, reads the note and the answer, in English and Telugu; the doctor decides; the dietitian sends a diet and has the
cook's note; the owner opens every app and puts someone on a client's care team; private notes stay private. Then every one of
the 18 styles on each app, phone and computer: page errors, anything wider than the screen, words too faint to read.
Usage: python3 scripts/e2e-care-apps.py <base-url> <out-dir>"""
import atexit
import subprocess
import sys
from pathlib import Path

from contrast import JS as CONTRAST
from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-care")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []
atexit.register(lambda: [print("PROBLEM", e) for e in dict.fromkeys(errors)])
WIDE = "() => document.documentElement.scrollWidth - document.documentElement.clientWidth"
LOOKS = ["glass", "dawn", "night", "pulse", "muggu", "forest", "clay", "relief", "coast", "bloom", "clinic", "volt", "aurora", "ember", "orbit", "ocean", "violet", "classic"]


def sql(q: str) -> str:
    return subprocess.check_output(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-v", "ON_ERROR_STOP=1", "-Atqc", q]).decode().strip()


ROHIT = sql("select id from members where email = 'member@example.com'")
STUDIO = sql(f"select studio_id from members where id = '{ROHIT}'")
DOC = sql("select id from staff where role = 'doctor' limit 1")
DOC_EMAIL = sql(f"select u.email from auth.users u join staff s on s.user_id = u.id where s.id = '{DOC}'")
# More clients, so the three homes have someone in every group.
sql(f"""insert into members (id, studio_id, first_name, last_name, phone) select ('00000000-0000-4000-8000-00000000d0' || lpad(i::text, 2, '0'))::uuid, '{STUDIO}', n, 'Test', '97033000' || lpad(i::text, 2, '0')
  from unnest(array['Lakshmi', 'Suresh', 'Anjali', 'Kiran', 'Divya', 'Ramesh', 'Sita']) with ordinality x(n, i)""")
OTHERS = sql("select string_agg(id::text, ',' order by id) from members where phone like '970330000%'").split(",")
sql(f"insert into care_team (studio_id, member_id, staff_id, role) select '{STUDIO}', m, '{DOC}', 'doctor' from unnest(string_to_array('{ROHIT},{','.join(OTHERS[:6])}', ',')::uuid[]) m")
for m, area, side, level, ago, seen in [(OTHERS[0], "lower_back", None, 7, 1, False), (OTHERS[1], "shoulder", "left", 4, 6, True), (OTHERS[2], "knee", "left", 3, 9, True)]:
    sql(f"insert into pain_reports (studio_id, member_id, area, side, feel, level, created_at, seen_at) values ('{STUDIO}', '{m}', '{area}', {f'{chr(39)}{side}{chr(39)}' if side else 'null'}, 'ache', {level}, now() - interval '{ago} days', {'now()' if seen else 'null'})")
for m, days in [(OTHERS[0], [0, 1, 2, 5]), (OTHERS[3], [1, 2]), (OTHERS[4], [0, 1, 2, 3, 4, 5])]:
    for o in days:
        sql(f"insert into food_logs (studio_id, member_id, date, meal, name, calories, protein, carbs, fats) values ('{STUDIO}', '{m}', app.today('{STUDIO}') - {o}, 'Lunch', 'Rice, dal and curd', 1450, 62, 190, 44)")
sql(f"insert into client_briefs (studio_id, member_id, conditions, injuries) values ('{STUDIO}', '{OTHERS[0]}', '{{hypertension,prediabetes}}', '[]') on conflict do nothing")


def watch(pg):
    pg.on("pageerror", lambda e: errors.append(f"pageerror {pg.url}: {e}"))
    pg.on("console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and errors.append(f"console {pg.url}: {m.text[:200]}"))
    pg.on("response", lambda r: r.status >= 400 and errors.append(f"{r.status} {r.request.method} {r.url[:160]}"))


def login(pg, email, home):
    pg.goto(BASE + "/login")
    pg.fill("#email", email)
    pg.fill("#password", "local-test")
    pg.get_by_role("button", name="Sign in").click()
    pg.wait_for_url("**" + home)


def shot(pg, name, full=True):
    pg.wait_for_timeout(900)
    pg.screenshot(path=str(OUT / f"{name}.png"), full_page=full)


with sync_playwright() as p:
    b = p.chromium.launch()
    phone = {"viewport": {"width": 390, "height": 844}, "device_scale_factor": 2}

    # 1. The client says their knee hurts ------------------------------------------------------------------------------------
    cm = b.new_context(**phone)
    mp = cm.new_page(); watch(mp)
    login(mp, "member@example.com", "/app")
    mp.locator("[data-care-card]").click()
    mp.wait_for_url("**/app/care")
    mp.locator("[data-report-pain]").click()
    send = mp.get_by_role("button", name="Send it")
    expect(send).to_be_disabled()
    mp.locator("[data-spot='chest']").first.click()
    expect(mp.get_by_role("link", name="Call 108")).to_be_visible()
    mp.locator("[data-spot='knee-right']").first.click()
    expect(mp.get_by_role("link", name="Call 108")).to_have_count(0)
    mp.locator("[data-feel='sharp']").click()
    mp.locator("[data-level='6']").click()
    mp.fill("#pn-doing", "Squats")
    shot(mp, "client-pain-form", False)
    send.click()
    expect(mp.locator("[data-my-pain='sent']")).to_contain_text("Sent, not read yet")
    assert sql(f"select area || side || level from pain_reports where member_id = '{ROHIT}'") == "kneeright6"

    # 2. The physio: sees it first, answers, sets a limit, gives an exercise, checks movement ---------------------------------
    sql(f"update staff set employee_type = 'Physiotherapist' where id = '{DOC}'")
    cp = b.new_context(**phone)
    pp = cp.new_page(); watch(pp)
    login(pp, DOC_EMAIL, "/care/physio")
    expect(pp.locator("[data-care-home='physio']")).to_be_visible()
    expect(pp.locator("[data-group='now']")).to_contain_text("Rohit")
    expect(pp.locator("[data-coach-notices]")).to_contain_text("pain reported, 6 out of 10")
    shot(pp, "physio-home")
    pp.locator("[data-body] [data-spot='knee-right']").first.click()
    expect(pp.locator("[data-group='now'] [data-care-row]")).to_have_count(1)
    pp.locator(f"[data-group='now'] [data-care-row='{ROHIT}'] a").first.click()
    expect(pp.locator("[data-story]")).to_contain_text("right knee, 6 out of 10")
    pp.get_by_label("Answer Rohit").fill("Stop squats until Thursday. Ice it tonight.")
    pp.get_by_role("button", name="Answer", exact=True).click()
    expect(pp.locator("[data-pain='seen']")).to_contain_text("Ice it tonight")
    pp.locator("[data-care-tab='plan']").click()
    pp.locator("[data-avoid='deep_knee']").click()
    pp.locator("[data-avoid='jumping']").click()
    pp.fill("#lim-note", "Nothing below a chair")
    pp.get_by_role("button", name="Set this limit").click()
    expect(pp.locator("[data-limit]")).to_contain_text("No deep knee bends")
    pp.get_by_role("button", name="Wall sit").click()
    pp.get_by_role("button", name="Add it").click()
    expect(pp.locator("[data-task]")).to_contain_text("Wall sit")
    shot(pp, "physio-plan")
    pp.locator("[data-care-tab='notes']").click()
    pp.locator("[data-move='squat-help']").click()
    pp.locator("[data-move='push-free']").click()
    pp.fill("#vn-private", "PRIVATE meniscus signs")
    pp.fill("#vn-shared", "Good work today. Keep walking.")
    pp.get_by_role("button", name="Save visit").click()
    expect(pp.locator("[data-visit='physio']")).to_contain_text("PRIVATE meniscus signs")
    pp.locator("[data-care-tab='now']").click()
    expect(pp.locator("[data-stamp='help']")).to_contain_text("Squat")
    shot(pp, "physio-client")
    pp.goto(BASE + f"/care/doctor/{ROHIT}")
    pp.wait_for_url(f"**/care/physio/{ROHIT}")
    pp.goto(BASE + f"/care/physio/{OTHERS[6]}")
    expect(pp.get_by_text("isn’t on your list")).to_be_visible()

    # 3. The coach: the limit is on the client's page, and the workout made now has no squats or jumps ------------------------
    cc = b.new_context(viewport={"width": 1280, "height": 900})
    co = cc.new_page(); watch(co)
    login(co, "coach@example.com", "/coach")
    sql(f"update members set trainer_id = (select id from staff where user_id = (select id from auth.users where email = 'coach@example.com') and role = 'coach' limit 1) where id = '{ROHIT}'")
    co.goto(BASE + f"/coach/clients/{ROHIT}?tab=care")
    expect(co.locator("[data-limits-on]")).to_contain_text("Deep knee bends")
    expect(co.locator("[data-coach-care]")).to_contain_text("Ice it tonight")
    assert "PRIVATE" not in co.content()
    shot(co, "coach-care")
    co.locator("[data-coach-tab='workout']").click()
    co.locator("[data-generate-workout]").click()
    co.wait_for_timeout(2500)
    shot(co, "coach-workout")
    moves = [x.get_attribute("data-item") or "" for x in co.locator("[data-item]").all()]
    assert len(moves) >= 4, f"no workout was made: {moves}"
    bad = [x for x in moves if any(w in x.lower() for w in ["squat", "leg press", "jump", "burpee", "thruster"])]
    assert not bad, f"the limit didn't hold: {bad}"
    # And without the limit the same maker does use them, so the check above means something.
    sql(f"update care_limits set lifted_at = now() where member_id = '{ROHIT}'")
    co.reload()
    co.locator("[data-generate-workout]").click()
    co.wait_for_timeout(2500)
    free = [x.get_attribute("data-item") or "" for x in co.locator("[data-item]").all()]
    assert any("squat" in x.lower() or "leg press" in x.lower() for x in free), f"no knee bends even without a limit: {free}"
    sql(f"update care_limits set lifted_at = null where member_id = '{ROHIT}'")
    co.locator("[data-coach-tab='brief']").click()
    co.get_by_role("button", name="Save").first.click()
    co.wait_for_timeout(800)
    assert "limit" not in sql(f"select coalesce((select injuries::text from client_briefs where member_id = '{ROHIT}'), '')"), "a limit was saved as an injury"

    # 4. The client again: the answer, the limit, the exercise ticked, the note, and Telugu -------------------------------------
    mp.goto(BASE + "/app/care")
    expect(mp.locator("[data-my-pain='seen']")).to_contain_text("Ice it tonight")
    expect(mp.locator("[data-my-limit]")).to_contain_text("Deep knee bends")
    expect(mp.locator("[data-my-note]")).to_contain_text("Keep walking")
    mp.get_by_role("checkbox", name="Wall sit").click()
    expect(mp.locator("[data-my-task='done']")).to_contain_text("Done on 1 day this week")
    mp.reload()
    expect(mp.locator("[data-my-task='done']")).to_be_visible()
    assert "PRIVATE" not in mp.content()
    shot(mp, "client-care")
    mp.evaluate("localStorage.setItem('sf.lang', 'te')")
    mp.reload()
    shot(mp, "client-care-te")
    mp.evaluate("localStorage.removeItem('sf.lang')")

    # 5. The physio lifts the limit; the coach hears about it ----------------------------------------------------------------------
    pp.goto(BASE + f"/care/physio/{ROHIT}?tab=plan")
    expect(pp.locator("[data-task]")).to_contain_text("1 of 14 days")
    pp.locator("[data-lift]").click()
    expect(pp.locator("[data-limit]")).to_have_count(0)
    co.goto(BASE + f"/coach/clients/{ROHIT}")
    expect(co.locator("[data-coach-tab='care']")).to_be_visible()
    expect(co.locator("[data-limits-on]")).to_have_count(0)

    # 6. The doctor: one person at a time -------------------------------------------------------------------------------------------
    sql(f"update staff set employee_type = 'Doctor' where id = '{DOC}'")
    pp.goto(BASE + "/doctor")
    pp.reload()
    pp.goto(BASE + "/doctor")
    pp.wait_for_url("**/care/doctor")
    before = int(pp.locator("[data-triage]").get_attribute("data-triage"))
    assert before >= 2
    shot(pp, "doctor-home")
    first = pp.locator("[data-decide]").get_attribute("data-decide")
    pp.locator("[data-decision='approved_with_limits']").click()
    pp.locator("[data-save-decision]").click()
    expect(pp.get_by_text("Write the limits for the coach.")).to_be_visible()
    pp.locator(f"#why-{first}").fill("Heart rate under 140")
    pp.locator("[data-save-decision]").click()
    expect(pp.get_by_text("Decision saved")).to_be_visible()
    pp.wait_for_timeout(600)
    assert sql(f"select doctor_decision || '|' || doctor_limits from member_health where member_id = '{first}'") == "approved_with_limits|Heart rate under 140"

    # 7. The dietitian: the table, a diet, the cook's note -------------------------------------------------------------------------
    sql(f"update staff set employee_type = 'Dietitian' where id = '{DOC}'")
    pp.goto(BASE + "/more")
    pp.reload()
    pp.goto(BASE + "/doctor")
    pp.wait_for_url("**/care/dietitian")
    expect(pp.locator("[data-seat]").first).to_have_attribute("data-seat", "quiet")
    assert pp.locator("[data-seat='eating']").count() >= 3
    shot(pp, "dietitian-home")
    pp.goto(BASE + f"/care/dietitian/{ROHIT}?tab=diet")
    pp.locator("[data-generate-diet]").click()
    pp.wait_for_timeout(2500)
    shot(pp, "dietitian-diet")
    pp.locator("[data-send-diet]").click()
    pp.wait_for_timeout(2500)
    shot(pp, "dietitian-sent", False)
    assert sql(f"select count(*) from member_diets where member_id = '{ROHIT}' and active and assigned_by = '{DOC}'") == "1", "the diet wasn't sent"
    pp.reload()
    pp.locator("[data-cook-note] summary").click()
    expect(pp.locator("[data-cook-note] pre")).to_contain_text("నమస్తే")
    shot(pp, "dietitian-cook", False)

    # 8. The owner: every app, and who looks after a client --------------------------------------------------------------------------
    co2 = b.new_context(viewport={"width": 1280, "height": 900})
    ow = co2.new_page(); watch(ow)
    login(ow, "shaanfitnessgym@gmail.com", "/dashboard")
    ow.goto(BASE + "/apps")
    expect(ow.locator("[data-open-app]")).to_have_count(6)
    shot(ow, "owner-apps")
    for kind in ["doctor", "physio", "dietitian"]:
        ow.goto(BASE + f"/care/{kind}")
        expect(ow.locator(f"[data-care-home='{kind}']")).to_be_visible()
        expect(ow.get_by_role("heading", name="Every client")).to_be_visible()
    ow.goto(BASE + f"/care/physio/{ROHIT}?tab=notes")
    expect(ow.get_by_role("heading", name="Earlier visits")).to_be_visible()
    ow.wait_for_timeout(600)
    assert "PRIVATE" not in ow.content(), "the owner can read a private note"
    ow.goto(BASE + f"/clients/{OTHERS[6]}")
    box = ow.locator("[data-care-team] input").first
    expect(box).not_to_be_checked()
    box.click()
    ow.wait_for_timeout(800)
    assert sql(f"select count(*) from care_team where member_id = '{OTHERS[6]}' and staff_id = '{DOC}'") == "1"

    # 9. The partner app -----------------------------------------------------------------------------------------------------------------
    sql(f"insert into referral_partners (studio_id, member_id, kind, code, promo_code, active) values ('{STUDIO}', '{ROHIT}', 'influencer', 'rohit96', 'ROHITFIT', true)")
    mp.goto(BASE + "/app")
    mp.locator("[data-partner-card] , a[href='/partner']").first.click()
    mp.wait_for_url("**/partner")
    expect(mp.locator("[data-partner-headline]")).to_be_visible()
    shot(mp, "partner-home")
    for tab in ["share", "people", "you"]:
        mp.locator(f"[data-partner-tab='/partner/{tab}']").click()
        mp.wait_for_url(f"**/partner/{tab}")
        shot(mp, f"partner-{tab}")
    mp.goto(BASE + "/app/partner")
    mp.wait_for_url("**/partner")

    # 10. Every style, on each app ------------------------------------------------------------------------------------------------------
    plans = [(pp, "sf.look", [("dietitian", "/care/dietitian"), ("dietitian-client", f"/care/dietitian/{ROHIT}?tab=plan")]),
             (ow, "sf.look", [("dashboard", "/dashboard"), ("doctor", "/care/doctor"), ("physio", "/care/physio"), ("apps", "/apps")]),
             (co, "sf.look", [("coach", "/coach"), ("coach-client", f"/coach/clients/{ROHIT}?tab=care")]),
             (mp, "sf.look.client", [("care", "/app/care"), ("partner", "/partner")])]
    faint: dict[str, int] = {}
    for look in LOOKS:
        for pg, key, pages in plans:
            pg.evaluate("([k, v]) => localStorage.setItem(k, v)", [key, look])
            for name, path in pages:
                pg.goto(BASE + path)
                pg.wait_for_load_state("networkidle")
                pg.wait_for_timeout(500)
                worn = pg.evaluate("document.documentElement.dataset.look ?? 'classic'")
                if worn != look:
                    errors.append(f"{name}: asked for {look}, wears {worn}")
                over = pg.evaluate(WIDE)
                if over > 1:
                    errors.append(f"{name} in {look} is {over}px too wide")
                bg = pg.evaluate("getComputedStyle(document.documentElement).getPropertyValue('--color-ground').trim()")
                for w in pg.evaluate(CONTRAST, [bg]) or []:
                    errors.append(f"faint in {look} on {name}: {w}")
                    faint[look] = faint.get(look, 0) + 1
                if name in ("dashboard", "physio", "dietitian", "care", "partner"):
                    pg.screenshot(path=str(OUT / f"style-{look}-{name}.png"))
    b.close()

if errors:
    print(f"{len(set(errors))} problems")
    sys.exit(1)
print("Care apps: all checks passed")
