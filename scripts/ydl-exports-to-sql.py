#!/usr/bin/env python3
"""YDL's exports → one paste-in SQL file that brings every client over at once.

Usage:
    python3 scripts/ydl-exports-to-sql.py <folder with YDL exports> [-o <out.sql>]

The folder holds YDL's own exports (.csv or .xlsx, any file names). Each file is recognised by its headings:
    Members › Client DataBase / My Members (and Deactivated Members)   → clients
    Enquiry › Enquiry List                                             → enquiries
    Accounts › Account Registers › Sales / Subscriptions Register      → bills (invoices)
    Accounts › Account Registers › Receipt Register                    → payments
    Follow Ups, Freeze Register, Extension Register, Client Attendance → the rest

It follows the dashboard's Move from YDL page (src/db/ydlImport.ts) column for column, and the SQL uses the same
database rules (app.import_*_row), so running it twice changes nothing the second time, clients already here are
matched by member code or mobile, and nothing is sent to clients. The output holds client details: keep it outside
the repository (the default is ~/ydl-import/).
"""
from __future__ import annotations

import argparse
import csv
import datetime as dt
import io
import json
import re
import statistics
import sys
from collections import Counter, defaultdict
from pathlib import Path

# --- Columns, as in src/db/ydlImport.ts ---------------------------------------------------------------------------------
CLIENT = [
    ("member_code", "", ["member code", "customer id", "customer id.", "customer code", "client code", "member id", "client id"]),
    ("name", "name_number", ["member name & number", "customer name", "member name", "client name", "name", "full name", "name & number",
                             "customer picture & customer name"]),
    ("phone", "phone", ["mobile number", "mobile", "mobile no", "mobile no.", "phone", "phone number", "contact number", "contact", "number",
                        "customer phone no.", "customer phone no"]),
]
MEMBER = [
    (CLIENT[0][0], "", CLIENT[0][2] + ["code"]), CLIENT[1], CLIENT[2],
    ("first_name", "", ["first name"]), ("last_name", "", ["last name", "surname"]),
    ("enquiry_code", "", ["enquiry code", "enquiry id"]),
    ("email", "", ["email", "email address", "email id", "e-mail", "customer email"]),
    ("gender", "", ["gender", "sex"]),
    ("date_of_birth", "date", ["date of birth", "dob", "birth date", "birthday"]),
    ("joined_on", "date", ["date of joining", "joining date", "joined on", "member since", "added on", "created on", "date of entry", "date"]),
    ("source_promotion", "", ["source of promotion", "lead source", "source"]),
    ("client_rep", "", ["client rep", "added by", "client representative", "rep", "handled by"]),
    ("trainer", "", ["assigned trainer", "trainer", "trainer name"]),
    ("biometric_code", "", ["biometric code", "biometric id", "biometric", "device code"]),
    ("alt_phone", "phone", ["alternate number", "alternate mobile", "alt number", "other number", "customer alternate phone no."]),
    ("occupation", "", ["occupation", "profession"]),
    ("street1", "", ["address", "street", "address line 1"]),
    ("city", "", ["city"]), ("pincode", "", ["pincode", "pin code", "zip"]),
    ("emergency_phone", "phone", ["emergency contact number", "emergency number", "emergency contact"]),
    ("notes", "", ["remarks", "notes", "note", "comment"]),
    ("type", "", ["type", "client type"]),
]
ENQUIRY = [
    ("enquiry_code", "", ["enquiry code", "enquiry id", "code"]), CLIENT[1], CLIENT[2],
    ("enquiry_date", "date", ["date of enquiry", "enquiry date", "date", "added on"]),
    ("email", "", ["email", "email address", "email id"]),
    ("gender", "", ["gender"]),
    ("client_rep", "", ["handled by", "client rep", "added by", "staff name"]),
    ("source_enquiry", "", ["source of enquiry", "enquiry source"]),
    ("source_promotion", "", ["source of promotion", "lead source"]),
    ("notes", "", ["remarks", "comment", "notes"]),
    ("not_interested", "", ["not interested", "enquiry status", "lead status"]),
]
SUBSCRIPTION = [
    ("invoice_no", "", ["invoice no.", "invoice no", "invoice no..", "invoice number", "bill no"]),
    ("invoice_date", "date", ["invoice date", "purchase date", "bill date", "sale date"]),
    *CLIENT,
    ("email", "", ["customer email", "email"]),
    ("alt_phone", "phone", ["customer alternate phone no.", "alternate number"]),
    ("plan", "", ["plan name", "package name", "membership", "plan", "membership name", "subscription name"]),
    ("start_date", "date", ["start date", "from"]),
    ("end_date", "date", ["end date", "to", "expiry date"]),
    ("status", "", ["plan status", "status", "subscription status"]),
    ("net_amount", "number", ["net sale amount", "net amount", "sale amount", "net price"]),
    ("gst_amount", "number", ["gst", "tax", "gst amount", "total tax amount"]),
    ("total_amount", "number", ["total sale amount", "total price", "total bill amount", "total amount", "amount"]),
    ("discount", "number", ["discount", "coupon discount"]),
    ("sessions_used", "sessions", ["sessions", "sessions used", "used sessions"]),
    ("trainer", "", ["trainer name", "trainer", "assigned trainer"]),
    ("bill_rep", "", ["bill rep", "sold by", "sales rep", "added by", "staff name"]),
    ("client_rep", "", ["client rep", "client rep."]),
    ("cancel_reason", "", ["cancel reason"]),
    ("source_promotion", "", ["source of promotion"]),
    # Sales Register only: what was paid against the bill, and how.
    ("paid_amount", "number", ["paid amount"]),
    ("mode", "", ["payment type", "payment mode", "mode"]),
]
RECEIPT = [
    ("receipt_no", "", ["receipt no.", "receipt no", "receipt number"]),
    ("receipt_date", "date", ["receipt date", "receipt date.", "payment date", "paid on", "date"]),
    ("invoice_no", "", ["invoice no..", "invoice no.", "invoice no", "invoice number"]),
    ("amount", "number", ["receipt paid amount", "paid amount", "amount paid", "amount", "receipt amount"]),
    ("mode", "", ["mode", "payment mode", "mode of payment"]),
    ("added_by", "", ["receipt added by", "added by", "received by"]),
    ("status", "", ["receipt status", "status"]),
]
FOLLOW_UP = [
    ("member_code", "", ["member code", "enquiry code", "customer id", "code"]), CLIENT[1], CLIENT[2],
    ("type", "", ["follow up type", "followup type", "type", "follow-up type"]),
    ("due_at", "datetime", ["follow up date", "follow up date & time", "next follow up", "next follow up date", "due date", "date & time", "date"]),
    ("assigned_to", "", ["assigned to", "handled by", "staff name", "assign to", "assign/schedule by"]),
    ("notes", "", ["remarks", "comment", "notes", "follow up remarks", "to do"]),
    ("convertibility", "", ["convertibility"]),
    ("status", "", ["status", "follow up status"]),
]
FREEZE = [*CLIENT, ("plan", "", ["package name", "plan name", "subscription name"]),
          ("days", "number", ["freeze days", "days", "no. of days"]),
          ("start_date", "date_range", ["freeze dates", "freeze date", "from date", "start date"]),
          ("fee", "number", ["freeze fees", "freeze fee", "fees", "fee"]), ("note", "", ["notes", "note", "remarks"])]
