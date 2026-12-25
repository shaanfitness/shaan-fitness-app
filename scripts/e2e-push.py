"""Click-through of part 86's phone notifications on the local test stack.
 - A client turns them on from the card on Home; Settings shows them on, with the kinds to choose and a test.
 - The owner turns them on from the dashboard; a door alert goes to their phone at once.
 - The service worker shows a pushed message as a notification (Chrome's DevTools deliver the push).
The browser's push service is stood in for (headless Chrome has none), and so is the website's relay (the local
database can't call out): it records what would be sent.
Usage: python3 scripts/e2e-push.py <base-url> <out-dir>"""
import json
import subprocess
import sys
import time
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "/tmp/shots-push")
OUT.mkdir(parents=True, exist_ok=True)
STUDIO = "00000000-0000-4000-8000-000000000001"
ROOT = Path(__file__).resolve().parent.parent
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
    pg.on("response", lambda r: r.status >= 400 and "booking_track" not in r.url and errors.append(f"{r.status} {r.request.method} {r.url[:160]}"))


def login(page, who, home):
    page.route("**/rpc/booking_track", lambda r: r.fulfill(status=200, body="null", content_type="application/json"))
    page.goto(BASE + "/login")
    page.fill("#email", who)
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url("**" + home)


# The push service stand-in: subscribe() gives an address at Google's push service with real-looking keys.
FAKE_PUSH = """
(() => {
  const b64u = (a) => btoa(String.fromCharCode(...a)).replace(/\\+/g, '-').replace(/\\//g, '_').replace(/=+$/, '')
  const p256dh = new Uint8Array(65); p256dh[0] = 4; for (let i = 1; i < 65; i++) p256dh[i] = i
  const auth = new Uint8Array(16).map((_, i) => i + 7)
  const KEY = 'e2e-push-sub'
  const make = (key) => ({
    endpoint: 'https://fcm.googleapis.com/fcm/send/e2e-' + (sessionStorage.getItem('e2e-id') || 'x'),
    options: { applicationServerKey: key },
    toJSON() { return { endpoint: this.endpoint, keys: { p256dh: b64u(p256dh), auth: b64u(auth) } } },
    async unsubscribe() { localStorage.removeItem(KEY); return true },
  })
  PushManager.prototype.subscribe = async function (o) {
    const k = o.applicationServerKey instanceof Uint8Array ? o.applicationServerKey.buffer : o.applicationServerKey
    localStorage.setItem(KEY, b64u(new Uint8Array(k))); return make(k)
  }
  PushManager.prototype.getSubscription = async function () {
    const k = localStorage.getItem(KEY); if (!k) return null
    const s = atob(k.replace(/-/g, '+').replace(/_/g, '/') + '==='.slice((k.length + 3) % 4))
    return make(Uint8Array.from(s, (c) => c.charCodeAt(0)).buffer)
  }
})()
"""

# The website relay stand-in, and part 86 on the stack.
subprocess.run(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-q", "-f", str(ROOT / "supabase/migrations/20261225000105_push.sql")],
               check=True, capture_output=True)
sql("""create table if not exists public.e2e_push_calls (path text, body jsonb, at timestamptz default clock_timestamp());
create or replace function app.push_http(p_studio uuid, p_path text, p_body text, p_timeout_ms int default 12000)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  insert into public.e2e_push_calls (path, body) values (p_path, p_body::jsonb);
  if p_path = '/push/keys' then
    return jsonb_build_object('status', 200, 'body', '{"public": "BEl62iUYgUivxIkv69yViEuiBIa-Ib9-SkvMeAtA3LFgDzkrxZJjSgSnfckjBJuBkr3qBUYIHBQFLXYp5Nksh8U", "private": "UUxI4O8-FbRouAevSmBQ6o18hgE4nSG3qwvJTfKc-ls"}');
  end if;
  return jsonb_build_object('status', 200, 'body', jsonb_build_object('results',
    (select jsonb_agg(jsonb_build_object('status', 201)) from jsonb_array_elements(p_body::jsonb->'messages') m))::text);
end $$""")
sql("truncate public.e2e_push_calls; delete from public.push_subscriptions; delete from public.push_prefs; delete from app.push_outbox; "
    f"delete from public.studio_secrets where studio_id = '{STUDIO}' and key like 'push_vapid_%'")
OWNER = sql("select id from auth.users where email = 'shaanfitnessgym@gmail.com'")
ROHIT_USER = sql("select user_id from members where email = 'member@example.com'")
ROHIT = sql("select id from members where email = 'member@example.com'")


