"""Draws the pictures that WhatsApp, Facebook and Google show when someone shares a page of the website (1200 x 630).
One for the studio (public/og.png) and one for each main page (public/og/<page>.png), in the website's own fonts.
Run it after changing a headline here: python3 scripts/make-og.py
The list of pages must match OG_PAGES in src/site/seo.ts (checked below)."""
import base64
import io
import re
import sys
from pathlib import Path

from PIL import Image
from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parent.parent
PUBLIC = ROOT / "public"

# page: (headline, line under it). "|" breaks the headline.
CARDS = {
    "home": ("Semi-private|training studio", "Personal coaching in small numbers, in Kakinada"),
    "gym": ("A gym that|coaches you", "Godari Gunta, near D-Mart, Kakinada"),
    "semi": ("Semi-private|training", "Your own plan, a few people, one coach"),
    "personal": ("Personal|training", "One coach, and a plan written for you"),
    "group": ("Group|training", "Small coached batches, every rep corrected"),
    "weightLoss": ("Lose fat.|Keep it off.", "Strength, conditioning and home food"),
    "strength": ("Get|stronger", "Coached strength training in Kakinada"),
    "seniors": ("Strong|after 40", "Coached training at your own level"),
    "athletes": ("Train like|an athlete", "Strength, speed and power for your sport"),
    "assessment": ("The Shaan|Assessment", "Where every plan starts"),
    "plans": ("How our|fees work", "See your exact fee before you pay"),
    "dayclub": ("Day Club", "Self training at your own start time"),
    "timings": ("Gym|timings", "Monday to Saturday, early to late"),
    "coaches": ("Meet your|coaches", "The people who plan and coach your sessions"),
    "results": ("Real|results", "Shared by our members, with their permission"),
    "book": ("Book your|plan", "Answer a few questions, pick your time"),
    "contact": ("Visit the|studio", "5th Floor, PNR Enclave, near D-Mart, Kakinada"),
    "about": ("About|Shaan Fitness", "Coaching in small numbers, in Kakinada"),
}


def data(path: Path, mime: str) -> str:
    return f"data:{mime};base64,{base64.b64encode(path.read_bytes()).decode()}"


def html(title: str, line: str) -> str:
    lines = title.split("|")
    size = 118 if max(map(len, lines)) <= 11 else 96 if max(map(len, lines)) <= 14 else 84
    return f"""<!doctype html><meta charset=utf-8><style>
@font-face{{font-family:Lovelo;src:url({LOVELO})}}
@font-face{{font-family:Garet;src:url({GARET});font-weight:400}}
@font-face{{font-family:Garet;src:url({HEAVY});font-weight:800}}
*{{margin:0;box-sizing:border-box}}
body{{width:1200px;height:630px;overflow:hidden;color:#EEF0F7;font-family:Garet;
 background:radial-gradient(760px 520px at 100% 0%,rgba(47,93,255,.42),transparent 70%),radial-gradient(700px 480px at 78% 110%,rgba(232,40,59,.36),transparent 70%),#080C24}}
.in{{position:absolute;inset:64px 72px;display:flex;flex-direction:column;justify-content:space-between}}
h1{{font:400 {size}px/1.02 Lovelo;text-transform:uppercase;letter-spacing:-.005em}}
p{{font-size:34px;line-height:1.35;color:#C6CBE4;margin-top:26px}}
.foot{{display:flex;justify-content:space-between;align-items:center;font-size:26px;font-weight:800}}
.foot span:last-child{{color:#D9B97A;font-weight:400}}
img{{position:absolute;right:64px;top:56px;height:150px;width:auto}}
</style><img src="{LOGO}"><div class=in><div></div><div><h1>{'<br>'.join(lines)}</h1><p>{line}</p></div>
<div class=foot><span>Shaan Fitness, Kakinada</span><span>www.shaanfitness.com</span></div></div>"""


LOVELO = data(PUBLIC / "fonts/lovelo-black.woff2", "font/woff2")
GARET = data(PUBLIC / "fonts/garet-book.woff2", "font/woff2")
HEAVY = data(PUBLIC / "fonts/garet-heavy.woff2", "font/woff2")
LOGO = data(PUBLIC / "logo-mark-240.png", "image/png")

listed = re.search(r"OG_PAGES: PageId\[\] = \[(.*?)\]", (ROOT / "src/site/seo.ts").read_text())
pages = set(re.findall(r"'(\w+)'", listed.group(1))) if listed else set()
if pages != set(CARDS) - {"home"}:
    sys.exit(f"OG_PAGES in src/site/seo.ts and the cards here differ: {pages ^ (set(CARDS) - {'home'})}")

(PUBLIC / "og").mkdir(exist_ok=True)
with sync_playwright() as p:
    browser = p.chromium.launch()
    page = browser.new_page(viewport={"width": 1200, "height": 630})
    for key, (title, line) in CARDS.items():
        page.set_content(html(title, line))
        page.evaluate("document.fonts.ready")
        wide = page.evaluate("document.querySelector('h1').scrollWidth > document.querySelector('.in').clientWidth")
        if wide:
            sys.exit(f"{key}: the headline is too wide")
        # 256 colours: about a third of the size, so WhatsApp (which skips heavy pictures) always shows it.
        shot = Image.open(io.BytesIO(page.screenshot())).convert("RGB")
        shot.quantize(256, dither=Image.Dither.FLOYDSTEINBERG).save(PUBLIC / ("og.png" if key == "home" else f"og/{key}.png"), optimize=True)
    browser.close()
print(f"{len(CARDS)} share pictures")