EXTENSION = [*CLIENT, ("plan", "", ["subscription name", "package name", "plan name"]),
             ("days", "number", ["no. of days added", "days added", "days"]),
             ("date", "date", ["extension date", "date"]),
             ("fee", "number", ["extension fees", "extension fee", "fees", "fee"]), ("note", "", ["notes", "note", "remarks"])]
# YDL's Client Attendance list has no date column: "Checkin time" holds the date and the time, so both read it.
ATTENDANCE = [*CLIENT, ("date", "date", ["date", "check in date", "attendance date", "check-in date", "checkin time", "check in time"]),
              ("check_in", "time", ["check in", "check in time", "in time", "check-in", "check-in time", "checkin time"]),
              ("check_out", "time", ["check out", "check out time", "out time", "check-out", "check-out time", "checkout time"]),
              ("source", "", ["source", "check in source", "type"])]

ORDER = ["members", "subscriptions", "receipts", "follow_ups", "freezes", "extensions", "attendance"]
NOTE = "Imported from YDL"


def norm_head(s: object) -> str:
    return re.sub(r"[*:]+$", "", re.sub(r"\s+", " ", str(s or "").replace("\ufeff", "").strip().lower())).strip()


# --- Reading the files ---------------------------------------------------------------------------------------------------
def cell_text(v: object) -> str:
    if v is None:
        return ""
    if isinstance(v, dt.datetime):
        return v.strftime("%Y-%m-%d %H:%M") if (v.hour or v.minute) else v.strftime("%Y-%m-%d")
    if isinstance(v, dt.date):
        return v.isoformat()
    if isinstance(v, float) and v.is_integer():
        return str(int(v))
    return str(v).strip()


