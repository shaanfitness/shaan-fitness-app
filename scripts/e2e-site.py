"""Click-through of the one-address structure: the public website (every page, the assessment form), join
(sign-up with email confirmation), sign-in that sends each person to their own place, the member app's welcome
view, forgot password, and the owner's website settings — at phone and desktop sizes.
Runs against the local test stack (fresh stack).
Usage: python3 scripts/e2e-site.py <base-url> <out-dir>"""
import json
import re
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5173"
OUT = Path(sys.argv[2] if len(sys.argv) > 2 else "shots-site")
OUT.mkdir(parents=True, exist_ok=True)
API = "http://127.0.0.1:54321"
errors: list[str] = []
step = 0
PHONE = {"width": 390, "height": 844}
DESKTOP = {"width": 1440, "height": 900}


def shot(page, name, full=True):
    global step
    step += 1
    page.screenshot(path=str(OUT / f"{step:02d}-{name}.png"), full_page=full)


def watch(page):
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("console", lambda m: m.type == "error" and "ERR_TUNNEL" not in m.text and "Failed to load resource" not in m.text and errors.append(f"console: {m.text}"))
    page.on("response", lambda r: r.status >= 400 and "/auth/v1/token" not in r.url and errors.append(f"{r.status} {r.request.method} {r.url[:140]}"))


def sign_in(page, email):
    page.goto(BASE + "/login")
    page.fill("#email", email)
    page.fill("#password", "local-test")
    page.get_by_role("button", name="Sign in").click()


