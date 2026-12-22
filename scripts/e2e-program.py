"""Click-through of coach programs (part 74) against the local test stack (fresh stack): the owner sends the 8-week
fat-loss program to Rohit from the coach app; Rohit gets the welcome pop-up, runs today's session card by card
(check-in, sets with kg, reps and reps-left, the rest timer, a pain stop), saves it; a week later his squat targets
one more rep, and a session at the top of the range pops up "Level up!"; the coach sees it, sends a note in one tap
and picks a pain-free stand-in; Rohit gets the note as a pop-up and sees the stand-in. Phone and computer.
Usage: python3 scripts/e2e-program.py <base-url> <out-dir>"""
import re
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "/tmp/shots-program")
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


def deck_answer(page, deck, answers):
    """Answers a deck card by card: {card key: value of the choice to tap} (auto-advancing choices)."""
    dk = page.locator(f"[data-deck={deck}]")
    for _ in range(20):
        expect(dk).to_be_visible()
        cur = dk.get_attribute("data-deck-at")
        if cur not in answers:
            dk.locator("[data-deck-next]").click()
        else:
            dk.locator(f'[data-deck-pick="{cur}"][data-value="{answers[cur]}"]').click()
            if cur == list(answers)[-1]:
                if dk.count() and dk.get_attribute("data-deck-at") == cur:
                    dk.locator("[data-deck-next]").click()
                return
        page.wait_for_timeout(450)
        if dk.count() == 0:
            return


def close_pops(page, kinds=None, n=10):
    seen = []
    for _ in range(n):
        pop = page.locator("dialog[open][data-program-pop]")
        if pop.count() == 0:
            page.wait_for_timeout(400)
            if page.locator("dialog[open][data-program-pop]").count() == 0:
                break
            pop = page.locator("dialog[open][data-program-pop]")
        seen.append(pop.get_attribute("data-program-pop"))
        if pop.locator("[data-pop-option]").count():
            pop.locator("[data-pop-close]").click()
        else:
            pop.locator("[data-pop-close]").click()
        page.wait_for_timeout(250)
    return seen


def log_set(page, kg, reps, rir):
    row = page.locator("[data-current]").first
    if kg is not None:
        row.locator('[data-stepper="kg"] input').fill(str(kg))
    row.locator('[data-stepper="amt"] input').fill(str(reps))
    if rir is not None:
        row.locator(f'[data-rir="{rir}"]').click()
    row.locator("[data-set-done]").click()
    rest = page.locator("[data-rest]")
    if rest.count():
        rest.locator("[data-skip-rest]").click()


ROHIT = sql("select id from members where email = 'member@example.com'")
TODAY = sql(f"select app.today('{STUDIO}')")
sql(f"delete from program_runs where member_id = '{ROHIT}'")

