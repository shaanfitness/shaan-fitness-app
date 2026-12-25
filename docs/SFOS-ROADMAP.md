# SHAAN FITNESS OPERATING SYSTEM (SFOS): technical roadmap

> GREAT leaders build GREAT teams. GREAT teams use GREAT systems. GREAT systems get GREAT results.

SFOS turns this application from the gym's CRM and apps into the system the whole company runs on: the founder's control centre, every department's workspace, human employees and AI agents working on one task list, with communication, meetings, intelligence, money, people, training, automation and audit in one place.

**SFOS is not a new application.** It is built inside this repository, on this database, with this stack. Every module below extends tables, functions and screens that already exist, and adds new ones only where nothing exists yet.

## 1. Rules for building SFOS

1. **Same system.** Same repository, same Supabase database, same React app (new pages in the dashboard), same edge worker. No second backend, no microservices, no new framework.
2. **Extend, never replace.** Follow-ups, alerts, coach notices, chats, the business report, payroll and the rest keep working exactly as they do; SFOS reads them and builds on them. A working feature is never rebuilt.
3. **Database first.** Business rules, permissions and automation live in Postgres functions and row-level security, as today. Screens only show and ask.
4. **One studio column, one permission model.** Every new table has `studio_id`, row-level security, and checks through the existing helpers (`app.is_owner`, `app.can`, …) plus the new department helpers.
5. **Humans approve what matters.** AI agents draft and propose; anything touching money, health data, messages to clients, logins or deletions waits for a person with the right to approve it, unless the founder explicitly allows that action for that agent.
6. **Every action is audited**, human or agent, in an append-only log.
7. **Replaceable AI.** No module calls an AI vendor directly. All AI goes through one provider layer, so the vendor or model can change by editing a setting.
8. **No new dependencies without a reason**, recorded in the pull request.
9. **Backward compatible migrations**, tested, released with a backup (see [DEPLOYMENT.md](DEPLOYMENT.md)).
10. **Interfaces stay card-by-card**, one question at a time, English and Telugu.

## 2. What already exists to build on

| SFOS needs | Already in the system | Where |
|---|---|---|
| People and roles | Staff (owner, front desk, coach, doctor), logins, per-person access rights, attendance, leave, payroll, targets | `staff`, `app.can`, `src/lib/access-control.json`, `staff_attendance`, `leave_requests`, `staff_payroll`, `payroll_entries`, `staff_targets` |
| Tasks | Follow-ups with outcomes; desk alerts; coach "For you" notices; at-risk clients; door requests | `follow_ups`, `staff_alerts`, `coach_notices`, `client_risk`, `door_requests` |
| Communication | Direct chat between team and clients; phone notifications; WhatsApp and email outbox | `dm_threads`, `dm_messages`, `push_*`, `messages` |
| Intelligence | Business report with CSVs and a weekly email; YDL's twenty analysis reports; dashboard designs, Growth design; kept client facts | `run_business_report_emails`, `src/screens/staff/analysis/`, `Growth.tsx`, `member_facts` |
| Money | Subscriptions, payments, receipts, expenses, vendors, payroll, online sales, App Premium | `subscriptions`, `payments`, `expenses`, `vendors`, `payroll_entries`, `online_bookings`, `app_premium` |
| Knowledge | Help videos, the exercise library, coach programs and guides, website guides | `help_videos`, `src/data/`, `program_library`, `src/site/guides.ts` |
| Automation | 19 scheduled jobs, 208 triggers, a message sender with retries, switches | `cron` jobs, `app.run_*`, `studios.settings.app` |
| AI | Website assistant with Claude or Workers AI behind one worker route | `/assistant/chat`, `app.assistant_*` |
| Audit | Activity log, receipt changes, deleted check-ins, plan changes | `activity_log`, `receipt_changes`, `attendance_deletions`, `subscription_changes` |
| Security | Row-level security everywhere, secrets table, rate limits on logins | see [SECURITY.md](SECURITY.md) |

## 3. Target architecture

```
                         Founder control centre (/os)
                                    │
     ┌──────────────┬───────────────┼───────────────┬──────────────────┐
 Department     Department      Department      Department   …  16 workspaces (/os/d/:slug)
 workspace      workspace       workspace       workspace
     │              │               │               │
     └──────── one task list · one inbox · one calendar · one knowledge base ────────┘
                                    │
             humans (staff logins)  │  AI agents (agents, acting through the same functions)
                                    ▼
      Postgres: existing tables + SFOS tables · RLS · functions · event log · automation engine
                                    │
           Edge worker: /ai/run (provider adapters) · existing relays · push
```

