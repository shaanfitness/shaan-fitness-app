"""Opens every page of the staff menu in each look and reports words that are hard to read (contrast under 4.5, or 3 for
large text), pages wider than the screen, and page errors. Against the local test stack.
Usage: python3 scripts/audit-looks.py <base-url> <out-dir> [look ...]"""
import re
import subprocess
import sys
from pathlib import Path

from contrast import JS
from playwright.sync_api import sync_playwright

BASE = sys.argv[1]
OUT = Path(sys.argv[2])
OUT.mkdir(parents=True, exist_ok=True)
LOOKS = sys.argv[3:] or ["glass", "pulse", "muggu"]
NAV = (Path(__file__).resolve().parent.parent / "src/nav.ts").read_text()
PATHS = list(dict.fromkeys(re.findall(r"p\('[^']+', '(/[^']+)'", NAV.replace('"', "'"))))
client = subprocess.check_output(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-Atc", "select id from member_overview where live_status = 'active' limit 1"]).decode().strip()
PATHS += ["/quick-billing", "/chat", "/more", "/menu", f"/clients/{client}", "/appointments", "/notifications"]
PATHS = [x for x in dict.fromkeys(PATHS) if ":" not in x]
# The lightest place on each look's background that words can land on.
GROUND = {"glass": ["#843A68", "#1E5E99", "#1A0F30"], "pulse": ["#0C0B0A"], "muggu": ["#7C1F17"]}
found: dict = {}
with sync_playwright() as p:
    b = p.chromium.launch()
    for look in LOOKS:
        ctx = b.new_context(viewport={"width": 1440, "height": 900}, locale="en-IN", timezone_id="Asia/Kolkata", reduced_motion="reduce")
        ctx.add_init_script(f"localStorage.setItem('sf.look', '{look}')")
        page = ctx.new_page()
        errs: list[str] = []
        page.on("pageerror", lambda e: errs.append(str(e)[:160]))
        page.goto(BASE + "/login")
        page.fill("#email", "shaanfitnessgym@gmail.com")
        page.fill("#password", "local-test")
        page.get_by_role("button", name="Sign in").click()
        page.wait_for_url("**/dashboard")
        for i, path in enumerate(PATHS):
            errs.clear()
            page.goto(BASE + path)
            try:
                page.wait_for_load_state("networkidle", timeout=6000)
            except Exception:
                pass
            page.wait_for_timeout(120)
            if page.evaluate("document.documentElement.dataset.look") != look:
                print("NO LOOK", look, path, page.url)
            for ratio, text, key in page.evaluate(JS, GROUND[look]):
                found.setdefault((look, key), [ratio, text, set()])[2].add(path)
            if errs:
                print("ERROR", look, path, errs[:2])
            page.screenshot(path=str(OUT / f"{look}-{i:03d}{path.split('?')[0].replace('/', '_')[:40]}.png"))
        page.set_viewport_size({"width": 390, "height": 844})
        for path in PATHS:
            page.goto(BASE + path)
            try:
                page.wait_for_load_state("networkidle", timeout=6000)
            except Exception:
                pass
            wide = page.evaluate("document.documentElement.scrollWidth")
            if wide > 391:
                print("WIDE", look, path, wide)
        print("done", look, len(PATHS), "pages")
        ctx.close()
    b.close()
for (look, key), (ratio, text, where) in sorted(found.items(), key=lambda x: float(x[1][0])):
    print(f"{look} {ratio} {text!r} [{key}] {len(where)} pages, {sorted(where)[0]}")