def read_grid(path: Path) -> list[list[str]]:
    if path.suffix.lower() in (".xlsx", ".xlsm"):
        import openpyxl
        ws = openpyxl.load_workbook(path, read_only=True, data_only=True).worksheets[0]
        grid = [[cell_text(v) for v in row] for row in ws.iter_rows(values_only=True)]
    else:
        raw = path.read_bytes()
        text = raw.decode("utf-8-sig", errors="replace")
        if text.lstrip().lower().startswith(("<table", "<html", "<!doctype")):   # some "CSV" exports are HTML tables
            grid = html_table(text)
        else:
            dialect = csv.Sniffer().sniff(text[:4096], delimiters=",;\t") if text.strip() else csv.excel
            grid = [[c.strip() for c in row] for row in csv.reader(io.StringIO(text), dialect)]
    # The heading row is the first row with three or more filled cells (some exports start with a title line).
    for i, row in enumerate(grid[:10]):
        if sum(1 for c in row if c) >= 3:
            grid = grid[i:]
            break
    return [r for r in grid if any(c for c in r)]


def html_table(text: str) -> list[list[str]]:
    from html.parser import HTMLParser

    class P(HTMLParser):
        def __init__(self):
            super().__init__()
            self.rows, self.row, self.cell, self.inside = [], None, [], False

        def handle_starttag(self, tag, attrs):
            if tag == "tr":
                self.row = []
            elif tag in ("td", "th"):
                self.cell, self.inside = [], True

        def handle_endtag(self, tag):
            if tag in ("td", "th") and self.row is not None:
                self.row.append(re.sub(r"\s+", " ", "".join(self.cell)).strip())
                self.inside = False
            elif tag == "tr" and self.row is not None:
                self.rows.append(self.row)
                self.row = None

        def handle_data(self, data):
            if self.inside:
                self.cell.append(data)

    p = P()
    p.feed(text)
    return p.rows


def what_is(heads: list[str], name: str) -> str | None:
    h = set(heads)
    has = lambda *xs: any(x in h for x in xs)                                   # noqa: E731
    contains = lambda part: any(part in x for x in h)                           # noqa: E731
    if has("receipt no", "receipt no.", "receipt number", "receipt date", "receipt paid amount"):
        return "receipts"
    if has("invoice no", "invoice no.", "invoice number") and has("plan name", "package name", "membership", "plan", "subscription name"):
        return "sales" if has("paid amount") else "subscriptions"
    if contains("freeze"):
        return "freezes"
    if has("no. of days added", "days added") or contains("extension"):
        return "extensions"
    if has("follow up type", "followup type", "follow-up type", "follow up date", "next follow up"):
        return "follow_ups"
    if has("check in", "check in time", "in time", "check-in", "check-in time", "checkin time"):
        return "attendance"
    if has("enquiry code", "date of enquiry", "enquiry date") and not has("member code"):
        return "enquiries"
    if has("member code", "client code", "member name & number", "customer id", "name & number", "member name", "client name"):
        return "deactivated" if "deactiv" in name.lower() else "members"
    return None


