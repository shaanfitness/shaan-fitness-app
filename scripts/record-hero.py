"""Records the 3D logo hero as still frames along its scroll, at full quality, for the devices that can't run the live
3D (no WebGL 2, no graphics chip, or too slow): the website plays these frames with the scroll instead (hero/sequence.ts).
Run against the local site (npx vite), after any change to the 3D scene:
  python3 scripts/record-hero.py http://127.0.0.1:5173 /tmp/hero-rec [frames] && rm -rf public/hero && cp -r /tmp/hero-rec public/hero
(Write outside public/ first: the local site reloads the page whenever a file there changes.)
Writes portrait (phones) and landscape (computers, tablets) frames as WebP, and index.json with their sizes."""
import io, json, sys, time
from pathlib import Path
from PIL import Image
from playwright.sync_api import sync_playwright

BASE = sys.argv[1]
OUT = Path(sys.argv[2])
FRAMES = int(sys.argv[3]) if len(sys.argv) > 3 else 96
SETS = {'portrait': (720, 1560), 'landscape': (1600, 900)}
QUALITY = 80
HIDE = """
.sf-head, .sf-dock, .sf-cine-hud, .sf-cine-copy, .sf-cine-foot, .sf-cine-vignette, .sf-cine-cue, .sf-loader, .sf-skip, .sf-progress { visibility: hidden !important; }
.sf-cine-poster { display: none !important; }
.sf-cine-canvas { opacity: 1 !important; transition: none !important; }
html[data-intro='1'] body::before { display: none !important; }
"""

with sync_playwright() as p:
    b = p.chromium.launch(args=['--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist', '--enable-webgl'])
    index = {'frames': FRAMES, 'v': int(time.time()), 'sets': {}}
    for name, (w, h) in SETS.items():
        ctx = b.new_context(viewport={'width': w, 'height': h}, device_scale_factor=1)
        ctx.add_init_script("window.__sfFixedQuality = true; window.__sfRecord = true; try { sessionStorage.setItem('sf.intro', '1') } catch (e) {}")
        ctx.route('**/rpc/booking_track', lambda r: r.fulfill(status=200, content_type='application/json', body='null'))
        pg = ctx.new_page()
        pg.goto(BASE + '/?fx=3d', wait_until='load')
        pg.wait_for_function('window.__sfEmblem', timeout=60000)
        pg.add_style_tag(content=HIDE)
        pg.evaluate('window.scrollTo(0, 0)')
        pg.wait_for_timeout(6000)          # shaders compiled, first frame drawn
        d = OUT / name
        d.mkdir(parents=True, exist_ok=True)
        total = 0
        for i in range(FRAMES):
            prog = i / (FRAMES - 1)
            pg.evaluate(f'window.__sfEmblem.setProgress({prog})')
            pg.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))')
            png = pg.screenshot(clip={'x': 0, 'y': 0, 'width': w, 'height': h})
            im = Image.open(io.BytesIO(png)).convert('RGB')
            f = d / f'{i:03d}.webp'
            im.save(f, 'WEBP', quality=QUALITY, method=6)
            total += f.stat().st_size
        index['sets'][name] = {'width': w, 'height': h, 'bytes': total}
        print(name, FRAMES, 'frames,', round(total / 1e6, 2), 'MB')
        ctx.close()
    (OUT / 'index.json').write_text(json.dumps(index))
    b.close()