def run(p):
    # Full Chromium in its new headless mode: the headless shell always says no to notifications.
    browser = p.chromium.launch(channel="chromium")

    # 1. A client turns notifications on from Home.
    mem = browser.new_context(viewport={"width": 390, "height": 844})
    mem.grant_permissions(["notifications"], origin=BASE)
    mem.add_init_script("sessionStorage.setItem('e2e-id', 'rohit');" + FAKE_PUSH)
    mp = mem.new_page()
    watch(mp)
    login(mp, "member@example.com", "/app")
    card = mp.locator("[data-push-prompt]")
    expect(card).to_be_visible(timeout=20000)
    shot(mp, "home-ask")
    card.locator("[data-push-on]").click()
    expect(card).to_have_count(0, timeout=15000)
    assert sql(f"select count(*) || ' ' || max(device) from push_subscriptions where user_id = '{ROHIT_USER}'").startswith("1 "), "subscription kept"
    assert sql("select count(*) from e2e_push_calls where path = '/push/keys'") == "1"

    # Settings: on, the kinds, a test.
    mp.goto(BASE + "/app/profile")
    st = mp.locator("[data-push-settings='on']")
    expect(st).to_be_visible(timeout=20000)
    expect(st.locator("[data-push-kind]")).to_have_count(2)
    st.locator("[data-push-kind='chat']").uncheck()
    expect(st.locator("[data-push-kind='chat']")).not_to_be_checked()
    time.sleep(0.8)
    assert sql(f"select off::text from push_prefs where user_id = '{ROHIT_USER}'") == "{chat}"
    st.locator("[data-push-test]").click()
    expect(st.get_by_text("Sent. It should show on this phone")).to_be_visible(timeout=15000)
    st.scroll_into_view_if_needed()
    shot(mp, "settings-on")
    sent = json.loads(sql("select body::text from e2e_push_calls where path = '/push/send' order by at desc limit 1"))
    assert sent["messages"][0]["payload"]["title"] == "Notifications are on" and sent["messages"][0]["endpoint"].endswith("/e2e-rohit"), sent

    # An app notification and a chat notice: the chat one is turned off.
    sql(f"insert into notifications (studio_id, member_id, title, body) values ('{STUDIO}', '{ROHIT}', 'Your plan starts tomorrow', 'See you at 6:15 AM.'), "
        f"('{STUDIO}', '{ROHIT}', 'New message from Sabir', 'Hi')")
    assert sql(f"select string_agg(kind, ',') from app.push_outbox where user_id = '{ROHIT_USER}' and sent_at is null") == "app"
    assert sql("select app.push_flush()") == "1"

    # The service worker shows a pushed message (Chrome's DevTools deliver it).
    cdp = mem.new_cdp_session(mp)
    regs = {}
    cdp.on("ServiceWorker.workerRegistrationUpdated", lambda e: [regs.__setitem__(r["scopeURL"], r["registrationId"]) for r in e["registrations"]])
    cdp.send("ServiceWorker.enable")
    mp.evaluate("navigator.serviceWorker.ready.then(() => true)")
    deadline = time.time() + 10
    while not regs and time.time() < deadline:
        mp.wait_for_timeout(200)
    reg_id = next(iter(regs.values()))
    cdp.send("ServiceWorker.deliverPushMessage", {"origin": BASE, "registrationId": reg_id,
                                                   "data": json.dumps({"title": "Open the door for Rohit", "body": "It didn't open.", "url": "/centers/biometric", "tag": "door", "urgent": True})})
    mp.wait_for_timeout(1500)
    shown = mp.evaluate("navigator.serviceWorker.ready.then(r => r.getNotifications()).then(l => l.map(n => ({title: n.title, tag: n.tag, keep: n.requireInteraction, url: n.data && n.data.url})))")
    assert any(n["title"] == "Open the door for Rohit" and n["tag"] == "door" and n["keep"] and n["url"] == "/centers/biometric" for n in shown), shown
    mem.close()

    # 2. The owner turns them on from the dashboard; the door alert comes at once.
    own = browser.new_context(viewport={"width": 1280, "height": 900})
    own.grant_permissions(["notifications"], origin=BASE)
    own.add_init_script("sessionStorage.setItem('e2e-id', 'owner');" + FAKE_PUSH)
    op = own.new_page()
    watch(op)
    login(op, "shaanfitnessgym@gmail.com", "/dashboard")
    card = op.locator("[data-push-prompt]")
    expect(card).to_be_visible(timeout=20000)
    shot(op, "dashboard-ask")
    card.locator("[data-push-on]").click()
    expect(card).to_have_count(0, timeout=15000)
    assert sql(f"select count(*) from push_subscriptions where user_id = '{OWNER}'") == "1"
    sql(f"select app.add_alert('{STUDIO}', 'door', null, 'Open the door for Rohit: it didn''t open', 'The door device hasn''t checked in since 6:02 AM.', '/centers/biometric', null)")
    door = json.loads(sql("select m::text from e2e_push_calls c, jsonb_array_elements(c.body->'messages') m where c.path = '/push/send' and m->'payload'->>'kind' = 'door' order by c.at desc limit 1"))
    assert door["urgency"] == "high" and door["payload"]["urgent"] is True and door["endpoint"].endswith("/e2e-owner"), door
    op.goto(BASE + "/more")
    st = op.locator("[data-push-settings='on']")
    expect(st).to_be_visible(timeout=20000)
    expect(st.locator("[data-push-kind]")).to_have_count(4)
    st.scroll_into_view_if_needed()
    shot(op, "owner-settings")
    st.locator("[data-push-switch]").click()
    expect(op.locator("[data-push-settings='off']")).to_be_visible(timeout=10000)
    assert sql(f"select count(*) from push_subscriptions where user_id = '{OWNER}'") == "0"
    own.close()
    browser.close()


with sync_playwright() as p:
    run(p)
if errors:
    print("\n".join(errors))
    sys.exit(1)
print("push: ok")
