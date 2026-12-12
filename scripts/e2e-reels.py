"""Reels (part 57) against the local test stack (fresh stack), in Google Chrome (it has the H.264 encoder phones have).
The local stack has no file storage, so the test keeps uploads itself and serves them back. A member picks a 65-second
1080x1920 clip: the phone makes it 720x1280 and 60 seconds, much smaller, before upload. The reel shows in the feed, in
the Reels grid, and full screen (it plays; double-tap likes; comments); then it's deleted.
Usage: python3 scripts/e2e-reels.py <base-url> <out-dir> [clip.mp4]"""
import json
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-reels")
OUT.mkdir(parents=True, exist_ok=True)
CLIP = Path(sys.argv[3] if len(sys.argv) > 3 else "/tmp/reeltest/clip.mp4")
STUDIO = "00000000-0000-4000-8000-000000000001"
errors: list[str] = []
step = 0
stored: dict[str, tuple[bytes, str]] = {}


def sql(q: str) -> str:
    return subprocess.check_output(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-Atc", q]).decode().strip()


def shot(page, name):
    global step
    step += 1
    page.screenshot(path=str(OUT / f"{step:02d}-{name}.png"), full_page=False)


def storage(route):
    req = route.request
    url = req.url
    if req.method == "POST" and "/storage/v1/object/sign/" in url:
        body = json.loads(req.post_data or "{}")
        bucket = url.split("/object/sign/")[1].split("?")[0]
        return route.fulfill(status=200, content_type="application/json",
                             body=json.dumps([{"error": None, "path": p, "signedURL": f"/object/sign/{bucket}/{p}?token=t"} for p in body.get("paths", [])]))
    if req.method == "GET" and "/storage/v1/object/sign/" in url:
        path = url.split("/object/sign/")[1].split("?")[0].split("/", 1)[1]
        data, ctype = stored.get(path, (b"", "application/octet-stream"))
        return route.fulfill(status=200 if data else 404, content_type=ctype, body=data, headers={"accept-ranges": "none"})
    if req.method in ("POST", "PUT") and "/storage/v1/object/" in url:
        bucket, path = url.split("/storage/v1/object/")[1].split("?")[0].split("/", 1)
        raw, ctype = req.post_data_buffer or b"", req.headers.get("content-type", "")
        if ctype.startswith("multipart/form-data"):
            boundary = ctype.split("boundary=")[1].encode()
            for part in raw.split(b"--" + boundary):
                head, _, body = part.partition(b"\r\n\r\n")
                if b"filename" in head or b"Content-Type: image" in head or b"Content-Type: video" in head:
                    ctype = next((ln.split(b":", 1)[1].strip().decode() for ln in head.split(b"\r\n") if ln.lower().startswith(b"content-type")), "video/mp4")
                    raw = body.rsplit(b"\r\n", 1)[0]
        stored[path] = (raw, ctype)
        return route.fulfill(status=200, content_type="application/json", body=json.dumps({"Key": f"{bucket}/{path}", "Id": path}))
    return route.continue_()


sql(f"update studios set settings = jsonb_set(settings, '{{center}}', coalesce(settings->'center', '{{}}') || '{{\"auto_approve_community\": true}}') where id = '{STUDIO}'")
SRC = CLIP.stat().st_size

with sync_playwright() as p:
    browser = p.chromium.launch(executable_path="/usr/bin/google-chrome", args=["--autoplay-policy=no-user-gesture-required"])
    ctx = browser.new_context(viewport={"width": 390, "height": 844}, is_mobile=True, has_touch=True, device_scale_factor=2)
    ctx.route("**/storage/v1/object/**", storage)
    page = ctx.new_page()
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("console", lambda m: (m.type == "error" and "Failed to load resource" not in m.text and errors.append(f"console: {m.text[:200]}")) or (m.type in ("info", "warning") and print("console", m.type, m.text[:300])))
    page.on("dialog", lambda d: d.accept())
    page.goto(BASE + "/login")
    page.fill("#email", "member@example.com")
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url("**/app")
    page.goto(BASE + "/app/community")
    page.locator("[data-feed-tab='reels']").click()
    expect(page.locator("[data-reels-grid]")).to_be_visible()
    expect(page.locator("[data-reels-empty]")).to_be_visible()
    shot(page, "reels-empty")

    # Pick the clip: it's made small on the phone.
    page.locator("[data-new-reel]").click()
    comp = page.locator("[data-reel-composer]")
    comp.locator("input[type=file]").set_input_files(str(CLIP))
    expect(comp.locator("[data-reel-packing]")).to_be_visible(timeout=15000)
    shot(page, "packing")
    try:
        expect(comp.locator("[data-reel-preview]")).to_be_visible(timeout=240000)
    except AssertionError:
        shot(page, "stuck")
        print("composer:", comp.inner_text()[:600])
        print("\n".join(errors[-10:]))
        raise
    expect(comp).to_contain_text("Only the first 60 seconds are kept.")
    expect(comp.locator("[data-reel-sizes]")).to_contain_text("48 MB →")
    shot(page, "ready")
    comp.locator("textarea").fill("Deadlift day: 140 kg for 3")
    comp.locator("[data-share-reel]").click()
    expect(page.get_by_text("Your reel is up")).to_be_visible(timeout=60000)

    videos = {k: v for k, v in stored.items() if k.endswith(".mp4")}
    posters = {k: v for k, v in stored.items() if k.endswith(".jpg")}
    assert len(videos) == 1 and len(posters) == 1, f"one video and one still uploaded: {list(stored)}"
    vpath, (vbytes, vtype) = next(iter(videos.items()))
    assert vtype == "video/mp4", vtype
    (OUT / "uploaded.mp4").write_bytes(vbytes)
    info = json.loads(subprocess.check_output(["ffprobe", "-v", "error", "-show_entries", "stream=codec_name,width,height:format=duration", "-of", "json", str(OUT / "uploaded.mp4")]))
    vs = next(s for s in info["streams"] if s["codec_name"] == "h264")
    assert (vs["width"], vs["height"]) == (720, 1280), vs
    assert any(s["codec_name"] == "aac" for s in info["streams"]), "the sound is kept"
    dur = float(info["format"]["duration"])
    assert 59 <= dur <= 60.6, dur
    assert len(vbytes) < SRC / 3, f"made much smaller: {SRC} -> {len(vbytes)}"
    row = json.loads(sql("select json_build_object('t', media_type, 'm', media->0, 'b', body) from community_posts where media_type = 'video'"))
    assert row["t"] == "video" and row["m"]["w"] == 720 and row["m"]["h"] == 1280 and row["m"]["poster"].endswith(".jpg") and row["b"] == "Deadlift day: 140 kg for 3", row
    print(f"reel: {SRC / 1e6:.1f} MB -> {len(vbytes) / 1e6:.1f} MB, {vs['width']}x{vs['height']}, {dur:.1f} s")

    # In the grid and in the feed.
    tile = page.locator("[data-reel-tile]")
    expect(tile).to_have_count(1)
    expect(tile.locator("img")).to_have_js_property("naturalWidth", 720, timeout=10000)
    shot(page, "grid")
    page.locator("[data-feed-tab='all']").click()
    feed_reel = page.locator("[data-feed-reel]")
    expect(feed_reel).to_have_count(1)
    page.wait_for_function("() => { const v = document.querySelector('[data-feed-reel] video'); return v && !v.paused && v.currentTime > 0.2 }", timeout=15000)
    shot(page, "feed")

    # Full screen: it plays, double-tap likes, comments.
    feed_reel.locator("video").click()
    page.wait_for_url("**/app/community/reels?id=*")
    viewer = page.locator("[data-reels-viewer]")
    reel = viewer.locator("[data-reel][data-active]")
    expect(reel).to_contain_text("Deadlift day")
    page.wait_for_function("() => { const v = document.querySelector('[data-reel][data-active] video'); return v && !v.paused && v.currentTime > 0.3 }", timeout=15000)
    shot(page, "viewer")
    vid = reel.locator("video")
    vid.click()
    page.wait_for_timeout(80)
    vid.click()
    expect(reel.locator("[data-reel-like]")).to_have_attribute("aria-pressed", "true", timeout=5000)
    page.wait_for_timeout(500)
    assert sql("select count(*) from post_claps") == "1"
    reel.locator("[data-reel-comments]").click()
    sheet = page.locator("[data-comments]")
    sheet.locator("textarea").fill("Clean pull!")
    sheet.get_by_role("button", name="Send").click()
    expect(sheet).to_contain_text("Clean pull!", timeout=10000)
    page.keyboard.press("Escape")
    expect(reel.locator("[data-reel-comments]")).to_contain_text("1", timeout=10000)

    # Delete it.
    reel.get_by_role("button", name="More").click()
    page.locator("[data-reel-delete]").click()
    expect(viewer.locator("[data-reels-empty]")).to_be_visible(timeout=10000)
    assert sql("select count(*) from community_posts where media_type = 'video' and deleted_at is null") == "0"
    browser.close()

assert not errors, "\n".join(errors)
print("reels: ok")
