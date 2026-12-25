# Integrations

Every outside service the system talks to, how it is wired, where its settings and secrets live, and its state on 25 December 2026. Secrets are always entered by the owner in the dashboard (they go to `studio_secrets`) or in Cloudflare; never in code, chat or email.

## Summary

| Service | For | Direction | Code | Secrets | State |
|---|---|---|---|---|---|
| Supabase | Database, logins, storage, scheduled jobs | — | everywhere | DB password, service role key (owner only) | Live |
| Cloudflare Pages | Hosting, edge worker, Workers AI | — | `public/_worker.js` | `ANTHROPIC_API_KEY` (optional) | Live |
| Razorpay | Online payments, App Premium, online training | Out (orders) and in (webhook) | `20261130000026_online_booking.sql`, `20261203000031_razorpay_relay.sql` and later; `/razorpay/*` | Key secret, webhook secret | Live in India; international payments not switched on |
| WhatsApp: Green API / UltraMsg | Receipts, welcomes, codes, reminders | Out | `app.wa_http`, `/wa/relay` | WhatsApp token | Built; Green API's free plan has run out, so messages wait |
| WhatsApp: Meta Cloud API | The same, through Meta's official API, plus templates | Out | `20261209000061_meta_whatsapp.sql`, `app.wa_templates` | WhatsApp token | Built; waiting for the business number |
| Email (SMTP, Gmail) | Codes, receipts, the Monday report | Out | `app.run_message_sender`, `/mail/send` | SMTP password | Built; waiting for Gmail to be connected |
| SMS | Messages where SMS is chosen | Out | `settings.sms`, sender | SMS API key | Settings exist; no vendor connected |
| Meta Pixel and Conversions API | Ad measurement | Out | `src/site/pixel.ts`, `meta_events`, `app.run_meta_events` | Meta CAPI token | Built; needs a new token |
| Justdial | Leads into enquiries | In | `/justdial/lead`, `justdial_lead`, `justdial_leads` | Link key | Our side live; waiting on Justdial |
| eSSL biometric device | The door, attendance | Both | `/iclock`, `tools/device-worker/`, `device_*` | Registered serial | Live since 4 Dec |
| Web Push | Phone notifications | Out | `/push/*`, `public/sw.js`, `src/lib/push.ts` | VAPID key pair (made by the system) | Deployed with part 86; needs the part 86 database update |
| Workers AI / Anthropic | The website assistant | Out | `/assistant/chat` | `ANTHROPIC_API_KEY` | Answers from the gym's facts until the owner adds the AI binding or the key |
| Open Food Facts | Barcode food lookup | Out | `/food/barcode/*` | None | Live |
| Cloudflare request data | The door page's VPN message | — | `/net` | None | Live |
| YDL | The old gym software: one-way move of data | In (by hand) | `scripts/ydl-*.py`, `MoveFromYdl.tsx`, `docs/ydl/` | None (read-only crawl, done by the owner's browser) | Moving done in parts; YDL stays read-only |
| GitHub Pages | The lucky draw site | Redirect | `/luckydraw` in the worker | None | Live |

## Supabase

- **Database**: see [DATABASE.md](DATABASE.md). The app uses the project URL and the public anon key; row-level security does the rest.
- **Auth**: email and password; mobile number login on top (`login_for_mobile`). The app also writes logins itself after an online booking or when the desk gives one (`app.make_auth_user`, `app.client_logins`). Supabase → Authentication → URL Configuration must list `https://www.shaanfitness.com` as the site URL and the reset and sign-up pages as redirect URLs.
- **Storage**: buckets `community-media`, `member-files`, `progress-photos` (private, per-client policies) and `studio-media` (public). Paths start with the studio id.
- **pg_cron and http**: 19 jobs and all outbound calls (DATABASE.md, section 7).

## Cloudflare

- **Pages** hosts the build and runs the worker ([DEPLOYMENT.md](DEPLOYMENT.md)).
- **Workers AI** is an optional binding `AI` on the Pages project; the assistant uses it when there is no Anthropic key.
- **A second Worker** at `device.shaanfitness.com` serves devices that can only speak plain HTTP.
- **Request data** (`request.cf`): `/net` returns the visitor's country and network so the door page can tell someone on a VPN why the door won't open for them.

## Razorpay

- **Settings**: Dashboard → Online booking → Razorpay. The key id is public (`settings.booking.key_id`); the key secret and webhook secret are write-only secrets. "Check Razorpay" tests the keys.
- **Orders**: database functions call Razorpay's API through the worker (`/razorpay/api/v1/…`, forwarded only to `api.razorpay.com`), because the database's own TLS connection to Razorpay failed on Supabase. They fall back to calling Razorpay directly if the website doesn't answer.
- **Confirmation**: a payment is accepted by whichever comes first — the checkout signature (HMAC-SHA256 with the key secret), the signed webhook (`POST /razorpay/webhook` → `razorpay_webhook`, HMAC with the webhook secret), or the 5-minute sweep that asks Razorpay. The others change nothing.
- **Webhook setup** (Razorpay dashboard → Webhooks): URL `https://www.shaanfitness.com/razorpay/webhook`, events for payments and orders, the same secret as in the dashboard.
- **Used by**: website booking (deposits and full payments), App Premium, online training packages, the Day Club.
- **Tests**: the local stack replaces `app.razorpay` with a stand-in (`supabase/fixtures/razorpay-mock.sql`, key id `rzp_test_LOCALMOCK123`).

## WhatsApp

Three providers, chosen in Dashboard → Notification & WhatsApp:

- **Green API** and **UltraMsg** send from a phone linked by QR code. Token in `studio_secrets` (`whatsapp_token`), instance details in `settings.whatsapp`.
- **Meta Cloud API** (official): needs a business number and a permanent token. Message templates are submitted and their approval tracked in `app.wa_templates` (job `shaan-wa-templates`, hourly).

All calls go through the worker's `/wa/relay` (forwarded only to those three services) with a direct fallback. When a channel fails, `app.channel_faults` keeps the reason, the dashboard shows "N WhatsApp messages are waiting", and the desk can send each one from its own WhatsApp in one tap. Codes that can't go by WhatsApp try email.

## Email

- **SMTP** through the worker's `/mail/send`, because the database can't speak SMTP. The database passes host, port (465 SSL or 587 STARTTLS), user and password per message; the worker only talks to SMTP-looking hosts on those ports.
- **Settings**: Dashboard → Notification & WhatsApp → Email Manager. For Gmail: host `smtp.gmail.com`, port 465, the Gmail address, and a Google app password (stored as `smtp_password`).
- Until it's connected, sign-up uses Supabase's own email, which reaches few inboxes.

## SMS and OTP vendors

`settings.sms` holds the provider (MSG91, Fast2SMS or Textlocal, or none) and the sender id; `settings.otp` the code settings. API keys are `sms_api_key` and `otp_vendor_api_key`. No vendor is connected today; codes go by WhatsApp and email.

## Meta (ads)

- **Pixel** on the website pages only (`src/site/pixel.ts`): page views, and ViewContent when someone looks at a program's times. The app itself (clients, the team) carries no pixel.
- **Conversions API** from the database, from what really happened: `meta_events` queues InitiateCheckout (a seat held while paying), Purchase (the amount paid), Schedule (a start time requested) and Lead (a website enquiry), each with a unique event id, and `app.run_meta_events` sends them every minute to `graph.facebook.com` with the token `meta_capi_token`. Email, mobile and names are sent only as SHA-256 hashes, as Meta asks. The pixel and the server send different events, so nothing is counted twice.
- **Settings**: Dashboard → Online booking → Meta ads (dataset id and token).
- The dashboard's Meta ads card warns when purchases can't reach Meta (no token).

## Justdial

- Justdial posts each lead to `https://www.shaanfitness.com/justdial/lead?key=<link key>` (GET or POST, form or JSON).
- `justdial_lead` checks the key (32+ characters, from `settings.justdial`), limits the rate, cleans the phone number and makes or updates an enquiry; the raw lead is kept in `justdial_leads`.
- The owner's card (Dashboard → Online booking → Justdial, `src/components/Justdial.tsx`) switches it on or off, shows the link to send to Justdial and the latest leads. The key should move to `studio_secrets` (SECURITY.md, F3).

## The eSSL biometric device (door and attendance)

- **Protocol**: eSSL / ZKTeco "ADMS push". The device calls `/iclock/cdata` (hello, punches, users), `/iclock/getrequest` (asks for commands) and `/iclock/devicecmd` (reports results). The worker accepts the `.aspx` variants some firmware uses.
- **Database**: `device_hello`, `device_upload`, `device_poll`, `device_report` act only for devices registered in the Biometric Manager (`biometric_devices`). They record punches (`device_punches`), mark attendance, keep the device's user list in step with plans (`device_commands`: add, update, block, unblock), move each client's time zone for their entry window every minute (`shaan-entry-times`, `device_time_periods`) and run one-off operations (`device_operations`, for example opening the door with `AC_UNLOCK`).
- **QR door page** `/door/:code`: a client scans the QR at the entrance, signs in if needed, and the database asks the device to open. If the device doesn't confirm within 18 seconds, the desk is alerted.
- **Alerts**: `shaan-device-offline` warns the desk when the device stops calling in.
- **Plain HTTP**: devices without HTTPS use `device.shaanfitness.com` (`tools/device-worker/worker.js`).
- **Testing**: `scripts/e2e-device.py` with the simulator (`scripts/device-sim/serve-worker.mjs`).

## Web Push (phone notifications)

- Standard Web Push, no app store: the browser or installed app subscribes (`src/lib/push.ts`, `src/components/PushCard.tsx`), the subscription is saved by `push_subscribe`.
- The studio's VAPID key pair is made once by the worker (`/push/keys`) and stored in `studio_secrets`.
- Triggers queue pushes from client notifications, desk alerts, coach notices and chat messages (`app.push_outbox`). `shaan-push` sends them every minute through `/push/send`, which encrypts each message (RFC 8291, aes128gcm) and signs it (VAPID, RFC 8292), and only to the known push services. Door alerts go out at once.
- People choose kinds (app, chat, alerts, door, coach) in More → Notifications on this phone.
- iPhones show web notifications only for the app added to the Home Screen (iOS 16.4 and later).

## AI for the website assistant

- `/assistant/chat` answers from the gym's facts (`assistant_config`): with Claude when the Cloudflare secret `ANTHROPIC_API_KEY` is set (model from `ANTHROPIC_MODEL`), else with Workers AI when the `AI` binding exists (model from `AI_MODEL`), else from the facts alone without AI.
- The database decides whether it may answer and how much (`assistant_begin`, `assistant_end`), and keeps 30 days of questions and answers for the owner.
- The health check, diet maker, recipe maker, plan check and coach engines don't use an online AI; they are rules in the code (`src/lib/`).
- How SFOS makes the AI provider replaceable: [SFOS-ROADMAP.md](SFOS-ROADMAP.md#412-ai-provider-layer).

## Open Food Facts

`/food/barcode/<digits>` looks up a product on `world.openfoodfacts.org`, keeps only the nutrition the app uses, and caches answers at the edge for a week (misses for a day).

## YDL (the previous gym software)

- YDL's admin is read, never written. A one-time crawl of its structure (page by page, without personal data) is in `docs/ydl/`; `tools/ydl/parity.py` checks that every label YDL shows exists in this app.
- Data moves in parts: the owner exports from YDL, `scripts/ydl-exports-to-sql.py` turns the exports into SQL outside the repository, and the dashboard's "Move from YDL" page or a pasted SQL file brings it in. Aadhaar, PAN and GST numbers are never read from YDL.
- YDL's history registers are kept as they were in `ydl_history`.

## Adding an integration

1. Add any secret key name to `studio_secrets`'s allowed keys (in a migration) and to `set_studio_secret`; never put a secret in `settings`.
2. Put every outbound call in one `app.<provider>` function so tests can replace it, with a timeout.
3. If the database can't reach the service reliably, add a relay route to the worker that forwards only to that service's hosts, with size limits.
4. Incoming webhooks: a worker route that passes the raw body and signature header to a `public` function, which verifies the signature before doing anything.
5. Record failures where the owner can see them (like `app.channel_faults`) and never show a provider's raw error to a client.
6. Document it here and in CHANGELOG.
