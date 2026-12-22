"""Click-through of part 80 on the local test stack (fresh stack): a bill made at the desk gets the client's own receipt
link (the WhatsApp has it; the link opens the bill without signing in; Payments Details copies it); WhatsApp isn't
connected here, so the bill message waits in "WhatsApp messages are waiting" on the dashboard, and one tap sends it from
this device and takes it off the list; WhatsApp settings shows the three choices with "This app's messages" on.
Usage: python3 scripts/e2e-messages-work.py <base-url> <out-dir>"""
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "/tmp/shots-msgwork")
OUT.mkdir(parents=True, exist_ok=True)
STUDIO = "00000000-0000-4000-8000-000000000001"
errors: list[str] = []
step = 0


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


ROHIT = sql("select id from members where email = 'member@example.com'")
PLAN = sql(f"select id from plans where studio_id = '{STUDIO}' and kind = 'gym' and active order by name limit 1")
DESK = sql(f"select id from staff where studio_id = '{STUDIO}' and role = 'front_desk' and deleted_at is null order by created_at limit 1")
SUB = "00000000-0000-4000-8000-0000000080c1"
sql(f"""insert into subscriptions (id, studio_id, member_id, plan_id, kind, invoice_no, invoice_date, start_date, base_end_date, selling_price, bill_rep_id)
  values ('{SUB}', '{STUDIO}', '{ROHIT}', '{PLAN}', 'gym', 'E2E/080', app.today('{STUDIO}'), app.today('{STUDIO}'), app.today('{STUDIO}') + 30, 2500, '{DESK}')""")
sql(f"insert into payments (studio_id, member_id, subscription_id, receipt_no, receipt_date, amount, mode) values ('{STUDIO}', '{ROHIT}', '{SUB}', 'E2E/R080', app.today('{STUDIO}'), 2000, 'UPI')")
TOKEN = sql(f"select token from bill_links where subscription_id = '{SUB}'")
assert len(TOKEN) >= 32, TOKEN
body = sql(f"select body from messages where dedupe_key = 'bill:{SUB}' and channel = 'whatsapp'")
assert f"/receipt/{TOKEN}" in body, body
# WhatsApp isn't connected here: the message has been waiting a few minutes.
sql(f"update messages set created_at = now() - interval '5 minutes' where dedupe_key = 'bill:{SUB}'")

with sync_playwright() as p:
    b = p.chromium.launch()
    for vp, label in (({"width": 1366, "height": 900}, "computer"), ({"width": 390, "height": 844}, "phone")):
        sql(f"update messages set status = 'queued', by_hand_at = null, by_hand_by = null, error = null where dedupe_key = 'bill:{SUB}' and channel = 'whatsapp'")
        ctx = b.new_context(viewport=vp)
        page = ctx.new_page()
        watch(page)
        page.goto(BASE + "/login")
        page.fill("#email", "shaanfitnessgym@gmail.com")
        page.fill("#password", "local-test")
        page.get_by_role("button", name="Sign in").click()
        page.wait_for_url("**/dashboard")
        panel = page.locator("[data-by-hand]")
        expect(panel).to_be_visible(timeout=15000)
        item = panel.locator("[data-by-hand-item=bill]").first
        expect(item).to_contain_text("Receipt for a bill")
        expect(panel).to_contain_text("WhatsApp isn’t connected")
        href = item.locator("[data-send-by-hand]").get_attribute("href")
        assert href.startswith("https://wa.me/") and "receipt" in href, href
        shot(page, f"{label}-waiting", full=False)
        if label == "computer":
            ctx.route("https://wa.me/**", lambda r: r.fulfill(status=200, body="WhatsApp"))
            with ctx.expect_page() as popup:
                item.locator("[data-send-by-hand]").click()
            popup.value.close()
            expect(page.locator("[data-by-hand-item=bill]")).to_have_count(0, timeout=15000)
            assert sql(f"select status || '|' || (by_hand_at is not null) from messages where dedupe_key = 'bill:{SUB}' and channel = 'whatsapp'") == "sent|true"
            # Payments Details: copy the receipt link.
            page.goto(f"{BASE}/clients/{ROHIT}/payments/{SUB}")
            expect(page.locator("[data-copy-receipt-link]")).to_be_visible(timeout=15000)
            # WhatsApp settings: three choices, this app's messages on.
            page.goto(BASE + "/whatsapp/qr")
            expect(page.get_by_role("radio", name="This app’s messages", exact=False)).to_be_checked(timeout=15000)
            expect(page.get_by_role("radio", name="All automatic messages", exact=False)).not_to_be_checked()
            shot(page, "whatsapp-settings")
        ctx.close()
        # The client's link, without signing in.
        anon = b.new_context(viewport=vp)
        ap = anon.new_page()
        watch(ap)
        ap.goto(f"{BASE}/receipt/{TOKEN}")
        doc = ap.locator("[data-bill-link]")
        expect(doc).to_contain_text("E2E/080", timeout=15000)
        expect(doc).to_contain_text("Rohit Sharma")
        expect(doc).to_contain_text("E2E/R080")
        expect(doc).to_contain_text("Balance")
        expect(ap.get_by_role("button", name="Download PDF")).to_be_visible()
        shot(ap, f"{label}-receipt-link")
        ap.goto(f"{BASE}/receipt/{'x' * 40}")
        expect(ap.get_by_role("alert")).to_contain_text("isn’t valid", timeout=15000)
        anon.close()
    b.close()

bad = [e for e in errors if "favicon" not in e]
if bad:
    print("\n".join(bad[:20]))
    sys.exit(1)
print("e2e-messages-work: all good")