New schema pieces (all in `public` with row-level security, internals in `app`):

| Area | New tables | Builds on |
|---|---|---|
| Organisation | `departments`, `department_members` | `staff`, `app.can` |
| Tasks | `tasks`, `task_events`, `task_links` | `follow_ups`, `staff_alerts`, `coach_notices`, `client_risk` (linked, not copied) |
| Communication | `channels`, `channel_members` (department channels on top of `dm_threads`) | `dm_threads`, `dm_messages`, `push_*` |
| Meetings | `meetings`, `meeting_attendees`, `meeting_notes`, decisions and actions as `tasks` | `tasks`, push |
| Intelligence | `kpis`, `kpi_values`, `goals` | business report, `member_facts`, analysis |
| Finance | `budgets`, `cost_centres`, views for profitability | `payments`, `expenses`, `payroll_entries`, `subscriptions` |
| HR and development | `job_roles`, `skills`, `staff_skills`, `reviews`, `development_plans`, `onboarding_steps` | `staff`, `leave_requests`, `staff_targets`, payroll |
| Knowledge | `knowledge_articles`, `article_versions`, `learning_paths`, `learning_progress` | `help_videos`, programs, guides |
| Automation | `app.events` (event log), `automations`, `automation_runs` | triggers, cron, `messages` |
| AI | `ai_providers`, `ai_models`, `agents`, `agent_permissions`, `agent_runs`, `agent_actions`, `prompts` | `/assistant/chat`, `studio_secrets` |
| Audit and security | `audit_events` (append-only), `access_reviews` | `activity_log`, `login_tries` |

## 4. Modules

### 4.1 Organisation: departments and people

- `departments (id, studio_id, slug, name, purpose, head_staff_id, sort, active)`.
- `department_members (department_id, staff_id, role: head | member | viewer, since)`.
- Helpers: `app.in_department(dept)`, `app.heads_department(dept)`, `app.my_departments()`.
- Human employee accounts are the existing `staff` records with their logins (`staff_set_password`). A new employee is added exactly as today, then placed in departments. Nothing about logins changes.
- The founder is the studio owner (`app.is_owner`) and sees every department.
- New access keys (`sfos.tasks`, `sfos.meetings`, `sfos.finance`, …) are added to `src/lib/access-control.json` and checked by `app.can`, so the owner gives SFOS rights the same way as every other right.

Starting departments (each maps to pages that already exist; its workspace gathers them):

| # | Department | Existing pages and data it uses |
|---|---|---|
| 1 | Founder's Office | Dashboard designs, Growth, business report, at-risk, all departments |
| 2 | Sales and Enquiries | Enquiries, follow-ups, Justdial, website leads, booking funnel, Meta ads |
| 3 | Client Success and Retention | At-risk clients, renewals, freezes, feedback, "we miss you" messages |
| 4 | Front Desk and Operations | Today, attendance, door, batches, start times, appointments |
| 5 | Coaching and Programs | Coach app, programs, workouts, plan checks, client briefs |
| 6 | Nutrition | Diet maker, diets, foods, recipe maker, food checks |
| 7 | Health and Medical | Health check, doctor app, medical answers (restricted) |
| 8 | Online Training | Online packages, online clients, check-ins, worldwide app, App Premium |
| 9 | Marketing and Brand | Website settings, Meta, campaigns, transformations, reels |
| 10 | Community and Events | Community, challenges, 66 Days, events pages |
| 11 | Finance and Accounts | Payments, receipts, registers, expenses, vendors, GST, payroll totals |
| 12 | People and HR | Staff, trainers, attendance, leave, payroll, targets |
| 13 | Training and Academy | Help videos, knowledge base, learning paths for staff |
| 14 | Facilities and Equipment | Equipment, device status, holidays, timings |
| 15 | Technology and Data | Settings, integrations status, security dashboard, audit |
| 16 | Partnerships and Sponsorships | Events, sponsors, corporate deals (new, light) |
| 17 | Customer Support | Chats, door requests, app feedback, complaints |

### 4.2 Central task management

