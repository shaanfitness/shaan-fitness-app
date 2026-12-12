"""Chat (part 56) against the local test stack (fresh stack): a client messages their coach from the Chat tab, the
coach sees the count and replies, the client sees the reply and "Seen"; a client writes to another client who doesn't
follow him (a request), she accepts and replies; a message is deleted and another reported; the desk opens a chat from a
client's page; the owner turns member-to-member messages off.
Usage: python3 scripts/e2e-chat.py <base-url> <out-dir>"""
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-chat")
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
    pg.on("dialog", lambda d: d.accept())


def login(page, email, home):
    page.goto(BASE + "/login")
    page.fill("#email", email)
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url("**" + home)


# A second client with the app: Priya.
PRIYA = sql("select id from members where studio_id = '%s' and user_id is null and deleted_at is null and email is null "
            "and exists (select 1 from subscriptions s where s.member_id = members.id) order by first_name limit 1" % STUDIO)
sql(f"update members set first_name = 'Priya', last_name = 'Sharma' where id = '{PRIYA}'")
sql("insert into auth.users (id, email) values ('20000000-0000-4000-8000-0000000000c1', 'priya.chat@example.com') on conflict do nothing")
sql(f"update members set email = 'priya.chat@example.com' where id = '{PRIYA}'")
if not sql(f"select user_id from members where id = '{PRIYA}'"):
    sql(f"update members set user_id = '20000000-0000-4000-8000-0000000000c1' where id = '{PRIYA}'")
sql(f"update members set photo_url = coalesce(photo_url, studio_id || '/' || id || '/selfie-1.jpg'), date_of_birth = coalesce(date_of_birth, date '1995-03-01'), "
    "gender = coalesce(gender, 'female'), street1 = coalesce(street1, '2 Main Road'), city = coalesce(city, 'Kakinada'), pincode = coalesce(pincode, '533001'), "
    "emergency_first_name = coalesce(emergency_first_name, 'Lakshmi'), emergency_phone = coalesce(emergency_phone, '9848000222'), "
    f"emergency_relationship = coalesce(emergency_relationship, 'Mother') where id = '{PRIYA}'")
sql(f"insert into client_briefs (member_id, studio_id, checked_at, risk) values ('{PRIYA}', '{STUDIO}', now(), 'low') on conflict (member_id) do update set checked_at = now()")
ROHIT = sql("select id from members where email = 'member@example.com'")
assert sql(f"select app.center_setting('{STUDIO}', 'member_messages')") == "true", "members can message each other by default"

