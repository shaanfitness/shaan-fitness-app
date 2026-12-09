"""The community, like Instagram, against the local test stack (fresh stack). The local stack has no file storage, so
the test keeps uploaded pictures itself and serves them back (the app's calls are the real ones). A member posts three
photos (made small first), likes with a double tap, comments, adds a story and watches it, and edits their profile.
Usage: python3 scripts/e2e-social.py <base-url> <out-dir>"""
import json
import subprocess
import sys
from io import BytesIO
from pathlib import Path

from PIL import Image, ImageDraw
from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-social")
OUT.mkdir(parents=True, exist_ok=True)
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


def photo(name: str, color: tuple[int, int, int], size=(3024, 4032)) -> Path:
    img = Image.new("RGB", size, color)
    d = ImageDraw.Draw(img)
    for i in range(0, size[0], 120):
        d.line([(i, 0), (size[0] - i, size[1])], fill=(255, 255, 255), width=6)
    d.ellipse([size[0] // 4, size[1] // 4, size[0] * 3 // 4, size[1] // 2], outline=(20, 20, 20), width=30)
    p = OUT / name
    img.save(p, "JPEG", quality=95)
    return p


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
        data, ctype = stored.get(path, (b"", "image/webp"))
        return route.fulfill(status=200 if data else 404, content_type=ctype, body=data)
    if req.method in ("POST", "PUT") and "/storage/v1/object/" in url:
        bucket, path = url.split("/storage/v1/object/")[1].split("?")[0].split("/", 1)
        raw, ctype = req.post_data_buffer or b"", req.headers.get("content-type", "")
        if ctype.startswith("multipart/form-data"):   # supabase-js sends the file as form data: keep the file part
            boundary = ctype.split("boundary=")[1].encode()
            for part in raw.split(b"--" + boundary):
                head, _, body = part.partition(b"\r\n\r\n")
                if b"filename" in head or b"Content-Type: image" in head:
                    ctype = next((ln.split(b":", 1)[1].strip().decode() for ln in head.split(b"\r\n") if ln.lower().startswith(b"content-type")), "image/webp")
                    raw = body.rsplit(b"\r\n", 1)[0]
        stored[path] = (raw, ctype)
        return route.fulfill(status=200, content_type="application/json", body=json.dumps({"Key": f"{bucket}/{path}", "Id": path}))
    return route.continue_()


sql(f"update studios set settings = jsonb_set(settings, '{{center}}', coalesce(settings->'center', '{{}}') || '{{\"auto_approve_community\": true}}') where id = '{STUDIO}'")
PICS = [photo("red.jpg", (170, 40, 50)), photo("blue.jpg", (30, 60, 140)), photo("gold.jpg", (190, 150, 70))]
STORY = photo("story.jpg", (25, 25, 30), (1080, 1920))

with sync_playwright() as p:
    browser = p.chromium.launch()
    ctx = browser.new_context(viewport={"width": 390, "height": 844}, is_mobile=True, has_touch=True, device_scale_factor=2)
    ctx.route("**/storage/v1/object/**", storage)
    page = ctx.new_page()
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and errors.append(f"console: {m.text[:200]}"))
    page.goto(BASE + "/login")
    page.fill("#email", "member@example.com")
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url("**/app")

    # The tab bar has Community.
    page.get_by_role("link", name="Community").first.click()
    page.wait_for_url("**/app/community")
    expect(page.locator("[data-social]")).to_be_visible()

    # A post with three photos.
    page.locator("[data-new-post]").click()
    comp = page.locator("[data-composer='post']")
    comp.locator("input[type=file]").set_input_files([str(x) for x in PICS])
    expect(comp.locator("[data-preview]")).to_have_count(3)
    comp.locator("textarea").fill("Leg day done. 3 sets of squats at 80 kg!")
    comp.get_by_role("button", name="Share").click()
    post = page.locator("[data-post]").first
    expect(post).to_contain_text("Leg day done", timeout=15000)
    expect(post).to_contain_text("1/3")
    sizes = sorted(len(v[0]) for v in stored.values())
    assert len(sizes) == 3 and max(sizes) < 600_000, f"photos are made small before upload: {sizes}"
    assert all(v[1] in ("image/webp", "image/jpeg") for v in stored.values())
    expect(post.locator("img").first).to_have_js_property("naturalWidth", 1536, timeout=10000)   # 3024 x 4032 → 1536 x 2048
    shot(page, "feed-post")

    # Double tap to like.
    media = post.locator("[aria-roledescription='carousel']")
    media.dispatch_event("pointerup")
    page.wait_for_timeout(60)
    media.dispatch_event("pointerup")
    expect(post.locator("[data-likes]")).to_have_text("1 like", timeout=10000)
    expect(post.locator("[data-like]")).to_have_attribute("aria-pressed", "true")
    assert sql("select count(*) from post_claps") == "1"

    # A comment.
    post.get_by_role("button", name="Comment").click()
    sheet = page.locator("[data-comments]")
    sheet.locator("textarea").fill("Strong work!")
    sheet.get_by_role("button", name="Send").click()
    expect(sheet).to_contain_text("Strong work!", timeout=10000)
    page.keyboard.press("Escape")
    expect(post.get_by_role("button", name="View 1 comment")).to_be_visible(timeout=10000)

    # A story.
    page.locator("[data-add-story]").click()
    sc = page.locator("[data-composer='story']")
    sc.locator("input[type=file]").set_input_files(str(STORY))
    sc.locator("textarea").fill("Morning session")
    sc.get_by_role("button", name="Share").click()
    ring = page.locator("[data-ring]").first
    expect(ring).to_be_visible(timeout=10000)
    expect(ring).to_contain_text("Your story")
    shot(page, "stories-row")
    ring.click()
    viewer = page.locator("[data-story-viewer]")
    expect(viewer).to_be_visible()
    expect(viewer).to_contain_text("Morning session")
    expect(viewer.locator("img")).to_have_js_property("complete", True, timeout=10000)
    page.wait_for_timeout(700)   # the picture fades in
    expect(viewer).to_contain_text("0 views")   # their own view doesn't count
    shot(page, "story-viewer")
    viewer.get_by_role("button", name="Close").click()
    expect(viewer).to_have_count(0)
    assert sql("select count(*) from story_views") == "1"

    # The profile.
    page.goto(BASE + "/app/community/me")
    prof = page.locator("[data-profile]")
    me = sql("select id from members where email = 'member@example.com'")
    posts = sql(f"select count(*) from community_posts where author_member_id = '{me}' and status = 'active' and deleted_at is null and challenge_id is null")
    likes = sql(f"select count(*) from post_claps c join community_posts p on p.id = c.post_id where p.author_member_id = '{me}' and p.deleted_at is null")
    expect(prof.locator("[data-stat='posts']")).to_contain_text(posts)   # the demo data has one of his posts too
    expect(prof.locator("[data-stat='likes']")).to_contain_text(likes)
    prof.get_by_role("button", name="Edit profile").click()
    page.get_by_placeholder("Your goal, your sport, what keeps you going").fill("Training for my first 10K")
    page.get_by_role("button", name="Save").click()
    expect(prof).to_contain_text("Training for my first 10K", timeout=10000)
    expect(prof.locator("[data-grid] button")).to_have_count(int(posts))
    shot(page, "profile")

    # Share in one tap (stage 1): a personal best becomes a picture card, posted to the feed.
    sql(f"insert into set_logs (studio_id, member_id, date, ex_key, ex_name, part, set_no, kg, reps) values "
        f"('{STUDIO}', '{me}', app.today('{STUDIO}') - 1, 'barbell back squat', 'Barbell Back Squat', 'Quadriceps', 1, 100, 5)")
    before = len(stored)
    page.goto(BASE + "/app/analysis")
    page.locator("[data-bests] [data-share='best']").first.click()
    sheet = page.locator("[data-share-sheet]")
    expect(sheet.locator("[data-share-preview]")).to_have_js_property("naturalWidth", 1080, timeout=15000)
    shot(page, "share-card")
    sheet.locator("textarea").fill("100 kg squat!")
    sheet.locator("[data-share-post]").click()
    expect(page.get_by_text("Posted to the community")).to_be_visible(timeout=15000)
    assert len(stored) == before + 1, "the card was uploaded"
    assert sql(f"select count(*) from community_posts where author_member_id = '{me}' and body = '100 kg squat!' and jsonb_array_length(media) = 1") == "1"
    page.goto(BASE + "/app/community")
    expect(page.locator("[data-post]").first).to_contain_text("100 kg squat!", timeout=15000)
    shot(page, "share-posted")

    # Follow the owner (part 46): the Follow button and counts on the profile, then the Following feed.
    owner_key = sql(f"select app.person_key(null, id) from staff where studio_id = '{STUDIO}' and role = 'owner' order by created_at limit 1")
    owner_id = sql(f"select id from staff where studio_id = '{STUDIO}' and role = 'owner' order by created_at limit 1")
    sql(f"delete from social_follows")
    sql(f"insert into community_posts (studio_id, author_staff_id, body, status) values ('{STUDIO}', '{owner_id}', 'Owner post for followers', 'active')")
    page.goto(BASE + f"/app/community/p/{owner_key}")
    prof = page.locator("[data-profile]")
    expect(prof.locator("[data-stat='followers']")).to_contain_text("0", timeout=15000)
    prof.locator("[data-follow]").click()
    expect(prof.locator("[data-follow]")).to_have_text("Following")
    expect(prof.locator("[data-stat='followers']")).to_contain_text("1")
    assert sql("select count(*) from social_follows") == "1"
    shot(page, "follow")
    page.goto(BASE + "/app/community")
    page.locator("[data-feed-tab='following']").click()
    expect(page.locator("[data-post]").first).to_be_visible(timeout=15000)
    expect(page.locator("[data-post]").filter(has_text="Owner post for followers")).to_have_count(1)
    shot(page, "following-feed")
    browser.close()

if errors:
    print("\n".join(errors))
    sys.exit(1)
print("e2e-social: all good")