- `tasks (id, studio_id, department_id, title, detail, status: open | doing | waiting | done | cancelled, priority, due_at, assignee_staff_id, assignee_agent_id, created_by_staff_id, created_by_agent_id, source: manual | follow_up | alert | coach_notice | risk | meeting | automation | agent, source_id, member_id, needs_approval, approved_by, approved_at, created_at, updated_at, done_at)`.
- `task_events` keeps every change (assign, comment, status, approval).
- **Existing work isn't copied.** A view `task_inbox` unions `tasks` with open `follow_ups`, unhandled `staff_alerts`, unseen `coach_notices` and unresolved `client_risk`, each with its source and a link to the page that handles it. Doing the work in the original page closes it in the inbox. New task types live in `tasks`.
- Row-level security: assignee, their department head, the owner, and people with `sfos.tasks` on that department. Tasks linked to a client inherit the client's access rule (a task about a client's health is visible only to those who may see that health).
- Functions: `task_create`, `task_update`, `task_assign`, `task_comment`, `task_done`, `task_approve`. Each writes `task_events` and `audit_events`, and pushes to the assignee.

### 4.3 Automated delegation

- A task created without an assignee goes to its department's **delegation rule**: round-robin among members who are checked in today (`staff_attendance`), least open tasks, a named role (for example the client's trainer from `members.trainer_id`), or an agent.
- Rules live in `automations` (4.9) as actions of type `assign`, so delegation and automation are one engine.
- Escalation: overdue tasks move to the department head, then the founder, after times the department sets.

### 4.4 Department communication

- Department channels reuse the chat that exists: a `channels` row points at a `dm_threads` thread of kind `channel`; `channel_members` follows `department_members` automatically.
- Messages, read state and push notifications work as today. A message can become a task in one tap (`task_links`).
- Announcements from the founder go to all channels and as a push.

### 4.5 Meetings and collaboration

- `meetings (id, studio_id, department_id, title, starts_at, ends_at, place_or_link, agenda, status)`, `meeting_attendees`, `meeting_notes`.
- Decisions are notes of kind `decision`; action items are `tasks` with `source = meeting`, so they appear in everyone's inbox.
- Reminders by push before the meeting (the cron pattern used for session reminders).
- Later: an agent drafts the minutes from the notes and proposes the action items for the organiser to accept.

### 4.6 Business intelligence

- `kpis (id, studio_id, department_id, code, name, unit, direction, query_fn, target)` where `query_fn` names an `app.kpi_*` function; `kpi_values (kpi_id, period, value, computed_at)` filled nightly by one cron job.
- First KPIs come straight from what exists: active clients, renewals due and done, collections (from the business report), new leads by source, conversion from lead to paid, at-risk count, check-ins, online clients, App Premium, average revenue per client.
- The founder control centre shows the KPIs against targets with trends; each department sees its own.
- `goals` link a KPI to an owner and a date; off-track goals open a task for the department head.

### 4.7 Finance and profitability

- Views first, no new money tables: revenue by program, batch, coach and channel (`payments` × `subscriptions` × `plans`); costs by category (`expenses`) and people (`payroll_entries`); contribution per program and per coach; cash in versus due.
- `cost_centres` (one per department or program) and `budgets (cost_centre, month, amount)` for plan-versus-actual.
- Restricted by `sfos.finance` and the owner; front desk keeps exactly the money rights it has today.
- The Finance agent (4.10) drafts the weekly finance note from these views; it never records or changes a payment.

### 4.8 People, HR and development

- `job_roles` (designation, department, responsibilities, the access rights it implies), `skills`, `staff_skills (level, verified_by)`.
- `onboarding_steps` per job role; a new hire gets them as tasks (accounts, training, first shifts).
- `reviews` (period, reviewer, scores, notes; visible to the person, their head and the owner) and `development_plans` with goals and learning paths (4.9).
- Attendance, leave, payroll and targets stay where they are and appear in each person's profile.
- When someone leaves: one function closes their logins, reassigns their tasks and clients, and records the access review.

### 4.9 Training and knowledge management

- `knowledge_articles (id, studio_id, department_id, title, body, kind: sop | policy | guide | faq | script, audience: staff | coaches | all, status: draft | published, owner_staff_id)` with `article_versions` for history.
- Standard operating procedures for each department (opening the gym, a renewal call, a door failure, a refund) are articles; tasks can link the SOP they follow.
- `learning_paths` (ordered articles, videos from `help_videos`, quizzes) and `learning_progress` per person; required paths come from the job role.
- Agents read published articles as their instructions and facts, so updating an SOP updates how the agent works.

