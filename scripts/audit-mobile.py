"""Phone audit: visits every page each role can open, on a 360 px wide phone, and lists what's wrong.

For each page: content wider than the screen (and the element that sticks out), page errors, console errors and failed
requests. Pages come from each role's own menu (every group opened) plus the member app's pages.
Usage: python3 scripts/audit-mobile.py <base-url> <out-dir> [role ...]   (roles: owner desk coach member)
Writes <out-dir>/report.json and a screenshot per page."""
import json
import re
import subprocess
import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

from playwright.sync_api import sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "/tmp/audit-mobile")
ROLES = sys.argv[3:] or ["owner", "desk", "coach", "member"]
import os
WIDTH = int(os.environ.get("AUDIT_WIDTH", "360"))
SCALE = float(os.environ.get("AUDIT_TEXT", "1"))
BIG = os.environ.get("AUDIT_BIG", "1") == "1"   # also check each page at 360 px with text at 125%   # >1: every text larger, like a phone's large-font setting
LOGIN = {
    "owner": ("shaanfitnessgym@gmail.com", "/dashboard"),
    "desk": ("desk@example.com", "/dashboard"),
    "coach": ("coach@example.com", "/coach"),
    "member": ("member@example.com", "/app"),
}
MEMBER_PAGES = ["/app", "/app/plan", "/app/plan?tab=diet", "/app/plan?tab=progress", "/app/community", "/app/community/me", "/app/chat",
                "/app/profile", "/app/analysis", "/app/appointments", "/app/attendance", "/app/book", "/app/challenges", "/app/coaches",
                "/app/contact", "/app/details", "/app/diary", "/app/feedback", "/app/free-plans", "/app/health-check", "/app/upgrade", "/app/recipe-maker", "/app/library",
                "/app/memberships", "/app/notices", "/app/notifications", "/app/orders", "/app/plans", "/app/recipes", "/app/refer",
                "/app/results", "/app/rules", "/app/store", "/app/tools", "/app/track", "/app/traffic", "/app/train", "/app/videos",
                "/app/wallet", "/more"]

SCALE_JS = """(k) => {
  if (k === 1 || document.documentElement.dataset.scaled === String(k)) return;
  const els = [...document.querySelectorAll('body, body *')];
  const sizes = els.map((el) => parseFloat(getComputedStyle(el).fontSize));
  els.forEach((el, i) => { el.style.setProperty('font-size', (sizes[i] * k).toFixed(2) + 'px', 'important'); });
  document.documentElement.dataset.scaled = String(k);
}"""
SPILL_JS = """() => {
  const out = [];
  for (const el of document.querySelectorAll('button, a, label, .chip, .tab, h1, h2, h3, th, dt, dd, summary, [role=tab], [role=radio]')) {
    const cs = getComputedStyle(el);
    if (cs.display === 'none' || cs.visibility === 'hidden' || cs.overflowX !== 'visible') continue;
    const r = el.getBoundingClientRect();
    if (r.width < 1 || r.height < 1) continue;
    if (el.scrollWidth > el.clientWidth + 2 && el.clientWidth > 0) {
      const t = (el.innerText || el.getAttribute('aria-label') || '').replace(/\\s+/g, ' ').trim().slice(0, 40);
      out.push(`${el.tagName.toLowerCase()} .${(el.getAttribute('class') || '').toString().slice(0, 60)} "${t}" (${el.scrollWidth} in ${el.clientWidth})`);
      if (out.length > 6) break;
    }
  }
  return out;
}"""
OVERFLOW_JS = """() => {
  const W = document.documentElement.clientWidth;
  const sw = Math.max(document.documentElement.scrollWidth, document.body.scrollWidth);
  const out = [];
  const desc = (el) => {
    const c = (el.getAttribute('class') || '').toString().slice(0, 90);
    const t = (el.innerText || el.getAttribute('aria-label') || '').replace(/\\s+/g, ' ').trim().slice(0, 50);
    return `${el.tagName.toLowerCase()}${el.id ? '#' + el.id : ''}${c ? ' .' + c : ''}${t ? ' "' + t + '"' : ''}`;
  };
  const clippedBy = (el) => {
    let p = el.parentElement;
    while (p && p !== document.body && p !== document.documentElement) {
      const ox = getComputedStyle(p).overflowX;
      if (ox !== 'visible') { const r = p.getBoundingClientRect(); if (r.right <= W + 1 && r.left >= -1) return true; }
      p = p.parentElement;
    }
    return false;
  };
  if (sw > W + 1) {
    for (const el of document.querySelectorAll('body *')) {
      const cs = getComputedStyle(el);
      if (cs.position === 'fixed' || cs.display === 'none' || cs.visibility === 'hidden') continue;
      const r = el.getBoundingClientRect();
      if (r.width < 1 || r.height < 1) continue;
      if (r.right <= W + 1 && r.left >= -1) continue;
      if (clippedBy(el)) continue;
      const p = el.parentElement; const pr = p ? p.getBoundingClientRect() : null;
      if (pr && (pr.right > W + 1 || pr.left < -1) && !clippedBy(p)) continue;   // its parent sticks out too: report the parent
      out.push({ el: desc(el), right: Math.round(r.right), left: Math.round(r.left), width: Math.round(r.width) });
      if (out.length > 8) break;
    }
  }
  return { W, sw, out };
}"""