# --- One value -----------------------------------------------------------------------------------------------------------
MONTHS = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]


def _ok(y: int, m: int, d: int) -> bool:
    try:
        dt.date(y, m, d)
        return 1900 < y < 2100
    except ValueError:
        return False


def parse_date(s: str) -> str | None:
    v = re.sub(r"\s+", " ", s.strip().lower().replace(".", "").replace(",", " "))
    if not v:
        return None
    if m := re.match(r"^(\d{4})-(\d{1,2})-(\d{1,2})", v):
        y, mo, d = int(m[1]), int(m[2]), int(m[3])
    elif m := re.match(r"^(\d{1,2})[-/](\d{1,2})[-/](\d{2,4})", v):
        y = int(m[3]) + (2000 if len(m[3]) == 2 else 0)
        mo, d = int(m[2]), int(m[1])
    elif m := re.match(r"^(\d{1,2})[- ]([a-z]{3})[a-z]*[- ](\d{4})", v):
        y, mo, d = int(m[3]), MONTHS.index(m[2]) + 1 if m[2] in MONTHS else 0, int(m[1])
    elif m := re.match(r"^([a-z]{3})[a-z]* (\d{1,2}) (\d{4})", v):
        y, mo, d = int(m[3]), MONTHS.index(m[1]) + 1 if m[1] in MONTHS else 0, int(m[2])
    else:
        return None
    return f"{y:04d}-{mo:02d}-{d:02d}" if _ok(y, mo, d) else None


def parse_clock(s: str) -> str | None:
    m = re.search(r"(\d{1,2})[:.](\d{2})(?::\d{2})?\s*(am|pm|a\.m\.|p\.m\.)?", s.strip().lower())
    if not m:
        return None
    h, mi, ap = int(m[1]), int(m[2]), (m[3] or "").replace(".", "")
    if ap:
        if not 1 <= h <= 12:
            return None
        h = h + 12 if ap == "pm" and h != 12 else (0 if ap == "am" and h == 12 else h)
    return f"{h:02d}:{mi:02d}" if h <= 23 and mi <= 59 else None


SHARED = {"check_in", "check_out"}     # may read a column another field reads too (date and time in one cell)


def guess_columns(fields, heads: list[str]) -> dict[str, int]:
    used: set[int] = set()
    out: dict[str, int] = {}
    for key, _, aliases in fields:
        for a in aliases:
            i = next((k for k, h in enumerate(heads) if h == a and (k not in used or key in SHARED)), None)
            if i is not None:
                out[key] = i
                used.add(i)
                break
    return out


def to_rows(fields, grid: list[list[str]], fixed: dict | None = None):
    heads = [norm_head(h) for h in grid[0]]
    cols = guess_columns(fields, heads)
    rows = []
    for line, cells in enumerate(grid[1:], start=2):
        row = dict(fixed or {})
        problems = []
        for key, typ, _ in fields:
            at = cols.get(key)
            raw = (cells[at] if at is not None and at < len(cells) else "").strip()
            if not raw or raw.lower() in ("none", "null", "-", "n/a", "na"):
                continue
            if typ == "date":
                d = parse_date(raw)
                if d:
                    row[key] = d
                else:
                    problems.append(f"{key}: {raw}")
            elif typ == "datetime":
                d = parse_date(raw)
                t = parse_clock(re.sub(r"^\S+\s*", "", raw)) or (parse_clock(raw) if re.search(r"\d{1,2}:\d{2}", raw) else None)
                if d:
                    row[key] = f"{d} {t}" if t else d
                else:
                    problems.append(f"{key}: {raw}")
            elif typ == "time":
                if t := parse_clock(raw):
                    row[key] = t
            elif typ == "sessions":
                if m := re.search(r"(\d+)\s*(?:/|of)\s*(\d+)", raw):
                    row["sessions_used"], row["sessions_total"] = m[1], m[2]
                elif raw.isdigit():
                    row["sessions_used"] = raw
            elif typ == "date_range":
                parts = [p.strip() for p in re.split(r"\s+(?:to|-|–)\s+|\s*(?:to|–)\s*", raw, flags=re.I) if p.strip()]
                a = parse_date(parts[0]) if parts else None
                b = parse_date(parts[1]) if len(parts) > 1 else None
                if a:
                    row[key] = a
                    if b:
                        row["end_date"] = b
                else:
                    problems.append(f"{key}: {raw}")
            elif typ == "name_number":
                num = re.search(r"(\+?\d[\d\s-]{8,}\d)", raw)
                name = (raw.replace(num[0], "") if num else raw)
                name = re.sub(r"\s*[(|]\s*$", "", re.sub(r"[()\-|,]+\s*$", "", name)).strip()
                if name:
                    row["name"] = name
                if num and "phone" not in row:
                    row["phone"] = num[1]
            else:
                row[key] = raw
        rows.append((line, row, problems))
    return rows, cols, heads


