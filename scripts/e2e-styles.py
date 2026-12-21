"""Training styles and equipment (part 50) against the local test stack (fresh stack): the coach makes Rohit a Hyrox week
in a full gym (real stations, in blocks), takes the sled and SkiErg away (stand-ins, saying what they replace), saves the
gym's equipment, and sends it; Rohit sees the blocks in his plan, makes his own CrossFit week for a CrossFit box, and a
hybrid session in Train now.
Usage: python3 scripts/e2e-styles.py <base-url> <out-dir>"""
import re
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-styles")
OUT.mkdir(parents=True, exist_ok=True)
errors: list[str] = []
step = 0
STUDIO = "00000000-0000-4000-8000-000000000001"


def sql(q: str) -> str:
    return subprocess.check_output(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-Atc", q]).decode().strip()


def shot(page, name, full=True):
    global step
    step += 1
    page.screenshot(path=str(OUT / f"{step:02d}-{name}.png"), full_page=full)


def watch(pg):
    pg.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    pg.on("console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and errors.append(f"console: {m.text[:200]}"))
    pg.on("response", lambda r: r.status >= 400 and "booking_track" not in r.url and errors.append(f"{r.status} {r.request.method} {r.url[:160]}"))
    pg.on("dialog", lambda d: d.accept())


def login(page, email, home):
    page.route("**/rpc/booking_track", lambda r: r.fulfill(status=200, body="null", headers={"content-type": "application/json"}))
    page.goto(BASE + "/login")
    page.fill("#email", email)
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url("**" + home)


def toast(page, text):
    expect(page.locator('div[aria-live="polite"]').filter(has_text=text).first).to_be_visible(timeout=10000)


ROHIT = sql("select id from members where email = 'member@example.com'")
sql(f"delete from client_briefs where member_id = '{ROHIT}'")
# A fresh brief, with his health check done (part 51), so the app opens straight to his pages.
sql(f"insert into client_briefs (member_id, studio_id, checked_at, risk) select id, studio_id, now(), 'low' from members where id = '{ROHIT}'")
sql(f"update studios set settings = settings - 'training' where id = '{STUDIO}'")


def run(p):
    browser = p.chromium.launch()
    ctx = browser.new_context(viewport={"width": 390, "height": 844})
    page = ctx.new_page()
    watch(page)
    login(page, "coach@example.com", "/coach")
    page.goto(BASE + f"/coach/clients/{ROHIT}?tab=workout")
    studio = page.locator("[data-workout-studio]")
    goal = studio.locator("[data-goals-picker]")
    expect(goal).to_be_visible(timeout=20000)
    # The goals come in groups, with the new styles (and Body Recomposition).
    labels = goal.locator("[data-goal]").evaluate_all("els => els.map(e => e.textContent)")
    for x in ["Hybrid training", "Hyrox", "CrossFit", "Powerlifting", "Calisthenics", "Kettlebell", "Running", "Mobility and flexibility", "recomposition"]:
        assert any(x in l for l in labels), (x, labels)
    assert len(labels) == 25, len(labels)
    only_goal(studio, "hyrox")
    expect(studio.locator("[data-goal-how]")).to_contain_text("eight Hyrox stations")
    studio.locator('[data-kit-preset="gym"]').click()
    page.select_option("#ws-days", "4")
    studio.locator("[data-generate-workout]").click()
    blocks = studio.locator("[data-block]")
    expect(blocks.first).to_be_visible()
    texts = blocks.evaluate_all("els => els.map(e => e.textContent)")
    assert "Warm-up" in texts and any(t.startswith("Hyrox intervals") for t in texts) and any(t.startswith("Half race") for t in texts), texts
    names = studio.locator("[data-item]").evaluate_all("els => els.map(e => e.getAttribute('data-item'))")
    for x in ["Run", "SkiErg", "Sled push", "Sled pull", "Wall ball"]:
        assert x in names, (x, names)
    shot(page, "coach-hyrox-gym")

    # No sled, no SkiErg: stand-ins that say what they replace.
    studio.locator("[data-kit-items] summary").click()
    studio.locator('[data-kit-item="sled"]').click()
    studio.locator('[data-kit-item="skierg"]').click()
    studio.locator("[data-generate-workout]").click()
    names = studio.locator("[data-item]").evaluate_all("els => els.map(e => e.getAttribute('data-item'))")
    assert "Sled push" not in names and "SkiErg" not in names and "Wall drive" in names, names
    wall = studio.locator('[data-item="Wall drive"]').first
    expect(wall.get_by_placeholder("Your cue for this exercise (optional)")).to_have_value(re.compile(r"^Instead of: Sled push"))
    # This is what the gym has.
    studio.locator("[data-save-gym-kit]").click()
    toast(page, "Saved. Every workout maker")
    kit = sql(f"select settings->'training'->'kit' from studios where id = '{STUDIO}'")
    assert '"sled"' not in kit and '"skierg"' not in kit and '"rower"' in kit, kit
    page.fill("#ws-name", "Hyrox: 4 weeks")
    studio.locator("[data-send-workout]").click()
    toast(page, "Workout sent to Rohit")
    plan = sql(f"select p.id || '|' || p.goal from workout_plans p join member_workouts w on w.plan_id = p.id where w.member_id = '{ROHIT}' and w.active")
    pid, g = plan.split("|")
    assert g == "Hyrox", g
    assert sql(f"select count(distinct block) from workout_plan_items where plan_id = '{pid}' and block is not null") >= "4"
    assert sql(f"select count(*) from workout_plan_items where plan_id = '{pid}' and exercise_name = 'Wall drive' and notes like 'Instead of: Sled push%'") != "0"
    # The gym's equipment is now "Our gym".
    page.reload()
    expect(studio.locator('[data-kit-preset="gym"]')).to_contain_text("Our gym")
    ctx.close()

    # Rohit ---------------------------------------------------------------------------------------------------------------------
    ctx = browser.new_context(viewport={"width": 390, "height": 844})
    page = ctx.new_page()
    watch(page)
    login(page, "member@example.com", "/app")
    page.goto(BASE + "/app/plan?tab=workout")
    for d in range(1, 5):
        chip = page.get_by_role("tab", name=re.compile(rf"^Day {d}\b"))
        if chip.count():
            chip.first.click()
            if page.locator("[data-plan-block]").filter(has_text="Hyrox intervals").count():
                break
    pb = page.locator("[data-plan-block]")
    expect(pb.first).to_be_visible()
    texts = pb.evaluate_all("els => els.map(e => e.textContent)")
    assert "Warm-up" in texts, texts
    shot(page, "client-hyrox-plan")

    # His own CrossFit week, for a CrossFit box.
    page.locator("[data-own-cta='workout']").get_by_role("button").click()
    b = page.locator("[data-workout-builder]")
    only_goal(b, "crossfit")
    make_week(b, kit="box")
    expect(b.locator("[data-own-block]").first).to_be_visible()
    ob = b.locator("[data-own-block]").evaluate_all("els => els.map(e => e.textContent)")
    assert any(t.startswith("Metcon") for t in ob), ob
    shot(page, "own-crossfit")
    page.keyboard.press("Escape")

    # Train now: a hybrid session.
    page.goto(BASE + "/app/train")
    tr = page.locator("[data-deck=train]")
    tr.locator("[data-value=hybrid]").click()
    expect(tr).to_have_attribute("data-deck-at", "time")                     # a style with its own sessions skips "what to train"
    deck_to(tr, "kit")
    tr.get_by_role("button", name="Make my workout").click()
    expect(page.locator("[data-session-block]").first).to_be_visible()
    shot(page, "train-hybrid")
    ctx.close()
    browser.close()



def deck_to(dk, key, n=40):
    """Next, card by card, until the deck shows the card `key` (forms ask one card at a time)."""
    for _ in range(n):
        cur = dk.get_attribute("data-deck-at")
        if cur == key:
            return
        dk.locator("[data-deck-next]").click()
        expect(dk).not_to_have_attribute("data-deck-at", cur)
    raise AssertionError(f"the deck never reached {key}")


def make_week(b, kit=None):
    """The workout maker's cards (goals, level, days, equipment), then Make my week; or Make my week again once made."""
    dk = b.locator("[data-deck=workout]")
    if dk.count() == 0:
        b.locator("[data-make-plan]").click()
        return
    deck_to(dk, "kit")
    if kit:
        b.locator(f'[data-kit-preset="{kit}"]').click()
    dk.locator("[data-deck-next]").click()
    expect(b.locator("[data-own-item]").first).to_be_visible()


def only_goal(scope, g):
    """Leaves one goal picked in the goals picker (part 52: up to three)."""
    if scope.locator("[data-own-change]").count():
        scope.locator("[data-own-change]").click()
    pk = scope.locator("[data-goals-picker]").first
    b = pk.locator(f"[data-goal={g}]")
    expect(b).to_be_visible(timeout=20000)
    if b.get_attribute("aria-pressed") != "true":
        b.click()
    for other in pk.locator("[data-goal][aria-pressed=true]").evaluate_all("els => els.map(e => e.dataset.goal)"):
        if other != g:
            pk.locator(f"[data-goal={other}]").click()
    expect(pk.locator("[data-goal][aria-pressed=true]")).to_have_count(1)

with sync_playwright() as p:
    try:
        run(p)
    except Exception as e:  # noqa: BLE001
        print("FAILED:", e)
        errors.append(f"failed: {e}")
print("errors:", len(errors))
for e in errors[:15]:
    print(" ", e)
sys.exit(1 if errors else 0)