with sync_playwright() as p:
    b = p.chromium.launch()
    for vp, label in (({"width": 1280, "height": 900}, "computer"), ({"width": 390, "height": 844}, "phone")):
        sql(f"delete from program_runs where member_id = '{ROHIT}'; delete from staff_alerts where kind = 'program'; delete from set_logs where member_id = '{ROHIT}'; update members set gender = 'male' where id = '{ROHIT}'")
        # The owner sends the program: Day 1 was yesterday, so today is Day 2 (Full Body A).
        ctx = b.new_context(viewport=vp)
        page = ctx.new_page()
        watch(page)
        login(page, "shaanfitnessgym@gmail.com", "/dashboard")
        page.goto(f"{BASE}/coach/clients/{ROHIT}?tab=program")
        # Rohit is a man: the coach's women's program isn't offered to him.
        assign = page.locator("[data-program-assign]")
        expect(assign.locator('[data-library="aes6"]')).to_be_visible(timeout=15000)
        expect(assign.locator('[data-library="ffl8"]')).to_have_count(0)
        expect(assign.locator("[data-hidden-programs]")).to_contain_text("for women")
        shot(page, f"{label}-coach-assign")
        # (For this test he is recorded as a woman, to run the fat-loss program.)
        sql(f"update members set gender = 'female' where id = '{ROHIT}'")
        page.reload()
        page.locator('[data-program-assign] [data-assign="ffl8"]').click()
        send = page.locator("[data-program-send]")
        expect(send).to_be_visible()
        expect(send).to_contain_text("Made by Coach Sabir")
        send.locator("[data-start]").fill(sql(f"select (date '{TODAY}' - 1)::text"))
        send.locator("[data-note]").fill("Welcome, Rohit! Start light and log every set.")
        send.locator("[data-coach-notes]").fill("Coach only: watch the left knee.")
        shot(page, f"{label}-coach-send")
        send.locator("[data-send-program]").click()
        expect(page.locator("[data-program-run=ffl8]")).to_be_visible()
        expect(page.locator("[data-program-run=ffl8] h2").first).to_contain_text("Rohit’s 8-Week Female Fat Loss")   # his own program
        expect(page.locator("[data-coach-only]")).to_contain_text("left knee")
        shot(page, f"{label}-coach-run")
        ctx.close()

        # Rohit: the welcome pop-up, then today's session.
        ctx = b.new_context(viewport=vp)
        page = ctx.new_page()
        watch(page)
        login(page, "member@example.com", "/app")
        pop = page.locator("dialog[open][data-program-pop=start]")
        expect(pop).to_be_visible(timeout=10000)
        expect(pop).to_contain_text("Rohit’s 8-Week Female Fat Loss")
        shot(page, f"{label}-welcome-pop")
        assert "start" in close_pops(page)
        card = page.locator("[data-program-card]")
        expect(card).to_contain_text("Full Body A")
        card.click()
        intro = page.locator("[data-session-intro]")
        expect(intro).to_be_visible()
        shot(page, f"{label}-session-intro")
        intro.locator("[data-session-start]").click()
        deck_answer(page, "program-check", {"sleep": "3", "sore": "1", "energy": "3", "symptoms": "no"})
        expect(page.locator("[data-text-card]")).to_be_visible()   # warm-up
        page.locator("[data-text-card] [data-next]").click()
        blk = page.locator("[data-block='1']")
        expect(blk).to_contain_text("Squat")
        expect(blk.locator("[data-find-load]")).to_be_visible()
        log_set(page, 40, 8, 3)
        expect(blk.locator('[data-current] [data-stepper="kg"] input')).to_have_value("40")
        log_set(page, None, 8, 3)
        shot(page, f"{label}-block-squat")
        log_set(page, None, 8, 3)
        expect(blk.locator("[data-done]")).to_have_count(3)
        blk.locator("[data-next-block]").click()
        b2 = page.locator("[data-block='2']")
        expect(b2).to_have_attribute("data-mode", "straight")   # Week 1: accessory pairs as straight sets
        log_set(page, 10, 8, 3)
        # Pain in the pulldown: stop that move.
        b2.locator('[data-pain="f2-pulldown"]').click()
        page.locator("dialog[open] [data-pain-stop]").click()
        expect(b2.locator('[data-item="f2-pulldown"]')).to_contain_text("Stopped")
        shot(page, f"{label}-block-pair")
        for _ in range(8):
            nb = page.locator("[data-next-block]")
            if nb.count() == 0:
                break
            nb.click()
            page.wait_for_timeout(150)
        cool = page.locator("[data-text-card]")
        if cool.count():
            cool.locator("[data-next]").click()
        dk = page.locator("[data-deck=program-after]")
        dk.locator('[data-deck-pick="felt"][data-value="2"]').click()
        dk.locator("[data-deck-next]").click()
        expect(page.locator("[data-session-saved]")).to_be_visible(timeout=10000)
        close_pops(page)
        shot(page, f"{label}-saved")
        n_sets = sql(f"select count(*) from set_logs where member_id = '{ROHIT}' and program_session_id is not null")
        assert n_sets == "4", f"workout log sets: {n_sets}"
        assert sql(f"select count(*) from staff_alerts where kind = 'program' and title like '%pain%'") == "1", "pain alert"
        page.locator("[data-back-to-plan]").click()
        expect(page.locator("[data-program-day='2']")).to_have_attribute("data-status", "done")
        page.wait_for_timeout(800)
        assert page.locator("dialog[open][data-program-pop]").count() == 0, "a seen moment popped up again"
        # The weight carried on to the next sets.
        assert sql(f"select string_agg(kg::text, ',' order by set_no) from set_logs where member_id = '{ROHIT}' and ex_key = 'barbell back squat'") == "40.00,40.00,40.00", "squat kg" 
        shot(page, f"{label}-overview")

        # A week later: one more rep at the same weight; then every set at the top → Level up.
        sql(f"update program_runs set start_date = date '{TODAY}' - 8 where member_id = '{ROHIT}'")
        sql(f"update program_sessions set date = date '{TODAY}' - 7 where member_id = '{ROHIT}'")
        page.goto(f"{BASE}/app/program/2/2")
        page.locator("[data-session-start]").click()
        deck_answer(page, "program-check", {"sleep": "3", "sore": "0", "energy": "3", "symptoms": "no"})
        page.locator("[data-text-card] [data-next]").click()
        sq = page.locator("[data-block='1']")
        expect(sq.locator("[data-current]")).to_contain_text("9 reps")
        expect(sq.locator("[data-why=add]")).to_be_visible()
        for _ in range(3):
            log_set(page, None, 12, 3)
        for _ in range(9):
            nb = page.locator("[data-next-block]")
            if nb.count() == 0:
                break
            nb.click()
            page.wait_for_timeout(150)
        cool = page.locator("[data-text-card]")
        if cool.count():
            cool.locator("[data-next]").click()
        dk = page.locator("[data-deck=program-after]")
        dk.locator('[data-deck-pick="felt"][data-value="2"]').click()
        dk.locator("[data-deck-next]").click()
        expect(page.locator("dialog[open][data-program-pop=raise]")).to_be_visible(timeout=10000)
        expect(page.locator("dialog[open][data-program-pop=raise]")).to_contain_text("42.5")
        shot(page, f"{label}-level-up")
        close_pops(page)
        ctx.close()

        # The coach: the level-up with a note to send, and the pain to answer.
        ctx = b.new_context(viewport=vp)
        page = ctx.new_page()
        watch(page)
        login(page, "shaanfitnessgym@gmail.com", "/dashboard")
        page.goto(f"{BASE}/coach/clients")
        expect(page.locator("[data-program-updates]")).to_contain_text("Rohit")
        expect(page.locator("[data-program-chip]").first).to_contain_text("Week 2")
        page.goto(f"{BASE}/coach/clients/{ROHIT}?tab=program")
        needs = page.locator("[data-needs]")
        expect(needs.locator("[data-need=pain]")).to_be_visible()
        needs.locator("[data-need=pain] select").select_option("inverted-row")
        needs.locator("[data-need=pain] button:has-text('Use it')").click()
        page.locator("[data-motivate] [data-idea=raise]").first.click()
        expect(page.locator("[data-note-text]")).to_have_value(re.compile("Brilliant work"))
        shot(page, f"{label}-coach-motivate")
        page.locator("[data-send-note]").click()
        page.wait_for_timeout(800)
        page.locator("[data-coach-day='2'] [data-open-plan]").click()
        expect(page.locator("[data-plan-line=f2-squat]")).to_contain_text("42.5 kg")
        shot(page, f"{label}-coach-plan")
        # Made for Rohit alone: 4 sets of squats with a pause, and glute bridges added.
        page.locator("[data-plan-line=f2-squat] [data-edit-item]").click()
        ed = page.locator("[data-item-editor]")
        ed.locator("[data-ed-sets]").fill("4")
        ed.locator("[data-ed-cue]").fill("Pause one second at the bottom.")
        shot(page, f"{label}-coach-edit")
        ed.locator("[data-ed-save]").click()
        expect(page.locator("[data-plan-line=f2-squat]")).to_contain_text("4 sets", timeout=10000)
        expect(page.locator("[data-plan-line=f2-squat]")).to_contain_text("42.5 kg")   # the move kept its history
        page.locator("[data-add-item='2']").click()
        ed = page.locator("[data-item-editor]")
        ed.locator("[data-ed-move]").select_option("glute-bridge")
        expect(ed.locator("[data-ed-name]")).to_have_value("Glute bridge")
        ed.locator("[data-ed-save]").click()
        expect(page.locator("[data-coach-day='2']")).to_contain_text("Glute bridge", timeout=10000)
        expect(page.locator("[data-program-run=ffl8]")).to_contain_text("personalised")
        page.locator("[data-coach-day='2']").scroll_into_view_if_needed()
        shot(page, f"{label}-coach-personal")
        got = sql(f"select (select count(*) from jsonb_array_elements(program->'days'->1->'items') i where i->>'key' = 'f2-squat' and (i->>'sets')::int = 4) || ',' || ((program->'days'->1->'items') @> '[{{\"lib\":\"glute-bridge\"}}]')::text from program_runs where member_id = '{ROHIT}' and status = 'active'")
        assert got == "1,true", got
        ctx.close()

        # Rohit: the note pops up; the pulldown shows the stand-in.
        ctx = b.new_context(viewport=vp)
        page = ctx.new_page()
        watch(page)
        login(page, "member@example.com", "/app")
        expect(page.locator("dialog[open][data-program-pop=note]")).to_be_visible(timeout=10000)
        shot(page, f"{label}-note-pop")
        close_pops(page)
        page.goto(f"{BASE}/app/program/3/2")
        expect(page.locator("[data-session-intro]")).to_contain_text("Inverted row")   # the coach's pain-free stand-in
        expect(page.locator("[data-session-intro]")).to_contain_text("Glute bridge")   # added for him
        ctx.close()

    # Phase 1: Monday start, Wednesday's uneven superset, Saturday intervals waiting for clearance, Day 5 intervals.
    sql(f"delete from program_runs where member_id = '{ROHIT}'; update members set gender = 'male' where id = '{ROHIT}'")
    ctx = b.new_context(viewport={"width": 390, "height": 844})
    page = ctx.new_page()
    watch(page)
    login(page, "shaanfitnessgym@gmail.com", "/dashboard")
    page.goto(f"{BASE}/coach/clients/{ROHIT}?tab=program")
    page.locator('[data-program-assign] [data-assign="aes6"]').click()
    send = page.locator("[data-program-send]")
    send.locator("[data-start]").fill(sql(f"select (date '{TODAY}' - 7)::text"))
    send.locator('[data-flag="spo2"]').check()
    send.locator("[data-send-program]").click()
    expect(page.locator("[data-program-run=aes6]")).to_contain_text("Cardio clearance pending")
    monday = sql(f"select (date '{TODAY}' - 7 - (extract(isodow from date '{TODAY}' - 7)::int - 1))::text")
    assert sql(f"select start_date from program_runs where member_id = '{ROHIT}' and status <> 'ended'") == monday, "Phase 1 starts on a Monday"
    ctx.close()
    ctx = b.new_context(viewport={"width": 390, "height": 844})
    page = ctx.new_page()
    watch(page)
    login(page, "member@example.com", "/app")
    close_pops(page)
    page.goto(f"{BASE}/app/program/1/3")
    page.locator("[data-session-start]").click()
    deck_answer(page, "program-check", {"sleep": "3", "sore": "0", "energy": "3", "symptoms": "no"})
    page.locator("[data-text-card] [data-next]").click()
    for _ in range(3):
        page.locator("[data-next-block]").click()
        page.wait_for_timeout(150)
    d = page.locator("[data-block='4']")
    expect(d).to_have_attribute("data-mode", "superset")
    expect(d).to_contain_text("Cable lateral raise")
    log_set(page, 10, 13, 2)
    expect(d.locator('[data-item="a3-partials"] [data-current]')).to_be_visible()   # straight on to D2, set 1
    shot(page, "phase1-superset")
    page.goto(f"{BASE}/app/program/1/6")
    intro = page.locator("[data-session-intro]")
    expect(intro.locator("[data-session-start]")).to_be_visible()
    if True:
        intro.locator("[data-session-start]").click()
        dk = page.locator("[data-deck=program-check]")
        keys = []
        for _ in range(12):
            cur = dk.get_attribute("data-deck-at")
            keys.append(cur)
            if cur == "symptoms":
                break
            choice = {"sleep": "3", "sore": "0", "energy": "3", "legs": "no"}.get(cur)
            if choice:
                dk.locator(f'[data-deck-pick="{cur}"][data-value="{choice}"]').click()
                page.wait_for_timeout(450)
            else:
                dk.locator("[data-deck-next]").click()
                page.wait_for_timeout(250)
        assert "legs" in keys and "spo2" in keys, f"Saturday check-in: {keys}"
        dk.locator('[data-deck-pick="symptoms"][data-value="no"]').click()
        page.wait_for_timeout(450)
        if dk.count():
            dk.locator("[data-deck-next]").click()
        expect(page.locator("[data-hiit=easy]")).to_contain_text("cardio clearance")
        shot(page, "phase1-saturday")
    ctx.close()
    # Day 5 intervals, for someone used to them.
    sql(f"delete from program_runs where member_id = '{ROHIT}'")
    sql(f"insert into program_runs (studio_id, member_id, code, start_date, flags) values ('{STUDIO}', '{ROHIT}', 'ffl8', date '{TODAY}' - 4, '{{\"hiitReady\": true}}')")
    ctx = b.new_context(viewport={"width": 390, "height": 844})
    page = ctx.new_page()
    watch(page)
    login(page, "member@example.com", "/app")
    close_pops(page)
    page.goto(f"{BASE}/app/program/1/5")
    page.locator("[data-session-start]").click()
    deck_answer(page, "program-check", {"sleep": "3", "sore": "0", "energy": "3", "symptoms": "no"})
    h = page.locator("[data-hiit=intervals]")
    expect(h).to_contain_text("2 rounds")
    h.locator("[data-hiit-start]").click()
    expect(h.locator("[data-hiit-step='0']")).to_contain_text("Stationary bike")
    page.wait_for_timeout(1500)
    shot(page, "hiit-running")
    ctx.close()
    b.close()

if errors:
    print("\n".join(sorted(set(errors))[:30]))
    sys.exit(1)
print("coach programs: ok")