# --- YDL's codes ---------------------------------------------------------------------------------------------------------
def plan_status(s: str | None) -> str | None:
    v = (s or "").strip().lower()
    if v in ("ca", "cn", "cl", "cancel", "cancelled", "canceled"):
        return "cancelled"
    if v in ("de", "dl", "dt", "deleted", "delete"):
        return "deleted"
    return s


def member_kind(t: str | None) -> str:
    return "enquiry" if re.search(r"enquir|inquir|lead|prospect|not interested", (t or "").lower()) else "member"


# --- Building the SQL ----------------------------------------------------------------------------------------------------
def sql_text(s: str) -> str:
    return "'" + s.replace("'", "''") + "'"


def build(folder: Path):
    files = sorted(p for p in folder.iterdir() if p.is_file() and p.suffix.lower() in (".csv", ".xlsx", ".xlsm", ".xls", ".txt"))
    out: dict[str, list[dict]] = defaultdict(list)
    report: list[str] = []
    has_receipt_register = False
    sales: list[dict] = []
    for f in files:
        try:
            grid = read_grid(f)
        except Exception as e:                                                  # noqa: BLE001
            report.append(f"- {f.name}: couldn't be read ({e})")
            continue
        if len(grid) < 2:
            report.append(f"- {f.name}: no rows")
            continue
        heads = [norm_head(h) for h in grid[0]]
        kind = what_is(heads, f.name)
        if kind is None:
            report.append(f"- {f.name}: not recognised (headings: {', '.join(h for h in heads if h)[:200]})")
            continue
        fields, fixed = {
            "members": (MEMBER, {"kind": "member"}), "deactivated": (MEMBER, {"kind": "member", "active": "false"}),
            "enquiries": (ENQUIRY, {"kind": "enquiry"}), "subscriptions": (SUBSCRIPTION, None), "sales": (SUBSCRIPTION, None),
            "receipts": (RECEIPT, None), "follow_ups": (FOLLOW_UP, None), "freezes": (FREEZE, None),
            "extensions": (EXTENSION, None), "attendance": (ATTENDANCE, None),
        }[kind]
        rows, cols, _ = to_rows(fields, grid, fixed)
        kept = skipped = 0
        for line, r, problems in rows:
            r["_file"], r["_line"] = f.name, line
            if problems:
                r["_problems"] = problems
            if kind in ("members", "deactivated"):
                if not (r.get("name") or r.get("first_name")):
                    skipped += 1
                    continue
                # Client DataBase lists enquiries too: their "Client Code" is the enquiry code.
                typ = r.pop("type", None)
                if member_kind(typ) == "enquiry" and not r.get("enquiry_code"):
                    r["kind"] = "enquiry"
                    if r.get("member_code"):
                        r["enquiry_code"] = r.pop("member_code")
                    if re.search(r"not interested", typ or "", re.I):
                        r["not_interested"] = "true"
                out["members"].append(r)
            elif kind == "enquiries":
                if not r.get("name"):
                    skipped += 1
                    continue
                if "not_interested" in r:
                    r["not_interested"] = "true" if re.search(r"not interested|closed|lost", r["not_interested"], re.I) else "false"
                out["members"].append(r)
            elif kind in ("subscriptions", "sales"):
                if not (r.get("plan") and r.get("start_date")):
                    skipped += 1
                    continue
                if (st := plan_status(r.get("status"))) is not None:
                    r["status"] = st
                r["note"] = NOTE
                out["subscriptions"].append(r)
                if kind == "sales":
                    sales.append(r)
            elif kind == "receipts":
                if not (r.get("invoice_no") and r.get("amount") and r.get("receipt_date")):
                    skipped += 1
                    continue
                has_receipt_register = True
                r["note"] = NOTE
                out["receipts"].append(r)
            elif kind == "follow_ups":
                if re.search(r"done|closed|complete|success|not interested", r.get("status", ""), re.I):
                    skipped += 1
                    continue
                if not r.get("due_at"):
                    skipped += 1
                    continue
                out["follow_ups"].append(r)
            else:
                if kind == "attendance" and not r.get("date"):
                    skipped += 1
                    continue
                out[kind].append(r)
            kept += 1
        missing = [k for k, _, _ in fields if k not in cols and k in ("member_code", "name", "phone", "plan", "start_date", "invoice_no", "amount", "date")]
        report.append(f"- {f.name}: {kind}, {kept} rows" + (f", {skipped} left out (empty or already handled)" if skipped else "")
                      + (f"; no column for {', '.join(missing)}" if missing else ""))

    # Clients who only appear on bills (Sales Register) still come in, with what the bill shows.
    known = {(r.get("member_code") or "").lower() for r in out["members"]} - {""}
    seen: set[str] = set()
    for s in out["subscriptions"]:
        code = (s.get("member_code") or "").lower()
        if not code or code in known or code in seen or not s.get("name"):
            continue
        seen.add(code)
        out["members"].append({k: s[k] for k in ("member_code", "name", "phone", "email", "alt_phone", "trainer", "source_promotion") if s.get(k)}
                              | {"kind": "member", "client_rep": s.get("bill_rep"), "joined_on": s.get("start_date"),
                                 "_file": s["_file"], "_line": s["_line"]})
    # Payments from the Sales Register, only when there's no Receipt Register (that one lists every payment itself).
    if not has_receipt_register:
        for s in sales:
            try:
                paid = float(re.sub(r"[^0-9.\-]", "", s.get("paid_amount") or "") or 0)
            except ValueError:
                paid = 0
            if paid > 0:
                out["receipts"].append({"invoice_no": s.get("invoice_no"), "member_code": s.get("member_code"), "name": s.get("name"),
                                        "phone": s.get("phone"), "plan": s["plan"],
                                        "start_date": s["start_date"], "receipt_date": s.get("invoice_date") or s["start_date"],
                                        "amount": s["paid_amount"], "mode": (s.get("mode") or "").strip() or None, "note": NOTE,
                                        "_file": s["_file"], "_line": s["_line"]})
    # Deactivated after the active list: a client in both ends up switched off.
    out["members"].sort(key=lambda r: (r.get("active") == "false", r.get("kind") == "enquiry"))
    # Plans the bills name: the SQL adds any that aren't in the app yet, switched off, sized from the bills.
    plans: dict[str, dict] = {}
    lens: dict[str, list[int]] = defaultdict(list)
    prices: dict[str, list[float]] = defaultdict(list)
    for s in out["subscriptions"]:
        if s.get("end_date"):
            lens[s["plan"]].append((dt.date.fromisoformat(s["end_date"]) - dt.date.fromisoformat(s["start_date"])).days + 1)
        try:
            prices[s["plan"]].append(float(re.sub(r"[^0-9.]", "", s.get("net_amount") or s.get("total_amount") or "") or 0))
        except ValueError:
            pass
    for name in {s["plan"] for s in out["subscriptions"]}:
        days = int(statistics.median(lens[name])) if lens[name] else 30
        plans[name] = {"name": name, "days": max(1, days), "price": max(prices[name] or [0])}
    return out, plans, report, files


