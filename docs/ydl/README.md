# YDL reference (structure only)

This folder holds the reference we build the Shaan Fitness replica from. It was read from the YDL admin
dashboard on 8 Oct 2026, without changing anything there.

- `ydl-admin-structure.json` — every YDL admin page (152 menu links plus the detail pages they open):
  headings, tabs, form fields in order (label, field name, type, required, dropdown options), filters,
  table columns, buttons, pop-ups and the links each list opens. `menu` is YDL's exact menu tree, in YDL's order.
- `PAGES.md` — the same, as a readable page-by-page list. Rebuild it with `python3 scripts/ydl-index.py`.

No client or staff data is kept: names, phone numbers, emails, addresses, amounts and per-row values were
removed, and lists of people are shown only as counts such as `{17 people/records}`.

## Re-check, 31 Dec 2026 (owner and staff logins, read-only)

Nothing was saved or submitted in YDL. No client, staff or bank details were copied.

- **Menu:** nothing removed since 8 Oct. New: *Session Requests & Feedbacks* (Trainers) and *Reset Password* (account menu).
- **Pages:** all 148 menu pages open. Changed since 8 Oct: membership plans have two new switches (stop buying in the
  client app; book classes in the client app); the Subscriptions Register filters by invoice date or start date; Add
  Trainer and Add Staff Account take weekly shifts (three a day, Monday to Sunday); Staff Access Control adds *Allow
  Edit & Delete Session* and *Registers*, and can copy the settings of another branch. The Client Rep field is editable
  only by the owner or manager, whatever the access settings say.
- **YDL as the provider (what it controls for a subscribed gym):** a subscription with an end date and automatic
  deactivation after it (the dashboard shows "expiring on … and will get auto-deactivated post expiry"); renewal by
  bank transfer or UPI with a screenshot sent to YDL; paid add-ons (DLT SMS at a yearly fee with credits, recharged by
  card); the Email Manager only after talking to YDL; a white-label client app and trainer app per gym (phones only);
  deactivating a centre deactivates its memberships, clients, app payments and client app; support by phone, email
  and remote desktop.
- **Staff login:** the same menu as the owner's, less Branch Analysis. A page the staff member may not use opens YDL's
  "FEATURE LOCKED" page (`/merchant/subcription/upgrade/<KEY>/`), the same page a plan's missing feature opens. Some
  owner pages (Profit & Loss, Fitness Center Settings, Branch Analysis) still opened by their address although the
  menu hid them: YDL checks the menu, not the page.
- **In this app (part 95, the Control Room):** the provider side above, for Shaan Fitness to give this app to other
  gyms. A locked gym is refused by the database on every table and check, not only hidden in the menu.
