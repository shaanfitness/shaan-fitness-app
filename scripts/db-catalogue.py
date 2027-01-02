"""Writes the table catalogue in docs/DATABASE.md (between the "catalogue:start" and "catalogue:end" markers) from a
real database built from supabase/migrations, so the document always matches the schema.

    scripts/local-stack.sh start                 # a throwaway database with every migration
    python3 scripts/db-catalogue.py              # or: python3 scripts/db-catalogue.py postgres://…

Every public table must have a domain and a one-line purpose in DOMAINS below. A table that isn't listed is printed as a
warning and lands under "Not yet described", so a new migration can't slip into the schema undocumented.
It reads structure only (names, columns, keys, policies), never rows."""
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOC = ROOT / "docs" / "DATABASE.md"
URL = sys.argv[1] if len(sys.argv) > 1 else "postgres://postgres@127.0.0.1:54329/postgres"

DOMAINS: dict[str, dict[str, str]] = {
    "Studio, settings and team": {
        "studios": "The gym (multi-studio ready). `settings` JSON holds every business rule and switch (center, app, booking, door, invoice, …).",
        "studio_private": "Owner-only company details: billing, PAN, bank, owner and manager contacts.",
        "studio_secrets": "Provider secrets (Razorpay, SMTP, WhatsApp, Meta, push keys). No grants to app roles: read only inside security-definer functions.",
        "profiles": "One row per login (auth user): name, language, look, privacy acceptance.",
        "staff": "Owner, front desk, coaches and doctors. `role`, `access_type`, `user_id` (login), YDL codes.",
        "staff_attendance": "Team check-in and check-out (device, door QR, app or by hand).",
        "staff_targets": "Monthly targets and commission tiers per team member.",
        "staff_payroll": "Each team member's pay settings.",
        "payroll_entries": "Monthly payroll lines (calculator and register).",
        "leave_requests": "Team leave requests and decisions.",
        "list_items": "Editable dropdown lists (sources, reasons, designations, …).",
        "rules": "The gym's rules shown in the app.",
        "holidays": "Gym holidays.",
        "equipment": "Equipment inventory.",
        "notices": "Notices shown to clients in the app.",
        "gallery_images": "App gallery.",
        "app_actions": "Home-screen actions and quick actions of the client app.",
        "app_banners": "Client app banners.",
        "help_videos": "Tutorial and help videos for the team.",
        "activity_log": "Who changed what (owner-readable audit trail).",
        "staff_alerts": "The desk's bell: leads, bookings, requests, door failures, clients at risk.",
        "coach_notices": "A coach's \"For you\" list (bookings, cancellations, freezes, online check-ins).",
        "notifications": "A client's in-app notifications (also pushed to their phone).",
    },
    "Clients and CRM": {
        "members": "Clients and enquiries (`kind`), contact details, codes, trainer, rep, app login (`user_id`), country.",
        "member_facts": "Kept-up-to-date facts per client (status, current plan, check-ins, follow-ups) for fast lists (part 84).",
        "member_billing": "A client's billing identity (company, GST, PAN, Aadhaar last 4). Sensitive.",
        "member_documents": "Uploaded client documents (storage bucket member-files).",
        "follow_ups": "Calls and tasks for enquiries and clients, with outcomes.",
        "referrals": "Who referred whom.",
        "site_leads": "Leads from website forms.",
        "justdial_leads": "Leads received from Justdial.",
        "booking_events": "The website booking funnel (steps, sources).",
        "meta_events": "Events queued for Meta's Conversions API.",
        "client_risk": "Clients at risk of leaving (daily check, part 77).",
        "transformations": "Before/after transformation posts.",
        "app_feedback": "Feedback clients send from the app.",
        "ydl_history": "YDL's history registers kept as they were (deleted, cancelled, transferred bills, trials, feedback).",
        "member_nudges": "One-time prompts already shown to a client.",
    },
    "Plans, billing and money": {
        "services": "What the gym sells (Day Club, coaching programs, …).",
        "plans": "Plans with price, length, sessions and kind.",
        "subscriptions": "A client's plan: dates, price, sessions, status.",
        "subscription_changes": "Transfers, upgrades, downgrades and cancellations.",
        "payments": "Receipts against subscriptions (method, amount, signer).",
        "receipt_changes": "Edits to receipts (old and new values).",
        "bill_links": "Tokens for a client's public receipt link.",
        "freezes": "Plan freezes.",
        "extensions": "Plan extensions (days, fee, approval).",
        "coupons": "Discount coupons.",
        "combo_offers": "Combo offers (two plans together).",
        "courses": "Courses sold separately.",
        "course_orders": "Course purchases.",
        "expenses": "Gym expenses.",
        "vendors": "Vendors for expenses.",
        "online_bookings": "Website bookings and their Razorpay orders, deposits and balances.",
        "online_slots": "Start times sold online (program, capacity, prices).",
        "app_premium": "App Premium purchases (worldwide app), with their Razorpay order and payment.",
        "wallet_categories": "Wallet categories (points).",
        "wallet_activities": "Activities that earn wallet points.",
        "wallet_transactions": "Wallet points in and out.",
        "stores": "The in-app store's shop details (name, GST, charges).",
        "store_categories": "Store categories.",
        "products": "Store products.",
        "store_orders": "Store orders.",
        "store_order_items": "Store order lines.",
        "sms_recharges": "SMS credit recharges.",
    },
    "Schedule, classes and attendance": {
        "batches": "Batches (start times) with trainers and services.",
        "batch_members": "Who is in which batch.",
        "attendance": "Client check-ins and check-outs (device, QR, desk).",
        "attendance_deletions": "Deleted check-ins, with reason and who.",
        "time_changes": "A client's start-time moves, with any price difference.",
        "programs": "Group programs and classes (YDL \"programs\").",
        "program_attendance": "Who joined a live program, and when they joined and left.",
        "class_sessions": "A batch's class on a date: title, times, trainers.",
        "class_bookings": "Class bookings and waiting list.",
        "class_feedback": "Feedback on classes.",
        "appointments": "Appointments with coaches.",
        "door_requests": "Clients asking the desk to let them in.",
    },
    "Biometric device and door": {
        "biometric_devices": "The eSSL device(s): serial, last seen, settings.",
        "device_users": "People on the device (PIN, card, fingers, time zone, blocked).",
        "device_commands": "Commands queued for the device (add, block, unblock, sync).",
        "device_operations": "One-off operations (open the door, restart) and their answers.",
        "device_punches": "Punches the device sends (matched to clients or staff).",
        "device_events": "The device's own log (exit button, menu, settings).",
        "device_time_periods": "Which device time zone each batch uses (entry windows).",
        "device_unknown": "Devices that called in but aren't registered.",
    },
    "Training, coaching and nutrition": {
        "exercises": "The exercise library (studio's and general).",
        "exercise_exclusions": "Library exercises hidden by the studio.",
        "workout_plans": "Workout plans (library and personal).",
        "workout_plan_items": "Exercises in a workout plan.",
        "member_workouts": "A workout plan assigned to a client, with dates.",
        "workout_logs": "Workouts a client marks done.",
        "workout_sessions": "Train-now sessions a client ran.",
        "set_logs": "Every logged set (kg × reps, seconds).",
        "diet_plans": "Diet plans (library and personal).",
        "diet_plan_items": "Meals and foods in a diet plan.",
        "member_diets": "A diet assigned to a client, with dates.",
        "member_diet_profiles": "A client's diet-maker answers and targets.",
        "foods": "Food library (general and studio, barcode products).",
        "food_logs": "Food a client logs.",
        "saved_meals": "A client's saved meals.",
        "recipes": "Recipes (gym's and clients').",
        "daily_logs": "A client's daily numbers (water, steps, sleep, mood, glucose).",
        "diary_entries": "A client's diary.",
        "measurements": "Body measurements.",
        "measurement_photos": "Progress photos (bucket progress-photos).",
        "member_goals": "A client's daily targets (water, steps, sleep, calories, macros).",
        "client_briefs": "The coach's brief: assessment, injuries, conditions, labs, habits. Health data.",
        "care_team": "Which coaches, doctors, physiotherapists and dietitians look after a client.",
        "care_limits": "Moves a client must avoid for now, set by a doctor or physiotherapist; the workout makers obey. Health data.",
        "pain_reports": "Where and how much a client said it hurts, who read it and the answer. Health data.",
        "care_tasks": "Home exercises and habits given to a client by their care team.",
        "care_task_logs": "The days a client ticked off a care task.",
        "care_visits": "Visit notes. Private ones are read only by the client's care team. Health data.",
        "program_library": "The coach's own multi-week programs.",
        "program_runs": "A client's personal copy of a program, with progress and decisions.",
        "program_sessions": "Sessions within a program run.",
        "program_notes": "Notes between coach and client on a program.",
        "online_packages": "Online training packages (prices by currency).",
        "online_clients": "Clients on online training (coach, dates, payment).",
        "online_checkins": "Weekly online check-ins and the coach's answers.",
    },
    "Health": {
        "member_health": "Height, conditions, injuries, medicines, PAR-Q and the doctor's decision. Owner, care team and the client only.",
        "member_medical": "Medical question answers from the client details form. Readable by the front desk too (see SECURITY.md).",
    },
    "Community, challenges and messages": {
        "community_posts": "Posts and reels.",
        "post_claps": "Likes.",
        "post_comments": "Comments.",
        "post_reports": "Reported posts.",
        "stories": "24-hour stories.",
        "story_views": "Who saw a story.",
        "social_follows": "Follows between community profiles.",
        "challenges": "Challenges.",
        "challenge_tasks": "Challenge tasks.",
        "challenge_teams": "Challenge teams.",
        "challenge_participants": "Challenge participants.",
        "challenge_entries": "Challenge entries and points.",
        "challenge_programs": "Built-in challenge programs (66 Days).",
        "challenge_runs": "A client's 66 Days run (habits, days done).",
        "dm_threads": "Chat threads between two people (client, team).",
        "dm_messages": "Chat messages.",
        "messages": "Outgoing WhatsApp, SMS and email (the outbox and its history).",
        "message_campaigns": "Bulk message campaigns.",
        "push_subscriptions": "Phones and browsers with notifications on (Web Push, part 86).",
        "push_prefs": "Kinds of notification each person turned off.",
    },
}