def compact_rows(rows: list[dict]) -> tuple[list[str], list[str]]:
    """Rows as JSON arrays under one key list (and file names as numbers): about half the size of one object per row."""
    keys: list[str] = []
    for r in rows:
        for k, v in r.items():
            if k != "_problems" and v not in (None, "") and k not in keys:
                keys.append(k)
    return keys, [json.dumps([None if r.get(k) in ("", None) else r.get(k) for k in keys], ensure_ascii=False, separators=(",", ":"))
                  for r in rows]


def write_parts(out: dict, plans: dict, report: list[str], dest: Path, folder: Path, max_rows: int, max_kb: int = 0):
    """Several files, in order (clients, bills, payments, …), each one complete on its own: each holds at most about
    max_rows of work (a client counts 4, a bill or payment 1) and, with max_kb, at most that many kilobytes, because
    Supabase's SQL Editor refuses a query above roughly half a megabyte."""
    cost = {"members": 4, "subscriptions": 1, "receipts": 1, "follow_ups": 2, "freezes": 2, "extensions": 2, "attendance": 1}
    files = sorted({r.get("_file", "") for k in ORDER for r in out.get(k, [])})
    flat = [(k, r) for k in ORDER for r in out.get(k, [])]
    budget = max_kb * 1024 - 24 * 1024 if max_kb else 0          # room for the header, the plans and the work below the rows
    chunks, cur, used, size = [], [], 0, 0
    for k, r in flat:
        b = len(json.dumps(list(r.values()), ensure_ascii=False)) - len(r.get("_file", "")) + 4
        if cur and ((max_rows and used + cost[k] > max_rows) or (budget and size + b > budget)):
            chunks.append(cur)
            cur, used, size = [], 0, 0
        cur.append((k, r))
        used += cost[k]
        size += b
    chunks = chunks + [cur] if cur else (chunks or [[]])
    paths = []
    for i, chunk in enumerate(chunks, 1):
        part = defaultdict(list)
        for k, r in chunk:
            part[k].append(r)
        p = dest.with_name(f"{dest.stem} - part {i} of {len(chunks)}{dest.suffix}")
        write_sql(part, plans, report, p, folder, label=f"Part {i} of {len(chunks)}: run the parts in order (1, 2, 3 …). ", files=files)
        paths.append(p)
    return paths