with sync_playwright() as p:
    browser = p.chromium.launch()
    phone = dict(viewport={"width": 390, "height": 844}, is_mobile=True, has_touch=True, device_scale_factor=2)
    rohit = browser.new_context(**phone).new_page()
    watch(rohit)
    login(rohit, "member@example.com", "/app")

    # The Chat tab, empty, offers the team.
    rohit.get_by_role("link", name="Chat").first.click()
    rohit.wait_for_url("**/app/chat")
    expect(rohit.locator("[data-chat-empty]")).to_be_visible()
    shot(rohit, "inbox-empty")
    rohit.locator("[data-chat-empty] button").click()
    picker = rohit.locator("[data-new-chat]")
    expect(picker).to_contain_text("Team")
    expect(picker).to_contain_text("Ravi Teja")
    shot(rohit, "picker")
    picker.locator("[data-chat-person]", has_text="Ravi Teja").click()
    rohit.wait_for_url("**/app/chat/with/**")
    expect(rohit.locator("[data-chat-hello]")).to_contain_text("Say hello to Ravi.")
    expect(rohit.locator("nav.fixed[aria-label='App']")).to_have_count(0)   # the tab bar steps aside
    rohit.locator("[data-chat-composer] textarea").fill("Hi coach, can I move Thursday's leg day to Friday?")
    rohit.locator("[data-chat-send]").click()
    rohit.wait_for_url("**/app/chat/*-*")
    expect(rohit.locator("[data-mine]")).to_have_count(1)
    expect(rohit.locator("[data-mine]")).to_contain_text("move Thursday")
    shot(rohit, "thread-sent")

    # The coach sees the count, opens it and replies.
    coach = browser.new_context(**phone).new_page()
    watch(coach)
    login(coach, "coach@example.com", "/coach")
    expect(coach.locator("[data-chat-badge]")).to_have_text("1", timeout=35000)
    coach.get_by_role("link", name="Chat").click()
    coach.wait_for_url("**/chat")
    row = coach.locator("[data-chat-row][data-unread]")
    expect(row).to_contain_text("Rohit")
    shot(coach, "coach-inbox")
    row.click()
    expect(coach.locator("[data-msg]")).to_contain_text("move Thursday")
    coach.locator("[data-chat-composer] textarea").fill("Yes, Friday 6 PM works.")
    coach.locator("[data-chat-send]").click()
    expect(coach.locator("[data-mine]")).to_contain_text("Friday 6 PM")
    expect(coach.locator("[data-chat-badge]")).to_have_count(0)
    shot(coach, "coach-thread")

    # The client sees the reply arrive, and that his message was seen.
    expect(rohit.locator("[data-msg]:not([data-mine])")).to_contain_text("Friday 6 PM", timeout=10000)
    expect(rohit.locator("[data-chat-log]")).to_contain_text("Seen")
    shot(rohit, "thread-reply")

    # Client to client: a request, since Priya doesn't follow Rohit.
    rohit.goto(BASE + "/app/chat")
    rohit.locator("[data-chat-new]").click()
    picker = rohit.locator("[data-new-chat]")
    picker.locator("input").fill("Priya")
    picker.locator("[data-chat-person]", has_text="Priya S.").click()
    rohit.locator("[data-chat-composer] textarea").fill("Hey Priya, are you in the 6 PM batch?")
    rohit.locator("[data-chat-send]").click()
    expect(rohit.locator("[data-chat-pending]")).to_contain_text("up to 3 messages")
    shot(rohit, "request-sent")

    priya = browser.new_context(**phone).new_page()
    watch(priya)
    login(priya, "priya.chat@example.com", "/app")
    expect(priya.locator("nav.fixed [data-chat-badge]")).to_have_text("1", timeout=35000)
    priya.goto(BASE + "/app/chat")
    priya.locator("[data-chat-tab='requests']").click()
    priya.locator("[data-chat-list='requests'] [data-chat-row]").click()
    banner = priya.locator("[data-chat-request]")
    expect(banner).to_contain_text("Rohit wants to send you a message")
    expect(priya.locator("[data-chat-composer]")).to_have_count(0)
    shot(priya, "request")
    banner.locator("[data-chat-accept]").click()
    expect(priya.locator("[data-chat-composer]")).to_be_visible()
    priya.locator("[data-chat-composer] textarea").fill("Yes! See you there.")
    priya.locator("[data-chat-send]").click()
    expect(priya.locator("[data-mine]")).to_contain_text("See you there")
    assert sql("select count(*) from dm_threads where accepted") == "2"

    # Rohit deletes a message he regrets; Priya reports the other.
    expect(rohit.locator("[data-chat-pending]")).to_have_count(0, timeout=10000)
    rohit.locator("[data-chat-composer] textarea").fill("Oops, wrong chat")
    rohit.locator("[data-chat-send]").click()
    oops = rohit.locator("[data-mine]", has_text="Oops, wrong chat")
    expect(oops).to_have_count(1)
    rohit.wait_for_timeout(500)
    oops.locator("button").dispatch_event("contextmenu")
    rohit.locator("[data-chat-delete-msg]").click()
    expect(rohit.locator("[data-mine]", has_text="Message deleted")).to_have_count(1, timeout=10000)
    assert sql("select count(*) from dm_messages where deleted_at is not null and body = 'Oops, wrong chat'") == "1"
    expect(priya.locator("[data-msg]", has_text="Message deleted")).to_have_count(1, timeout=10000)
    priya.locator("[data-msg]:not([data-mine])", has_text="6 PM batch").locator("button").dispatch_event("contextmenu")
    priya.locator("[data-chat-report]").click()
    priya.locator("[data-chat-report-sheet] textarea").fill("Testing reports")
    priya.locator("[data-chat-report-sheet] button").click()
    expect(priya.get_by_text("The front desk will take a look")).to_be_visible()
    assert sql("select count(*) from staff_alerts where kind = 'message' and title like 'Priya% reported a message from Rohit%'") == "1"

    # Profiles carry a Message button.
    priya.goto(BASE + "/app/community/me")
    rohit_key = sql(f"select app.person_key('{ROHIT}', null)")
    priya.goto(BASE + f"/app/community/p/{rohit_key}")
    expect(priya.locator("[data-message-person]")).to_be_visible()
    priya.locator("[data-message-person]").click()
    priya.wait_for_url(f"**/app/chat/with/{rohit_key}")
    expect(priya.locator("[data-msg]", has_text="See you there")).to_have_count(1)

    # The desk opens a chat from Rohit's page.
    desk = browser.new_context(viewport={"width": 1280, "height": 860}).new_page()
    watch(desk)
    login(desk, "desk@example.com", "/dashboard")
    desk.goto(BASE + f"/clients/{ROHIT}")
    desk.locator("[data-message-client]").click()
    desk.wait_for_url(f"**/chat/with/{rohit_key}")
    expect(desk.locator("[data-chat-with]")).to_contain_text("Rohit")
    desk.locator("[data-chat-composer] textarea").fill("Your renewal is due next week.")
    desk.keyboard.press("Enter")
    expect(desk.locator("[data-mine]")).to_contain_text("renewal is due")
    shot(desk, "desk-thread")
    expect(desk.locator("[data-messages-link]")).to_be_visible()

    # The owner turns member-to-member messages off; Rohit can still reach the team only.
    owner = browser.new_context(viewport={"width": 1280, "height": 860}).new_page()
    watch(owner)
    login(owner, "shaanfitnessgym@gmail.com", "/dashboard")
    owner.goto(BASE + "/centers/settings")
    group = owner.get_by_role("radiogroup", name="Members can message each other")
    expect(group.get_by_role("radio", name="Yes")).to_be_checked()
    group.get_by_role("radio", name="No").check()
    owner.get_by_role("button", name="Save").first.click()
    expect(owner.get_by_text("Fitness Center Settings saved")).to_be_visible()
    assert sql(f"select app.center_setting('{STUDIO}', 'member_messages')") == "false"
    rohit.goto(BASE + "/app/chat")
    expect(rohit.locator("[data-chat-row]")).to_have_count(3)
    rohit.locator("[data-chat-row]", has_text="Priya").click()
    expect(rohit.locator("[data-chat-cant]")).to_contain_text("turned off")
    rohit.goto(BASE + "/app/chat")
    rohit.locator("[data-chat-new]").click()
    picker = rohit.locator("[data-new-chat]")
    expect(picker).to_contain_text("Team")
    expect(picker).not_to_contain_text("Members")

    # On a computer.
    big = browser.new_context(viewport={"width": 1280, "height": 860}).new_page()
    watch(big)
    login(big, "member@example.com", "/app")
    big.goto(BASE + "/app/chat")
    expect(big.locator("[data-chat-row]")).to_have_count(3)
    shot(big, "desktop-inbox")
    big.locator("[data-chat-row]", has_text="Ravi").click()
    expect(big.locator("[data-msg]")).to_have_count(2)
    shot(big, "desktop-thread")
    browser.close()

real = [e for e in errors if "DB_BEHIND" not in e]
assert not real, "\n".join(real)
print("chat: ok")
