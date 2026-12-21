#!/usr/bin/env python3
"""Checks scripts/ydl-exports-to-sql.py end to end with made-up YDL exports (no real clients).

Usage:
    python3 scripts/test-ydl-exports.py [--db ydltest] [--port 54329]

The database must have the migrations, seed.sql and seed-ydl.sql loaded (a scratch copy of the local stack, e.g.
`createdb -T postgres ydltest` then seed-ydl.sql). It runs the import twice: the second run must add nothing.
"""
from __future__ import annotations

import argparse
import csv
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def write_csv(path: Path, head: list[str], rows: list[list[str]]):
    with path.open("w", newline="", encoding="utf-8-sig") as f:
        w = csv.writer(f)
        w.writerow(head)
        w.writerows(rows)


def make_exports(d: Path):
    write_csv(d / "My Members.csv", ["Member Name & Number", "Member Code", "Gender", "Added By", "Checkin Status", "App Access", "Biometric Status"], [
        ["Zubin Testwala 9000000101", "SF-9100101", "Male", "Sabir Rasool", "No", "Yes", "Not Added"],
        ["Yamini Testrao 9000000102", "SF-9100102", "Female", "Gangada Asha", "No", "No", "Not Added"],   # a YDL-style team name
        ["Xavier Testdas 9000000103", "SF-9100103", "Male", "", "No", "No", "Not Added"],
    ])
    write_csv(d / "Deactivated Members.csv", ["Member Name & Number", "Member Code", "Gender", "Added By"], [
        ["Xavier Testdas 9000000103", "SF-9100103", "Male", ""],               # in both lists: ends up switched off
        ["Wahida Testbee 9000000104", "SF-9100104", "Female", ""],
    ])
    write_csv(d / "Client DataBase.csv", ["Client Code", "Date of Entry", "Name & Number", "Type", "Handled By", "Source OF Promotion"], [
        ["SF-9100101", "05-01-2026", "Zubin Testwala 9000000101", "Member", "Sabir Rasool", "Instagram"],
        ["EN-9200201", "10-02-2026", "Vikram Testlead 9000000201", "Enquiry", "Sabir Rasool", "Walk-in"],
        ["EN-9200202", "11-02-2026", "Uma Testnope 9000000202", "Not Interested", "", "Google"],
    ])
    import openpyxl
    wb = openpyxl.Workbook()
    ws = wb.active
    ws.title = "Sales Register Listing"
    ws.append(["Invoice No", "Invoice Date", "Customer ID", "Customer Name", "Customer Email", "Customer Phone No.", "Customer Alternate Phone No.",
               "Plan Name", "Start Date", "End Date", "Plan Status", "Net Sale Amount", "GST", "Total Sale Amount", "Payment Status", "Trainer Name",
               "Trainer ID", "Payment Type", "Staff Name", "Staff ID", "Source Of Promotion", "Paid Amount", "Refernce Number", "Note"])
    ws.append(["SFG/09001/25-26", "2026-01-05 09:00", "SF-9100101", "Zubin Testwala", "zubin@example.test", "9000000101", None,
               "1 Month Strengthening", "2026-01-05", "2026-02-04", "EX", 1500, 0, 1500, "PI", "Sabir Rasool", 1, "Cash", "Sabir Rasool", 1, "Instagram", 1500, None, None])
    ws.append(["SFG/09002/25-26", "2026-02-05 09:00", "SF-9100101", "Zubin Testwala", "zubin@example.test", "9000000101", None,
               "Elite Training [2 Weeks]", "2026-02-05", "2026-02-18", "EX", 2000, 0, 2000, "PD", "Sabir Rasool", 1, "Online", "Sabir Rasool", 1, "Instagram", 1000, None, None])
    ws.append(["SFG/09003/25-26", "2026-03-01 10:00", "SF-9100105", "Tarun Billonly", None, "9000000105", None,          # only on a bill
               "Old Mystery Plan", "2026-03-01", "2026-03-31", "EX", 999, 0, 999, "PI", None, None, "Cash", "Sabir Rasool", 1, None, 999, None, None])
    ws.append(["SFG/09004/25-26", "2026-03-02 10:00", "SF-9100102", "Yamini Testrao", None, "9000000102", None,
               "1 Month Strengthening", "2026-03-02", "2026-04-01", "CA", 1500, 0, 1500, "PI", None, None, "Cash", "Sabir Rasool", 1, None, 0, None, None])
    wb.save(d / "CSV_EXPORT_sales.xlsx")
    head = ["Invoice No..", "Receipt No.", "Receipt Date", "Customer Id.", "Customer Name", "Receipt added by", "Plan Name", "Start Date", "End Date", "Mode",
            "Total Bill Amount", "Receipt Paid Amount", "Total Balance Amount", "Action"]
    write_csv(d / "Receipt Register.csv", head, [
        ["SFG/09001/25-26", "SFG-R/09001/25-26", "05-01-2026", "SF-9100101", "Zubin Testwala", "Sabir Rasool", "1 Month Strengthening", "05-01-2026", "04-02-2026", "Cash", "1500", "1500", "0", ""],
        ["SFG/09002/25-26", "SFG-R/09002/25-26", "05-02-2026", "SF-9100101", "Zubin Testwala", "Sabir Rasool", "Elite Training [2 Weeks]", "05-02-2026", "18-02-2026", "Online", "2000", "600", "1400", ""],
        ["SFG/09002/25-26", "SFG-R/09003/25-26", "08-02-2026", "SF-9100101", "Zubin Testwala", "Sabir Rasool", "Elite Training [2 Weeks]", "05-02-2026", "18-02-2026", "UPI", "2000", "400", "1000", ""],
        ["SFG/09003/25-26", "SFG-R/09004/25-26", "01-03-2026", "SF-9100105", "Tarun Billonly", "Sabir Rasool", "Old Mystery Plan", "01-03-2026", "31-03-2026", "Cash", "999", "999", "0", ""],
    ])
    write_csv(d / "Freeze Register.csv", ["Customer Name", "Package Name", "Freeze Days", "Freeze Dates", "Freezed By", "Notes", "Client Rep", "Freeze Fees"], [
        ["Zubin Testwala", "1 Month Strengthening", "5", "10-01-2026 to 14-01-2026", "Sabir Rasool", "Travel", "", "0"],
    ])
    write_csv(d / "Extension Register.csv", ["Customer Name", "Subscription Name", "Extension Done by", "No. of Days Added", "Extension Date", "Notes", "Client Rep.", "Extension Fees"], [
        ["Tarun Billonly", "Old Mystery Plan", "Sabir Rasool", "3", "15-03-2026", "Festival", "", "0"],
    ])
    write_csv(d / "Follow Ups.csv", ["Type", "Name & Number", "Follow up Date", "Assign/Schedule by", "To Do", "Convertibility", "Status"], [
        ["Enquiry", "Vikram Testlead 9000000201", "20-12-2026 11:00 AM", "Sabir Rasool", "Call about Day Club", "Hot", "Open"],
        ["Enquiry", "Uma Testnope 9000000202", "12-02-2026", "Sabir Rasool", "", "", "Not Interested"],     # handled already: left out
    ])
    write_csv(d / "Client Attendance.csv", ["Customer Picture & Customer Name", "Fitness center", "Checkin time", "Checkout time", "Checkin Count", "Subscription Status", "Membership Plan Name"], [
        ["Zubin Testwala", "Shaan Fitness Gym", "Jan. 6, 2026, 6:05 a.m.", "Jan. 6, 2026, 7:20 a.m.", "1", "Expired", "1 Month Strengthening"],
        ["Zubin Testwala", "Shaan Fitness Gym", "Jan. 7, 2026, 6:10 a.m.", "", "2", "Expired", "1 Month Strengthening"],
        ["Tarun Billonly", "Shaan Fitness Gym", "2026-03-02 18:00", "", "1", "Expired", "Old Mystery Plan"],
    ])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--db", default="ydltest")
    ap.add_argument("--port", default="54329")
    a = ap.parse_args()
    env = {**os.environ, "PGPASSWORD": os.environ.get("PGPASSWORD", "postgres")}
    psql = ["psql", "-h", "127.0.0.1", "-p", a.port, "-U", "postgres", "-d", a.db, "-v", "ON_ERROR_STOP=1", "-At"]

    def q(sql: str) -> str:
        return subprocess.run(psql + ["-c", sql], env=env, check=True, capture_output=True, text=True).stdout.strip()

    # The app has already given receipt number SFG-R/09004/25-26 to another client's payment (its own numbering).
    q("with m as (insert into public.members (studio_id, kind, first_name, phone, member_code) "
      "select id, 'member', 'Other Client', '9000000199', 'SF-9300199' from public.studios order by created_at limit 1 returning id, studio_id), "
      "pl as (select p.id from public.plans p, m where p.studio_id = m.studio_id order by p.created_at limit 1), "
      "sub as (insert into public.subscriptions (studio_id, member_id, plan_id, kind, invoice_no, invoice_date, start_date, base_end_date, base_price, selling_price) "
      "select m.studio_id, m.id, pl.id, 'gym', 'SFG/09199/25-26', '2026-01-01', '2026-01-01', '2026-01-31', 500, 500 from m, pl returning id, member_id, studio_id) "
      "insert into public.payments (studio_id, member_id, subscription_id, kind, purpose, receipt_no, receipt_date, amount, mode, status) "
      "select studio_id, member_id, id, 'payment', 'subscription', 'SFG-R/09004/25-26', '2026-01-01', 500, 'CASH', 'paid' from sub")
    with tempfile.TemporaryDirectory() as t:
        d = Path(t) / "exports"
        d.mkdir()
        make_exports(d)
        out = Path(t) / "out.sql"
        r = subprocess.run([sys.executable, str(ROOT / "scripts/ydl-exports-to-sql.py"), str(d), "-o", str(out)], capture_output=True, text=True)
        print(r.stdout, r.stderr)
        assert r.returncode == 0
        results = []
        for run in (1, 2):
            res = subprocess.run(psql + ["-F", "|", "-f", str(out)], env=env, capture_output=True, text=True)
            assert res.returncode == 0, res.stderr
            rows = {line.split("|")[0]: line.split("|")[1:] for line in res.stdout.splitlines() if line.count("|") >= 5}
            print(f"run {run}:", rows)
            results.append(rows)
        first, second = results

    def check(label, got, want):
        ok = got == want
        print(("ok  " if ok else "FAIL") + f" {label}: {got!r}" + ("" if ok else f" (wanted {want!r})"))
        return ok

    s = "(select id from public.studios where active order by (slug = 'shaan-fitness') desc nulls last, created_at limit 1)"
    ok = all([
        check("no problems on the first run", sum(int(v[3]) for v in first.values()), 0),
        check("plans added (the missing two)", first.get("plans", ["0"])[0], "2"),
        check("bills added", first["subscriptions"][0], "4"),
        check("payments added (receipt register only)", first["receipts"][0], "4"),
        check("freeze, extension, open follow-up", (first["freezes"][0], first["extensions"][0], first["follow_ups"][0]), ("1", "1", "1")),
        check("check-ins added", first["attendance"][0], "3"),
        check("second run adds nothing", sum(int(v[0]) for v in second.values()), 0),
        check("second run has no problems", sum(int(v[3]) for v in second.values()), 0),
        check("clients", q(f"select count(*) from public.members where studio_id = {s} and member_code like 'SF-91001%'"), "5"),
        check("switched off in YDL → switched off here",
              q(f"select string_agg(member_code, ',' order by member_code) from public.members where studio_id = {s} and member_code like 'SF-91001%' and not active"),
              "SF-9100103,SF-9100104"),
        check("enquiries and their status", q(f"select string_agg(enquiry_code || ':' || kind || ':' || lead_status, ',' order by enquiry_code) from public.members where studio_id = {s} and enquiry_code like 'EN-92002%'"),
              "EN-9200201:enquiry:open,EN-9200202:enquiry:not_interested"),
        check("client only on a bill comes in", q(f"select first_name || ' ' || last_name || ' ' || phone from public.members where studio_id = {s} and member_code = 'SF-9100105'"),
              "Tarun Billonly 9000000105"),
        check("YDL length of an app plan is a switched-off copy", q(f"select active::text || ' ' || tenure_value || ' ' || tenure_unit || ' ' || (kind = (select kind from public.plans where studio_id = {s} and name = 'Elite Training [4 Weeks]' limit 1))::text from public.plans where studio_id = {s} and name = 'Elite Training [2 Weeks]'"),
              "false 14 days true"),
        check("balance from part payments", q(f"select s.total_amount - coalesce(sum(p.amount), 0) from public.subscriptions s left join public.payments p on p.subscription_id = s.id and p.status = 'paid' where s.invoice_no = 'SFG/09002/25-26' group by s.id"),
              "1000.00"),
        check("cancelled bill stays cancelled", q("select (cancelled_at is not null)::text from public.subscriptions where invoice_no = 'SFG/09004/25-26'"), "true"),
        check("a YDL receipt number the app already used comes in with (YDL)",
              q("select p.receipt_no || ' ' || p.amount from public.payments p join public.subscriptions s on s.id = p.subscription_id where s.invoice_no = 'SFG/09003/25-26'"),
              "SFG-R/09004/25-26 (YDL) 999.00"),
        check("the app's own payment with that number is untouched",
              q("select p.amount::text from public.payments p join public.subscriptions s on s.id = p.subscription_id where s.invoice_no = 'SFG/09199/25-26'"), "500.00"),
        check("receipts say Imported from YDL", q("select string_agg(distinct reference, ',') from public.payments where receipt_no like 'SFG-R/0900%'"), "Imported from YDL"),
        check("check-in times kept", q(f"select to_char(check_in at time zone 'Asia/Kolkata', 'YYYY-MM-DD HH24:MI') || ' ' || coalesce(to_char(check_out at time zone 'Asia/Kolkata', 'HH24:MI'), '-') from public.attendance a join public.members m on m.id = a.member_id where m.member_code = 'SF-9100101' order by check_in limit 1"),
              "2026-01-06 06:05 07:20"),
        check("freeze moved the plan's end back by its days", q("select base_end_date from public.subscriptions where invoice_no = 'SFG/09001/25-26'"), "2026-01-30"),
        check("team name matched by first name", q(f"select st.full_name from public.members m join public.staff st on st.id = m.added_by where m.member_code = 'SF-9100102'"), "Asha Kumari"),
    ])
    print("ydl exports: ok" if ok else "ydl exports: FAILED")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