### 4.10 Automation engine

- **Event log.** `app.events (id, studio_id, kind, entity, entity_id, data, at)` written by small triggers on the tables that matter (payment recorded, subscription ending, lead created, check-in, task overdue, KPI off track). This is an outbox: cheap to write, processed later.
- **Rules.** `automations (id, studio_id, department_id, name, on_event, conditions jsonb, actions jsonb, active, created_by)`. Actions: create a task, assign, send a message through the existing outbox, push, ask an agent, set a field through an allowed function.
- **Runner.** One cron job (`shaan-automations`, every minute) reads new events, evaluates rules and runs actions through the same `public` functions people use, recording `automation_runs`.
- Existing cron jobs keep running as they are. Over time, those that are simple "when X, send Y" rules can be expressed as automations, one at a time, with the old job switched off only after the rule is proven.

### 4.11 AI department agents

- `agents (id, studio_id, department_id, name, purpose, provider_id, model_id, prompt_id, active, autonomy: suggest | draft | act)`.
- `agent_permissions (agent_id, action, scope, needs_approval)`: an allow-list of database functions the agent may ask for (for example `task_create`, `add_follow_up`, and a new `message_draft` that only queues a draft for a person to send), each with or without approval. Agents never get table access or the ability to run SQL.
- **How an agent runs** (keeps secrets and permissions in the database):
  1. A schedule, an automation or a person asks for a run. `app.agent_run(agent, input)` builds the context from views the agent is allowed to read (never health or bank details unless the agent's department and permissions allow it).
  2. The database calls the worker's `/ai/run` (via the `http` extension, like the other relays) with the provider, model, prompt, context and the list of allowed actions as tools.
  3. The worker calls the provider through the provider layer (4.12) and returns the answer and any proposed actions.
  4. The database checks each proposed action against `agent_permissions`. Allowed actions run through the normal function; actions that need approval become `agent_actions` rows and a task for the approver. Everything is written to `agent_runs` (input summary, output, tokens, cost, duration) and `audit_events`.
- First agents (suggest or draft only):
  - **Sales**: reads new leads and follow-ups, drafts the first message and the next follow-up for each.
  - **Retention**: reads at-risk clients, proposes who to call and what to offer, drafts the message.
  - **Front desk**: prepares tomorrow's list (renewals, balances, birthdays, start times).
  - **Coaching assistant**: summarises a client's week (sets logged, check-ins, food) for the coach before a session. Health data only for that client's care team.
  - **Finance**: drafts the weekly money note from the finance views.
  - **Founder's brief**: each morning, the KPIs off track, overdue tasks by department, and decisions waiting.
- Messages to clients always go out in the gym's voice: gratitude, never apology.

### 4.12 AI provider layer

- `ai_providers (id, studio_id, kind: anthropic | workers_ai | openai_compatible | …, base_url, secret_key_name, active)` and `ai_models (id, provider_id, model, purpose, price_in, price_out)`. Keys stay in Cloudflare secrets or `studio_secrets`; the rows only name them.
- The worker gets one route, `/ai/run`, with one adapter per provider kind and a common request and answer shape (messages, tools, tool calls, usage). The existing `/assistant/chat` moves onto the same adapters, keeping its behaviour.
- `/ai/run` accepts calls only with a shared secret header that the database holds (closing finding F7 for AI); it never acts as an open relay to a paid model.
- Replacing a vendor = adding an adapter (if new) and changing the agent's `provider_id`/`model_id`. Prompts are versioned in `prompts` so a change can be compared and rolled back.
- Cost control: a monthly budget per studio and per agent, checked before each run; runs stop and a task goes to the founder when the budget is reached.

### 4.13 Audit logs and security management

- `audit_events (id, studio_id, at, actor_kind: staff | client | agent | system, actor_id, action, entity, entity_id, before, after, ip_hash, reason)`. Append-only: no update or delete grants for anyone, a trigger that refuses changes, and only the owner (and `sfos.audit`) can read it. `activity_log` keeps working; new functions write to `audit_events`, and `activity_log` entries are copied into it.
- **Read auditing for sensitive data**: functions that return health or billing identity record who read which client's record.
- **Security dashboard** (Technology and Data): failed sign-ins (`app.login_tries`), secrets present and their age (`studio_secret_status`), device online, push and message failures, tables without row-level security (must be none), the list of functions visitors can call, open findings from [SECURITY.md](SECURITY.md).
- **Access reviews** every quarter: the owner confirms each person's and agent's rights; the result is stored in `access_reviews`.

### 4.14 Founder control centre

One page, `/os`, the first thing the founder sees:

- Today's picture: money in, check-ins, leads, at-risk clients (all from what exists today).
- KPIs off track, by department, with the owner of each.
- Decisions waiting for the founder: approvals (agents' proposals, discounts, refunds), escalated tasks.
- Departments at a glance: open and overdue tasks, who is in today.
- The morning brief from the Founder's Brief agent.
- One-tap delegation: turn anything on the page into a task for a department.

## 5. Phases

Sizes: S = up to a week, M = two to three weeks, L = a month or more, for one developer.

| Phase | Delivers | Size | Depends on |
|---|---|---|---|
| **0. Foundation hardening** | Backups confirmed and a restore tested; repository private; branch protection; CI running `tsc`, `build` and the database tests on every pull request; SECURITY findings F3 and F4 resolved | M | — |
| **1. Organisation, tasks, audit** | `departments`, `department_members`, `tasks`, `task_events`, `task_inbox` view over existing work, `audit_events`, the founder control centre v1 and a department workspace page | L | 0 |
| **2. Communication and meetings** | Department channels on the existing chat, meetings with notes and action items, push reminders | M | 1 |
| **3. Automation and delegation** | `app.events`, `automations`, the runner, delegation rules, escalation | L | 1 |
| **4. AI provider layer and first agents** | `/ai/run` with adapters, `ai_providers`, `agents`, `agent_permissions`, `agent_runs`, `agent_actions`; the assistant moved onto it; Sales, Retention and Founder's Brief agents in suggest/draft mode | L | 1, 3, F7 |
| **5. Intelligence and finance** | KPIs and targets, profitability views, budgets, the Finance agent | M | 1 |
| **6. People and knowledge** | Job roles, skills, reviews, development plans, onboarding steps; the knowledge base and learning paths; agents reading SOPs | L | 1 |
| **7. Wider autonomy and more studios** | Agents allowed to act on chosen low-risk actions; the security dashboard and access reviews; checks that everything works with a second studio | M | all |

Each phase ends with: migrations and their tests, browser tests for the new screens, docs and changelog updated, a rehearsed database release, and the founder's sign-off.

## 6. Recommended next milestone: SFOS-1 "One task list"

The smallest step that makes the company run from one place, without changing anything that works.

**Before it (Phase 0, required):** backups confirmed with a tested restore; repository private; branch protection on `main`; a CI workflow for pull requests running `npx tsc -b`, `npm run build` and `scripts/test-db.sh`.

**Database** (one migration, `…_sfos_tasks.sql`, safe to run twice):
- `departments` and `department_members` with row-level security; the 17 starting departments seeded empty of members (the owner fills them).
- `tasks` and `task_events` as in 4.2; `task_inbox` view over `tasks`, open `follow_ups`, unhandled `staff_alerts`, unseen `coach_notices` and unresolved `client_risk`.
- `audit_events`, append-only, written by the new functions.
- Functions `department_save`, `department_member_set`, `task_create`, `task_update`, `task_assign`, `task_comment`, `task_done`; push to the assignee through the existing `app.push_queue`.
- New access keys `sfos.departments`, `sfos.tasks`.
- Test `supabase/tests/91_sfos_tasks.sql`: who can see and change which task (owner, head, member, other department, client, visitor); the inbox shows existing follow-ups and alerts without copying them; audit rows can't be changed or deleted.

**App:**
- `/os` founder control centre v1: today's numbers (existing queries), the inbox by department, overdue tasks, "make a task" card.
- `/os/d/:slug` department workspace: its inbox, its members, links to its existing pages (from section 4.1's table).
- "My tasks" on the staff and coach home screens.
- Menu group "Operating System" in `src/nav.ts`; strings in English and Telugu; one card per question.

**Done when:** the owner can create departments, place the team, create and assign a task from any page, and every existing follow-up, alert, coach notice and at-risk client appears in the right inbox; all existing tests still pass; the release is rehearsed and applied after a backup.

## 7. Keeping this roadmap honest

- Update this file when a phase starts or finishes, and when a design changes.
- Record each SFOS migration in [CHANGELOG.md](CHANGELOG.md) and each new table in the catalogue (`python3 scripts/db-catalogue.py`).
- If a module turns out to duplicate something that exists, change the module, not the existing feature.