with sync_playwright() as p:
    browser = p.chromium.launch()

    # Website on a computer ---------------------------------------------------------------------------
    ctx = browser.new_context(viewport=DESKTOP)
    page = ctx.new_page()
    watch(page)
    page.goto(BASE + "/")
    expect(page.get_by_role("heading", level=1)).to_contain_text("Semi-private")
    for h in ["The Shaan method", "Choose how you train", "How joining works", "Absolute Athleticism", "Outside the studio", "A day at Shaan", "Questions people ask"]:
        expect(page.get_by_role("heading", name=h)).to_be_visible()
    # The logo hero's five chapters tell the story first (studio, small numbers, coaching, the plan, assessment):
    # no prices or plan names there; the ways to train are drawn as figures. No free trial anywhere.
    expect(page.locator(".sf-cine-title")).to_have_count(5)
    expect(page.locator(".sf-cine")).not_to_contain_text("₹")
    expect(page.locator(".sf-cine")).not_to_contain_text("Advanced Training")
    expect(page.locator(".sf-cine-ways li")).to_have_count(3)
    expect(page.locator(".sf-cine-ways li").nth(0).locator(".sf-squad-row .sf-fig")).to_have_count(8)
    expect(page.locator(".sf-cine-ch").nth(4)).to_contain_text("an assessment")
    # The first chapter has the two buttons; after the film, the 24 Oct crest, SHAAN edge to edge and the numbers.
    expect(page.locator(".sf-cine-ch").nth(0).get_by_role("link", name="Book your plan")).to_have_attribute("href", "/book")
    band = page.locator(".sf-crestband")
    expect(band.locator("svg.sf-crest")).to_be_attached()
    expect(band.locator(".sf-word span")).to_have_count(5)
    expect(band.locator(".sf-facts")).to_contain_text("days a week")
    expect(band.locator(".sf-facts")).to_contain_text("ways to train")
    # The Shaan method, as on 24 Oct: the five pillars in a list, each opening to its line.
    expect(page.locator(".sf-pillar")).to_have_count(5)
    page.locator(".sf-pillar").nth(1).get_by_role("button").click()
    expect(page.locator(".sf-pillar").nth(1)).to_have_class(re.compile("is-open"))
    # The hero plays the animation on every device: the live 3D emblem, or (no graphics chip here, in the test browser)
    # the same animation recorded at full quality; never just the flat logo. It says which on <html>.
    expect(page.locator("html")).to_have_attribute("data-fx", re.compile(r"^(3d|seq)$"))
    expect(page.locator(".sf-cine")).to_have_class(re.compile(r"\bis-live\b"), timeout=20000)
    # The positioning is carried by what the studio does, never by the words "premium" or "premier".
    assert not re.search(r"premium|premier", page.locator("body").inner_text(), re.I), "premium/premier on the home page"
    expect(page.get_by_text("free trial", exact=False)).to_have_count(0)
    # The three subscriptions: name, the owner's line, one figure per person, no price (that comes in Book your plan).
    subs = page.locator("#subscriptions .sf-sub")
    expect(subs).to_have_count(3)
    expect(subs.nth(0)).to_contain_text("Advanced Training")
    expect(subs.nth(0)).to_contain_text("Group of 8 approx")
    expect(subs.nth(0).locator(".sf-squad-row .sf-fig")).to_have_count(8)
    expect(subs.nth(0).get_by_role("link")).to_have_attribute("href", "/book?plan=advanced")
    expect(subs.nth(1)).to_contain_text("Elite Coaching")
    expect(subs.nth(1).locator(".sf-squad-row .sf-fig")).to_have_count(2)
    expect(subs.nth(1).get_by_role("link")).to_have_attribute("href", "/book?plan=elite")
    expect(subs.nth(2)).to_contain_text("VIP Coaching")
    expect(subs.nth(2).locator(".sf-squad-row .sf-fig")).to_have_count(1)
    expect(subs.nth(2).get_by_role("link")).to_have_attribute("href", "/book?plan=vip")
    expect(page.locator("#subscriptions")).not_to_contain_text("₹")
    # Calls and WhatsApp go to the studio's public numbers.
    expect(page.locator('a[href="tel:+919642467896"]').first).to_be_attached()
    expect(page.locator('a[href^="https://wa.me/919963547869"]').first).to_be_attached()
    # Both numbers are written out and named (the call number is not on WhatsApp): in the form's section and the footer.
    expect(page.locator("#assessment")).to_contain_text("Call +91 96424 67896")
    expect(page.locator("#assessment")).to_contain_text("WhatsApp +91 99635 47869")
    expect(page.locator("footer.sf-foot address")).to_contain_text("Call: +91 96424 67896")
    expect(page.locator("footer.sf-foot address")).to_contain_text("WhatsApp: +91 99635 47869")
    # Events that have happened say when they were held; the stat counts start times, not every batch on file.
    expect(page.locator(".sf-ev-meta").first).to_contain_text("Held on")
    expect(page.get_by_text("coached batches a day")).to_have_count(0)
    # "Ask Shaan Fitness": the chat opens, a suggested question gets an answer with tappable links; WhatsApp's icon is green.
    asked = []
    def assistant_answer(route):
        body = json.loads(route.request.post_data or "{}")
        asked.append(body)
        first = len(body["messages"]) == 1
        route.fulfill(status=200, content_type="application/json", body=json.dumps(
            {"answer": "Happy to help with that 🙂 What’s your main goal right now?", "engine": "facts", "step": "goal", "chips": ["Lose fat", "Build muscle"]} if first else
            {"answer": "Love that. Advanced Training suits you: 4 weeks is ₹4,999. Book: https://www.shaanfitness.com/book?program=advanced&length=4w", "engine": "facts", "step": "rec-advanced", "chips": []}))
    page.route("**/assistant/chat", assistant_answer)
    page.locator("[data-assistant-open]").click()
    expect(page.get_by_role("dialog", name="Ask Shaan Fitness")).to_be_visible()
    page.get_by_role("button", name="What are the fees?").click()
    # A question back first, with taps to answer it; the answer's step goes back with the conversation.
    expect(page.locator(".sf-ask-msg.is-bot").last).to_contain_text("main goal")
    assert asked and asked[-1]["messages"][-1] == {"role": "user", "content": "What are the fees?"} and asked[-1]["session"].startswith("s-"), asked
    page.locator("[data-assistant-chips]").get_by_role("button", name="Lose fat").click()
    expect(page.locator(".sf-ask-msg.is-bot").last).to_contain_text("₹4,999")
    expect(page.locator(".sf-ask-msg.is-bot").last.get_by_role("link", name="shaanfitness.com/book?program=advanced&length=4w")).to_be_visible()
    assert asked[-1]["messages"][-2] == {"role": "assistant", "content": "Happy to help with that 🙂 What’s your main goal right now?", "step": "goal"}, asked[-1]
    expect(page.locator("[data-assistant-chips]")).to_have_count(0)
    page.locator("#sf-ask textarea").fill("Do you have parking?")
    page.keyboard.press("Enter")
    expect(page.locator(".sf-ask-msg.is-me")).to_have_count(3)
    assert len(asked[-1]["messages"]) == 5, asked[-1]
    shot(page, "assistant-open", full=False)
    page.keyboard.press("Escape")
    expect(page.get_by_role("dialog", name="Ask Shaan Fitness")).to_have_count(0)
    assert page.evaluate("getComputedStyle(document.querySelector('.sf-wa')).color") == "rgb(37, 211, 102)", "WhatsApp's icon is green"
    page.unroute("**/assistant/chat")
    # The Justdial listing, and the page to rate it, from the footer.
    expect(page.locator('footer.sf-foot a[href="https://jsdl.in/DT-99THCAN2SEF"]')).to_have_text("Our listing")
    expect(page.locator('footer.sf-foot a[href="https://jsdl.in/DT-99THCAN2SEF_BIZTEXT"]')).to_have_text("Rate us")
    expect(page.locator("#assessment").get_by_role("heading", name="Train with Shaan.")).to_be_visible()
    expect(page.locator("svg.sf-cine-poster")).to_be_attached()
    expect(page.get_by_role("banner").get_by_role("link", name="Log in")).to_be_visible()
    expect(page.get_by_role("banner").get_by_role("link", name="Staff dashboard")).to_have_count(0)
    expect(page.get_by_role("banner").get_by_role("link", name="My Shaan app")).to_have_count(0)
    expect(page.locator('script[type="application/ld+json"]').first).to_be_attached()
    shot(page, "website-desktop")

    # The enquiry form: no account needed; one question a step --------------------------------------------
    lead = page.locator("form.sf-form")
    expect(lead).to_have_attribute("data-lead-step", "name")
    lead.locator("[data-lead-next]").click()
    expect(page.get_by_text("Enter your name.")).to_be_visible()
    # The error sits under its field, the field is marked invalid and has the focus; the text is dark red, readable.
    expect(page.locator("#sf-l-name")).to_have_attribute("aria-invalid", "true")
    expect(page.locator("#sf-l-name")).to_be_focused()
    expect(page.locator("#sf-l-err")).to_have_css("color", "rgb(179, 19, 42)")
    page.fill("#sf-l-name", "Kavya Lakshmi")
    page.locator("#sf-l-name").press("Enter")                                   # Enter goes on, like Next
    expect(lead).to_have_attribute("data-lead-step", "phone")
    expect(page.locator("#sf-l-phone")).to_be_focused()
    page.fill("#sf-l-phone", "12345")
    lead.locator("[data-lead-next]").click()
    expect(page.get_by_text("Enter a 10-digit mobile number.")).to_be_visible()
    page.fill("#sf-l-phone", "98480 70101")
    lead.locator("[data-lead-next]").click()
    expect(lead).to_have_attribute("data-lead-step", "interest")
    lead.get_by_text("Weight loss", exact=True).click()                         # a choice moves on by itself
    expect(lead).to_have_attribute("data-lead-step", "time")
    lead.get_by_text("Evening", exact=True).click()
    expect(lead).to_have_attribute("data-lead-step", "message")
    page.fill("#sf-l-msg", "Knee pain sometimes")
    shot(page, "assessment-steps", full=False)
    page.get_by_role("button", name="Book my assessment").click()
    expect(page.get_by_text("Thank you, Kavya. We’ll call you soon to fix your assessment.")).to_be_visible(timeout=15000)
    expect(page.locator(".sf-form-ok p")).to_have_css("color", "rgb(5, 7, 22)")
    shot(page, "assessment-sent", full=False)
    page.goto(BASE + "/contact")
    lead = page.locator("form.sf-form")
    page.fill("#sf-l-name", "Kavya")
    lead.locator("[data-lead-next]").click()
    page.fill("#sf-l-phone", "9848070101")
    lead.locator("[data-lead-next]").click()
    for want in ("interest", "time"):
        expect(lead).to_have_attribute("data-lead-step", want)
        lead.locator("[data-lead-next]").click()
    page.get_by_role("button", name="Book my assessment").click()
    expect(page.get_by_text("We already have your request")).to_be_visible()

    # Every page answers its own search, with its own title --------------------------------------------------
    pages = {"/personal-training-kakinada": ("Personal training in Kakinada", "Personal Trainer in Kakinada"),
             "/group-training-kakinada": ("Coached group training in Kakinada", "Group Fitness Classes in Kakinada"),
             "/weight-loss-kakinada": ("Weight loss program in Kakinada", "Weight Loss Program in Kakinada"),
             "/gym-timings": ("Gym timings and batches", "Gym Timings in Kakinada"),
             "/coaches": ("Meet your coaches", "Fitness Coaches in Kakinada"),
             "/transformations": ("Real results from real members", "Body Transformations in Kakinada"),
             "/about": ("About Shaan Fitness", "About Shaan Fitness"),
             "/events": ("Events and community", "Events in Kakinada"),
             "/events/community-lung-run-2026": ("Community Lung Run 2026", "Community Lung Run 2026"),
             "/events/bluecrest-charity-fete-2026": ("The Bluecrest School Charity Fete 2026", "The Bluecrest School Charity Fete 2026"),
             "/events/dandiya-nights-2026": ("AuraPeak Dandiya Nights 2K26", "Dandiya Nights 2K26 Lucky Draw"),
             "/events/deadlift-december-2023": ("Deadlift December Challenge 2023", "Deadlift December Challenge 2023"),
             "/events/kids-fitness-workshop-2023": ("Kids Fitness Workshop at Summer Fiesta 2023", "Kids Fitness Workshop"),
             "/semi-private-training-kakinada": ("Semi-private training in Kakinada", "Semi-Private Training in Kakinada"),
             "/fitness-assessment-kakinada": ("The Shaan Assessment", "Fitness Assessment in Kakinada"),
             "/strength-training-kakinada": ("Strength training in Kakinada", "Strength Training in Kakinada"),
             "/fitness-after-40-kakinada": ("Strong at every age: training after 40", "Fitness After 40"),
             "/athletic-training-kakinada": ("Athletic training in Kakinada", "Athletic Training in Kakinada"),
             "/irefs-certified-gym-kakinada": ("IREFs certified gym in Kakinada", "IREFs Certified Gym in Kakinada"),
             "/gym-in-kakinada": ("A gym in Kakinada that coaches you", "Gym in Kakinada"),
             "/contact": ("Visit Shaan Fitness in Kakinada", "Contact Shaan Fitness")}
    for path, (h1, title) in pages.items():
        page.goto(BASE + path)
        expect(page.get_by_role("heading", level=1)).to_have_text(h1)
        expect(page).to_have_title(re.compile("^" + re.escape(title)))
    # The timetable shows what a visitor can join: old time-only batches and the athletes' group aren't Advanced Training.
    def old_batches(route):
        res = route.fetch()
        d = res.json()
        b = dict(d["batches"][0], days=[1, 2, 3, 4, 5, 6])
        named = [("Advanced Training · 6:15 AM", "06:15:00", "07:15:00"), ("Day Club · 10:00 AM", "10:00:00", "11:30:00"), ("VIP Coaching · 5:00 AM", "05:00:00", "07:00:00"),
                 ("Day Club · 1:00 PM", "13:00:00", "14:30:00"), ("6:00 AM - 7:30 AM", "06:00:00", "07:30:00"), ("Athletes Group · 5:00 AM", "05:00:00", "06:30:00")]
        d["batches"] = [dict(b, id=f"00000000-0000-4000-9000-00000000000{i}", name=n, start_time=x, end_time=y) for i, (n, x, y) in enumerate(named)]
        d["studio"] = dict(d["studio"], facilities=["Steam", "Fat Loss", "Weight Gain", "Crossfit Workout"], street1="Dr No. 3-17")
        route.fulfill(response=res, json=d)
    page.route("**/rpc/site_info", old_batches)
    page.goto(BASE + "/gym-timings")   # 1 PM isn't an offered Day Club time, so its batch stays off the timetable
    expect(page.locator(".sf-slot")).to_have_count(3)
    expect(page.locator(".sf-slot.is-group")).to_have_count(1)
    expect(page.locator(".sf-slot.is-self")).to_have_count(1)
    expect(page.locator(".sf-legend")).to_contain_text("Self training")
    expect(page.locator("footer.sf-foot address")).to_contain_text("D.No. 3-17")
    page.goto(BASE + "/about")
    expect(page.locator(".sf-studio .sf-tags li")).to_have_text(["Steam"])
    page.unroute("**/rpc/site_info")
    # "Choose Elite Coaching" opens the booking questions saying so.
    page.goto(BASE + "/book?plan=elite")
    expect(page.locator("[data-campaign]")).to_contain_text("You chose Elite Coaching", timeout=20000)
    # The semi-private page explains before it sells: the ways to train as figures, a fair comparison, then plans.
    page.goto(BASE + "/semi-private-training-kakinada")
    expect(page.locator(".sf-ways li")).to_have_count(3)
    expect(page.locator(".sf-compare tbody tr")).to_have_count(5)
    expect(page.get_by_role("heading", name="What a session looks like")).to_be_visible()
    ld = page.evaluate("[...document.querySelectorAll('script[type=\"application/ld+json\"]')].map((s) => s.textContent).join(' ')")
    assert "What is semi-private training?" in ld and '"Service"' in ld, "semi-private page: FAQ and Service data for Google"
    shot(page, "semi-desktop")
    page.get_by_role("link", name="What happens at the assessment").click()
    page.wait_for_url("**/fitness-assessment-kakinada")
    expect(page.get_by_role("heading", name="What we check")).to_be_visible()
    # The home page ends with the studio: map, directions and the Google listing for reviews.
    page.goto(BASE + "/")
    visit = page.locator("#visit")
    expect(visit.get_by_role("link", name="Google reviews")).to_have_attribute("href", re.compile(r"google\.com/maps\?cid="))
    expect(visit.get_by_role("link", name="Get directions")).to_be_visible()
    # IREFs certified: the certificate's facts, the verify link, the CPR technique, the credential for Google.
    page.goto(BASE + "/irefs-certified-gym-kakinada")
    expect(page.locator(".sf-ev-facts")).to_contain_text("IREFS1042")
    expect(page.locator(".sf-ev-facts")).to_contain_text("7 July 2027")
    expect(page.get_by_role("heading", level=1)).to_be_visible()
    expect(page.locator(".sf-lede").first).to_contain_text("Andhra Pradesh’s first IREFs certified gym")
    expect(page.get_by_role("link", name="See our IREFs listing")).to_have_attribute("href", "https://irefs.in/center-detail?id=IREFsSBASH0720251042")
    expect(page.locator(".sf-cpr-steps li")).to_have_count(6)
    expect(page.get_by_role("link", name="Download the poster (PDF)")).to_have_attribute("href", "/certified/cpr-technique-irefs.pdf")
    ld = page.evaluate("[...document.querySelectorAll('script[type=\"application/ld+json\"]')].map((s) => s.textContent).join(' ')")
    assert "IREFS1042" in ld, "the IREFs membership is in the data for Google"
    shot(page, "certified-desktop")
    # The badge on the home page (after the film) and the About page leads there.
    page.goto(BASE + "/")
    expect(page.locator(".sf-crestband .sf-cert-badge")).to_have_attribute("href", "/irefs-certified-gym-kakinada")
    page.goto(BASE + "/about")
    expect(page.locator(".sf-cert-badge")).to_be_visible()
    page.goto(BASE + "/events/dandiya-nights-2026")
    expect(page.get_by_text("Rekha & Manikanta")).to_be_visible()
    expect(page.locator("#gallery .sf-ig")).to_have_count(6)
    expect(page.get_by_role("link", name="Open the lucky draw page")).to_have_attribute("href", "https://shaanfitness.github.io/luckydraw/")
    # Each event card: "See the event" opens the event's own page unchanged, in a new tab; "Event gallery" opens ours.
    page.goto(BASE + "/events")
    lung = page.locator(".sf-ev-card", has_text="Community Lung Run 2026")
    expect(lung.get_by_role("link", name="See the event")).to_have_attribute("href", "https://lung-cancer-day.netlify.app/")
    expect(lung.get_by_role("link", name="See the event")).to_have_attribute("target", "_blank")
    expect(lung.locator("img")).to_have_attribute("src", "/events/lung-run-day.webp")
    expect(page.locator(".sf-ev-card", has_text="Deadlift December").locator("img")).to_have_attribute("src", "/events/deadlift-2023.webp")
    # Newest first: the Bluecrest School Charity Fete (14 Nov 2026) leads, its "See the event" opening the Instagram post.
    fete = page.locator(".sf-ev-card").first
    expect(fete).to_contain_text("The Bluecrest School Charity Fete 2026")
    expect(fete).to_contain_text("20")
    expect(fete.get_by_role("link", name="See the event")).to_have_attribute("href", "https://www.instagram.com/p/DfrrVlGz6We/")
    shot(page, "events-desktop")
    lung.get_by_role("link", name=re.compile("^Event gallery")).click()
    page.wait_for_url("**/events/community-lung-run-2026")
    expect(page.get_by_role("link", name="Open the Lung Run page")).to_have_attribute("href", "https://lung-cancer-day.netlify.app/")
    # An address that isn't on the site says so and offers the main pages, instead of jumping to the home page.
    page.goto(BASE + "/old-page-that-moved")
    expect(page.get_by_role("heading", level=1)).to_have_text("This page isn’t here")
    expect(page.get_by_role("link", name="Go to the home page")).to_be_visible()
    page.goto(BASE + "/contact")
    page.get_by_role("button", name="Show the map").click()
    expect(page.locator("iframe[title^='Map']")).to_be_attached()
    expect(page.get_by_role("link", name="Google reviews")).to_be_visible()
    page.get_by_role("banner").get_by_role("button", name="Training").click()
    expect(page.locator("#sf-training a")).to_have_count(8)
    page.get_by_role("banner").get_by_role("link", name="Weight loss").click()
    page.wait_for_url("**/weight-loss-kakinada")
    page.get_by_role("banner").get_by_role("link", name="Subscriptions").click()
    page.wait_for_url("**/membership-plans")
    expect(page.get_by_role("heading", level=1)).to_have_text("Subscriptions and fees")
    expect(page.locator("#subscriptions .sf-sub")).to_have_count(3)
    shot(page, "plans-desktop")
    page.goto(BASE + "/join")
    expect(page.locator("#jfirst")).to_be_visible(timeout=15000)
    shot(page, "join-desktop", full=False)
    # Joining is one card at a time (Enter or Next moves on; each card says what it needs).
    page.locator("[data-deck-next]").click()
    expect(page.get_by_text("Enter your first name.")).to_be_visible()
    page.fill("#jfirst", "Lakshmi")
    page.fill("#jlast", "Devi")
    page.locator("[data-deck-next]").click()
    page.fill("#jmobile", "98480 12345")
    page.keyboard.press("Enter")
    page.fill("#jemail", "lakshmi.web@example.com")
    page.keyboard.press("Enter")
    page.fill("#jpass", "strongpass1")
    expect(page.locator(".deck-meter")).to_be_visible()
    page.keyboard.press("Enter")
    page.get_by_role("radio", name="Female").click()
    expect(page.get_by_role("radio", name="Female")).to_have_attribute("aria-checked", "true")
    page.locator("[data-deck-next]").click()
    expect(page.locator("[data-deck-step=agree]")).to_contain_text("lakshmi.web@example.com")
    page.locator("[data-deck-next]").click()
    expect(page.get_by_text("Please agree to the privacy notice")).to_be_visible()
    page.locator("#jconsent").check()
    shot(page, "join-last-card", full=False)
    page.get_by_role("button", name="Send my code").click()
    # No mailbox connected here: Supabase's link, as before.
    expect(page.get_by_role("heading", name="Check your email")).to_be_visible()
    shot(page, "join-check-email", full=False)

    # Signing in before confirming is explained; then the link is "clicked" ----------------------------
    page.goto(BASE + "/login")
    page.fill("#email", "lakshmi.web@example.com")
    page.fill("#password", "strongpass1")
    page.get_by_role("button", name="Sign in").click()
    expect(page.get_by_text("Confirm your email first")).to_be_visible()
    shot(page, "login-not-confirmed", full=False)
    page.request.post(API + "/auth/v1/_test/confirm", data={"email": "lakshmi.web@example.com"})
    page.get_by_role("button", name="Sign in").click()
    # Straight into the app (part 82); Home asks for the health check, which e2e-healthcheck fills in; here it's marked done.
    page.wait_for_url(re.compile(r"/app$"))
    expect(page.locator("[data-setup-card] [data-setup=health]")).to_be_visible()
    subprocess.run(["psql", "-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-d", "postgres", "-qAtc",
                    "insert into client_briefs (member_id, studio_id, checked_at, risk) select id, studio_id, now(), 'low' from members "
                    "where email = 'lakshmi.web@example.com' on conflict (member_id) do update set checked_at = now(), risk = 'low'"], check=True)
    page.goto(BASE + "/app")
    expect(page.get_by_role("heading", name="Welcome, Lakshmi")).to_be_visible()
    page.get_by_role("button", name="Book a trial").click()
    expect(page.get_by_text("fix a time for your trial")).to_be_visible()
    page.get_by_role("button", name="I want this plan").first.click()
    expect(page.get_by_text("We’ll call you to start")).to_be_visible()
    shot(page, "member-app-desktop")
    page.goto(BASE + "/")                 # a signed-in client sees the app, not the website, until they sign out
    page.wait_for_url("**/app")
    page.goto(BASE + "/dashboard")
    page.wait_for_url("**/app")
    ctx.close()

    # Owner: lands on the dashboard; the new enquiry is waiting; edits the website ---------------------
    ctx = browser.new_context(viewport=DESKTOP)
    page = ctx.new_page()
    watch(page)
    sign_in(page, "shaanfitnessgym@gmail.com")
    page.wait_for_url("**/dashboard")
    page.goto(BASE + "/follow-ups")
    expect(page.get_by_text("Lakshmi Devi").first).to_be_visible(timeout=8000)
    expect(page.get_by_text("Kavya Lakshmi").first).to_be_visible()
    page.goto(BASE + "/settings/website")
    expect(page.get_by_role("heading", name="Website", exact=True)).to_be_visible()
    page.fill("#ws-title", "Strong at every age")
    page.fill("#ws-s1", "Main Road, Godari Gunta")
    page.fill("#ws-pin", "533003")
    page.fill("#ws-ig", "instagram.com/shaanfitness")
    page.get_by_role("button", name="Save", exact=True).click()
    expect(page.get_by_text("Links must start with https://")).to_be_visible()
    page.fill("#ws-ig", "https://instagram.com/shaanfitness")
    page.get_by_role("button", name="Save", exact=True).click()
    expect(page.get_by_text("Website saved")).to_be_visible()
    shot(page, "website-settings")
    page.goto(BASE + "/")
    expect(page.get_by_role("heading", level=1)).to_contain_text("Strong at every age")
    expect(page.get_by_role("banner").get_by_role("link", name="Staff dashboard")).to_be_visible()
    expect(page.locator(".sf-foot address")).to_contain_text("Main Road, Godari Gunta")
    # The owner sets a group of six and a new price: the website draws six and shows the price.
    page.goto(BASE + "/settings/website")
    expect(page.locator("#ws-o-name-0")).to_have_value("Advanced Training")
    page.fill("#ws-o-size-0", "40")
    page.get_by_role("button", name="Save", exact=True).click()
    expect(page.get_by_text("people per coach must be a number from 1 to 30")).to_be_visible()
    page.fill("#ws-o-size-0", "6")
    page.fill("#ws-o-note-0", "Group of 6 approx")
    page.fill("#ws-o-price-0", "5499")
    page.get_by_role("button", name="Save", exact=True).click()
    expect(page.get_by_text("Website saved")).to_be_visible()
    shot(page, "website-settings-subscriptions")
    page.goto(BASE + "/")
    first = page.locator("#subscriptions .sf-sub").first
    expect(first.locator(".sf-squad-row .sf-fig")).to_have_count(6)
    expect(first).to_contain_text("Group of 6 approx")
    expect(first).not_to_contain_text("₹")
    expect(page.locator(".sf-cine-ways li").nth(0).locator(".sf-squad-row .sf-fig")).to_have_count(6)
    # Prices off, then group sizes off: neither reaches the page.
    page.goto(BASE + "/settings/website")
    page.get_by_label("Prices", exact=True).uncheck()
    page.get_by_role("button", name="Save", exact=True).click()
    expect(page.get_by_text("Website saved")).to_be_visible()
    page.goto(BASE + "/")
    expect(page.locator("#subscriptions")).not_to_contain_text("₹")
    expect(page.locator("#subscriptions .sf-sub").first.locator(".sf-squad-row .sf-fig")).to_have_count(6)
    page.goto(BASE + "/settings/website")
    page.get_by_label("Prices", exact=True).check()
    page.get_by_label("Group sizes", exact=True).uncheck()
    page.get_by_label("Show on the website").nth(2).uncheck()
    page.get_by_role("button", name="Save", exact=True).click()
    expect(page.get_by_text("Website saved")).to_be_visible()
    page.goto(BASE + "/")
    expect(page.locator("#subscriptions .sf-sub")).to_have_count(2)
    expect(page.locator("#subscriptions .sf-squad")).to_have_count(0)
    expect(page.locator(".sf-cine-ways")).to_have_count(0)
    expect(page.locator("#subscriptions .sf-sub").first).not_to_contain_text("₹")
    # Back to the studio's three for the rest of the run.
    page.goto(BASE + "/settings/website")
    page.get_by_label("Group sizes", exact=True).check()
    page.get_by_label("Show on the website").nth(2).check()
    page.fill("#ws-o-size-0", "8")
    page.fill("#ws-o-note-0", "Group of 8 approx")
    page.fill("#ws-o-price-0", "4999")
    page.get_by_role("button", name="Save", exact=True).click()
    expect(page.get_by_text("Website saved")).to_be_visible()
    page.goto(BASE + "/login")
    page.wait_for_url("**/dashboard")
    ctx.close()

    # Front desk can't change the website ---------------------------------------------------------------
    ctx = browser.new_context(viewport=DESKTOP)
    page = ctx.new_page()
    watch(page)
    sign_in(page, "desk@example.com")
    page.wait_for_url("**/dashboard")
    page.goto(BASE + "/settings/website")
    page.wait_for_url("**/dashboard")
    ctx.close()

    # Phone: website, menu, join, member app, forgot password -------------------------------------------
    ctx = browser.new_context(viewport=PHONE, is_mobile=True, has_touch=True)
    page = ctx.new_page()
    watch(page)
    page.goto(BASE + "/")
    expect(page.get_by_role("heading", level=1)).to_be_visible()
    shot(page, "website-phone")
    page.mouse.wheel(0, 1600)
    page.wait_for_timeout(400)
    expect(page.locator(".sf-dock")).to_have_class(re.compile("is-up"))
    page.get_by_role("button", name="Menu").click()
    expect(page.locator("#sf-menu").get_by_role("link", name="Personal training")).to_be_visible()
    shot(page, "website-phone-menu", full=False)
    page.locator("#sf-menu").get_by_role("link", name="Timings").click()
    page.wait_for_url("**/gym-timings")
    expect(page.get_by_role("heading", level=1)).to_have_text("Gym timings and batches")
    page.get_by_role("button", name="Menu").click()
    page.locator("#sf-menu").get_by_role("link", name="Log in").click()
    page.wait_for_url("**/login")
    shot(page, "login-phone", full=False)
    page.get_by_role("link", name="Forgot password?").click()
    page.fill("#femail", "lakshmi.web@example.com")
    page.get_by_role("button", name="Send link").click()
    expect(page.get_by_text("a link is on its way")).to_be_visible()
    page.goto(BASE + "/login")
    page.fill("#email", "lakshmi.web@example.com")
    page.fill("#password", "strongpass1")
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_url("**/app")
    expect(page.get_by_role("navigation", name="App").last.get_by_role("link", name="Profile")).to_be_visible()
    shot(page, "member-app-phone")
    page.get_by_role("navigation", name="App").last.get_by_role("link", name="Profile").click()
    page.wait_for_url("**/app/profile")
    ctx.close()

    # Reduce Motion (iPhone Accessibility, Android "Remove animations" and some battery savers): animations are off,
    # and the phone menu must still show its links -----------------------------------------------------------------
    ctx = browser.new_context(viewport=PHONE, is_mobile=True, has_touch=True, reduced_motion="reduce")
    page = ctx.new_page()
    watch(page)
    page.goto(BASE + "/")
    page.mouse.wheel(0, 2400)
    page.wait_for_timeout(300)
    page.get_by_role("button", name="Menu").click()
    link = page.locator("#sf-menu").get_by_role("link", name="Day Club")
    expect(link).to_be_visible()
    # The links rise in one after another (the website plays its animations on every device); then all are shown.
    page.wait_for_function("() => [...document.querySelectorAll('#sf-menu nav a')].every((a) => getComputedStyle(a).opacity === '1')", timeout=4000)
    shot(page, "website-phone-menu-reduce-motion", full=False)
    ctx.close()

    # Telugu ------------------------------------------------------------------------------------------
    ctx = browser.new_context(viewport=PHONE, is_mobile=True, has_touch=True)
    page = ctx.new_page()
    watch(page)
    page.goto(BASE + "/")
    page.get_by_role("button", name="Menu").click()
    page.locator("#sf-menu").get_by_role("button", name="తెలుగు").click()
    page.locator("#sf-menu").get_by_role("button", name="మెనూ మూసివేయండి").click()
    expect(page.get_by_role("heading", name="షాన్ పద్ధతి")).to_be_visible()
    shot(page, "website-telugu", full=False)
    page.goto(BASE + "/membership-plans")
    expect(page.get_by_role("heading", level=1)).to_have_text("సబ్‌స్క్రిప్షన్లు, ఫీజులు")
    page.goto(BASE + "/join")
    expect(page.get_by_role("heading", name="Shaan Fitness లో చేరండి")).to_be_visible()
    shot(page, "join-telugu", full=False)
    browser.close()

print("\n".join(errors) if errors else "no console errors")
print("e2e passed")