def menu_links(page) -> list[str]:
    page.goto(BASE + "/menu")
    page.wait_for_selector('main nav[aria-label="Main"] a', timeout=20000)
    page.wait_for_timeout(500)
    for _ in range(8):
        n = page.evaluate("() => { const b = [...document.querySelectorAll('main nav[aria-label=\"Main\"] button[aria-expanded=\"false\"]')]; b.forEach((x) => x.click()); return b.length }")
        page.wait_for_timeout(250)
        if not n:
            break
    hrefs = page.locator('main nav[aria-label="Main"] a[href]').evaluate_all("els => els.map(e => e.getAttribute('href'))")
    seen, out = set(), []
    for h in hrefs:
        if h and h.startswith("/") and h not in seen and not h.startswith("/print"):
            seen.add(h)
            out.append(h)
    return out


def ids() -> dict[str, str]:
    def q(s: str) -> str:
        return subprocess.check_output(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-Atc", s]).decode().strip()
    return {"member": q("select id from members where email = 'member@example.com'")}


def audit_role(role: str) -> list[dict]:
    email, home = LOGIN[role]
    rows: list[dict] = []
    extra = ids()
    with sync_playwright() as p:
        browser = p.chromium.launch()
        ctx = browser.new_context(viewport={"width": WIDTH, "height": 780}, device_scale_factor=2, is_mobile=True, has_touch=True)
        page = ctx.new_page()
        page.route("**/rpc/booking_track", lambda r: r.fulfill(status=200, body="null", headers={"content-type": "application/json"}))
        cur: dict = {"errors": []}
        page.on("pageerror", lambda e: cur["errors"].append(f"pageerror: {str(e)[:200]}"))
        page.on("console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and cur["errors"].append(f"console: {m.text[:200]}"))
        page.on("response", lambda r: r.status >= 400 and "booking_track" not in r.url and "/auth/v1/token" not in r.url
                and cur["errors"].append(f"{r.status} {r.request.method} {r.url.split('?')[0][-90:]}"))
        page.goto(BASE + "/login")
        page.fill("#email", email)
        page.fill("#password", "local-test")
        page.get_by_role("button", name="Sign in").click()
        page.wait_for_url("**" + home, timeout=20000)
        if role == "member":
            pages = MEMBER_PAGES
        else:
            pages = [home, "/menu", "/more"] + menu_links(page)
            if role in ("owner", "desk"):
                pages += [f"/clients/{extra['member']}", f"/clients/{extra['member']}/subscriptions", f"/clients/{extra['member']}/workout",
                          f"/clients/{extra['member']}/tracking", f"/clients/{extra['member']}/follow-ups", f"/clients/{extra['member']}/wallet"]
            if role in ("coach",):
                pages += [f"/coach/clients/{extra['member']}", f"/coach/clients/{extra['member']}?tab=workout", f"/coach/clients/{extra['member']}?tab=diet"]
        seen = set()
        for i, path in enumerate(pages):
            if path in seen:
                continue
            seen.add(path)
            cur["errors"] = []
            try:
                page.goto(BASE + path, wait_until="domcontentloaded", timeout=20000)
                try:
                    page.wait_for_load_state("networkidle", timeout=6000)
                except Exception:  # noqa: BLE001
                    pass
                page.wait_for_timeout(500)
                if SCALE != 1:
                    page.evaluate(SCALE_JS, SCALE)
                    page.wait_for_timeout(150)
                ov = page.evaluate(OVERFLOW_JS)
                spill = page.evaluate(SPILL_JS)
                big = {"sw": 0, "W": 0, "out": []}
                big_spill: list[str] = []
                if BIG:
                    # The same page on a 360 px phone with the large-text setting (text 125%).
                    page.set_viewport_size({"width": 360, "height": 780})
                    page.wait_for_timeout(200)
                    page.evaluate(SCALE_JS, 1.25)
                    page.wait_for_timeout(200)
                    big = page.evaluate(OVERFLOW_JS)
                    big_spill = page.evaluate(SPILL_JS)
                    page.set_viewport_size({"width": WIDTH, "height": 780})
                name = re.sub(r"[^a-z0-9]+", "-", path.lower()).strip("-") or "home"
                shot = OUT / role / f"{i:03d}-{name[:60]}.png"
                shot.parent.mkdir(parents=True, exist_ok=True)
                page.screenshot(path=str(shot), full_page=True)
                rows.append({"role": role, "path": path, "final": page.url.replace(BASE, ""), "W": ov["W"], "sw": ov["sw"],
                             "overflow": ov["out"], "spill": spill, "big_sw": big["sw"], "big_W": big["W"], "big_overflow": big["out"], "big_spill": big_spill, "errors": list(dict.fromkeys(cur["errors"]))[:8], "shot": str(shot)})
            except Exception as e:  # noqa: BLE001
                rows.append({"role": role, "path": path, "final": "", "W": WIDTH, "sw": 0, "overflow": [], "spill": [], "big_sw": 0, "big_W": 0, "big_overflow": [], "big_spill": [], "errors": [f"failed: {str(e)[:200]}"], "shot": ""})
        browser.close()
    return rows


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    with ProcessPoolExecutor(max_workers=len(ROLES)) as ex:
        results = [r for rows in ex.map(audit_role, ROLES) for r in rows]
    (OUT / "report.json").write_text(json.dumps(results, indent=1))
    bad = [r for r in results if r["sw"] > r["W"] + 1 or r["errors"] or r["spill"] or r["big_sw"] > r["big_W"] + 1 or r["big_spill"]]
    print(f"pages: {len(results)}  with problems: {len(bad)}")
    for r in bad:
        print(f"- [{r['role']}] {r['path']}" + (f"  wide {r['sw']}px" if r["sw"] > r["W"] + 1 else ""))
        for o in r["overflow"][:3]:
            print(f"    overflow: {o['el']} (left {o['left']}, right {o['right']})")
        for x in r["spill"][:3]:
            print(f"    spills: {x}")
        if r["big_sw"] > r["big_W"] + 1:
            print(f"    large text: wide {r['big_sw']}px")
        for o in r["big_overflow"][:3]:
            print(f"    large text overflow: {o['el']} (right {o['right']})")
        for x in r["big_spill"][:3]:
            print(f"    large text spills: {x}")
        for e in r["errors"][:4]:
            print(f"    error: {e}")