APP_TABLES = {
    "assistant_chats": "Website assistant questions and answers (kept 30 days).",
    "channel_faults": "Why WhatsApp/email last failed, per channel.",
    "client_logins": "App logins the system made for clients (after an online booking or by the desk).",
    "counters": "Running numbers (bills, receipts, codes).",
    "login_tries": "Mobile sign-in attempts, for the 10-per-15-minutes limit.",
    "otp_codes": "One-time codes (booking, password reset): 6 digits, 10 minutes, 5 tries, stored hashed.",
    "push_outbox": "Notifications waiting to be sent to phones.",
    "rzp_mock_log": "Local stand-in for Razorpay (tests only).",
    "rzp_mock_payments": "Local stand-in for Razorpay (tests only).",
    "wa_templates": "Meta WhatsApp message templates and their approval.",
    "schema_migrations": "Which migrations ran (created by the update scripts).",
}


def q(sql: str) -> list[list[str]]:
    out = subprocess.run(["psql", URL, "-X", "-A", "-t", "-F", "\t", "-c", sql], capture_output=True, text=True, check=True).stdout
    return [line.split("\t") for line in out.splitlines() if line]


def main() -> None:
    tables = {r[0]: r for r in q("""
        select c.relname, (select count(*) from pg_attribute a where a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped),
               c.relrowsecurity, (select count(*) from pg_policies p where p.schemaname = 'public' and p.tablename = c.relname),
               coalesce((select string_agg(distinct case when fn.nspname = 'public' then f.relname else fn.nspname || '.' || f.relname end, ', ')
                         from pg_constraint k join pg_class f on f.oid = k.confrelid join pg_namespace fn on fn.oid = f.relnamespace
                         where k.conrelid = c.oid and k.contype = 'f' and f.relname <> c.relname), '')
        from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relkind = 'r' order by 1""")}
    views = [r[0] for r in q("select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relkind = 'v' order by 1")]
    definer_views = [r[0] for r in q("select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relkind = 'v' "
                                     "and not coalesce('security_invoker=true' = any(c.reloptions), false) order by 1")]
    app = [r[0] for r in q("select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'app' and c.relkind = 'r' order by 1")]
    funcs = dict((r[0], r[1]) for r in q("select n.nspname, count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'app') group by 1"))
    trig = q("select count(*) from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname in ('public', 'app')")[0][0]
    pol = q("select count(*) from pg_policies where schemaname = 'public'")[0][0]
    no_rls = [t for t, r in tables.items() if r[2] != "t"]

    known = {t for d in DOMAINS.values() for t in d}
    missing = sorted(set(tables) - known)
    gone = sorted(known - set(tables))
    for t in missing:
        print(f"warning: public.{t} has no domain or purpose in scripts/db-catalogue.py", file=sys.stderr)
    for t in gone:
        print(f"warning: {t} is described but not in the database", file=sys.stderr)

    mig = sorted(p.stem for p in (ROOT / "supabase/migrations").glob("*.sql"))
    sql_files = sorted((ROOT / "supabase/migrations").glob("*.sql"))
    jobs: dict[str, tuple[str, str]] = {}   # the last migration that schedules a job decides it
    for f in sql_files:
        for n, sched, fn in re.findall(r"cron\.schedule\('([^']+)',\s*'([^']+)',\s*'select ([a-z_.]+)\(", f.read_text()):
            jobs[n] = (sched, fn)
    crons = sorted((n, s, f) for n, (s, f) in jobs.items())
    buckets = sorted(set(re.findall(r"insert into storage\.buckets \(id, name, public\) values \('([a-z-]+)', '[a-z-]+', (true|false)\)",
                                    "".join(f.read_text() for f in sql_files))))

    L = ["<!-- catalogue:start (written by scripts/db-catalogue.py; don't edit by hand) -->", ""]
    L.append(f"Built from {len(mig)} migrations, up to `{mig[-1]}`. Public schema: {len(tables)} tables, {len(views)} views, "
             f"{funcs.get('public', '?')} functions (the API); `app` schema: {len(set(app) - {'schema_migrations'})} tables (plus `app.schema_migrations` on real databases), {funcs.get('app', '?')} internal functions. "
             f"{trig} triggers, {pol} row-level security policies. Tables without row-level security: {', '.join(no_rls) or 'none'}.")
    L.append("")
    for dom, items in list(DOMAINS.items()) + ([("Not yet described", {t: "" for t in missing})] if missing else []):
        present = [t for t in items if t in tables]
        if not present:
            continue
        L += [f"### {dom}", "", "| Table | Purpose | Columns | Policies | Links to |", "|---|---|---|---|---|"]
        for t in present:
            r = tables[t]
            L.append(f"| `{t}` | {items[t]} | {r[1]} | {r[3]} | {r[4]} |")
        L.append("")
    L += ["### Internal tables (schema `app`, no access from the app's logins)", "", "| Table | Purpose |", "|---|---|"]
    for t in sorted(set(app) | {"schema_migrations"}):
        L.append(f"| `app.{t}` | {APP_TABLES.get(t, '')} |")
    note = ("All of them are `security_invoker`, so the caller's row-level security applies." if not definer_views
            else "These run with the owner's rights and need their own checks: " + ", ".join(f"`{v}`" for v in definer_views) + ".")
    L += ["", "### Views", "", "Read models the screens use: " + ", ".join(f"`{v}`" for v in views) + ". " + note, ""]
    L += ["### Scheduled jobs (pg_cron, as the migrations schedule them)", "", "| Job | Schedule (UTC; India is UTC+5:30) | Runs |", "|---|---|---|"]
    L += [f"| `{n}` | `{s}` | `{f}()` |" for n, s, f in crons]
    L += ["", "### Storage buckets", "", "| Bucket | Public |", "|---|---|"] + [f"| `{b}` | {'yes' if p == 'true' else 'no (signed access by policy)'} |" for b, p in buckets]
    L += ["", "<!-- catalogue:end -->"]

    doc = DOC.read_text()
    new = re.sub(r"<!-- catalogue:start.*?<!-- catalogue:end -->", "\n".join(L), doc, flags=re.S)
    if new == doc and "catalogue:start" not in doc:
        sys.exit("docs/DATABASE.md has no catalogue markers")
    DOC.write_text(new)
    print(f"docs/DATABASE.md: {len(tables)} tables, {len(views)} views, {len(missing)} undescribed")


if __name__ == "__main__":
    main()