def write_sql(out: dict, plans: dict, report: list[str], dest: Path, folder: Path, label: str = "", files: list[str] | None = None):
    counts = {k: len(out.get(k, [])) for k in ORDER}
    members = out.get("members", [])
    n_enq = sum(1 for r in members if r.get("kind") == "enquiry")
    n_off = sum(1 for r in members if r.get("active") == "false")
    lines = [
        f"-- Shaan Fitness · everything from YDL's exports ({dt.date.today():%d %B %Y}): {len(members) - n_enq} client rows "
        f"({n_off} switched off in YDL), {n_enq} enquiries,",
        f"-- {counts['subscriptions']} bills, {counts['receipts']} payments, {counts['follow_ups']} open follow-ups, "
        f"{counts['freezes']} freezes, {counts['extensions']} extensions, {counts['attendance']} check-ins.",
        f"-- {label}Paste everything into Supabase › SQL Editor › New query, then click Run. Safe to run again: clients already here are",
        "-- matched by member code or mobile and only their blanks are filled; bills by invoice number, payments by receipt number.",
        "-- Nothing is sent to clients. Bills and payments say \"Imported from YDL\". It runs as one piece: if anything stops it, nothing changes.",
        "-- Files read:",
        *[f"--   {x[2:]}" for x in report],
        "begin;",
        "set local statement_timeout = 0;",
        "set local plan_cache_mode = force_custom_plan;   -- lookups re-planned as the client list grows, so they use the mobile index",
        "select set_config('app.importing', 'on', true);",
        "",
        "drop table if exists pg_temp.ydl_rows, pg_temp.ydl_result, pg_temp.ydl_plans, pg_temp.ydl_files;",
        "create temp table ydl_plans (name text, days int, price numeric);",
    ]
    if plans:
        lines.append("insert into ydl_plans values")
        lines.append(",\n".join(f"  ({sql_text(p['name'])}, {p['days']}, {p['price']:.2f})" for p in sorted(plans.values(), key=lambda p: p["name"])) + ";")
    # The rows: per kind one key list and one JSON array of rows (each row an array in key order), turned back into
    # one object per row here. File names are numbers into ydl_files.
    files = files or sorted({r.get("_file", "") for k in ORDER for r in out.get(k, [])})
    fidx = {f: i + 1 for i, f in enumerate(files)}
    lines.append("create temp table ydl_rows (kind text, n int, r jsonb);")
    lines.append(f"create temp table ydl_files as select array[{', '.join(sql_text(f) for f in files) or 'null'}]::text[] as names;")
    for kind in ORDER:
        rows = out.get(kind, [])
        if not rows:
            continue
        rows = [{**r, "_file": fidx.get(r.get("_file", ""))} if "_file" in r else r for r in rows]
        keys, arrays = compact_rows(rows)
        lines.append(f"insert into ydl_rows select {sql_text(kind)}, t.i, (select jsonb_object_agg(k.key, case when k.key = '_file' "
                     "then to_jsonb((select names[(e.val #>> '{}')::int] from ydl_files)) else e.val end) "
                     "from jsonb_array_elements(t.a) with ordinality e(val, j) "
                     f"join unnest(array[{', '.join(sql_text(k) for k in keys)}]) with ordinality k(key, j) using (j) "
                     "where e.val <> 'null'::jsonb)")
        lines.append("from jsonb_array_elements(" + sql_text("[" + ",\n".join(arrays) + "]") + "::jsonb) with ordinality t(a, i);")
    lines.append((Path(__file__).with_name("ydl-import-body.sql")).read_text())
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_text("\n".join(lines) + "\n")
    return counts


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("folder", type=Path)
    ap.add_argument("-o", "--out", type=Path, default=Path.home() / "ydl-import" / "ydl-everything.sql")
    ap.add_argument("--max-rows", type=int, default=0,
                    help="split into files of about this much work each, in bill-sized rows (a client counts 4; 0: no limit)")
    ap.add_argument("--max-kb", type=int, default=0,
                    help="split into files of at most this many kilobytes (Supabase's SQL Editor takes about 500 KB at most)")
    a = ap.parse_args()
    repo = Path(__file__).resolve().parents[1]
    if repo in a.out.resolve().parents:
        sys.exit("The SQL holds client details: write it outside the repository.")
    out, plans, report, files = build(a.folder)
    if not files:
        sys.exit(f"No .csv or .xlsx files in {a.folder}")
    if a.max_rows or a.max_kb:
        paths = write_parts(out, plans, report, a.out, a.folder, a.max_rows, a.max_kb)
        counts = {k: len(out.get(k, [])) for k in ORDER}
        print("\n".join(report))
        print("\n".join(f"  {p.name}: {p.stat().st_size // 1024} KB" for p in paths))
    else:
        counts = write_sql(out, plans, report, a.out, a.folder)
        print("\n".join(report))
    print(f"→ {a.out}: " + ", ".join(f"{k} {v}" for k, v in {"members": len(out.get('members', [])), **{k: counts[k] for k in ORDER[1:]}}.items()))
    probs = [(r["_file"], r["_line"], p) for rows in out.values() for r in rows for p in r.get("_problems", [])]
    if probs:
        print(f"{len(probs)} values not understood (left blank):")
        for f, line, p in probs[:30]:
            print(f"  {f} line {line}: {p}")


if __name__ == "__main__":
    main()
