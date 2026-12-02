-- Shaan Fitness · database setup
-- Paste everything into Supabase → SQL Editor → New query, then click Run.
begin;

do $guard$ begin
  if to_regclass('app.schema_migrations') is not null then
    raise exception 'This database is already set up. Run the latest update file (update.sql) instead. Nothing was changed.';
  end if;
end $guard$;

-- ===== rebuild-from-wave1.sql =====
-- One-time step: removes the first test version of the database (wave 1) so the
-- YDL-model database can be built in its place. It only runs if the wave-1 tables
-- are there, and it stops without changing anything if any member or payment exists.
-- Logins (auth.users) are kept; they're linked again by the setup.
do $$
begin
  if to_regclass('public.cycles') is null then
    raise notice 'No wave-1 tables found; nothing to remove.';
    return;
  end if;
  if exists (select 1 from public.members) or exists (select 1 from public.payments) then
    raise exception 'Stopped: this database already has members or payments. Nothing was changed.';
  end if;
  execute 'drop trigger if exists on_auth_user_created on auth.users';
  execute 'drop view if exists public.cycle_overview cascade';
  execute 'drop function if exists public.care_progress() cascade';
  execute 'drop table if exists public.activity_log, public.banners, public.follow_ups, public.leads, public.expenses,
    public.payments, public.attendance, public.bookings, public.slots, public.extensions, public.freezes, public.cycles,
    public.plans, public.member_health, public.care_team, public.members, public.staff, public.profiles, public.studios cascade';
  execute 'drop schema if exists app cascade';
  execute 'drop type if exists public.staff_role, public.member_status, public.cycle_status, public.plan_tier,
    public.attendance_status, public.payment_method, public.lead_stage, public.lead_temperature, public.followup_status,
    public.care_role, public.request_status, public.doctor_decision cascade';
  raise notice 'Wave-1 tables removed.';
end $$;

-- ===== 20261008000001_foundation.sql =====
-- Shaan Fitness app · 1. Foundation
-- Studios, editable dropdown lists, services, staff, and clients (enquiries and members).
-- The data model follows YDL field by field so nothing is lost when the studio switches,
-- and every dropdown is an editable list rather than fixed code.
-- Access is enforced here with row-level security (RLS): screens decide what to show,
-- the database decides what each login may read or change.

create schema if not exists app;
grant usage on schema app to authenticated, service_role;

create type public.staff_role as enum ('owner', 'front_desk', 'coach', 'doctor');
create type public.care_role as enum ('coach', 'doctor');
create type public.doctor_decision as enum ('pending', 'approved', 'approved_with_limits', 'hold');

-- Grants for every table in public: logins get access (RLS still decides which rows),
-- the anonymous key gets none. Each migration calls this at its end.
create or replace procedure app.apply_grants()
language plpgsql as $$
begin
  grant usage on schema public to authenticated, service_role;
  grant select, insert, update, delete on all tables in schema public to authenticated;
  grant all on all tables in schema public to service_role;
  grant all on all sequences in schema public to authenticated, service_role;
  revoke all on all tables in schema public from anon;
  revoke execute on all functions in schema public from public, anon;
  grant execute on all functions in schema public to authenticated, service_role;
end $$;

-- ---------------------------------------------------------------------------
-- Studios (YDL: Fitness Center basic information + settings)
-- ---------------------------------------------------------------------------
create table public.studios (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  branch_name text,
  slug text not null unique,
  tag_line text,
  description text,
  email text,
  mobile text,
  landline text,
  street1 text,
  street2 text,
  city text,
  state text,
  country text not null default 'India',
  pincode text,
  capacity int,
  facilities text[] not null default '{}',
  logo_url text,
  timezone text not null default 'Asia/Kolkata',
  currency text not null default 'INR',
  tax_label text not null default 'GST',
  default_language text not null default 'en',
  -- Every business rule is a setting the owner can change without code.
  settings jsonb not null default '{
    "member_code":  {"prefix": "SF", "width": 4, "zero_fill": true},
    "enquiry_code": {"prefix": "ENQ", "width": 4, "zero_fill": true},
    "trainer_code": {"prefix": "TT-", "width": 3, "zero_fill": true},
    "staff_code":   {"prefix": "ST-", "width": 3, "zero_fill": true},
    "plan_code":    {"prefix": "MP-", "width": 3, "zero_fill": true},
    "batch_code":   {"prefix": "Batch-", "width": 3, "zero_fill": true},
    "invoice": {"mode": "automatic", "start": 1, "width": 4, "zero_fill": true, "applicable_from": null, "restart": "year", "prefix": "SF-INV-", "suffix": ""},
    "receipt": {"mode": "automatic", "start": 1, "width": 4, "zero_fill": true, "applicable_from": null, "restart": "year", "prefix": "SF-", "suffix": ""},
    "gst": {"enabled": false, "rate": 18, "number": null},
    "unused_sessions": {"mode": "expire", "carry_cap": 0},
    "extensions": {"max_per_cycle": 1, "days": 7, "fee": 0},
    "freeze": {"max_days": 0, "fee": 0, "needs_approval": true},
    "trials": {"free_sessions": 1},
    "renewal_reminders": {"days_before": [5], "sessions_left": null},
    "about_to_expire_days": 7,
    "irregular_after_days": 7,
    "booking": {"cancel_cutoff_hours": 2, "advance_days": 7},
    "working_days": [1, 2, 3, 4, 5, 6],
    "themes": {"staff": "noir", "member": "club", "doctor": "clinic"},
    "payroll": {"trainer_grace_minutes": 10, "staff_grace_minutes": 10}
  }'::jsonb,
  active boolean not null default true,
  created_at timestamptz not null default now()
);

-- The studio's own calendar date (its time zone, not the server's).
create or replace function app.today(p_studio uuid)
returns date language sql stable security definer set search_path = '' as $$
  select (now() at time zone coalesce((select s.timezone from public.studios s where s.id = p_studio), 'Asia/Kolkata'))::date;
$$;

-- ---------------------------------------------------------------------------
-- Numbering: member codes, invoice and receipt numbers (YDL invoice settings)
-- ---------------------------------------------------------------------------
create table app.counters (
  studio_id uuid not null references public.studios(id) on delete cascade,
  key text not null,
  value bigint not null default 0,
  primary key (studio_id, key)
);

create or replace function app.next_counter(p_studio uuid, p_key text, p_start bigint default 1)
returns bigint language plpgsql security definer set search_path = '' as $$
declare v bigint;
begin
  insert into app.counters (studio_id, key, value) values (p_studio, p_key, greatest(p_start, 1))
  on conflict (studio_id, key) do update set value = app.counters.value + 1
  returning value into v;
  return v;
end $$;

create or replace function app.format_number(p_cfg jsonb, p_n bigint)
returns text language sql immutable as $$
  select coalesce(p_cfg->>'prefix', '')
      || case when coalesce((p_cfg->>'zero_fill')::boolean, true)
              then lpad(p_n::text, greatest(coalesce((p_cfg->>'width')::int, 0), length(p_n::text)), '0')
              else p_n::text end
      || coalesce(p_cfg->>'suffix', '');
$$;

-- Next number for a setting key (member_code, invoice, receipt, ...).
-- "restart" resets the count every year, financial year (April) or month.
create or replace function app.next_code(p_studio uuid, p_kind text, p_date date default null)
returns text language plpgsql security definer set search_path = '' as $$
declare v_cfg jsonb; v_key text; v_d date;
begin
  select coalesce(s.settings->p_kind, '{}'::jsonb) into v_cfg from public.studios s where s.id = p_studio;
  v_d = coalesce(p_date, app.today(p_studio));
  v_key = p_kind || case v_cfg->>'restart'
    when 'year' then ':' || to_char(v_d, 'YYYY')
    when 'financial_year' then ':FY' || to_char(v_d - interval '3 months', 'YYYY')
    when 'month' then ':' || to_char(v_d, 'YYYY-MM')
    else '' end;
  return app.format_number(v_cfg, app.next_counter(p_studio, v_key, coalesce((v_cfg->>'start')::bigint, 1)));
end $$;

-- ---------------------------------------------------------------------------
-- Editable dropdown lists (source of promotion, follow-up types, payment modes, ...)
-- "kind" gives a fixed meaning to an item the app relies on (e.g. a follow-up
-- response that means "not interested"), so labels can be renamed freely.
-- ---------------------------------------------------------------------------
create table public.list_items (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  list text not null,
  label text not null check (length(trim(label)) > 0),
  kind text,
  sort int not null default 0,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (studio_id, list, label)
);
create index list_items_lookup_idx on public.list_items (studio_id, list, sort);

-- YDL's values, as Shaan Fitness has them today. Owners can add, rename, reorder or hide.
create or replace function app.default_list_items()
returns table (list text, label text, kind text, sort int)
language sql immutable as $$
  with src(list, items) as (values
    ('source_promotion', array['Unknown','Exterior Sign','Media Article','Television','Promotions','Other','Lead by APP','Google Ads','Facebook','Instagram','Word Of Mouth','Banner','Walk In','Member Referral','Poster','SMS','Website','Flyers','Hoarding','Just Dial','WhatsApp Marketing','WhatsApp','ADs','Reseller','Facebook Messenger','Outbound','Country Club','Passing By','Hotel Guest','Database 1','Database 2','Database 3','Database 4','Database 5','Message','Trial passes','Fitpass','Enquiry QR or Link','Phone','Lead from Facebook','Coursetakers','Follow Up','Incoming Call','Renewal','Sign Board','Camp','Swimming','Tenant']),
    ('source_enquiry', array['Unknown','Walk In','Lead from Facebook','Call','Whatsapp','POS Referral','Member Referral','Telephonic','Buddy Referral','Trainer Referral','Instagram','Interakt','Email Inquiry','Lead from Meta','Facebook']),
    ('employment_status', array['Unknown','STUDENT','WORKING','NOT WORKING','SELF EMPLOYED','HOUSE WIFE']),
    ('contact_type', array['Phone','In Person','Email','Whatsapp','SMS']),
    ('quick_message', array['Not reachable','No answer','Waiting','Busy','Incorrect','Interested','Switch Off','Call','Joining Call','Courtesy Call','Call Again','Demo Scheduled Waiting For Final Confirmation','Demo Scheduled','Inquired but did not ask for payment','Inquired & Payment link sent or to be sent.','Call later same day or tomorrow or some other month','Costly Cannot afford','Phone Cut','Half Call.Call again','Not Interested','Inquired by mistake','Joined Somewhere else','Other']),
    ('member_level', array['Beginner','Intermediate','Advanced']),
    ('payment_mode', array['CASH','ONLINE','UPI','Credit Card','Debit Card','Card','PAYTM','Bajaj EMI','Cheque','NEFT or Bank Transfer','RazorPay','Google Pay','PhonePe','PayPal','Fitternity','FIT PASS','Paper finance','Payed App','IDFC- S','IDFC- K','HDFC','Save In','Tabby','Tabby Card','Postpay','Tamara','Third party','Draft','Bharatpe','MPESA','EMI','Federal','Payment Link','Pay Later','Pay U','Free']),
    ('expense_category', array['Salary','Electricity Bills','PT Incentives','Sales Incentives','Rent','Printing Stationary','Travelling','Misc expenses','Food bevarages','Tel Bills','Housekeeping','Advertisement','Service Tax paid','Repair maintenance','Assets Purchased','Income Tax Paid','Management Expense','Refund','Cash Handhover','Bonus','Advance Salary','PETTY CASH']),
    ('expense_payment_type', array['CASH','ONLINE','Credit Card','DebitCard','PAYTM','Cheque','NEFT','Google Pay','PhonePay','Fitternity']),
    ('trainer_type', array['Head Trainer/Nutritionist','Personal Trainer','General Trainer','Doctor','Zumba Instructor','Coach','Nutritionist','Massage therapist','Fitness manager','Yoga instructor','Dietitian','Counsellor','Dance Choreographer','MMA Professional','Music Instructor','Physiotherapy','Psychology','S & C Coach','Senior Head Coach','Lead Coach','Group Fitness Coach','Postnatal Fitness Coach','CrossFit Coach','Personal Training and Nutrition Coach','Pilates Teacher','Freelancer']),
    ('staff_type', array['Gym Owner','Manager','Floor Manager','Receptionist','Front Desk Executive','Sales','Gym Sales','Sales Manager','HR','Support Staff/Helper','Helper']),
    ('document_type', array['PAN Card','Aadhaar Card','Voting Card','Ration Card','Driving License','Medical History','KYC','Passport','CLIENT FITNESS DOCUMENTS','LEGAL ID']),
    ('appointment_purpose', array['Meeting','Class','Diet Consultation','PT Session','Live Video Session','Telephonic appointment','Therapy','Wellness Profile & Counselling','Fitness Test','Fitness Counselling','Steam Booking','BMI Check','Foot Reflexology','Tour(GYM Floor Tour)']),
    ('holiday_type', array['PUBLIC HOLIDAY','GOVERMENT HOLIDAY','GYM HOLIDAY']),
    ('facility', array['Locker','Shower','Training','Steam','Sauna','Valet Parking','Wifi','Cafe','Toilet','Biometric','Changing Room','Pantry','Separate weight loss','Cardio Training area','Fat Loss','Weight Loss','Weight Gain','Cardio','Strength Training','Natural Bodybuilding','Injury Rehab','Weight Training','Crossfit Workout','Calisthenics','Special Population Training','Nutrition Counselling','Transformation Plans']),
    ('primary_tag', array[]::text[]),
    ('secondary_tag', array[]::text[]),
    -- "Label|kind": the kind marks items the app relies on (follow-ups it creates by itself,
    -- responses that close an enquiry, ...).
    ('followup_type', array['Enquiry|enquiry','RE-Enquiry','Membership Enquiry','Membership Renewal|renewal','Irregular Member|irregular','Balance due|balance_due','Freeze|freeze','Assign Trial|trial','Feedback|feedback','Measurement|measurement','PT Renewal|pt_renewal','PT Trial|pt_trial','PT Follow-up','Commitment','Anniversary|anniversary','Birthday|birthday','Referral|referral','Transfer','Upgrade','Online Prospect(Non gym)','Online Training','Massage','Trial Online PT','Trial Online PT Feedback','Nutrition','Other','Ex-Member|ex_member','Ready To Sign Up','Fitness Test','Fitness Counselling','Nutrition Assessment','Nutrition Appointment','Steam Appointment','Demo Scheduled','Demo Conducted','Confirmation Calls','Gym/Studio Trial']),
    ('followup_response', array['Open Follow up|open','Successful Follow up|successful','Not Interested - Rates to high|not_interested','Not Interested - Joined Another Gym|not_interested','Not Interested - Wrong number|not_interested','Not Interested - Relocated|not_interested','Not Interested - other|not_interested']),
    ('convertibility', array['Hot|hot','Warm / Maybe|warm','Cold / Not so interested|cold','Expected|expected','Successful Follow up|successful','Unpitched|unpitched'])
  )
  select s.list, split_part(x.item, '|', 1), nullif(split_part(x.item, '|', 2), ''), (x.ord * 10)::int
  from src s, unnest(s.items) with ordinality as x(item, ord);
$$;

-- ---------------------------------------------------------------------------
-- Services (YDL: fitness center categories and the Service Listing page)
-- ---------------------------------------------------------------------------
create table public.services (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  name text not null,
  custom_name text,
  navigate_to text check (navigate_to in ('class_listing', 'membership_plans')),
  show_in_app boolean not null default true,
  banner_url text,
  sort int not null default 0,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (studio_id, name)
);

-- Seeds a new studio with the default lists and YDL's service categories.
create or replace function app.seed_studio_defaults()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.list_items (studio_id, list, label, kind, sort)
  select new.id, d.list, d.label, d.kind, d.sort from app.default_list_items() d
  on conflict (studio_id, list, label) do nothing;

  insert into public.services (studio_id, name, active, sort)
  select new.id, x.name, x.on_, x.ord * 10
  from unnest(
    array['Weight Training','Yoga','Cardio','Cross-fit','Zumba','Personal Training / Nutrition','Dance','Body Massage','Kick Boxing','Calisthenics','HIIT','Strength Training','MMA','Group Activity','Spinning','Nutrition','Physiotherapy','Steam','Locker','Boxing','Sauna','Free Body Weight','Pilates (Group)','Pilates (Private)'],
    array[true,false,true,true,false,true,false,false,false,true,true,true,false,true,false,true,false,true,true,false,false,true,false,false]
  ) with ordinality as x(name, on_, ord)
  on conflict (studio_id, name) do nothing;
  return new;
end $$;
create trigger studios_seed after insert on public.studios for each row execute function app.seed_studio_defaults();

-- ---------------------------------------------------------------------------
-- People
-- ---------------------------------------------------------------------------
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text,
  phone text,
  email text,
  preferred_language text not null default 'en',
  theme text check (theme in ('noir', 'club', 'clinic')),
  avatar_url text,
  created_at timestamptz not null default now()
);

-- Staff accounts and trainers (YDL keeps them on two pages; here a role tells them apart).
create table public.staff (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  user_id uuid references auth.users(id) on delete set null,
  role public.staff_role not null,
  staff_code text,
  first_name text not null check (length(trim(first_name)) > 0),
  last_name text,
  full_name text generated always as (trim(first_name || ' ' || coalesce(last_name, ''))) stored,
  email text,
  country_code text not null default '+91',
  phone text,
  emergency_phone text,
  date_of_birth date,
  gender text check (gender in ('male', 'female', 'other')),
  employee_type text,
  designation text,
  title text,
  years_experience int,
  client_limit int,
  show_in_member_app boolean not null default true,
  service_type text not null default 'both' check (service_type in ('both', 'online', 'offline')),
  service_ids uuid[] not null default '{}',
  working_days smallint[] not null default '{1,2,3,4,5,6}',
  photo_url text,
  street1 text,
  street2 text,
  city text,
  state text,
  country text,
  pincode text,
  star_trainer boolean not null default false,
  registration_number text,
  -- Coach app switches and staff rights (YDL: trainer coach app settings, staff account options).
  permissions jsonb not null default '{
    "allow_workout": true, "allow_diet": true, "allow_followups": true, "allow_appointments": true,
    "assign_subscription": false, "view_subscription": false, "view_membership_plan": false,
    "create_membership_plan": false, "view_programs": false, "create_programs": false,
    "view_all_batches": false, "view_self_batches": false, "create_self_batches": false, "create_all_batches": false,
    "allow_discounting": true, "only_his_clients": false, "auto_allocate_leads": false
  }'::jsonb,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (studio_id, staff_code)
);
create index staff_studio_idx on public.staff (studio_id);
create index staff_user_idx on public.staff (user_id);
create unique index staff_user_role_uq on public.staff (studio_id, user_id, role) where user_id is not null;

-- Pay details: owner only (other staff can see the team list, never salaries).
create table public.staff_payroll (
  staff_id uuid primary key references public.staff(id) on delete cascade,
  studio_id uuid not null references public.studios(id) on delete cascade,
  basic_pay numeric(12,2) not null default 0,
  pay_per text not null default 'month' check (pay_per in ('month', 'week', 'day')),
  deduct_for_absent boolean not null default false,
  late_penalty numeric(12,2) not null default 0,
  updated_at timestamptz not null default now()
);

-- Clients: enquiries and members in one table (YDL "Clients database").
-- An enquiry becomes a member when kind changes to 'member'; it keeps its history.
create table public.members (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  user_id uuid references auth.users(id) on delete set null,
  kind text not null default 'enquiry' check (kind in ('enquiry', 'member')),
  enquiry_code text,
  member_code text,
  first_name text not null check (length(trim(first_name)) > 0),
  last_name text,
  full_name text generated always as (trim(first_name || ' ' || coalesce(last_name, ''))) stored,
  email text,
  country_code text not null default '+91',
  phone text,
  phone_withheld boolean not null default false,       -- "Customer reluctant to give Mobile Number"
  alt_country_code text,
  alt_phone text,
  guardian_phone text,
  date_of_birth date,
  gender text check (gender in ('male', 'female', 'other')),
  enquiry_date date not null default current_date,
  added_by uuid references public.staff(id) on delete set null,   -- YDL "created by" / handled by / client rep
  ref_no text,
  trainer_id uuid references public.staff(id) on delete set null, -- assigned trainer
  source_promotion text,
  source_enquiry text,
  primary_tag text,
  secondary_tag text,
  employment_status text,
  occupation text,
  referred_by_staff_id uuid references public.staff(id) on delete set null,
  referred_by_member_id uuid references public.members(id) on delete set null,
  third_party_referral text,
  interested_service_ids uuid[] not null default '{}',
  street1 text,
  street2 text,
  city text,
  state text,
  country text,
  pincode text,
  emergency_first_name text,
  emergency_last_name text,
  emergency_email text,
  emergency_phone text,
  emergency_relationship text,
  notes text,                                            -- Remarks / Summary
  lead_status text not null default 'open' check (lead_status in ('open', 'not_interested')),
  convertibility text,                                   -- latest, from follow-ups
  tapped boolean not null default false,                 -- follow-up stage: tapped / untapped
  level text,
  photo_url text,
  preferred_language text not null default 'en',
  app_installed_at timestamptz,
  biometric_code int,
  rfid text,
  active boolean not null default true,                  -- deactivated clients are hidden from lists
  converted_at timestamptz,
  joined_on date,
  deleted_at timestamptz,
  deleted_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (phone is not null or phone_withheld),
  unique (studio_id, member_code),
  unique (studio_id, enquiry_code)
);
create index members_studio_kind_idx on public.members (studio_id, kind, created_at desc);
create index members_user_idx on public.members (user_id);
create index members_phone_idx on public.members (studio_id, phone);
create index members_trainer_idx on public.members (trainer_id);
create index members_added_by_idx on public.members (added_by);

-- Billing identity: kept apart so coaches never see it. Aadhaar: last four digits only.
create table public.member_billing (
  member_id uuid primary key references public.members(id) on delete cascade,
  studio_id uuid not null references public.studios(id) on delete cascade,
  company_name text,
  gst_number text,
  pan text,
  aadhaar_last4 text check (aadhaar_last4 ~ '^[0-9]{4}$'),
  updated_at timestamptz not null default now()
);

-- Health: owner, the member's coach and doctor, and the member. Never front desk.
create table public.member_health (
  member_id uuid primary key references public.members(id) on delete cascade,
  studio_id uuid not null references public.studios(id) on delete cascade,
  height_cm numeric(5,1),
  conditions text,
  injuries text,
  medications text,
  par_q jsonb,                 -- YDL medical history: heart problem, diabetes, chest pain, ...
  medical_note text,
  doctor_decision public.doctor_decision not null default 'pending',
  doctor_limits text,
  decided_by uuid references public.staff(id) on delete set null,
  decided_at timestamptz,
  updated_at timestamptz not null default now()
);

-- Extra coaches and doctors looking after a member (the assigned trainer is members.trainer_id).
create table public.care_team (
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  staff_id uuid not null references public.staff(id) on delete cascade,
  role public.care_role not null,
  is_primary boolean not null default false,
  created_at timestamptz not null default now(),
  primary key (member_id, staff_id, role)
);
create index care_team_staff_idx on public.care_team (staff_id);

-- Who changed what, when.
create table public.activity_log (
  id bigint generated always as identity primary key,
  studio_id uuid,
  actor uuid,
  table_name text not null,
  row_id uuid,
  action text not null,
  changes jsonb,
  at timestamptz not null default now()
);
create index activity_log_studio_idx on public.activity_log (studio_id, at desc);

-- ---------------------------------------------------------------------------
-- Access helpers (security definer, so policies can use them without recursion)
-- ---------------------------------------------------------------------------
create or replace function app.has_role(p_studio uuid, p_roles public.staff_role[])
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.staff s
    where s.studio_id = p_studio and s.user_id = (select auth.uid()) and s.active and s.role = any (p_roles)
  );
$$;

create or replace function app.is_owner(p_studio uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.has_role(p_studio, array['owner']::public.staff_role[]);
$$;

create or replace function app.is_desk(p_studio uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.has_role(p_studio, array['owner', 'front_desk']::public.staff_role[]);
$$;

create or replace function app.is_staff(p_studio uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.has_role(p_studio, array['owner', 'front_desk', 'coach', 'doctor']::public.staff_role[]);
$$;

create or replace function app.in_studio(p_studio uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.is_staff(p_studio)
      or exists (select 1 from public.members m where m.studio_id = p_studio and m.user_id = (select auth.uid()) and m.deleted_at is null);
$$;

create or replace function app.my_staff_ids()
returns setof uuid language sql stable security definer set search_path = '' as $$
  select s.id from public.staff s where s.user_id = (select auth.uid()) and s.active;
$$;

-- The signed-in person's staff record in a studio (owner/front desk first, then coach).
create or replace function app.my_staff_id(p_studio uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select s.id from public.staff s
  where s.studio_id = p_studio and s.user_id = (select auth.uid()) and s.active
  order by case s.role when 'owner' then 0 when 'front_desk' then 1 when 'coach' then 2 else 3 end
  limit 1;
$$;

create or replace function app.is_self(p_member uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.members m where m.id = p_member and m.user_id = (select auth.uid()));
$$;

-- True when the signed-in coach or doctor looks after this member
-- (assigned trainer, or listed on the member's care team).
create or replace function app.in_care_team(p_member uuid, p_roles public.care_role[] default array['coach', 'doctor']::public.care_role[])
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.care_team c join public.staff s on s.id = c.staff_id
    where c.member_id = p_member and c.role = any (p_roles) and s.user_id = (select auth.uid()) and s.active
  ) or ('coach' = any (p_roles) and exists (
    select 1 from public.members m join public.staff s on s.id = m.trainer_id
    where m.id = p_member and s.user_id = (select auth.uid()) and s.active
  ));
$$;

-- Owner sees every client. Front desk sees every client unless the owner set
-- "Can see only his clients" for them; then only clients they added or train.
create or replace function app.can_see_client(p_studio uuid, p_added_by uuid, p_trainer uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.is_owner(p_studio) or exists (
    select 1 from public.staff s
    where s.studio_id = p_studio and s.user_id = (select auth.uid()) and s.active and s.role = 'front_desk'
      and (not coalesce((s.permissions->>'only_his_clients')::boolean, false) or s.id = p_added_by or s.id = p_trainer)
  );
$$;

revoke execute on all functions in schema app from public;
grant execute on function app.today(uuid), app.has_role(uuid, public.staff_role[]), app.is_owner(uuid), app.is_desk(uuid),
  app.is_staff(uuid), app.in_studio(uuid), app.my_staff_ids(), app.my_staff_id(uuid), app.is_self(uuid),
  app.in_care_team(uuid, public.care_role[]), app.can_see_client(uuid, uuid, uuid), app.format_number(jsonb, bigint)
  to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Triggers
-- ---------------------------------------------------------------------------
create or replace function app.touch_updated_at()
returns trigger language plpgsql as $$ begin new.updated_at = now(); return new; end $$;

create trigger staff_touch before update on public.staff for each row execute function app.touch_updated_at();
create trigger members_touch before update on public.members for each row execute function app.touch_updated_at();
create trigger member_billing_touch before update on public.member_billing for each row execute function app.touch_updated_at();
create trigger member_health_touch before update on public.member_health for each row execute function app.touch_updated_at();
create trigger staff_payroll_touch before update on public.staff_payroll for each row execute function app.touch_updated_at();

-- Codes: enquiries get an enquiry code; members get a member code when they join.
create or replace function app.set_member_codes()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    if new.added_by is null then new.added_by = app.my_staff_id(new.studio_id); end if;
    if new.kind = 'enquiry' and new.enquiry_code is null then
      new.enquiry_code = app.next_code(new.studio_id, 'enquiry_code');
    end if;
  end if;
  if new.kind = 'member' then
    if new.member_code is null then new.member_code = app.next_code(new.studio_id, 'member_code'); end if;
    if new.converted_at is null and new.enquiry_code is not null then new.converted_at = now(); end if;
    if new.joined_on is null then new.joined_on = app.today(new.studio_id); end if;
  end if;
  if tg_op = 'UPDATE' and new.kind = 'enquiry' and old.kind = 'member' then
    raise exception 'A member cannot go back to being an enquiry';
  end if;
  return new;
end $$;
create trigger members_codes before insert or update on public.members for each row execute function app.set_member_codes();

create or replace function app.set_staff_code()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.staff_code is null then
    new.staff_code = app.next_code(new.studio_id, case when new.role = 'coach' then 'trainer_code' else 'staff_code' end);
  end if;
  return new;
end $$;
create trigger staff_code before insert on public.staff for each row execute function app.set_staff_code();

create or replace function app.log_activity()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_row jsonb; v_old jsonb;
begin
  v_row = case when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end;
  v_old = case when tg_op = 'UPDATE' then to_jsonb(old) else null end;
  insert into public.activity_log (studio_id, actor, table_name, row_id, action, changes)
  values (
    (v_row->>'studio_id')::uuid, auth.uid(), tg_table_name,
    coalesce(v_row->>'id', v_row->>'member_id', v_row->>'staff_id')::uuid, lower(tg_op),
    case when tg_op = 'UPDATE' then (
      select jsonb_object_agg(k, jsonb_build_object('from', v_old->k, 'to', v_row->k))
      from jsonb_object_keys(v_row) k where v_row->k is distinct from v_old->k and k <> 'updated_at'
    ) else v_row end
  );
  return null;
end $$;

create trigger members_log after insert or update or delete on public.members for each row execute function app.log_activity();
create trigger staff_log after insert or update or delete on public.staff for each row execute function app.log_activity();
create trigger staff_payroll_log after insert or update or delete on public.staff_payroll for each row execute function app.log_activity();
create trigger list_items_log after insert or update or delete on public.list_items for each row execute function app.log_activity();

-- Logins: create a profile and link the person to their staff or member record
-- by phone or email, so nobody types codes or IDs.
create or replace function app.digits(p text)
returns text language sql immutable as $$ select nullif(regexp_replace(coalesce(p, ''), '\D', '', 'g'), ''); $$;

create or replace function app.same_phone(a text, b text)
returns boolean language sql immutable as $$
  select app.digits(a) is not null and app.digits(b) is not null and (
    app.digits(a) = app.digits(b)
    or (length(app.digits(a)) = 10 and right(app.digits(b), 10) = app.digits(a))
    or (length(app.digits(b)) = 10 and right(app.digits(a), 10) = app.digits(b))
  );
$$;

create or replace function app.link_user(p_id uuid, p_phone text, p_email text, p_name text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id, phone, email, full_name) values (p_id, p_phone, p_email, p_name)
  on conflict (id) do nothing;

  update public.staff s set user_id = p_id
  where s.user_id is null and s.active
    and ((p_phone is not null and app.same_phone(s.country_code || coalesce(s.phone, ''), p_phone))
      or (p_phone is not null and app.same_phone(s.phone, p_phone))
      or (p_email is not null and lower(s.email) = lower(p_email)));

  update public.members m set user_id = p_id
  where m.user_id is null and m.deleted_at is null
    and ((p_phone is not null and app.same_phone(m.phone, p_phone))
      or (p_email is not null and lower(m.email) = lower(p_email)));
end $$;

create or replace function app.link_new_user()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform app.link_user(new.id, new.phone, new.email, new.raw_user_meta_data->>'full_name');
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users for each row execute function app.link_new_user();

-- Re-links logins that already exist (used after a database rebuild).
create or replace function app.relink_existing_users()
returns void language plpgsql security definer set search_path = '' as $$
declare u record;
begin
  for u in select id, phone, email, raw_user_meta_data->>'full_name' as name from auth.users loop
    perform app.link_user(u.id, u.phone, u.email, u.name);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- Row-level security
-- ---------------------------------------------------------------------------
alter table public.studios enable row level security;
alter table public.list_items enable row level security;
alter table public.services enable row level security;
alter table public.profiles enable row level security;
alter table public.staff enable row level security;
alter table public.staff_payroll enable row level security;
alter table public.members enable row level security;
alter table public.member_billing enable row level security;
alter table public.member_health enable row level security;
alter table public.care_team enable row level security;
alter table public.activity_log enable row level security;

create policy studios_read on public.studios for select to authenticated using (app.in_studio(id));
create policy studios_owner_update on public.studios for update to authenticated using (app.is_owner(id)) with check (app.is_owner(id));

create policy list_items_read on public.list_items for select to authenticated using (app.in_studio(studio_id));
create policy list_items_owner on public.list_items for all to authenticated using (app.is_owner(studio_id)) with check (app.is_owner(studio_id));

create policy services_read on public.services for select to authenticated using (app.in_studio(studio_id));
create policy services_owner on public.services for all to authenticated using (app.is_owner(studio_id)) with check (app.is_owner(studio_id));

create policy profiles_self on public.profiles for all to authenticated
  using (id = (select auth.uid())) with check (id = (select auth.uid()));

-- Staff: the team list is visible to staff; only the owner changes it.
create policy staff_read on public.staff for select to authenticated using (app.is_staff(studio_id) or user_id = (select auth.uid()));
create policy staff_owner_insert on public.staff for insert to authenticated with check (app.is_owner(studio_id));
create policy staff_owner_update on public.staff for update to authenticated using (app.is_owner(studio_id)) with check (app.is_owner(studio_id));
create policy staff_owner_delete on public.staff for delete to authenticated using (app.is_owner(studio_id));

create policy staff_payroll_owner on public.staff_payroll for all to authenticated using (app.is_owner(studio_id)) with check (app.is_owner(studio_id));

-- Clients: owner all; front desk all (or only their own when restricted);
-- coaches and doctors only the members they look after; a member only themself.
create policy members_read on public.members for select to authenticated
  using (app.can_see_client(studio_id, added_by, trainer_id) or app.in_care_team(id) or user_id = (select auth.uid()));
create policy members_desk_insert on public.members for insert to authenticated with check (app.is_desk(studio_id));
create policy members_desk_update on public.members for update to authenticated
  using (app.can_see_client(studio_id, added_by, trainer_id)) with check (app.is_desk(studio_id));
create policy members_owner_delete on public.members for delete to authenticated using (app.is_owner(studio_id));

create policy member_billing_read on public.member_billing for select to authenticated using (app.is_desk(studio_id) or app.is_self(member_id));
create policy member_billing_desk on public.member_billing for insert to authenticated with check (app.is_desk(studio_id));
create policy member_billing_desk_update on public.member_billing for update to authenticated using (app.is_desk(studio_id)) with check (app.is_desk(studio_id));

create policy health_read on public.member_health for select to authenticated
  using (app.is_owner(studio_id) or app.in_care_team(member_id) or app.is_self(member_id));
create policy health_insert on public.member_health for insert to authenticated
  with check (app.is_owner(studio_id) or app.in_care_team(member_id) or app.is_self(member_id));
create policy health_update on public.member_health for update to authenticated
  using (app.is_owner(studio_id) or app.in_care_team(member_id))
  with check (app.is_owner(studio_id) or app.in_care_team(member_id));

create policy care_team_read on public.care_team for select to authenticated using (app.is_staff(studio_id) or app.is_self(member_id));
create policy care_team_desk on public.care_team for all to authenticated using (app.is_desk(studio_id)) with check (app.is_desk(studio_id));

create policy activity_owner_read on public.activity_log for select to authenticated using (app.is_owner(studio_id));

-- Only the member's doctor (or the owner) records the health decision.
create or replace function app.guard_doctor_decision()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then return new; end if;
  if (tg_op = 'INSERT' and (new.doctor_decision <> 'pending' or new.doctor_limits is not null))
     or (tg_op = 'UPDATE' and (new.doctor_decision is distinct from old.doctor_decision or new.doctor_limits is distinct from old.doctor_limits)) then
    if not (app.is_owner(new.studio_id) or app.in_care_team(new.member_id, array['doctor']::public.care_role[])) then
      raise exception 'Only the member''s doctor can record a health decision';
    end if;
    new.decided_by = (select s.id from public.staff s where s.user_id = auth.uid() and s.studio_id = new.studio_id and s.active limit 1);
    new.decided_at = now();
  end if;
  return new;
end $$;
create trigger member_health_guard before insert or update on public.member_health
  for each row execute function app.guard_doctor_decision();

call app.apply_grants();
revoke insert, update, delete on public.activity_log from authenticated;

-- ===== 20261008000002_memberships.sql =====
-- Shaan Fitness app · 2. Memberships and money
-- Membership plans, coupons, combo offers, subscriptions (YDL invoices), receipts,
-- write-offs, refunds, freezes, extensions, transfers, upgrades and downgrades.

-- ---------------------------------------------------------------------------
-- Membership plans (YDL membership plan form)
-- ---------------------------------------------------------------------------
create table public.plans (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  name text not null check (length(trim(name)) > 0),
  plan_code text,
  kind text not null default 'gym' check (kind in ('gym', 'pt')),       -- YDL subscription service type: Gym / P.T
  service_ids uuid[] not null default '{}',                              -- membership category
  show_in_app boolean not null default true,
  trainer_ids uuid[] not null default '{}',                              -- assign trainer
  terms text,                                                            -- terms & conditions
  session_count int check (session_count is null or session_count > 0),
  unlimited_sessions boolean not null default false,
  disable_messages_followups boolean not null default false,
  tenure_value int not null check (tenure_value > 0),
  tenure_unit text not null default 'months' check (tenure_unit in ('days', 'months', 'years')),
  is_one_time boolean not null default false,
  freeze_days int not null default 0 check (freeze_days >= 0),
  weekly_class_limit int check (weekly_class_limit is null or weekly_class_limit >= 0),
  is_free_trial boolean not null default false,
  price numeric(12,2) not null default 0 check (price >= 0),
  discount_price numeric(12,2) check (discount_price is null or discount_price >= 0),
  total_price numeric(12,2) generated always as (coalesce(discount_price, price)) stored,
  app_sequence int not null default 0,
  image_url text,
  appointment_type text check (appointment_type in ('daily', 'alternate_day', 'every_third_day', 'once_a_week', 'one_time')),
  -- Shaan Fitness additions
  tier text check (tier in ('group', 'semi_private', 'elite', 'custom')),
  includes_personal_coach boolean not null default false,
  includes_doctor boolean not null default false,
  doctor_consults_per_cycle int not null default 0,
  coach_split jsonb not null default '[]'::jsonb,
  active boolean not null default true,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (studio_id, plan_code)
);
create index plans_studio_idx on public.plans (studio_id, active);

-- Last day of a plan that starts on p_start (1 month from 7 Sep ends 6 Oct, like YDL).
create or replace function app.plan_end_date(p_start date, p_value int, p_unit text)
returns date language sql immutable as $$
  select (case p_unit
    when 'days' then p_start + p_value
    when 'years' then (p_start + make_interval(years => p_value))::date
    else (p_start + make_interval(months => p_value))::date
  end) - 1;
$$;

-- ---------------------------------------------------------------------------
-- Coupons and combo offers
-- ---------------------------------------------------------------------------
create table public.coupons (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  name text not null,
  code text not null,
  type text not null check (type in ('flat', 'percentage', 'installments', 'flat_installments', 'percentage_installments')),
  discount numeric(12,2) not null default 0 check (discount >= 0),
  service_id uuid references public.services(id) on delete set null,
  plan_id uuid references public.plans(id) on delete set null,
  member_id uuid references public.members(id) on delete set null,
  who_can_use text not null default 'both' check (who_can_use in ('new', 'existing', 'both')),
  start_date date,
  expiry_date date,
  max_redemptions int,
  max_per_user int,
  min_order numeric(12,2),
  max_order numeric(12,2),
  max_discount numeric(12,2),
  terms text,
  installments int check (installments between 1 and 10),
  installment_interval int check (installment_interval between 1 and 10),
  installment_unit text check (installment_unit in ('month', 'week', 'year')),
  interest_rate numeric(6,2),
  active boolean not null default true,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  unique (studio_id, code)
);

create table public.combo_offers (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  name text not null,
  plan_ids uuid[] not null default '{}',
  active boolean not null default true,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Subscriptions (a member's plan for a period; YDL invoice)
-- ---------------------------------------------------------------------------
create table public.subscriptions (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  plan_id uuid not null references public.plans(id) on delete restrict,
  kind text not null check (kind in ('gym', 'pt', 'trial')),
  invoice_no text,
  invoice_date date not null default current_date,
  is_renewal boolean not null default false,
  start_date date not null,
  base_end_date date not null,
  extension_days int not null default 0 check (extension_days >= 0),
  frozen_days int not null default 0 check (frozen_days >= 0),
  end_date date generated always as (base_end_date + extension_days + frozen_days) stored,
  sessions_total int check (sessions_total is null or sessions_total >= 0),
  sessions_used int not null default 0,
  pt_points int,
  trainer_id uuid references public.staff(id) on delete set null,
  second_trainer_id uuid references public.staff(id) on delete set null,
  group_member_ids uuid[] not null default '{}',               -- couple / group plan members
  divide_sessions_in_group boolean not null default false,
  base_price numeric(12,2) not null default 0 check (base_price >= 0),
  selling_price numeric(12,2) not null default 0 check (selling_price >= 0),
  coupon_id uuid references public.coupons(id) on delete set null,
  coupon_code text,
  coupon_discount numeric(12,2) not null default 0 check (coupon_discount >= 0),
  gst_rate numeric(5,2) not null default 0,
  igst boolean not null default false,
  net_amount numeric(12,2) generated always as (greatest(selling_price - coupon_discount, 0)) stored,
  gst_amount numeric(12,2) generated always as (round(greatest(selling_price - coupon_discount, 0) * gst_rate / 100, 2)) stored,
  total_amount numeric(12,2) generated always as (greatest(selling_price - coupon_discount, 0) + round(greatest(selling_price - coupon_discount, 0) * gst_rate / 100, 2)) stored,
  balance_due_date date,                                       -- YDL "schedule payment date"
  status text not null default 'live' check (status in ('live', 'transferred', 'upgraded', 'downgraded')),
  mark_used boolean not null default false,
  batch_id uuid,                                               -- set when batches exist (migration 3)
  combo_offer_id uuid references public.combo_offers(id) on delete set null,
  bill_rep_id uuid references public.staff(id) on delete set null,
  client_rep_id uuid references public.staff(id) on delete set null,
  note text,
  customer_address text,
  recurring boolean not null default false,
  next_payable_date date,
  next_payable_amount numeric(12,2),
  previous_subscription_id uuid references public.subscriptions(id) on delete set null,
  cancelled_at timestamptz,
  cancelled_by uuid references public.staff(id) on delete set null,
  cancel_reason text,
  deleted_at timestamptz,
  deleted_by uuid references public.staff(id) on delete set null,
  delete_reason text,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (base_end_date >= start_date),
  unique (studio_id, invoice_no)
);
create index subscriptions_member_idx on public.subscriptions (member_id, start_date desc);
create index subscriptions_studio_end_idx on public.subscriptions (studio_id, end_date);
create index subscriptions_studio_invoice_idx on public.subscriptions (studio_id, invoice_date);

-- ---------------------------------------------------------------------------
-- Receipts (payments), write-offs and refunds
-- ---------------------------------------------------------------------------
create table public.payments (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  subscription_id uuid references public.subscriptions(id) on delete set null,
  kind text not null default 'payment' check (kind in ('payment', 'write_off', 'refund')),
  purpose text not null default 'subscription' check (purpose in ('subscription', 'freeze_fee', 'extension_fee', 'transfer_fee', 'store', 'other')),
  receipt_no text,
  receipt_date date not null default current_date,
  amount numeric(12,2) not null check (amount > 0),
  mode text,
  status text not null default 'paid' check (status in ('paid', 'cancelled')),
  reference text,
  note text,
  bill_rep_id uuid references public.staff(id) on delete set null,
  added_by uuid references public.staff(id) on delete set null,
  cancelled_at timestamptz,
  cancelled_by uuid references public.staff(id) on delete set null,
  cancel_reason text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (studio_id, receipt_no)
);
create index payments_member_idx on public.payments (member_id);
create index payments_subscription_idx on public.payments (subscription_id);
create index payments_studio_date_idx on public.payments (studio_id, receipt_date);

-- Receipt register log: every change to a receipt after it was made.
create table public.receipt_changes (
  id bigint generated always as identity primary key,
  studio_id uuid not null references public.studios(id) on delete cascade,
  payment_id uuid not null references public.payments(id) on delete cascade,
  changed_by uuid references public.staff(id) on delete set null,
  changed_at timestamptz not null default now(),
  old_values jsonb not null,
  new_values jsonb not null
);
create index receipt_changes_payment_idx on public.receipt_changes (payment_id);

-- ---------------------------------------------------------------------------
-- Freezes, extensions, transfers, upgrades, downgrades
-- ---------------------------------------------------------------------------
create table public.freezes (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  subscription_id uuid not null references public.subscriptions(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  start_date date not null,
  days int not null check (days > 0),
  end_date date generated always as (start_date + days - 1) stored,
  fee numeric(12,2) not null default 0 check (fee >= 0),
  note text,
  status text not null default 'approved' check (status in ('requested', 'approved', 'rejected')),
  requested_by uuid references auth.users(id) on delete set null,
  decided_by uuid references public.staff(id) on delete set null,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create index freezes_subscription_idx on public.freezes (subscription_id);

create table public.extensions (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  subscription_id uuid not null references public.subscriptions(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  days int not null check (days > 0),
  fee numeric(12,2) not null default 0 check (fee >= 0),
  note text,
  status text not null default 'approved' check (status in ('requested', 'approved', 'rejected')),
  requested_by uuid references auth.users(id) on delete set null,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create index extensions_subscription_idx on public.extensions (subscription_id);

create table public.subscription_changes (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  kind text not null check (kind in ('transfer', 'upgrade', 'downgrade')),
  from_subscription_id uuid not null references public.subscriptions(id) on delete cascade,
  to_subscription_id uuid references public.subscriptions(id) on delete set null,
  from_member_id uuid not null references public.members(id) on delete cascade,
  to_member_id uuid references public.members(id) on delete set null,
  old_amount numeric(12,2),
  new_amount numeric(12,2),
  fee numeric(12,2) not null default 0,
  refund_amount numeric(12,2) not null default 0,
  refund_paid boolean not null default false,
  note text,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);

-- One state for display and filters: pending, active, frozen, expired, used,
-- cancelled, deleted, transferred, upgraded, downgraded.
create or replace function app.subscription_state(s public.subscriptions)
returns text language sql stable security definer set search_path = '' as $$
  select case
    when s.deleted_at is not null then 'deleted'
    when s.cancelled_at is not null then 'cancelled'
    when s.status <> 'live' then s.status
    when s.mark_used then 'used'
    when s.sessions_total is not null and s.sessions_total > 0 and s.sessions_used >= s.sessions_total then 'used'
    when app.today(s.studio_id) < s.start_date then 'pending'
    when app.today(s.studio_id) > s.end_date then 'expired'
    when exists (select 1 from public.freezes f where f.subscription_id = s.id and f.status = 'approved'
                 and app.today(s.studio_id) between f.start_date and f.end_date) then 'frozen'
    else 'active'
  end;
$$;

-- ---------------------------------------------------------------------------
-- Triggers
-- ---------------------------------------------------------------------------
create trigger plans_touch before update on public.plans for each row execute function app.touch_updated_at();
create trigger subscriptions_touch before update on public.subscriptions for each row execute function app.touch_updated_at();
create trigger payments_touch before update on public.payments for each row execute function app.touch_updated_at();

create or replace function app.set_plan_code()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.plan_code is null then new.plan_code = app.next_code(new.studio_id, 'plan_code'); end if;
  if new.created_by is null then new.created_by = app.my_staff_id(new.studio_id); end if;
  if new.is_free_trial and new.discount_price is null then new.discount_price = 0; end if;
  return new;
end $$;
create trigger plans_code before insert on public.plans for each row execute function app.set_plan_code();

-- New subscriptions copy what they need from the plan, get an invoice number,
-- and turn an enquiry into a member (trials don't).
create or replace function app.fill_subscription()
returns trigger language plpgsql security definer set search_path = '' as $$
declare p public.plans; m public.members; st public.studios;
begin
  select * into p from public.plans where id = new.plan_id;
  select * into m from public.members where id = new.member_id;
  select * into st from public.studios where id = new.studio_id;
  if p.studio_id <> new.studio_id or m.studio_id <> new.studio_id then
    raise exception 'Plan and member must belong to this studio';
  end if;
  if new.kind is null then new.kind = case when p.is_free_trial then 'trial' else p.kind end; end if;
  if new.base_end_date is null then new.base_end_date = app.plan_end_date(new.start_date, p.tenure_value, p.tenure_unit); end if;
  if new.sessions_total is null and not p.unlimited_sessions then new.sessions_total = p.session_count; end if;
  if new.base_price = 0 and p.price > 0 then new.base_price = p.price; end if;
  if new.gst_rate = 0 and coalesce((st.settings->'gst'->>'enabled')::boolean, false) then
    new.gst_rate = coalesce((st.settings->'gst'->>'rate')::numeric, 0);
  end if;
  if new.invoice_no is null and coalesce(st.settings->'invoice'->>'mode', 'automatic') = 'automatic' then
    new.invoice_no = app.next_code(new.studio_id, 'invoice', new.invoice_date);
  end if;
  if new.created_by is null then new.created_by = app.my_staff_id(new.studio_id); end if;
  if new.bill_rep_id is null then new.bill_rep_id = new.created_by; end if;
  if new.client_rep_id is null then new.client_rep_id = coalesce(m.added_by, new.created_by); end if;
  new.is_renewal = exists (
    select 1 from public.subscriptions s
    where s.member_id = new.member_id and s.kind = new.kind and s.deleted_at is null and s.id <> new.id
  );
  return new;
end $$;
create trigger subscriptions_fill before insert on public.subscriptions for each row execute function app.fill_subscription();

create or replace function app.convert_on_subscription()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.kind in ('gym', 'pt') and new.deleted_at is null then
    update public.members set kind = 'member' where id = new.member_id and kind = 'enquiry';
  end if;
  return null;
end $$;
create trigger subscriptions_convert after insert on public.subscriptions for each row execute function app.convert_on_subscription();

-- Prices, invoice numbers, cancelling and deleting are owner decisions; front desk
-- can change prices only if the owner allowed them to give discounts.
create or replace function app.guard_subscription_update()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_discount boolean;
begin
  if auth.uid() is null or app.is_owner(new.studio_id) then return new; end if;
  if new.deleted_at is distinct from old.deleted_at or new.cancelled_at is distinct from old.cancelled_at
     or new.invoice_no is distinct from old.invoice_no or new.invoice_date is distinct from old.invoice_date then
    raise exception 'Only the owner can cancel or delete a subscription or change its invoice';
  end if;
  if new.base_price is distinct from old.base_price or new.selling_price is distinct from old.selling_price
     or new.coupon_discount is distinct from old.coupon_discount or new.gst_rate is distinct from old.gst_rate then
    select coalesce((s.permissions->>'allow_discounting')::boolean, false) into v_discount
    from public.staff s where s.id = app.my_staff_id(new.studio_id);
    if not coalesce(v_discount, false) then raise exception 'You are not allowed to change prices'; end if;
  end if;
  return new;
end $$;
create trigger subscriptions_guard before update on public.subscriptions for each row execute function app.guard_subscription_update();

create or replace function app.set_receipt()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_mode text; v_total numeric; v_paid numeric;
begin
  if new.receipt_no is null then
    select coalesce(s.settings->'receipt'->>'mode', 'automatic') into v_mode from public.studios s where s.id = new.studio_id;
    if v_mode = 'automatic' then new.receipt_no = app.next_code(new.studio_id, 'receipt', new.receipt_date); end if;
  end if;
  if new.added_by is null then new.added_by = app.my_staff_id(new.studio_id); end if;
  if new.bill_rep_id is null then new.bill_rep_id = new.added_by; end if;
  -- A receipt can't take more than what is still owed on the subscription.
  if new.subscription_id is not null and new.purpose = 'subscription' and new.kind in ('payment', 'write_off') and new.status = 'paid' then
    select s.total_amount into v_total from public.subscriptions s where s.id = new.subscription_id;
    select coalesce(sum(case when p.kind = 'refund' then -p.amount else p.amount end), 0) into v_paid
    from public.payments p
    where p.subscription_id = new.subscription_id and p.purpose = 'subscription' and p.status = 'paid' and p.id <> new.id;
    if v_paid + new.amount > v_total + 0.009 then
      raise exception 'This is more than the balance due (% left)', greatest(v_total - v_paid, 0);
    end if;
  end if;
  return new;
end $$;
create trigger payments_receipt before insert or update on public.payments for each row execute function app.set_receipt();

create or replace function app.log_receipt_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if (old.amount, old.mode, old.receipt_date, old.status, old.receipt_no, old.reference)
     is distinct from (new.amount, new.mode, new.receipt_date, new.status, new.receipt_no, new.reference) then
    insert into public.receipt_changes (studio_id, payment_id, changed_by, old_values, new_values)
    values (new.studio_id, new.id, app.my_staff_id(new.studio_id),
      jsonb_build_object('amount', old.amount, 'mode', old.mode, 'receipt_date', old.receipt_date, 'status', old.status, 'receipt_no', old.receipt_no, 'reference', old.reference),
      jsonb_build_object('amount', new.amount, 'mode', new.mode, 'receipt_date', new.receipt_date, 'status', new.status, 'receipt_no', new.receipt_no, 'reference', new.reference));
  end if;
  return null;
end $$;
create trigger payments_change_log after update on public.payments for each row execute function app.log_receipt_change();

-- Freezes and extensions move the subscription's end date.
create or replace function app.apply_extension()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_id uuid = coalesce(new.subscription_id, old.subscription_id);
begin
  update public.subscriptions set extension_days = (
    select coalesce(sum(e.days), 0) from public.extensions e where e.subscription_id = v_id and e.status = 'approved'
  ) where id = v_id;
  return null;
end $$;
create trigger extensions_apply after insert or update or delete on public.extensions for each row execute function app.apply_extension();

create or replace function app.apply_freeze()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_id uuid = coalesce(new.subscription_id, old.subscription_id);
begin
  update public.subscriptions set frozen_days = (
    select coalesce(sum(f.days), 0) from public.freezes f where f.subscription_id = v_id and f.status = 'approved'
  ) where id = v_id;
  return null;
end $$;
create trigger freezes_apply after insert or update or delete on public.freezes for each row execute function app.apply_freeze();

create or replace function app.fill_staff_and_member()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.created_by is null then new.created_by = app.my_staff_id(new.studio_id); end if;
  if new.member_id is null then select s.member_id into new.member_id from public.subscriptions s where s.id = new.subscription_id; end if;
  return new;
end $$;
create trigger freezes_fill before insert on public.freezes for each row execute function app.fill_staff_and_member();
create trigger extensions_fill before insert on public.extensions for each row execute function app.fill_staff_and_member();

create trigger plans_log after insert or update or delete on public.plans for each row execute function app.log_activity();
create trigger subscriptions_log after insert or update or delete on public.subscriptions for each row execute function app.log_activity();
create trigger payments_log after insert or update or delete on public.payments for each row execute function app.log_activity();
create trigger coupons_log after insert or update or delete on public.coupons for each row execute function app.log_activity();
create trigger freezes_log after insert or update or delete on public.freezes for each row execute function app.log_activity();
create trigger extensions_log after insert or update or delete on public.extensions for each row execute function app.log_activity();

-- ---------------------------------------------------------------------------
-- Views (security_invoker: they obey the same access rules as the tables)
-- ---------------------------------------------------------------------------
create view public.subscription_overview with (security_invoker = true) as
select
  s.*,
  app.subscription_state(s) as state,
  p.name as plan_name,
  p.service_ids as plan_service_ids,
  p.tier as plan_tier,
  m.full_name as member_name,
  m.country_code as member_country_code,
  m.phone as member_phone,
  m.email as member_email,
  m.gender as member_gender,
  m.kind as member_kind,
  coalesce(m.member_code, m.enquiry_code) as client_code,
  coalesce(pay.paid, 0) as paid_amount,
  coalesce(pay.written_off, 0) as written_off_amount,
  greatest(s.total_amount - coalesce(pay.paid, 0) - coalesce(pay.written_off, 0), 0) as balance_amount,
  case when s.total_amount - coalesce(pay.paid, 0) - coalesce(pay.written_off, 0) <= 0.009 then 'paid' else 'pending' end as payment_status,
  (s.end_date - app.today(s.studio_id)) as days_left,
  case when s.sessions_total is null then null else greatest(s.sessions_total - s.sessions_used, 0) end as sessions_left
from public.subscriptions s
join public.plans p on p.id = s.plan_id
join public.members m on m.id = s.member_id
left join lateral (
  select
    sum(case when x.kind = 'payment' then x.amount when x.kind = 'refund' then -x.amount else 0 end) as paid,
    sum(case when x.kind = 'write_off' then x.amount else 0 end) as written_off
  from public.payments x
  where x.subscription_id = s.id and x.purpose = 'subscription' and x.status = 'paid'
) pay on true;

create view public.payment_overview with (security_invoker = true) as
select
  x.*,
  m.full_name as member_name,
  m.country_code as member_country_code,
  m.phone as member_phone,
  m.email as member_email,
  m.gender as member_gender,
  coalesce(m.member_code, m.enquiry_code) as client_code,
  s.invoice_no,
  s.invoice_date,
  s.start_date,
  s.end_date,
  s.total_amount as bill_amount,
  s.plan_id,
  pl.name as plan_name,
  pl.service_ids as plan_service_ids,
  ab.full_name as added_by_name,
  br.full_name as bill_rep_name
from public.payments x
join public.members m on m.id = x.member_id
left join public.subscriptions s on s.id = x.subscription_id
left join public.plans pl on pl.id = s.plan_id
left join public.staff ab on ab.id = x.added_by
left join public.staff br on br.id = x.bill_rep_id;

-- Coaches and doctors see plan progress for the members they look after, without money.
create or replace function public.care_progress()
returns table (member_id uuid, subscription_id uuid, plan_name text, kind text, start_date date, end_date date,
               sessions_total int, sessions_used int, state text)
language sql stable security definer set search_path = '' as $$
  select s.member_id, s.id, p.name, s.kind, s.start_date, s.end_date, s.sessions_total, s.sessions_used, app.subscription_state(s)
  from public.subscriptions s join public.plans p on p.id = s.plan_id
  where s.deleted_at is null and (app.in_care_team(s.member_id) or app.is_desk(s.studio_id));
$$;

-- ---------------------------------------------------------------------------
-- Row-level security
-- ---------------------------------------------------------------------------
alter table public.plans enable row level security;
alter table public.coupons enable row level security;
alter table public.combo_offers enable row level security;
alter table public.subscriptions enable row level security;
alter table public.payments enable row level security;
alter table public.receipt_changes enable row level security;
alter table public.freezes enable row level security;
alter table public.extensions enable row level security;
alter table public.subscription_changes enable row level security;

create policy plans_read on public.plans for select to authenticated using (app.in_studio(studio_id));
create policy plans_owner on public.plans for all to authenticated using (app.is_owner(studio_id)) with check (app.is_owner(studio_id));

create policy coupons_read on public.coupons for select to authenticated using (app.is_staff(studio_id));
create policy coupons_owner on public.coupons for all to authenticated using (app.is_owner(studio_id)) with check (app.is_owner(studio_id));

create policy combos_read on public.combo_offers for select to authenticated using (app.is_staff(studio_id));
create policy combos_owner on public.combo_offers for all to authenticated using (app.is_owner(studio_id)) with check (app.is_owner(studio_id));

create policy subscriptions_read on public.subscriptions for select to authenticated using (app.is_desk(studio_id) or app.is_self(member_id));
create policy subscriptions_desk_insert on public.subscriptions for insert to authenticated with check (app.is_desk(studio_id));
create policy subscriptions_desk_update on public.subscriptions for update to authenticated using (app.is_desk(studio_id)) with check (app.is_desk(studio_id));

create policy payments_read on public.payments for select to authenticated using (app.is_desk(studio_id) or app.is_self(member_id));
create policy payments_desk_insert on public.payments for insert to authenticated with check (app.is_desk(studio_id));
create policy payments_owner_update on public.payments for update to authenticated using (app.is_owner(studio_id)) with check (app.is_owner(studio_id));

create policy receipt_changes_owner on public.receipt_changes for select to authenticated using (app.is_owner(studio_id));

create policy freezes_read on public.freezes for select to authenticated using (app.is_desk(studio_id) or app.is_self(member_id));
create policy freezes_desk on public.freezes for insert to authenticated with check (app.is_desk(studio_id) or (app.is_self(member_id) and status = 'requested'));
create policy freezes_desk_update on public.freezes for update to authenticated using (app.is_desk(studio_id)) with check (app.is_desk(studio_id));

create policy extensions_read on public.extensions for select to authenticated using (app.is_desk(studio_id) or app.is_self(member_id));
create policy extensions_desk on public.extensions for insert to authenticated with check (app.is_desk(studio_id) or (app.is_self(member_id) and status = 'requested'));
create policy extensions_desk_update on public.extensions for update to authenticated using (app.is_desk(studio_id)) with check (app.is_desk(studio_id));

create policy changes_read on public.subscription_changes for select to authenticated using (app.is_desk(studio_id));
create policy changes_desk on public.subscription_changes for insert to authenticated with check (app.is_desk(studio_id));

call app.apply_grants();
revoke insert, update, delete on public.receipt_changes from authenticated;

-- ===== 20261008000003_schedule.sql =====
-- Shaan Fitness app · 3. Batches and attendance
-- YDL batches (trainer, service, working days, timing, capacity), fixed batch members,
-- and check-ins (manual, live session, QR, PT session, biometric, class).

create table public.batches (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  batch_code text,
  name text not null check (length(trim(name)) > 0),
  info text,
  capacity int check (capacity is null or capacity > 0),
  room text,
  trainer_ids uuid[] not null default '{}',
  service_ids uuid[] not null default '{}',
  start_date date,
  end_date date,
  days smallint[] not null default '{1,2,3,4,5,6}',      -- ISO weekdays, 1 = Monday
  start_time time not null,
  end_time time not null,
  gender text not null default 'all' check (gender in ('all', 'male', 'female')),
  tier text check (tier in ('group', 'semi_private', 'elite', 'custom')),
  photo_url text,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (end_time > start_time),
  unique (studio_id, batch_code)
);
create index batches_studio_idx on public.batches (studio_id, active, start_time);

create table public.batch_members (
  batch_id uuid not null references public.batches(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  studio_id uuid not null references public.studios(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (batch_id, member_id)
);
create index batch_members_member_idx on public.batch_members (member_id);

alter table public.subscriptions
  add constraint subscriptions_batch_fk foreign key (batch_id) references public.batches(id) on delete set null;

create table public.attendance (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  subscription_id uuid references public.subscriptions(id) on delete set null,
  batch_id uuid references public.batches(id) on delete set null,
  date date not null,
  check_in timestamptz not null default now(),
  check_out timestamptz,
  source text not null default 'manual' check (source in ('manual', 'live', 'qr', 'pt', 'biometric', 'class', 'app')),
  status text not null default 'present' check (status in ('present', 'absent', 'late_cancel')),
  body_temperature numeric(4,1),
  marked_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  check (check_out is null or check_out >= check_in),
  unique (member_id, date, batch_id)
);
create index attendance_studio_date_idx on public.attendance (studio_id, date);
create index attendance_subscription_idx on public.attendance (subscription_id);
create index attendance_member_idx on public.attendance (member_id, date desc);

create trigger batches_touch before update on public.batches for each row execute function app.touch_updated_at();

create or replace function app.set_batch_code()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.batch_code is null then new.batch_code = app.next_code(new.studio_id, 'batch_code'); end if;
  return new;
end $$;
create trigger batches_code before insert on public.batches for each row execute function app.set_batch_code();

-- True when the signed-in coach takes this batch.
create or replace function app.coaches_batch(p_batch uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.batches b
    where b.id = p_batch and b.trainer_ids && array(select app.my_staff_ids())
  );
$$;
grant execute on function app.coaches_batch(uuid) to authenticated, service_role;

-- A check-in counts against the plan that covers that day (gym or PT before trials).
create or replace function app.attendance_link_subscription()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.subscription_id is null then
    select s.id into new.subscription_id from public.subscriptions s
    where s.member_id = new.member_id and new.date between s.start_date and s.end_date
      and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
    order by (s.kind = 'trial'), s.start_date desc
    limit 1;
  end if;
  if new.marked_by is null then new.marked_by = app.my_staff_id(new.studio_id); end if;
  return new;
end $$;
create trigger attendance_link before insert or update of date, member_id on public.attendance
  for each row execute function app.attendance_link_subscription();

create or replace function app.recount_sessions()
returns trigger language plpgsql security definer set search_path = '' as $$
declare ids uuid[];
begin
  ids = array_remove(array[
    case when tg_op in ('INSERT', 'UPDATE') then new.subscription_id end,
    case when tg_op in ('UPDATE', 'DELETE') then old.subscription_id end
  ], null);
  update public.subscriptions s set sessions_used = (
    select count(*) from public.attendance a where a.subscription_id = s.id and a.status = 'present'
  ) where s.id = any (ids);
  return null;
end $$;
create trigger attendance_recount after insert or update or delete on public.attendance
  for each row execute function app.recount_sessions();

create trigger batches_log after insert or update or delete on public.batches for each row execute function app.log_activity();
create trigger attendance_log after update or delete on public.attendance for each row execute function app.log_activity();

alter table public.batches enable row level security;
alter table public.batch_members enable row level security;
alter table public.attendance enable row level security;

create policy batches_read on public.batches for select to authenticated using (app.in_studio(studio_id));
create policy batches_owner on public.batches for all to authenticated using (app.is_owner(studio_id)) with check (app.is_owner(studio_id));

create policy batch_members_read on public.batch_members for select to authenticated
  using (app.is_desk(studio_id) or app.coaches_batch(batch_id) or app.is_self(member_id));
create policy batch_members_desk on public.batch_members for all to authenticated
  using (app.is_desk(studio_id)) with check (app.is_desk(studio_id));

create policy attendance_read on public.attendance for select to authenticated
  using (app.is_desk(studio_id) or app.coaches_batch(batch_id) or app.in_care_team(member_id) or app.is_self(member_id));
create policy attendance_mark on public.attendance for insert to authenticated
  with check (app.is_desk(studio_id) or app.coaches_batch(batch_id));
create policy attendance_fix on public.attendance for update to authenticated
  using (app.is_desk(studio_id) or app.coaches_batch(batch_id))
  with check (app.is_desk(studio_id) or app.coaches_batch(batch_id));
create policy attendance_owner_delete on public.attendance for delete to authenticated using (app.is_owner(studio_id));

call app.apply_grants();

-- ===== 20261008000004_follow_ups.sql =====
-- Shaan Fitness app · 4. Follow-ups
-- YDL follow-up model: each follow-up has a type, a date, the staff it's assigned to,
-- convertibility, expected date and amount, contact type and a to-do note.
-- Answering one ("follow up response") closes it and, if needed, schedules the next.

create table public.follow_ups (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  type text not null,
  due_at timestamptz not null,
  assigned_to uuid references public.staff(id) on delete set null,
  status text not null default 'open' check (status in ('open', 'done', 'successful', 'not_interested')),
  convertibility text,
  expected_date date,
  expected_amount numeric(12,2) check (expected_amount is null or expected_amount >= 0),
  contact_type text,
  notes text,
  response text,
  response_kind text check (response_kind in ('open', 'successful', 'not_interested')),
  response_note text,
  responded_at timestamptz,
  responded_by uuid references public.staff(id) on delete set null,
  subscription_id uuid references public.subscriptions(id) on delete set null,
  previous_id uuid references public.follow_ups(id) on delete set null,
  source text not null default 'manual' check (source in ('manual', 'system')),
  created_by uuid references public.staff(id) on delete set null,   -- null = system generated
  created_at timestamptz not null default now()
);
create index follow_ups_due_idx on public.follow_ups (studio_id, status, due_at);
create index follow_ups_member_idx on public.follow_ups (member_id, created_at desc);
create index follow_ups_assigned_idx on public.follow_ups (assigned_to, status, due_at);
-- One open follow-up per client, type and day: no duplicate reminders.
create unique index follow_ups_no_dupes on public.follow_ups
  (member_id, type, ((due_at at time zone 'Asia/Kolkata')::date)) where status = 'open';

create trigger follow_ups_log after update or delete on public.follow_ups for each row execute function app.log_activity();

-- True when the signed-in staff member has a follow-up for this client.
create or replace function app.has_follow_up_for(p_member uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.follow_ups f
    where f.member_id = p_member and f.assigned_to in (select app.my_staff_ids())
  );
$$;
grant execute on function app.has_follow_up_for(uuid) to authenticated, service_role;

-- Coaches also see the clients whose follow-ups they've been given.
drop policy members_read on public.members;
create policy members_read on public.members for select to authenticated
  using (app.can_see_client(studio_id, added_by, trainer_id) or app.in_care_team(id)
         or app.has_follow_up_for(id) or user_id = (select auth.uid()));

alter table public.follow_ups enable row level security;
create policy follow_ups_read on public.follow_ups for select to authenticated
  using (app.is_desk(studio_id) or assigned_to in (select app.my_staff_ids()) or created_by in (select app.my_staff_ids()));
create policy follow_ups_insert on public.follow_ups for insert to authenticated
  with check (app.has_role(studio_id, array['owner', 'front_desk', 'coach']::public.staff_role[]));
create policy follow_ups_update on public.follow_ups for update to authenticated
  using (app.is_desk(studio_id) or assigned_to in (select app.my_staff_ids()))
  with check (app.is_desk(studio_id) or assigned_to in (select app.my_staff_ids()));
create policy follow_ups_owner_delete on public.follow_ups for delete to authenticated using (app.is_owner(studio_id));

-- Add a follow-up, or answer one (p.follow_up_id), in one step.
--   p: member_id, follow_up_id?, type, assigned_to, response, convertibility,
--      expected_date, expected_amount, next_at, contact_type, notes
-- The response's kind decides what happens: open → the next follow-up is scheduled;
-- successful → closed as successful; not_interested → closed, and an enquiry is
-- marked "not interested".
create or replace function public.add_follow_up(p jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_member public.members;
  v_prev public.follow_ups;
  v_me uuid;
  v_kind text;
  v_new uuid;
  v_type text;
  v_next timestamptz;
begin
  if nullif(p->>'follow_up_id', '') is not null then
    select * into v_prev from public.follow_ups where id = (p->>'follow_up_id')::uuid;
    if v_prev.id is null then raise exception 'Follow-up not found'; end if;
    select * into v_member from public.members where id = v_prev.member_id;
  else
    select * into v_member from public.members where id = (p->>'member_id')::uuid;
  end if;
  if v_member.id is null then raise exception 'Client not found'; end if;

  -- Who may do this: owner and front desk always; a coach for clients they look after
  -- or follow-ups assigned to them.
  if not app.is_desk(v_member.studio_id) then
    if not (app.has_role(v_member.studio_id, array['coach']::public.staff_role[])
            and (app.in_care_team(v_member.id) or coalesce(v_prev.assigned_to in (select app.my_staff_ids()), false))) then
      raise exception 'You are not allowed to add follow-ups for this client';
    end if;
  end if;
  v_me = app.my_staff_id(v_member.studio_id);

  select li.kind into v_kind from public.list_items li
  where li.studio_id = v_member.studio_id and li.list = 'followup_response' and li.label = p->>'response';
  v_kind = coalesce(v_kind, 'open');
  v_type = coalesce(nullif(p->>'type', ''), v_prev.type, 'Enquiry');
  v_next = nullif(p->>'next_at', '')::timestamptz;

  if v_prev.id is not null then
    if v_prev.status <> 'open' then raise exception 'This follow-up is already closed'; end if;
    update public.follow_ups set
      status = case v_kind when 'open' then 'done' else v_kind end,
      response = p->>'response', response_kind = v_kind, response_note = nullif(p->>'notes', ''),
      responded_at = now(), responded_by = v_me
    where id = v_prev.id;
  end if;

  if v_kind = 'open' then
    if v_next is null then raise exception 'Choose the next follow-up date'; end if;
    insert into public.follow_ups (studio_id, member_id, type, due_at, assigned_to, convertibility, expected_date,
      expected_amount, contact_type, notes, previous_id, subscription_id, source, created_by)
    values (v_member.studio_id, v_member.id, v_type, v_next,
      coalesce(nullif(p->>'assigned_to', '')::uuid, v_prev.assigned_to, v_me),
      nullif(p->>'convertibility', ''), nullif(p->>'expected_date', '')::date, nullif(p->>'expected_amount', '')::numeric,
      nullif(p->>'contact_type', ''), nullif(p->>'notes', ''), v_prev.id, v_prev.subscription_id, 'manual', v_me)
    returning id into v_new;
  elsif v_prev.id is null then
    -- A closing response with nothing open: keep it in the history.
    insert into public.follow_ups (studio_id, member_id, type, due_at, assigned_to, status, convertibility, expected_date,
      expected_amount, contact_type, notes, response, response_kind, responded_at, responded_by, source, created_by)
    values (v_member.studio_id, v_member.id, v_type, coalesce(v_next, now()),
      coalesce(nullif(p->>'assigned_to', '')::uuid, v_me), v_kind,
      nullif(p->>'convertibility', ''), nullif(p->>'expected_date', '')::date, nullif(p->>'expected_amount', '')::numeric,
      nullif(p->>'contact_type', ''), nullif(p->>'notes', ''), p->>'response', v_kind, now(), v_me, 'manual', v_me)
    returning id into v_new;
  else
    v_new = v_prev.id;
  end if;

  update public.members set
    convertibility = coalesce(nullif(p->>'convertibility', ''), convertibility),
    tapped = true,
    lead_status = case when v_kind = 'not_interested' and kind = 'enquiry' then 'not_interested'
                       when v_kind <> 'not_interested' and kind = 'enquiry' then 'open'
                       else lead_status end
  where id = v_member.id;
  return v_new;
end $$;

-- Move every open follow-up from one staff member to another (YDL "Transfer follow ups").
create or replace function public.transfer_follow_ups(p_studio uuid, p_from uuid, p_to uuid)
returns int language plpgsql security invoker set search_path = '' as $$
declare n int;
begin
  if not app.is_desk(p_studio) then raise exception 'Only owner and front desk can transfer follow-ups'; end if;
  if not exists (select 1 from public.staff where id = p_to and studio_id = p_studio and active) then
    raise exception 'Choose an active staff member to transfer to';
  end if;
  update public.follow_ups set assigned_to = p_to
  where studio_id = p_studio and assigned_to = p_from and status = 'open';
  get diagnostics n = row_count;
  return n;
end $$;

create view public.follow_up_overview with (security_invoker = true) as
select
  f.*,
  m.full_name as member_name,
  m.country_code as member_country_code,
  m.phone as member_phone,
  m.gender as member_gender,
  m.kind as member_kind,
  m.lead_status as member_lead_status,
  m.added_by as member_added_by,
  coalesce(m.member_code, m.enquiry_code) as client_code,
  a.full_name as assigned_name,
  c.full_name as created_by_name,
  r.full_name as responded_by_name,
  (f.due_at at time zone 'Asia/Kolkata')::date as due_date
from public.follow_ups f
join public.members m on m.id = f.member_id and m.deleted_at is null
left join public.staff a on a.id = f.assigned_to
left join public.staff c on c.id = f.created_by
left join public.staff r on r.id = f.responded_by;

call app.apply_grants();

-- ===== 20261008000005_expenses.sql =====
-- Shaan Fitness app · 5. Expenses and vendors (YDL expense and vendor pages)

create table public.vendors (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  name text not null check (length(trim(name)) > 0),
  contact_name text not null,
  phone1 text,
  phone2 text,
  gst_no text,
  note text,
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.expenses (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  title text not null check (length(trim(title)) > 0),
  vendor_id uuid references public.vendors(id) on delete set null,
  category text not null,
  expense_date date not null default current_date,
  payment_type text not null,
  amount numeric(12,2) not null check (amount >= 0),
  gst_amount numeric(12,2) not null default 0 check (gst_amount >= 0),
  final_amount numeric(12,2) not null check (final_amount >= 0),
  gst_no text,
  note text,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create index expenses_studio_date_idx on public.expenses (studio_id, expense_date);

create or replace function app.fill_created_by()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.created_by is null then new.created_by = app.my_staff_id(new.studio_id); end if;
  return new;
end $$;
create trigger expenses_fill before insert on public.expenses for each row execute function app.fill_created_by();
create trigger expenses_log after insert or update or delete on public.expenses for each row execute function app.log_activity();

alter table public.vendors enable row level security;
alter table public.expenses enable row level security;
create policy vendors_owner on public.vendors for all to authenticated using (app.is_owner(studio_id)) with check (app.is_owner(studio_id));
create policy expenses_owner on public.expenses for all to authenticated using (app.is_owner(studio_id)) with check (app.is_owner(studio_id));

call app.apply_grants();

-- ===== 20261008000006_client_views.sql =====
-- Shaan Fitness app · 6. Client lists, saving clients, and the dashboard
-- Read models for YDL's enquiry list, member list, clients database and dashboard.

-- Deleting a client and turning an enquiry into a member by hand are owner decisions.
-- (The app converts enquiries itself when a plan is sold; that runs as the database owner.)
-- Runs as the caller (not security definer) so current_user tells API requests apart
-- from the database's own functions.
create or replace function app.guard_member_update()
returns trigger language plpgsql set search_path = '' as $$
begin
  if current_user::text = 'authenticated' and not app.is_owner(new.studio_id) then
    if new.deleted_at is distinct from old.deleted_at then raise exception 'Only the owner can delete or restore a client'; end if;
    if new.kind is distinct from old.kind then raise exception 'A client becomes a member when a plan is sold to them'; end if;
    if new.member_code is distinct from old.member_code or new.enquiry_code is distinct from old.enquiry_code then
      raise exception 'Codes are given automatically';
    end if;
  end if;
  return new;
end $$;
create trigger members_guard before update on public.members for each row execute function app.guard_member_update();

-- Every client with what the lists show and filter on.
create view public.member_overview with (security_invoker = true) as
select
  m.*,
  coalesce(m.member_code, m.enquiry_code) as client_code,
  ab.full_name as added_by_name,
  tr.full_name as trainer_name,
  tr.staff_code as trainer_code,
  case when m.date_of_birth is null then null
       else extract(year from age(app.today(m.studio_id), m.date_of_birth))::int end as age,
  to_char(m.date_of_birth, 'MM-DD') as birthday_md,
  to_char(m.joined_on, 'MM-DD') as anniversary_md,
  case when sub.any_active then 'active' when sub.any_pending then 'pending'
       when coalesce(sub.n, 0) > 0 then 'inactive' else 'none' end as live_status,
  cur.id as current_subscription_id,
  cur.plan_id as current_plan_id,
  cur.plan_name as current_plan_name,
  cur.service_ids as current_service_ids,
  cur.start_date as current_start_date,
  cur.end_date as current_end_date,
  coalesce(sub.n, 0) as subscription_count,
  coalesce(sub.had_trial, false) as had_trial,
  coalesce(sub.on_trial, false) as on_trial,
  att.last_check_in,
  coalesce(att.total, 0) as checkins_total,
  coalesce(att.now_in, false) as checked_in_now,
  fu.last_note as last_follow_up_note,
  fu.last_at as last_follow_up_at,
  fu.next_due as next_follow_up_at,
  (m.user_id is not null or m.app_installed_at is not null) as has_app
from public.members m
left join public.staff ab on ab.id = m.added_by
left join public.staff tr on tr.id = m.trainer_id
left join lateral (
  select
    count(*) filter (where z.kind in ('gym', 'pt')) as n,
    bool_or(z.kind in ('gym', 'pt') and z.st in ('active', 'frozen')) as any_active,
    bool_or(z.kind in ('gym', 'pt') and z.st = 'pending') as any_pending,
    bool_or(z.kind = 'trial') as had_trial,
    bool_or(z.kind = 'trial' and z.st in ('active', 'pending', 'frozen')) as on_trial
  from (
    select s.kind, app.subscription_state(s) as st
    from public.subscriptions s
    where s.member_id = m.id and s.deleted_at is null and s.cancelled_at is null
  ) z
) sub on true
left join lateral (
  select s.id, s.plan_id, p.name as plan_name, p.service_ids, s.start_date, s.end_date
  from public.subscriptions s join public.plans p on p.id = s.plan_id
  where s.member_id = m.id and s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and s.kind in ('gym', 'pt')
  order by (app.today(s.studio_id) between s.start_date and s.end_date) desc, s.end_date desc
  limit 1
) cur on true
left join lateral (
  select max(a.check_in) as last_check_in,
         count(*) filter (where a.status = 'present') as total,
         bool_or(a.date = app.today(a.studio_id) and a.status = 'present' and a.check_out is null) as now_in
  from public.attendance a where a.member_id = m.id
) att on true
left join lateral (
  select
    (select coalesce(f.response_note, f.notes) from public.follow_ups f where f.member_id = m.id
      order by coalesce(f.responded_at, f.created_at) desc limit 1) as last_note,
    (select max(coalesce(f.responded_at, f.created_at)) from public.follow_ups f where f.member_id = m.id) as last_at,
    (select min(f.due_at) from public.follow_ups f where f.member_id = m.id and f.status = 'open') as next_due
) fu on true
where m.deleted_at is null;

-- Find an existing client by mobile number (YDL warns about duplicates).
create or replace function public.find_client_by_phone(p_studio uuid, p_phone text, p_except uuid default null)
returns table (id uuid, client_code text, full_name text, kind text)
language sql stable security invoker set search_path = '' as $$
  select m.id, coalesce(m.member_code, m.enquiry_code), m.full_name, m.kind
  from public.members m
  where m.studio_id = p_studio and m.deleted_at is null and app.same_phone(m.phone, p_phone)
    and (p_except is null or m.id <> p_except)
  limit 5;
$$;

-- Save an enquiry or member from the YDL forms in one step:
-- the client, their billing identity, their batches and (optionally) a follow-up.
create or replace function public.save_client(p jsonb)
returns uuid language plpgsql security invoker set search_path = '' as $$
declare v_id uuid; v_studio uuid; v_dupe text;
begin
  v_id = nullif(p->>'id', '')::uuid;
  if v_id is null then
    v_studio = (p->>'studio_id')::uuid;
  else
    select m.studio_id into v_studio from public.members m where m.id = v_id;
    if v_studio is null then raise exception 'Client not found'; end if;
  end if;
  if not app.is_desk(v_studio) then raise exception 'Only owner and front desk can save clients'; end if;

  if nullif(p->>'phone', '') is not null and not coalesce((p->>'allow_duplicate_phone')::boolean, false) then
    select string_agg(d.client_code || ' ' || d.full_name, ', ') into v_dupe
    from public.find_client_by_phone(v_studio, p->>'phone', v_id) d;
    if v_dupe is not null then
      raise exception 'DUPLICATE_PHONE: This mobile number already belongs to %', v_dupe using errcode = 'P0001';
    end if;
  end if;

  if v_id is null then
    insert into public.members (studio_id, kind, first_name, last_name, email, country_code, phone, phone_withheld,
      alt_country_code, alt_phone, guardian_phone, date_of_birth, gender, enquiry_date, added_by, ref_no, trainer_id,
      source_promotion, source_enquiry, primary_tag, secondary_tag, employment_status, occupation,
      referred_by_staff_id, referred_by_member_id, third_party_referral, interested_service_ids,
      street1, street2, city, state, country, pincode,
      emergency_first_name, emergency_last_name, emergency_email, emergency_phone, emergency_relationship,
      notes, level, photo_url, tapped, joined_on)
    select v_studio, coalesce(x.kind, 'enquiry'), trim(x.first_name), nullif(trim(x.last_name), ''), nullif(trim(x.email), ''),
      coalesce(nullif(x.country_code, ''), '+91'), nullif(trim(x.phone), ''), coalesce(x.phone_withheld, false),
      nullif(x.alt_country_code, ''), nullif(trim(x.alt_phone), ''), nullif(trim(x.guardian_phone), ''), x.date_of_birth, x.gender,
      coalesce(x.enquiry_date, app.today(v_studio)), x.added_by, nullif(x.ref_no, ''), x.trainer_id,
      nullif(x.source_promotion, ''), nullif(x.source_enquiry, ''), nullif(x.primary_tag, ''), nullif(x.secondary_tag, ''),
      nullif(x.employment_status, ''), nullif(x.occupation, ''),
      x.referred_by_staff_id, x.referred_by_member_id, nullif(x.third_party_referral, ''), coalesce(x.interested_service_ids, '{}'),
      nullif(x.street1, ''), nullif(x.street2, ''), nullif(x.city, ''), nullif(x.state, ''), nullif(x.country, ''), nullif(x.pincode, ''),
      nullif(x.emergency_first_name, ''), nullif(x.emergency_last_name, ''), nullif(x.emergency_email, ''), nullif(x.emergency_phone, ''), nullif(x.emergency_relationship, ''),
      nullif(x.notes, ''), nullif(x.level, ''), nullif(x.photo_url, ''), coalesce(x.tapped, false), x.joined_on
    from jsonb_to_record(p) as x(kind text, first_name text, last_name text, email text, country_code text, phone text, phone_withheld boolean,
      alt_country_code text, alt_phone text, guardian_phone text, date_of_birth date, gender text, enquiry_date date, added_by uuid, ref_no text,
      trainer_id uuid, source_promotion text, source_enquiry text, primary_tag text, secondary_tag text, employment_status text, occupation text,
      referred_by_staff_id uuid, referred_by_member_id uuid, third_party_referral text, interested_service_ids uuid[],
      street1 text, street2 text, city text, state text, country text, pincode text,
      emergency_first_name text, emergency_last_name text, emergency_email text, emergency_phone text, emergency_relationship text,
      notes text, level text, photo_url text, tapped boolean, joined_on date)
    returning id into v_id;
  else
    update public.members m set (first_name, last_name, email, country_code, phone, phone_withheld,
      alt_country_code, alt_phone, guardian_phone, date_of_birth, gender, enquiry_date, added_by, ref_no, trainer_id,
      source_promotion, source_enquiry, primary_tag, secondary_tag, employment_status, occupation,
      referred_by_staff_id, referred_by_member_id, third_party_referral, interested_service_ids,
      street1, street2, city, state, country, pincode,
      emergency_first_name, emergency_last_name, emergency_email, emergency_phone, emergency_relationship, notes, level) =
    (select trim(x.first_name), nullif(trim(x.last_name), ''), nullif(trim(x.email), ''),
      coalesce(nullif(x.country_code, ''), '+91'), nullif(trim(x.phone), ''), coalesce(x.phone_withheld, false),
      nullif(x.alt_country_code, ''), nullif(trim(x.alt_phone), ''), nullif(trim(x.guardian_phone), ''), x.date_of_birth, x.gender,
      coalesce(x.enquiry_date, m.enquiry_date), coalesce(x.added_by, m.added_by), nullif(x.ref_no, ''), x.trainer_id,
      nullif(x.source_promotion, ''), nullif(x.source_enquiry, ''), nullif(x.primary_tag, ''), nullif(x.secondary_tag, ''),
      nullif(x.employment_status, ''), nullif(x.occupation, ''),
      x.referred_by_staff_id, x.referred_by_member_id, nullif(x.third_party_referral, ''), coalesce(x.interested_service_ids, '{}'),
      nullif(x.street1, ''), nullif(x.street2, ''), nullif(x.city, ''), nullif(x.state, ''), nullif(x.country, ''), nullif(x.pincode, ''),
      nullif(x.emergency_first_name, ''), nullif(x.emergency_last_name, ''), nullif(x.emergency_email, ''), nullif(x.emergency_phone, ''), nullif(x.emergency_relationship, ''),
      nullif(x.notes, ''), nullif(x.level, '')
     from jsonb_to_record(p) as x(first_name text, last_name text, email text, country_code text, phone text, phone_withheld boolean,
      alt_country_code text, alt_phone text, guardian_phone text, date_of_birth date, gender text, enquiry_date date, added_by uuid, ref_no text,
      trainer_id uuid, source_promotion text, source_enquiry text, primary_tag text, secondary_tag text, employment_status text, occupation text,
      referred_by_staff_id uuid, referred_by_member_id uuid, third_party_referral text, interested_service_ids uuid[],
      street1 text, street2 text, city text, state text, country text, pincode text,
      emergency_first_name text, emergency_last_name text, emergency_email text, emergency_phone text, emergency_relationship text,
      notes text, level text))
    where m.id = v_id;
    if not found then raise exception 'You are not allowed to change this client'; end if;
  end if;

  if jsonb_typeof(p->'billing') = 'object' then
    insert into public.member_billing (member_id, studio_id, company_name, gst_number, pan, aadhaar_last4)
    values (v_id, v_studio, nullif(trim(p->'billing'->>'company_name'), ''), nullif(upper(trim(p->'billing'->>'gst_number')), ''),
            nullif(upper(trim(p->'billing'->>'pan')), ''), nullif(right(regexp_replace(coalesce(p->'billing'->>'aadhaar', ''), '\D', '', 'g'), 4), ''))
    on conflict (member_id) do update set
      company_name = excluded.company_name, gst_number = excluded.gst_number, pan = excluded.pan,
      aadhaar_last4 = coalesce(excluded.aadhaar_last4, public.member_billing.aadhaar_last4);
  end if;

  if jsonb_typeof(p->'batch_ids') = 'array' then
    delete from public.batch_members bm
    where bm.member_id = v_id and not (bm.batch_id::text in (select jsonb_array_elements_text(p->'batch_ids')));
    insert into public.batch_members (batch_id, member_id, studio_id)
    select b::uuid, v_id, v_studio from jsonb_array_elements_text(p->'batch_ids') b
    on conflict do nothing;
  end if;

  if jsonb_typeof(p->'follow_up') = 'object' then
    perform public.add_follow_up((p->'follow_up') || jsonb_build_object('member_id', v_id));
  end if;
  return v_id;
end $$;

-- Dashboard numbers (YDL cards). Money comes back as 0 for logins that can't see money.
create or replace function public.dashboard_summary(p_studio uuid)
returns jsonb language sql stable security invoker set search_path = '' as $$
  with d as (select app.today(p_studio) as today,
                    coalesce((select (s.settings->>'about_to_expire_days')::int from public.studios s where s.id = p_studio), 7) as soon),
  pay as (
    select x.receipt_date, x.amount from public.payments x
    where x.studio_id = p_studio and x.kind = 'payment' and x.status = 'paid'
  ),
  subs as (
    select s.*, app.subscription_state(s) as st from public.subscriptions s
    where s.studio_id = p_studio and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
  ),
  bal as (
    select o.balance_amount, o.state from public.subscription_overview o
    where o.studio_id = p_studio and o.state not in ('deleted', 'cancelled', 'transferred', 'upgraded', 'downgraded')
  ),
  latest as (   -- each member's latest gym / PT subscription
    select distinct on (s.member_id, s.kind) s.member_id, s.kind, s.st, s.end_date
    from subs s where s.kind in ('gym', 'pt')
    order by s.member_id, s.kind, s.end_date desc
  )
  select jsonb_build_object(
    'today', (select today from d),
    'today_collection', (select coalesce(sum(amount), 0) from pay, d where receipt_date = d.today),
    'month_collection', (select coalesce(sum(amount), 0) from pay, d where receipt_date >= date_trunc('month', d.today)::date and receipt_date <= d.today),
    'year_collection', (select coalesce(sum(amount), 0) from pay, d where receipt_date >= date_trunc('year', d.today)::date and receipt_date <= d.today),
    'balance_amount', (select coalesce(sum(balance_amount), 0) from bal),
    'balance_clients', (select count(*) from bal where balance_amount > 0),
    'active_gym', (select count(*) from subs where kind = 'gym' and st in ('active', 'frozen')),
    'expired_gym', (select count(*) from latest where kind = 'gym' and st in ('expired', 'used')),
    'active_pt', (select count(*) from subs where kind = 'pt' and st in ('active', 'frozen')),
    'expired_pt', (select count(*) from latest where kind = 'pt' and st in ('expired', 'used')),
    'open_enquiries', (select count(*) from public.members m where m.studio_id = p_studio and m.kind = 'enquiry'
                         and m.lead_status = 'open' and m.active and m.deleted_at is null),
    'active_members', (select count(distinct member_id) from subs where kind in ('gym', 'pt') and st in ('active', 'frozen')),
    'present_checkins', (select count(*) from public.attendance a, d where a.studio_id = p_studio and a.date = d.today
                           and a.status = 'present' and a.check_out is null),
    'checkins_today', (select count(*) from public.attendance a, d where a.studio_id = p_studio and a.date = d.today and a.status = 'present'),
    'app_installs', (select count(*) from public.members m where m.studio_id = p_studio and m.deleted_at is null
                       and (m.user_id is not null or m.app_installed_at is not null)),
    'expired_recent', (select count(distinct l.member_id) from latest l, d where l.st = 'expired' and l.end_date >= d.today - 30
                         and not exists (select 1 from subs s2 where s2.member_id = l.member_id and s2.kind in ('gym', 'pt') and s2.st in ('active', 'pending', 'frozen'))),
    'about_to_expire', (select count(distinct s.member_id) from subs s, d where s.kind in ('gym', 'pt') and s.st in ('active', 'frozen')
                          and s.end_date between d.today and d.today + d.soon)
  );
$$;

-- Batch-wise attendance for a date range (YDL "Today's Batches").
create or replace function public.batch_attendance_summary(p_studio uuid, p_from date, p_to date)
returns table (batch_id uuid, batch_code text, name text, trainer_names text, start_time time, end_time time,
               check_ins bigint, active_members bigint, expired_members bigint, not_assigned bigint)
language sql stable security invoker set search_path = '' as $$
  select b.id, b.batch_code, b.name,
    (select string_agg(st.full_name, ', ' order by st.full_name) from public.staff st where st.id = any (b.trainer_ids)),
    b.start_time, b.end_time,
    (select count(*) from public.attendance a where a.batch_id = b.id and a.date between p_from and p_to and a.status = 'present'),
    (select count(*) from public.batch_members bm join public.member_overview mo on mo.id = bm.member_id
      where bm.batch_id = b.id and mo.live_status in ('active', 'pending')),
    (select count(*) from public.batch_members bm join public.member_overview mo on mo.id = bm.member_id
      where bm.batch_id = b.id and mo.live_status = 'inactive'),
    (select count(*) from public.batch_members bm join public.member_overview mo on mo.id = bm.member_id
      where bm.batch_id = b.id and mo.live_status = 'none')
  from public.batches b
  where b.studio_id = p_studio and b.active
    and (b.start_date is null or b.start_date <= p_to) and (b.end_date is null or b.end_date >= p_from)
    and exists (select 1 from generate_series(p_from, p_to, interval '1 day') g where extract(isodow from g)::smallint = any (b.days))
  order by b.start_time;
$$;

-- Enquiries added per staff member and day (table on YDL's enquiry list).
create or replace function public.enquiry_staff_summary(p_studio uuid, p_from date, p_to date)
returns table (enquiry_date date, staff_id uuid, staff_name text, total bigint)
language sql stable security invoker set search_path = '' as $$
  select m.enquiry_date, m.added_by, coalesce(s.full_name, 'Not assigned'), count(*)
  from public.members m left join public.staff s on s.id = m.added_by
  where m.studio_id = p_studio and m.deleted_at is null and m.enquiry_code is not null
    and m.enquiry_date between p_from and p_to
  group by m.enquiry_date, m.added_by, s.full_name
  order by m.enquiry_date desc, count(*) desc;
$$;

call app.apply_grants();

-- ===== 20261008000007_member_billing.sql =====
-- Shaan Fitness app · 7. Member profile, billing and payments
-- YDL member profile (membership actions, medical history, documents, notifications),
-- Add / Renew Subscription, Assign / Renew Personal Training, Book a free Trial,
-- Freeze, Extension, Transfer, Upgrade, Downgrade, Edit Subscription, Payments Details
-- (receipts, write-offs, cancel, delete, edit bill amount) and Quick Billing.

-- ---------------------------------------------------------------------------
-- Plans: the rest of YDL's plan form
-- ---------------------------------------------------------------------------
alter table public.plans
  add column description text,
  add column faqs text,
  add column guidelines text,
  add column dos_donts text,
  add column shopping_list text,
  add column snack_list text,
  add column activities text,
  add column other_text text;

-- ---------------------------------------------------------------------------
-- Subscriptions: sign-up fee and several secondary trainers
-- (the money columns are rebuilt so the sign-up fee is part of the bill)
-- ---------------------------------------------------------------------------
drop view if exists public.subscription_overview;
drop view if exists public.payment_overview;

alter table public.subscriptions
  add column sign_up_fee numeric(12,2) not null default 0 check (sign_up_fee >= 0),
  add column second_trainer_ids uuid[] not null default '{}';
update public.subscriptions set second_trainer_ids = array[second_trainer_id] where second_trainer_id is not null;
alter table public.subscriptions
  drop column second_trainer_id,
  drop column total_amount,
  drop column gst_amount,
  drop column net_amount;
alter table public.subscriptions
  add column net_amount numeric(12,2) generated always as (greatest(selling_price + sign_up_fee - coupon_discount, 0)) stored,
  add column gst_amount numeric(12,2) generated always as (round(greatest(selling_price + sign_up_fee - coupon_discount, 0) * gst_rate / 100, 2)) stored,
  add column total_amount numeric(12,2) generated always as (
    greatest(selling_price + sign_up_fee - coupon_discount, 0) + round(greatest(selling_price + sign_up_fee - coupon_discount, 0) * gst_rate / 100, 2)
  ) stored;

-- Fees for freezes, extensions and transfers point at their receipt.
alter table public.freezes add column payment_id uuid references public.payments(id) on delete set null;
alter table public.extensions add column payment_id uuid references public.payments(id) on delete set null;
alter table public.subscription_changes add column payment_id uuid references public.payments(id) on delete set null;

-- ---------------------------------------------------------------------------
-- Medical history (YDL PAR-Q), readable by the desk that fills it in.
-- The doctor's decision stays in member_health (owner, doctor and care team only).
-- ---------------------------------------------------------------------------
create table public.member_medical (
  member_id uuid primary key references public.members(id) on delete cascade,
  studio_id uuid not null references public.studios(id) on delete cascade,
  answers jsonb not null default '{}'::jsonb,   -- heart_problem, diabetes, ... : true / false
  note text,
  updated_by uuid references public.staff(id) on delete set null,
  updated_at timestamptz not null default now()
);
insert into public.member_medical (member_id, studio_id, answers, note)
select h.member_id, h.studio_id, coalesce(h.par_q, '{}'::jsonb), h.medical_note
from public.member_health h where h.par_q is not null or h.medical_note is not null
on conflict do nothing;

-- ---------------------------------------------------------------------------
-- Client documents (YDL "Client Document" tab) and profile photos
-- Files live in the private "member-files" storage bucket.
-- ---------------------------------------------------------------------------
create table public.member_documents (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  doc_type text not null,
  file_name text not null,
  path text not null,
  uploaded_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create index member_documents_member_idx on public.member_documents (member_id, created_at desc);

-- ---------------------------------------------------------------------------
-- App notifications sent to clients (YDL "Send Notification")
-- ---------------------------------------------------------------------------
create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  title text not null check (length(trim(title)) > 0),
  body text not null,
  sent_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  read_at timestamptz
);
create index notifications_member_idx on public.notifications (member_id, created_at desc);
create index notifications_studio_idx on public.notifications (studio_id, created_at desc);

-- ---------------------------------------------------------------------------
-- Biometric devices and the commands sent to them (YDL device operations).
-- A small bridge at the studio (or the device's own cloud push) picks commands up.
-- ---------------------------------------------------------------------------
create table public.biometric_devices (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  serial text not null,
  name text not null,
  device_type text not null default 'essl' check (device_type in ('essl', 'etime', 'zkteco', 'smartoffice', 'vital', 'timmy', 'other')),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (studio_id, serial)
);

create table public.device_commands (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  device_id uuid references public.biometric_devices(id) on delete set null,
  member_id uuid references public.members(id) on delete cascade,
  staff_id uuid references public.staff(id) on delete cascade,
  command text not null check (command in ('add', 're_add', 'block', 'unblock', 'delete', 'sync', 'update_expiry')),
  method text check (method in ('finger', 'face', 'rfid')),
  biometric_code text,
  rfid text,
  expiry_date date,
  status text not null default 'queued' check (status in ('queued', 'sent', 'done', 'failed')),
  result text,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  check (member_id is not null or staff_id is not null)
);
create index device_commands_status_idx on public.device_commands (studio_id, status, created_at);

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------
-- The signed-in staff member may change prices (owner, or staff allowed to give discounts).
create or replace function app.can_discount(p_studio uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.is_owner(p_studio) or exists (
    select 1 from public.staff s
    where s.id = app.my_staff_id(p_studio) and coalesce((s.permissions->>'allow_discounting')::boolean, false)
  );
$$;

-- What a coupon takes off an amount, or why it can't be used.
create or replace function public.check_coupon(p_studio uuid, p_code text, p_plan uuid, p_member uuid, p_amount numeric)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.coupons; v_used int; v_mine int; v_plan public.plans; v_new boolean; v_off numeric;
begin
  if not app.is_desk(p_studio) then raise exception 'Not allowed'; end if;
  select * into c from public.coupons where studio_id = p_studio and upper(code) = upper(trim(p_code)) and active;
  if c.id is null then return jsonb_build_object('ok', false, 'message', 'No active coupon with this code'); end if;
  if c.start_date is not null and app.today(p_studio) < c.start_date then
    return jsonb_build_object('ok', false, 'message', 'This coupon starts on ' || to_char(c.start_date, 'DD-MM-YYYY'));
  end if;
  if c.expiry_date is not null and app.today(p_studio) > c.expiry_date then
    return jsonb_build_object('ok', false, 'message', 'This coupon expired on ' || to_char(c.expiry_date, 'DD-MM-YYYY'));
  end if;
  select * into v_plan from public.plans where id = p_plan;
  if c.plan_id is not null and c.plan_id <> p_plan then
    return jsonb_build_object('ok', false, 'message', 'This coupon is for a different plan');
  end if;
  if c.service_id is not null and not (c.service_id = any (coalesce(v_plan.service_ids, '{}'))) then
    return jsonb_build_object('ok', false, 'message', 'This coupon is for a different service');
  end if;
  if c.member_id is not null and c.member_id <> p_member then
    return jsonb_build_object('ok', false, 'message', 'This coupon is for another client');
  end if;
  v_new = not exists (select 1 from public.subscriptions s where s.member_id = p_member and s.kind in ('gym', 'pt') and s.deleted_at is null);
  if c.who_can_use = 'new' and not v_new then return jsonb_build_object('ok', false, 'message', 'This coupon is for new members only'); end if;
  if c.who_can_use = 'existing' and v_new then return jsonb_build_object('ok', false, 'message', 'This coupon is for existing members only'); end if;
  select count(*), count(*) filter (where s.member_id = p_member) into v_used, v_mine
  from public.subscriptions s where s.coupon_id = c.id and s.deleted_at is null and s.cancelled_at is null;
  if c.max_redemptions is not null and v_used >= c.max_redemptions then return jsonb_build_object('ok', false, 'message', 'This coupon has been fully used'); end if;
  if c.max_per_user is not null and v_mine >= c.max_per_user then return jsonb_build_object('ok', false, 'message', 'This client has already used this coupon'); end if;
  if c.min_order is not null and p_amount < c.min_order then
    return jsonb_build_object('ok', false, 'message', 'This coupon needs a bill of at least ' || c.min_order);
  end if;
  if c.max_order is not null and p_amount > c.max_order then
    return jsonb_build_object('ok', false, 'message', 'This coupon works on bills up to ' || c.max_order);
  end if;
  v_off = case when c.type like 'percentage%' then round(p_amount * c.discount / 100, 2) else c.discount end;
  if c.max_discount is not null then v_off = least(v_off, c.max_discount); end if;
  v_off = least(v_off, p_amount);
  return jsonb_build_object('ok', true, 'coupon_id', c.id, 'code', c.code, 'discount', v_off, 'message', 'Coupon applied: ' || v_off || ' off');
end $$;

-- A client in this studio, by id.
create or replace function app.studio_member(p_member uuid)
returns public.members language plpgsql stable security definer set search_path = '' as $$
declare m public.members;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null then raise exception 'Client not found'; end if;
  if not app.is_desk(m.studio_id) then raise exception 'Only owner and front desk can do this'; end if;
  return m;
end $$;

-- A live subscription of this studio, locked for the change being made.
create or replace function app.live_subscription(p_id uuid)
returns public.subscriptions language plpgsql security definer set search_path = '' as $$
declare s public.subscriptions;
begin
  select * into s from public.subscriptions where id = p_id for update;
  if s.id is null then raise exception 'Subscription not found'; end if;
  if not app.is_desk(s.studio_id) then raise exception 'Only owner and front desk can do this'; end if;
  if s.deleted_at is not null then raise exception 'This subscription was deleted'; end if;
  if s.cancelled_at is not null then raise exception 'This subscription was cancelled'; end if;
  if s.status <> 'live' then raise exception 'This subscription was already %', s.status; end if;
  return s;
end $$;

-- What has been received on a subscription (payments less refunds; write-offs separately).
create or replace function app.subscription_paid(p_id uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce(sum(case when x.kind = 'payment' then x.amount when x.kind = 'refund' then -x.amount else 0 end), 0)
  from public.payments x where x.subscription_id = p_id and x.purpose = 'subscription' and x.status = 'paid';
$$;

-- A fee receipt (freeze, extension, transfer), paid now.
create or replace function app.fee_receipt(p_member public.members, p_sub uuid, p_purpose text, p_amount numeric, p_mode text, p_note text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if coalesce(p_amount, 0) <= 0 then return null; end if;
  insert into public.payments (studio_id, member_id, subscription_id, kind, purpose, amount, mode, note, receipt_date)
  values (p_member.studio_id, p_member.id, p_sub, 'payment', p_purpose, p_amount, coalesce(nullif(p_mode, ''), 'CASH'), nullif(p_note, ''), app.today(p_member.studio_id))
  returning id into v_id;
  return v_id;
end $$;

-- A "Balance due" follow-up like YDL's, when a bill isn't fully paid.
create or replace function app.balance_follow_up(p_sub uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare s record; v_due date; v_at timestamptz;
begin
  select o.id, o.studio_id, o.member_id, o.balance_amount, o.balance_due_date, o.client_rep_id, o.bill_rep_id
  into s from public.subscription_overview o where o.id = p_sub;
  if s.id is null or s.balance_amount <= 0 then
    update public.follow_ups set status = 'done', response = 'Balance paid', response_kind = 'successful', responded_at = now()
    where subscription_id = p_sub and type = 'Balance due' and status = 'open' and source = 'system';
    return;
  end if;
  v_due = coalesce(s.balance_due_date, app.today(s.studio_id));
  v_at = (v_due::timestamp + time '10:00') at time zone (select st.timezone from public.studios st where st.id = s.studio_id);
  update public.follow_ups set status = 'done', response = 'Rescheduled', response_kind = 'open', responded_at = now()
  where subscription_id = p_sub and type = 'Balance due' and status = 'open' and source = 'system'
    and (due_at <> v_at or expected_amount is distinct from s.balance_amount);
  insert into public.follow_ups (studio_id, member_id, type, due_at, assigned_to, status, expected_date, expected_amount,
                                 contact_type, notes, subscription_id, source)
  select s.studio_id, s.member_id, 'Balance due', v_at, coalesce(s.client_rep_id, s.bill_rep_id), 'open', v_due, s.balance_amount,
         'Phone', 'Balance payment of Rs. ' || to_char(s.balance_amount, 'FM999999990.00') || ' due on ' || to_char(v_due, 'DD-MM-YYYY'),
         p_sub, 'system'
  where not exists (select 1 from public.follow_ups f where f.subscription_id = p_sub and f.type = 'Balance due'
                    and f.status = 'open' and f.source = 'system');
exception when unique_violation then null;
end $$;

-- ---------------------------------------------------------------------------
-- Selling: Add / Renew Subscription, Assign / Renew Personal Training,
-- Book a free Trial, Quick Billing. One call can sell several plans.
--   p: member_id, invoice_date?, bill_rep_id?, client_rep_id?, group_member_ids[], divide_sessions,
--      batch_ids[], note?,
--      items: [{ plan_id, start_date, end_date, base_price?, selling_price, sign_up_fee?, coupon_code?,
--                trainer_id?, second_trainer_ids[]?, pt_points?, sessions_total?, kind? ('trial') }]
-- ---------------------------------------------------------------------------
create or replace function public.sell_subscriptions(p jsonb)
returns uuid[] language plpgsql security invoker set search_path = '' as $$
declare
  m public.members; it jsonb; pl public.plans; v_ids uuid[] = '{}'; v_id uuid; v_coupon jsonb;
  v_price numeric; v_signup numeric; v_start date; v_end date; v_disc numeric; v_coupon_id uuid; v_kind text;
begin
  m = app.studio_member((p->>'member_id')::uuid);
  if jsonb_typeof(p->'items') <> 'array' or jsonb_array_length(p->'items') = 0 then raise exception 'Choose a membership plan'; end if;
  for it in select * from jsonb_array_elements(p->'items') loop
    select * into pl from public.plans where id = (it->>'plan_id')::uuid and studio_id = m.studio_id;
    if pl.id is null then raise exception 'Choose a membership plan'; end if;
    if not pl.active then raise exception '% is deactivated', pl.name; end if;
    v_kind = case when coalesce(it->>'kind', '') = 'trial' or pl.is_free_trial then 'trial' else pl.kind end;
    v_start = coalesce(nullif(it->>'start_date', '')::date, app.today(m.studio_id));
    v_end = coalesce(nullif(it->>'end_date', '')::date, app.plan_end_date(v_start, pl.tenure_value, pl.tenure_unit));
    if v_end < v_start then raise exception 'The end date is before the start date'; end if;
    v_price = coalesce(nullif(it->>'selling_price', '')::numeric, pl.total_price);
    v_signup = coalesce(nullif(it->>'sign_up_fee', '')::numeric, 0);
    if v_price < 0 or v_signup < 0 then raise exception 'Prices can''t be negative'; end if;
    if (v_price <> pl.total_price or v_signup <> 0) and v_kind <> 'trial' and not app.can_discount(m.studio_id) then
      raise exception 'You are not allowed to change the price of %', pl.name;
    end if;
    if v_kind = 'pt' and nullif(it->>'trainer_id', '') is null then raise exception 'Assign a trainer for %', pl.name; end if;
    v_disc = 0; v_coupon_id = null;
    if nullif(trim(it->>'coupon_code'), '') is not null then
      v_coupon = public.check_coupon(m.studio_id, it->>'coupon_code', pl.id, m.id, v_price + v_signup);
      if not (v_coupon->>'ok')::boolean then raise exception '%', v_coupon->>'message'; end if;
      v_disc = (v_coupon->>'discount')::numeric; v_coupon_id = (v_coupon->>'coupon_id')::uuid;
    end if;
    insert into public.subscriptions (studio_id, member_id, plan_id, kind, invoice_date, start_date, base_end_date,
      sessions_total, pt_points, trainer_id, second_trainer_ids, group_member_ids, divide_sessions_in_group,
      base_price, selling_price, sign_up_fee, coupon_id, coupon_code, coupon_discount,
      bill_rep_id, client_rep_id, note, batch_id, balance_due_date)
    values (m.studio_id, m.id, pl.id, v_kind,
      coalesce(nullif(p->>'invoice_date', '')::date, app.today(m.studio_id)), v_start, v_end,
      coalesce(nullif(it->>'sessions_total', '')::int, case when pl.unlimited_sessions then null else pl.session_count end),
      nullif(it->>'pt_points', '')::int, nullif(it->>'trainer_id', '')::uuid,
      coalesce((select array_agg(x::uuid) from jsonb_array_elements_text(coalesce(it->'second_trainer_ids', '[]')) x), '{}'),
      coalesce((select array_agg(x::uuid) from jsonb_array_elements_text(coalesce(p->'group_member_ids', '[]')) x), '{}'),
      coalesce((p->>'divide_sessions')::boolean, false),
      coalesce(nullif(it->>'base_price', '')::numeric, pl.price), v_price, v_signup, v_coupon_id,
      case when v_coupon_id is null then null else upper(trim(it->>'coupon_code')) end, v_disc,
      nullif(p->>'bill_rep_id', '')::uuid, nullif(p->>'client_rep_id', '')::uuid, nullif(p->>'note', ''),
      (select x::uuid from jsonb_array_elements_text(coalesce(p->'batch_ids', '[]')) x limit 1),
      coalesce(nullif(p->>'balance_due_date', '')::date, v_start))
    returning id into v_id;
    v_ids = v_ids || v_id;
  end loop;

  if jsonb_typeof(p->'batch_ids') = 'array' then
    insert into public.batch_members (batch_id, member_id, studio_id)
    select b::uuid, m.id, m.studio_id from jsonb_array_elements_text(p->'batch_ids') b
    on conflict do nothing;
  end if;
  -- A PT plan's trainer becomes the client's assigned trainer if they don't have one.
  update public.members set trainer_id = (select s.trainer_id from public.subscriptions s where s.id = any (v_ids) and s.trainer_id is not null limit 1)
  where id = m.id and trainer_id is null;
  -- First receipt straight away (Quick Billing "Received Amount").
  if coalesce(nullif(p->>'paid_amount', '')::numeric, 0) > 0 then
    perform public.record_payment(jsonb_build_object(
      'subscription_id', v_ids[1], 'amount', p->>'paid_amount', 'mode', p->>'mode', 'receipt_date', p->>'receipt_date',
      'reference', p->>'reference', 'receipt_no', p->>'receipt_no', 'next_due_date', p->>'balance_due_date'));
  else
    foreach v_id in array v_ids loop perform app.balance_follow_up(v_id); end loop;
  end if;
  return v_ids;
end $$;

-- ---------------------------------------------------------------------------
-- Payments Details: take a receipt or write off a balance, and update the bill's details.
--   p: subscription_id, amount, mode, status ('paid' | 'write_off'), receipt_date, reference,
--      receipt_no (manual numbering), next_due_date, bill_rep_id, invoice_date, igst, note, customer_address
-- ---------------------------------------------------------------------------
create or replace function public.record_payment(p jsonb)
returns uuid language plpgsql security invoker set search_path = '' as $$
declare s public.subscriptions; v_id uuid; v_amount numeric; v_balance numeric; v_status text;
begin
  select * into s from public.subscriptions where id = (p->>'subscription_id')::uuid;
  if s.id is null then raise exception 'Subscription not found'; end if;
  if not app.is_desk(s.studio_id) then raise exception 'Only owner and front desk can take payments'; end if;
  if s.deleted_at is not null or s.cancelled_at is not null then raise exception 'This subscription is closed'; end if;

  update public.subscriptions set
    bill_rep_id = coalesce(nullif(p->>'bill_rep_id', '')::uuid, bill_rep_id),
    igst = coalesce((p->>'igst')::boolean, igst),
    note = case when p ? 'note' then nullif(p->>'note', '') else note end,
    customer_address = case when p ? 'customer_address' then nullif(p->>'customer_address', '') else customer_address end,
    invoice_date = case when nullif(p->>'invoice_date', '') is not null and (p->>'invoice_date')::date <> invoice_date
                        then (p->>'invoice_date')::date else invoice_date end,
    balance_due_date = case when nullif(p->>'next_due_date', '') is not null then (p->>'next_due_date')::date else balance_due_date end
  where id = s.id;

  v_amount = coalesce(nullif(p->>'amount', '')::numeric, 0);
  v_status = coalesce(nullif(p->>'status', ''), 'paid');
  if v_amount > 0 then
    if v_status not in ('paid', 'write_off') then raise exception 'Choose Paid or Write Off'; end if;
    if v_status = 'write_off' and not app.is_owner(s.studio_id) then raise exception 'Only the owner can write off a balance'; end if;
    insert into public.payments (studio_id, member_id, subscription_id, kind, purpose, receipt_no, receipt_date, amount, mode, reference, note, bill_rep_id)
    values (s.studio_id, s.member_id, s.id, case when v_status = 'write_off' then 'write_off' else 'payment' end, 'subscription',
            nullif(trim(p->>'receipt_no'), ''), coalesce(nullif(p->>'receipt_date', '')::date, app.today(s.studio_id)), v_amount,
            case when v_status = 'write_off' then 'Write Off' else coalesce(nullif(p->>'mode', ''), 'CASH') end,
            nullif(p->>'reference', ''), nullif(p->>'payment_note', ''), nullif(p->>'bill_rep_id', '')::uuid)
    returning id into v_id;
  end if;

  select o.balance_amount into v_balance from public.subscription_overview o where o.id = s.id;
  if v_balance > 0 and nullif(p->>'next_due_date', '') is null and v_amount > 0 then
    raise exception 'Choose the next balance due date for the remaining %', v_balance;
  end if;
  perform app.balance_follow_up(s.id);
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Freeze and Extension (with optional fee receipts)
-- ---------------------------------------------------------------------------
create or replace function public.freeze_subscription(p jsonb)
returns uuid language plpgsql security invoker set search_path = '' as $$
declare s public.subscriptions; m public.members; pl public.plans; v_id uuid; v_days int; v_start date; v_used int; v_pay uuid;
begin
  s = app.live_subscription((p->>'subscription_id')::uuid);
  select * into m from public.members where id = s.member_id;
  select * into pl from public.plans where id = s.plan_id;
  v_days = (p->>'days')::int;
  v_start = coalesce(nullif(p->>'start_date', '')::date, app.today(s.studio_id));
  if v_days is null or v_days <= 0 then raise exception 'Enter the number of days to freeze'; end if;
  if v_start < s.start_date or v_start > s.end_date then raise exception 'The freeze must start within the subscription (% to %)', to_char(s.start_date, 'DD-MM-YYYY'), to_char(s.end_date, 'DD-MM-YYYY'); end if;
  select coalesce(sum(days), 0) into v_used from public.freezes where subscription_id = s.id and status = 'approved';
  if pl.freeze_days > 0 and v_used + v_days > pl.freeze_days and not app.is_owner(s.studio_id) then
    raise exception 'This plan allows % freeze days; % already used', pl.freeze_days, v_used;
  end if;
  if exists (select 1 from public.freezes f where f.subscription_id = s.id and f.status = 'approved'
             and daterange(f.start_date, f.end_date, '[]') && daterange(v_start, v_start + v_days - 1, '[]')) then
    raise exception 'This overlaps an earlier freeze';
  end if;
  v_pay = app.fee_receipt(m, s.id, 'freeze_fee', nullif(p->>'fee', '')::numeric, p->>'mode', 'Freeze fee');
  insert into public.freezes (studio_id, subscription_id, member_id, start_date, days, fee, note, status, payment_id)
  values (s.studio_id, s.id, s.member_id, v_start, v_days, coalesce(nullif(p->>'fee', '')::numeric, 0), nullif(p->>'note', ''), 'approved', v_pay)
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.extend_subscription(p jsonb)
returns uuid language plpgsql security invoker set search_path = '' as $$
declare s public.subscriptions; m public.members; v_id uuid; v_days int; v_pay uuid;
begin
  s = app.live_subscription((p->>'subscription_id')::uuid);
  select * into m from public.members where id = s.member_id;
  v_days = (p->>'days')::int;
  if v_days is null or v_days <= 0 then raise exception 'Enter the number of extension days'; end if;
  v_pay = app.fee_receipt(m, s.id, 'extension_fee', nullif(p->>'fee', '')::numeric, p->>'mode', 'Extension fee');
  insert into public.extensions (studio_id, subscription_id, member_id, days, fee, note, status, payment_id)
  values (s.studio_id, s.id, s.member_id, v_days, coalesce(nullif(p->>'fee', '')::numeric, 0), nullif(p->>'note', ''), 'approved', v_pay)
  returning id into v_id;
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Transfer: the rest of a subscription moves to another client.
--   p: subscription_id, to_member_id, start_date, fee, mode
-- ---------------------------------------------------------------------------
create or replace function public.transfer_subscription(p jsonb)
returns uuid language plpgsql security invoker set search_path = '' as $$
declare s public.subscriptions; m public.members; t public.members; v_left int; v_start date; v_new uuid; v_pay uuid; v_sessions int;
begin
  s = app.live_subscription((p->>'subscription_id')::uuid);
  select * into m from public.members where id = s.member_id;
  t = app.studio_member((p->>'to_member_id')::uuid);
  if t.studio_id <> s.studio_id then raise exception 'Choose a client of this studio'; end if;
  if t.id = s.member_id then raise exception 'Choose a different client to transfer to'; end if;
  v_start = coalesce(nullif(p->>'start_date', '')::date, app.today(s.studio_id));
  v_left = s.end_date - greatest(app.today(s.studio_id), s.start_date);
  if v_left < 0 then raise exception 'This subscription has already ended'; end if;
  v_sessions = case when s.sessions_total is null then null else greatest(s.sessions_total - s.sessions_used, 0) end;
  insert into public.subscriptions (studio_id, member_id, plan_id, kind, start_date, base_end_date, sessions_total, pt_points,
    trainer_id, second_trainer_ids, base_price, selling_price, gst_rate, previous_subscription_id, note, balance_due_date)
  values (s.studio_id, t.id, s.plan_id, s.kind, v_start, v_start + v_left, v_sessions, s.pt_points,
    s.trainer_id, s.second_trainer_ids, s.base_price, 0, 0, s.id,
    'Transferred from ' || coalesce(m.member_code, m.enquiry_code, '') || ' ' || m.full_name, v_start)
  returning id into v_new;
  update public.subscriptions set status = 'transferred' where id = s.id;
  v_pay = app.fee_receipt(m, s.id, 'transfer_fee', nullif(p->>'fee', '')::numeric, p->>'mode', 'Transfer fee');
  insert into public.subscription_changes (studio_id, kind, from_subscription_id, to_subscription_id, from_member_id, to_member_id,
    old_amount, new_amount, fee, payment_id, note)
  values (s.studio_id, 'transfer', s.id, v_new, s.member_id, t.id, s.total_amount, 0,
    coalesce(nullif(p->>'fee', '')::numeric, 0), v_pay, nullif(p->>'note', ''));
  perform app.balance_follow_up(s.id);
  return v_new;
end $$;

-- ---------------------------------------------------------------------------
-- Upgrade and Downgrade: a new subscription replaces the old one; the bill is the difference.
--   p: subscription_id, plan_id, start_date?, end_date, selling_price (final payable), coupon_code?, note?
-- ---------------------------------------------------------------------------
create or replace function app.change_plan(p jsonb, p_kind text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare s public.subscriptions; pl public.plans; v_paid numeric; v_price numeric; v_new uuid; v_start date; v_end date;
        v_coupon jsonb; v_disc numeric = 0; v_coupon_id uuid; v_refund numeric = 0;
begin
  s = app.live_subscription((p->>'subscription_id')::uuid);
  select * into pl from public.plans where id = (p->>'plan_id')::uuid and studio_id = s.studio_id and active;
  if pl.id is null then raise exception 'Choose the membership to %', p_kind; end if;
  if pl.id = s.plan_id then raise exception 'Choose a different membership'; end if;
  v_paid = app.subscription_paid(s.id);
  v_start = case when p_kind = 'upgrade' then s.start_date else coalesce(nullif(p->>'start_date', '')::date, s.start_date) end;
  v_end = coalesce(nullif(p->>'end_date', '')::date, app.plan_end_date(v_start, pl.tenure_value, pl.tenure_unit));
  if v_end < v_start then raise exception 'The end date is before the start date'; end if;
  v_price = coalesce(nullif(p->>'selling_price', '')::numeric, greatest(pl.total_price - v_paid, 0));
  if v_price < 0 then raise exception 'The price can''t be negative'; end if;
  if v_price <> greatest(pl.total_price - v_paid, 0) and not app.can_discount(s.studio_id) then
    raise exception 'You are not allowed to change the price';
  end if;
  if pl.kind = 'pt' and coalesce(nullif(p->>'trainer_id', '')::uuid, s.trainer_id) is null then
    raise exception 'Assign a trainer for %', pl.name;
  end if;
  if p_kind = 'downgrade' then v_refund = greatest(v_paid - pl.total_price, 0); end if;
  if nullif(trim(p->>'coupon_code'), '') is not null then
    v_coupon = public.check_coupon(s.studio_id, p->>'coupon_code', pl.id, s.member_id, v_price);
    if not (v_coupon->>'ok')::boolean then raise exception '%', v_coupon->>'message'; end if;
    v_disc = (v_coupon->>'discount')::numeric; v_coupon_id = (v_coupon->>'coupon_id')::uuid;
  end if;
  insert into public.subscriptions (studio_id, member_id, plan_id, kind, start_date, base_end_date, trainer_id, second_trainer_ids,
    group_member_ids, base_price, selling_price, coupon_id, coupon_code, coupon_discount, previous_subscription_id, note, balance_due_date)
  values (s.studio_id, s.member_id, pl.id, pl.kind, v_start, v_end, coalesce(nullif(p->>'trainer_id', '')::uuid, s.trainer_id), s.second_trainer_ids,
    case when coalesce((p->>'group')::boolean, false) then s.group_member_ids else '{}' end,
    pl.total_price, v_price, v_coupon_id, case when v_coupon_id is null then null else upper(trim(p->>'coupon_code')) end, v_disc,
    s.id, nullif(p->>'note', ''), app.today(s.studio_id))
  returning id into v_new;
  update public.subscriptions set status = case when p_kind = 'upgrade' then 'upgraded' else 'downgraded' end where id = s.id;
  insert into public.subscription_changes (studio_id, kind, from_subscription_id, to_subscription_id, from_member_id, to_member_id,
    old_amount, new_amount, refund_amount, note)
  values (s.studio_id, p_kind, s.id, v_new, s.member_id, s.member_id, v_paid, pl.total_price, v_refund, nullif(p->>'note', ''));
  update public.follow_ups set status = 'done', response = 'Plan changed', response_kind = 'successful', responded_at = now()
  where subscription_id = s.id and type = 'Balance due' and status = 'open' and source = 'system';
  perform app.balance_follow_up(v_new);
  return v_new;
end $$;

create or replace function public.upgrade_subscription(p jsonb)
returns uuid language sql security invoker set search_path = '' as $$ select app.change_plan(p, 'upgrade') $$;
create or replace function public.downgrade_subscription(p jsonb)
returns uuid language sql security invoker set search_path = '' as $$ select app.change_plan(p, 'downgrade') $$;

-- ---------------------------------------------------------------------------
-- Edit Subscription: dates, trainers, sessions, invoice date and number.
-- ---------------------------------------------------------------------------
create or replace function public.edit_subscription(p jsonb)
returns void language plpgsql security invoker set search_path = '' as $$
declare s public.subscriptions; v_start date; v_end date;
begin
  select * into s from public.subscriptions where id = (p->>'subscription_id')::uuid;
  if s.id is null then raise exception 'Subscription not found'; end if;
  if not app.is_desk(s.studio_id) then raise exception 'Only owner and front desk can edit subscriptions'; end if;
  v_start = coalesce(nullif(p->>'start_date', '')::date, s.start_date);
  v_end = coalesce(nullif(p->>'end_date', '')::date, s.end_date);
  if v_end < v_start then raise exception 'The end date is before the start date'; end if;
  if v_end - s.extension_days - s.frozen_days < v_start then raise exception 'The end date is too early for the extensions and freezes on this subscription'; end if;
  update public.subscriptions set
    start_date = v_start,
    base_end_date = v_end - extension_days - frozen_days,
    trainer_id = case when p ? 'trainer_id' then nullif(p->>'trainer_id', '')::uuid else trainer_id end,
    second_trainer_ids = case when p ? 'second_trainer_ids'
      then coalesce((select array_agg(x::uuid) from jsonb_array_elements_text(p->'second_trainer_ids') x), '{}') else second_trainer_ids end,
    sessions_total = case when p ? 'sessions_total' then nullif(p->>'sessions_total', '')::int else sessions_total end,
    invoice_date = coalesce(nullif(p->>'invoice_date', '')::date, invoice_date),
    invoice_no = case when p ? 'invoice_no' then nullif(trim(p->>'invoice_no'), '') else invoice_no end
  where id = s.id;
end $$;

-- ---------------------------------------------------------------------------
-- Cancel, Delete and Edit Bill Amount (owner, as in YDL's warnings)
-- ---------------------------------------------------------------------------
create or replace function public.cancel_subscription(p_id uuid, p_reason text, p_cancel_receipts boolean default true)
returns void language plpgsql security invoker set search_path = '' as $$
declare s public.subscriptions;
begin
  select * into s from public.subscriptions where id = p_id;
  if s.id is null then raise exception 'Subscription not found'; end if;
  if not app.is_owner(s.studio_id) then raise exception 'Only the owner can cancel a subscription'; end if;
  if nullif(trim(p_reason), '') is null then raise exception 'Enter the reason for cancellation'; end if;
  if s.cancelled_at is not null or s.deleted_at is not null then raise exception 'This subscription is already closed'; end if;
  update public.subscriptions set cancelled_at = now(), cancelled_by = app.my_staff_id(s.studio_id), cancel_reason = trim(p_reason) where id = s.id;
  if p_cancel_receipts then
    update public.payments set status = 'cancelled', cancelled_at = now(), cancelled_by = app.my_staff_id(s.studio_id),
      cancel_reason = 'Subscription cancelled: ' || trim(p_reason)
    where subscription_id = s.id and status = 'paid';
  end if;
  update public.follow_ups set status = 'done', response = 'Subscription cancelled', response_kind = 'successful', responded_at = now()
  where subscription_id = s.id and status = 'open' and source = 'system';
end $$;

create or replace function public.delete_subscription(p_id uuid, p_reason text)
returns void language plpgsql security invoker set search_path = '' as $$
declare s public.subscriptions;
begin
  select * into s from public.subscriptions where id = p_id;
  if s.id is null then raise exception 'Subscription not found'; end if;
  if not app.is_owner(s.studio_id) then raise exception 'Only the owner can delete a subscription'; end if;
  if nullif(trim(p_reason), '') is null then raise exception 'Enter the reason for deletion'; end if;
  if s.deleted_at is not null then raise exception 'This subscription is already deleted'; end if;
  update public.subscriptions set deleted_at = now(), deleted_by = app.my_staff_id(s.studio_id), delete_reason = trim(p_reason) where id = s.id;
  update public.payments set status = 'cancelled', cancelled_at = now(), cancelled_by = app.my_staff_id(s.studio_id),
    cancel_reason = 'Subscription deleted: ' || trim(p_reason)
  where subscription_id = s.id and status = 'paid';
  update public.follow_ups set status = 'done', response = 'Subscription deleted', response_kind = 'successful', responded_at = now()
  where subscription_id = s.id and status = 'open' and source = 'system';
end $$;

create or replace function public.edit_bill_amount(p_id uuid, p_price numeric)
returns void language plpgsql security definer set search_path = '' as $$
declare s public.subscriptions;
begin
  select * into s from public.subscriptions where id = p_id;
  if s.id is null then raise exception 'Subscription not found'; end if;
  if not app.is_desk(s.studio_id) or not app.can_discount(s.studio_id) then raise exception 'You are not allowed to change prices'; end if;
  if p_price is null or p_price < 0 then raise exception 'Enter the new price'; end if;
  if s.cancelled_at is not null or s.deleted_at is not null then raise exception 'This subscription is closed'; end if;
  update public.payments set status = 'cancelled', cancelled_at = now(), cancelled_by = app.my_staff_id(s.studio_id),
    cancel_reason = 'Bill amount edited'
  where subscription_id = s.id and status = 'paid' and purpose = 'subscription';
  update public.subscriptions set selling_price = p_price, coupon_discount = least(coupon_discount, p_price + sign_up_fee) where id = s.id;
  perform app.balance_follow_up(s.id);
end $$;

-- Mark a subscription used up (or not), as YDL's "mark used".
create or replace function public.mark_subscription_used(p_id uuid, p_used boolean)
returns void language plpgsql security invoker set search_path = '' as $$
declare s public.subscriptions;
begin
  select * into s from public.subscriptions where id = p_id;
  if s.id is null or not app.is_desk(s.studio_id) then raise exception 'Not allowed'; end if;
  update public.subscriptions set mark_used = p_used where id = s.id;
end $$;

-- ---------------------------------------------------------------------------
-- Medical history (PAR-Q) and notifications
-- ---------------------------------------------------------------------------
create or replace function public.save_medical(p_member uuid, p_answers jsonb, p_note text)
returns void language plpgsql security definer set search_path = '' as $$
declare m public.members;
begin
  select * into m from public.members where id = p_member;
  if m.id is null then raise exception 'Client not found'; end if;
  if not (app.is_desk(m.studio_id) or app.in_care_team(m.id) or app.is_self(m.id)) then raise exception 'Not allowed'; end if;
  insert into public.member_medical (member_id, studio_id, answers, note, updated_by, updated_at)
  values (m.id, m.studio_id, coalesce(p_answers, '{}'::jsonb), nullif(trim(p_note), ''), app.my_staff_id(m.studio_id), now())
  on conflict (member_id) do update set answers = excluded.answers, note = excluded.note, updated_by = excluded.updated_by, updated_at = now();
end $$;

create or replace function public.send_notification(p_member_ids uuid[], p_title text, p_body text)
returns int language plpgsql security invoker set search_path = '' as $$
declare v_n int;
begin
  if nullif(trim(p_title), '') is null or nullif(trim(p_body), '') is null then raise exception 'Enter the title and the message'; end if;
  insert into public.notifications (studio_id, member_id, title, body, sent_by)
  select m.studio_id, m.id, trim(p_title), trim(p_body), app.my_staff_id(m.studio_id)
  from public.members m where m.id = any (p_member_ids) and m.deleted_at is null and app.is_desk(m.studio_id);
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- ---------------------------------------------------------------------------
-- Check in / check out from the profile
-- ---------------------------------------------------------------------------
create or replace function public.check_in_client(p_member uuid, p_out boolean default false)
returns uuid language plpgsql security invoker set search_path = '' as $$
declare m public.members; v_id uuid;
begin
  m = app.studio_member(p_member);
  if p_out then
    update public.attendance set check_out = now()
    where id = (select a.id from public.attendance a where a.member_id = m.id and a.date = app.today(m.studio_id)
                and a.check_out is null and a.status = 'present' order by a.check_in desc limit 1)
    returning id into v_id;
    if v_id is null then raise exception 'This client isn''t checked in'; end if;
  else
    if exists (select 1 from public.attendance a where a.member_id = m.id and a.date = app.today(m.studio_id) and a.check_out is null and a.status = 'present') then
      raise exception 'This client is already checked in';
    end if;
    insert into public.attendance (studio_id, member_id, date, check_in, source, status)
    values (m.studio_id, m.id, app.today(m.studio_id), now(), 'manual', 'present') returning id into v_id;
  end if;
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Views
-- ---------------------------------------------------------------------------
create view public.subscription_overview with (security_invoker = true) as
select
  s.*,
  app.subscription_state(s) as state,
  p.name as plan_name,
  p.plan_code,
  p.service_ids as plan_service_ids,
  p.tier as plan_tier,
  p.tenure_value as plan_tenure_value,
  p.tenure_unit as plan_tenure_unit,
  p.freeze_days as plan_freeze_days,
  m.full_name as member_name,
  m.country_code as member_country_code,
  m.phone as member_phone,
  m.email as member_email,
  m.gender as member_gender,
  m.kind as member_kind,
  m.date_of_birth as member_date_of_birth,
  coalesce(m.member_code, m.enquiry_code) as client_code,
  tr.full_name as trainer_name,
  br.full_name as bill_rep_name,
  cr.full_name as client_rep_name,
  cb.full_name as created_by_name,
  coalesce(pay.paid, 0) as paid_amount,
  coalesce(pay.written_off, 0) as written_off_amount,
  greatest(s.total_amount - coalesce(pay.paid, 0) - coalesce(pay.written_off, 0), 0) as balance_amount,
  case when s.total_amount - coalesce(pay.paid, 0) - coalesce(pay.written_off, 0) <= 0.009 then 'paid' else 'pending' end as payment_status,
  (s.end_date - app.today(s.studio_id)) as days_left,
  case when s.sessions_total is null then null else greatest(s.sessions_total - s.sessions_used, 0) end as sessions_left
from public.subscriptions s
join public.plans p on p.id = s.plan_id
join public.members m on m.id = s.member_id
left join public.staff tr on tr.id = s.trainer_id
left join public.staff br on br.id = s.bill_rep_id
left join public.staff cr on cr.id = s.client_rep_id
left join public.staff cb on cb.id = s.created_by
left join lateral (
  select
    sum(case when x.kind = 'payment' then x.amount when x.kind = 'refund' then -x.amount else 0 end) as paid,
    sum(case when x.kind = 'write_off' then x.amount else 0 end) as written_off
  from public.payments x
  where x.subscription_id = s.id and x.purpose = 'subscription' and x.status = 'paid'
) pay on true;

create view public.payment_overview with (security_invoker = true) as
select
  x.*,
  m.full_name as member_name,
  m.country_code as member_country_code,
  m.phone as member_phone,
  m.email as member_email,
  m.gender as member_gender,
  coalesce(m.member_code, m.enquiry_code) as client_code,
  s.invoice_no,
  s.invoice_date,
  s.start_date,
  s.end_date,
  s.kind as subscription_kind,
  s.total_amount as bill_amount,
  s.gst_rate,
  s.igst,
  s.plan_id,
  pl.name as plan_name,
  pl.service_ids as plan_service_ids,
  ab.full_name as added_by_name,
  br.full_name as bill_rep_name,
  cb.full_name as cancelled_by_name
from public.payments x
join public.members m on m.id = x.member_id
left join public.subscriptions s on s.id = x.subscription_id
left join public.plans pl on pl.id = s.plan_id
left join public.staff ab on ab.id = x.added_by
left join public.staff br on br.id = x.bill_rep_id
left join public.staff cb on cb.id = x.cancelled_by;

-- Client Referrals (YDL list): who referred whom.
create view public.referral_overview with (security_invoker = true) as
select
  m.id,
  m.studio_id,
  coalesce(m.member_code, m.enquiry_code) as client_code,
  m.enquiry_date as referral_date,
  coalesce(rm.full_name, rs.full_name, m.third_party_referral) as referral_from,
  case when rm.id is not null then 'Member' when rs.id is not null then initcap(replace(rs.role::text, '_', ' '))
       else 'Third party' end as referral_from_type,
  coalesce(rm.member_code, rm.enquiry_code, rs.staff_code) as referral_from_code,
  m.full_name as referred_to,
  m.country_code,
  m.phone,
  concat_ws(', ', m.street1, m.street2, m.city) as address,
  (m.user_id is not null or m.app_installed_at is not null) as has_app,
  m.referred_by_member_id,
  m.referred_by_staff_id,
  m.kind,
  m.created_at
from public.members m
left join public.members rm on rm.id = m.referred_by_member_id
left join public.staff rs on rs.id = m.referred_by_staff_id
where m.deleted_at is null
  and (m.referred_by_member_id is not null or m.referred_by_staff_id is not null or m.third_party_referral is not null);

-- ---------------------------------------------------------------------------
-- Row-level security
-- ---------------------------------------------------------------------------
alter table public.member_medical enable row level security;
alter table public.member_documents enable row level security;
alter table public.notifications enable row level security;
alter table public.biometric_devices enable row level security;
alter table public.device_commands enable row level security;

create policy medical_read on public.member_medical for select to authenticated
  using (app.is_desk(studio_id) or app.in_care_team(member_id) or app.is_self(member_id));

create policy documents_read on public.member_documents for select to authenticated
  using (app.is_desk(studio_id) or app.in_care_team(member_id) or app.is_self(member_id));
create policy documents_desk on public.member_documents for insert to authenticated with check (app.is_desk(studio_id));
create policy documents_owner_delete on public.member_documents for delete to authenticated using (app.is_owner(studio_id));

create policy notifications_read on public.notifications for select to authenticated
  using (app.is_desk(studio_id) or app.is_self(member_id));
create policy notifications_desk on public.notifications for insert to authenticated with check (app.is_desk(studio_id));
create policy notifications_mark_read on public.notifications for update to authenticated
  using (app.is_self(member_id)) with check (app.is_self(member_id));

create policy devices_read on public.biometric_devices for select to authenticated using (app.is_desk(studio_id));
create policy devices_owner on public.biometric_devices for all to authenticated using (app.is_owner(studio_id)) with check (app.is_owner(studio_id));

create policy commands_read on public.device_commands for select to authenticated using (app.is_desk(studio_id));
create policy commands_desk on public.device_commands for insert to authenticated with check (app.is_desk(studio_id) and status = 'queued');

create trigger member_documents_log after insert or delete on public.member_documents for each row execute function app.log_activity();
create trigger member_medical_log after insert or update on public.member_medical for each row execute function app.log_activity();

create or replace function app.fill_by_staff()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_table_name = 'member_documents' and new.uploaded_by is null then new.uploaded_by = app.my_staff_id(new.studio_id); end if;
  if tg_table_name = 'device_commands' and new.created_by is null then new.created_by = app.my_staff_id(new.studio_id); end if;
  return new;
end $$;
create trigger member_documents_fill before insert on public.member_documents for each row execute function app.fill_by_staff();
create trigger device_commands_fill before insert on public.device_commands for each row execute function app.fill_by_staff();

-- Storage for photos and documents (only where Supabase storage exists).
do $$
begin
  if to_regclass('storage.buckets') is null then return; end if;
  insert into storage.buckets (id, name, public) values ('member-files', 'member-files', false) on conflict (id) do nothing;
  -- Paths are <studio_id>/<member_id>/<file>.
  execute $p$ drop policy if exists member_files_read on storage.objects $p$;
  execute $p$ create policy member_files_read on storage.objects for select to authenticated
    using (bucket_id = 'member-files' and (app.is_desk((split_part(name, '/', 1))::uuid)
           or app.in_care_team((split_part(name, '/', 2))::uuid) or app.is_self((split_part(name, '/', 2))::uuid))) $p$;
  execute $p$ drop policy if exists member_files_write on storage.objects $p$;
  execute $p$ create policy member_files_write on storage.objects for insert to authenticated
    with check (bucket_id = 'member-files' and app.is_desk((split_part(name, '/', 1))::uuid)) $p$;
  execute $p$ drop policy if exists member_files_delete on storage.objects $p$;
  execute $p$ create policy member_files_delete on storage.objects for delete to authenticated
    using (bucket_id = 'member-files' and app.is_desk((split_part(name, '/', 1))::uuid)) $p$;
end $$;

call app.apply_grants();
revoke insert, update, delete on public.member_medical from authenticated;

-- ===== 20261008000008_registers.sql =====
-- Shaan Fitness app · 8. Account registers
-- Read models for YDL's 24 account registers, PT session recording (deduct / no-show),
-- the deleted-session log, and course orders.

-- ---------------------------------------------------------------------------
-- PT sessions: who trained the client and what was done (YDL session register)
-- ---------------------------------------------------------------------------
alter table public.attendance
  add column trainer_id uuid references public.staff(id) on delete set null,
  add column activity text;

-- No-show that still uses up a session = 'late_cancel'; no-show that doesn't = 'absent'.
create or replace function app.recount_sessions()
returns trigger language plpgsql security definer set search_path = '' as $$
declare ids uuid[];
begin
  ids = array_remove(array[
    case when tg_op in ('INSERT', 'UPDATE') then new.subscription_id end,
    case when tg_op in ('UPDATE', 'DELETE') then old.subscription_id end
  ], null);
  update public.subscriptions s set sessions_used = (
    select count(*) from public.attendance a where a.subscription_id = s.id and a.status in ('present', 'late_cancel')
  ) where s.id = any (ids);
  return null;
end $$;

-- Every deleted check-in or session is kept for the Deleted Session Register.
create table public.attendance_deletions (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  attendance_id uuid not null,
  member_id uuid references public.members(id) on delete cascade,
  subscription_id uuid references public.subscriptions(id) on delete set null,
  batch_id uuid references public.batches(id) on delete set null,
  trainer_id uuid references public.staff(id) on delete set null,
  check_in timestamptz not null,
  status text not null,
  source text not null,
  activity text,
  reason text,
  deleted_by uuid references public.staff(id) on delete set null,
  deleted_at timestamptz not null default now()
);
create index attendance_deletions_studio_idx on public.attendance_deletions (studio_id, deleted_at desc);

create or replace function app.keep_deleted_attendance()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  -- Skip when the client or studio itself is being removed (cascade).
  if not exists (select 1 from public.members where id = old.member_id) then return old; end if;
  insert into public.attendance_deletions (studio_id, attendance_id, member_id, subscription_id, batch_id, trainer_id, check_in,
    status, source, activity, reason, deleted_by)
  values (old.studio_id, old.id, old.member_id, old.subscription_id, old.batch_id, old.trainer_id, old.check_in,
    old.status, old.source, old.activity, nullif(current_setting('app.delete_reason', true), ''), app.my_staff_id(old.studio_id));
  return old;
end $$;
create trigger attendance_keep_deleted before delete on public.attendance for each row execute function app.keep_deleted_attendance();

-- Record a PT session against a subscription (YDL "Deduct session").
--   p: subscription_id, at (timestamp), show ('show' | 'no_show_deduct' | 'no_show'), trainer_id, activity
create or replace function public.record_session(p jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare s public.subscriptions; v_id uuid; v_at timestamptz; v_status text;
begin
  select * into s from public.subscriptions where id = (p->>'subscription_id')::uuid;
  if s.id is null then raise exception 'Subscription not found'; end if;
  if not (app.is_desk(s.studio_id) or s.trainer_id = app.my_staff_id(s.studio_id) or app.my_staff_id(s.studio_id) = any (s.second_trainer_ids)) then
    raise exception 'Only the front desk or the client''s trainer can record sessions';
  end if;
  if s.deleted_at is not null or s.cancelled_at is not null or s.status <> 'live' then raise exception 'This subscription is closed'; end if;
  v_at = coalesce(nullif(p->>'at', '')::timestamptz, now());
  if (v_at at time zone 'Asia/Kolkata')::date not between s.start_date and s.end_date then
    raise exception 'The session date is outside the subscription (% to %)', to_char(s.start_date, 'DD-MM-YYYY'), to_char(s.end_date, 'DD-MM-YYYY');
  end if;
  v_status = case coalesce(p->>'show', 'show') when 'show' then 'present' when 'no_show_deduct' then 'late_cancel' else 'absent' end;
  if v_status <> 'absent' and s.sessions_total is not null and s.sessions_used >= s.sessions_total then
    raise exception 'All % sessions are used', s.sessions_total;
  end if;
  insert into public.attendance (studio_id, member_id, subscription_id, date, check_in, source, status, trainer_id, activity)
  values (s.studio_id, s.member_id, s.id, (v_at at time zone 'Asia/Kolkata')::date, v_at, 'pt', v_status,
          coalesce(nullif(p->>'trainer_id', '')::uuid, s.trainer_id), nullif(trim(p->>'activity'), ''))
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.delete_session(p_id uuid, p_reason text)
returns void language plpgsql security invoker set search_path = '' as $$
declare a public.attendance;
begin
  select * into a from public.attendance where id = p_id;
  if a.id is null then raise exception 'Session not found'; end if;
  if not app.is_owner(a.studio_id) then raise exception 'Only the owner can delete sessions'; end if;
  perform set_config('app.delete_reason', coalesce(p_reason, ''), true);
  delete from public.attendance where id = p_id;
end $$;

-- Coaches record sessions for their own PT clients.
drop policy attendance_mark on public.attendance;
create policy attendance_mark on public.attendance for insert to authenticated
  with check (app.is_desk(studio_id) or app.coaches_batch(batch_id) or trainer_id = app.my_staff_id(studio_id));

-- ---------------------------------------------------------------------------
-- Course orders (courses sold in the member app)
-- ---------------------------------------------------------------------------
create table public.courses (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  name text not null,
  course_type text not null default 'paid' check (course_type in ('free', 'paid')),
  validity_days int,
  price numeric(12,2) not null default 0,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create table public.course_orders (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  course_id uuid not null references public.courses(id) on delete restrict,
  member_id uuid not null references public.members(id) on delete cascade,
  amount numeric(12,2) not null default 0,
  payment_status text not null default 'paid' check (payment_status in ('paid', 'failed', 'pending')),
  valid_until date,
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Views
-- ---------------------------------------------------------------------------
-- Subscriptions: coupon details, renewal, voided receipts, who closed it.
create or replace view public.subscription_overview with (security_invoker = true) as
select
  s.*,
  app.subscription_state(s) as state,
  p.name as plan_name,
  p.plan_code,
  p.service_ids as plan_service_ids,
  p.tier as plan_tier,
  p.tenure_value as plan_tenure_value,
  p.tenure_unit as plan_tenure_unit,
  p.freeze_days as plan_freeze_days,
  m.full_name as member_name,
  m.country_code as member_country_code,
  m.phone as member_phone,
  m.email as member_email,
  m.gender as member_gender,
  m.kind as member_kind,
  m.date_of_birth as member_date_of_birth,
  coalesce(m.member_code, m.enquiry_code) as client_code,
  tr.full_name as trainer_name,
  br.full_name as bill_rep_name,
  cr.full_name as client_rep_name,
  cb.full_name as created_by_name,
  coalesce(pay.paid, 0) as paid_amount,
  coalesce(pay.written_off, 0) as written_off_amount,
  greatest(s.total_amount - coalesce(pay.paid, 0) - coalesce(pay.written_off, 0), 0) as balance_amount,
  case when s.total_amount - coalesce(pay.paid, 0) - coalesce(pay.written_off, 0) <= 0.009 then 'paid' else 'pending' end as payment_status,
  (s.end_date - app.today(s.studio_id)) as days_left,
  case when s.sessions_total is null then null else greatest(s.sessions_total - s.sessions_used, 0) end as sessions_left,
  -- added in migration 8
  c.name as coupon_name,
  c.type as coupon_type,
  c.active as coupon_active,
  exists (select 1 from public.subscriptions r where r.member_id = s.member_id and r.kind = s.kind and r.id <> s.id
          and r.start_date > s.start_date and r.deleted_at is null and r.cancelled_at is null) as renewed,
  coalesce(pay.voided, 0) as voided_amount,
  (m.deleted_at is not null) as member_deleted,
  db.full_name as deleted_by_name,
  cnb.full_name as cancelled_by_name,
  pay.last_receipt_date
from public.subscriptions s
join public.plans p on p.id = s.plan_id
join public.members m on m.id = s.member_id
left join public.staff tr on tr.id = s.trainer_id
left join public.staff br on br.id = s.bill_rep_id
left join public.staff cr on cr.id = s.client_rep_id
left join public.staff cb on cb.id = s.created_by
left join public.staff db on db.id = s.deleted_by
left join public.staff cnb on cnb.id = s.cancelled_by
left join public.coupons c on c.id = s.coupon_id
left join lateral (
  select
    sum(case when x.status = 'paid' and x.kind = 'payment' then x.amount when x.status = 'paid' and x.kind = 'refund' then -x.amount else 0 end) as paid,
    sum(case when x.status = 'paid' and x.kind = 'write_off' then x.amount else 0 end) as written_off,
    sum(case when x.status = 'cancelled' and x.kind = 'payment' then x.amount else 0 end) as voided,
    max(x.receipt_date) filter (where x.status = 'paid' and x.kind = 'payment') as last_receipt_date
  from public.payments x
  where x.subscription_id = s.id and x.purpose = 'subscription'
) pay on true;

-- Receipts with their bill's state, balance, client rep and batch (receipt, cash, tax and write-off registers).
create or replace view public.payment_overview with (security_invoker = true) as
select
  x.*,
  m.full_name as member_name,
  m.country_code as member_country_code,
  m.phone as member_phone,
  m.email as member_email,
  m.gender as member_gender,
  coalesce(m.member_code, m.enquiry_code) as client_code,
  s.invoice_no,
  s.invoice_date,
  s.start_date,
  s.end_date,
  s.kind as subscription_kind,
  s.total_amount as bill_amount,
  s.gst_rate,
  s.igst,
  s.plan_id,
  pl.name as plan_name,
  pl.service_ids as plan_service_ids,
  ab.full_name as added_by_name,
  br.full_name as bill_rep_name,
  cb.full_name as cancelled_by_name,
  -- added in migration 8
  case when s.id is null then null else app.subscription_state(s) end as subscription_state,
  s.client_rep_id,
  cr.full_name as client_rep_name,
  s.batch_id,
  s.net_amount as bill_net_amount,
  case when s.id is null then 0 else greatest(s.total_amount - coalesce(sp.paid, 0), 0) end as bill_balance,
  case when coalesce(s.gst_rate, 0) > 0 and x.kind = 'payment' then round(x.amount * s.gst_rate / (100 + s.gst_rate), 2) else 0 end as tax_amount
from public.payments x
join public.members m on m.id = x.member_id
left join public.subscriptions s on s.id = x.subscription_id
left join public.plans pl on pl.id = s.plan_id
left join public.staff ab on ab.id = x.added_by
left join public.staff br on br.id = x.bill_rep_id
left join public.staff cb on cb.id = x.cancelled_by
left join public.staff cr on cr.id = s.client_rep_id
left join lateral (
  select sum(case when y.kind in ('payment', 'write_off') then y.amount when y.kind = 'refund' then -y.amount else 0 end) as paid
  from public.payments y where y.subscription_id = s.id and y.purpose = 'subscription' and y.status = 'paid'
) sp on true;

-- Transfers, upgrades and downgrades.
create view public.change_overview with (security_invoker = true) as
select
  c.*,
  fp.name as from_plan_name,
  tp.name as to_plan_name,
  fm.full_name as from_member_name,
  coalesce(fm.member_code, fm.enquiry_code) as from_client_code,
  fm.gender as from_member_gender,
  tm.full_name as to_member_name,
  coalesce(tm.member_code, tm.enquiry_code) as to_client_code,
  st.full_name as created_by_name,
  fs.client_rep_id,
  cr.full_name as client_rep_name,
  fp.service_ids as from_service_ids,
  tp.service_ids as to_service_ids,
  ts.plan_id as to_plan_id
from public.subscription_changes c
join public.subscriptions fs on fs.id = c.from_subscription_id
join public.plans fp on fp.id = fs.plan_id
left join public.subscriptions ts on ts.id = c.to_subscription_id
left join public.plans tp on tp.id = ts.plan_id
join public.members fm on fm.id = c.from_member_id
left join public.members tm on tm.id = c.to_member_id
left join public.staff st on st.id = c.created_by
left join public.staff cr on cr.id = fs.client_rep_id;

create view public.freeze_overview with (security_invoker = true) as
select f.*, m.full_name as member_name, coalesce(m.member_code, m.enquiry_code) as client_code, m.gender as member_gender,
  p.name as plan_name, st.full_name as created_by_name, s.client_rep_id, cr.full_name as client_rep_name
from public.freezes f
join public.subscriptions s on s.id = f.subscription_id
join public.plans p on p.id = s.plan_id
join public.members m on m.id = f.member_id
left join public.staff st on st.id = f.created_by
left join public.staff cr on cr.id = s.client_rep_id;

create view public.extension_overview with (security_invoker = true) as
select e.*, m.full_name as member_name, coalesce(m.member_code, m.enquiry_code) as client_code, m.gender as member_gender,
  p.name as plan_name, st.full_name as created_by_name, s.client_rep_id, cr.full_name as client_rep_name
from public.extensions e
join public.subscriptions s on s.id = e.subscription_id
join public.plans p on p.id = s.plan_id
join public.members m on m.id = e.member_id
left join public.staff st on st.id = e.created_by
left join public.staff cr on cr.id = s.client_rep_id;

-- PT sessions recorded (and every check-in, for the Recorded Session Register).
create view public.session_overview with (security_invoker = true) as
select a.*, m.full_name as member_name, coalesce(m.member_code, m.enquiry_code) as client_code, m.gender as member_gender,
  m.country_code as member_country_code, m.phone as member_phone,
  p.name as plan_name, s.kind as subscription_kind, tr.full_name as trainer_name, mb.full_name as marked_by_name
from public.attendance a
join public.members m on m.id = a.member_id
left join public.subscriptions s on s.id = a.subscription_id
left join public.plans p on p.id = s.plan_id
left join public.staff tr on tr.id = a.trainer_id
left join public.staff mb on mb.id = a.marked_by;

create view public.deleted_session_overview with (security_invoker = true) as
select d.*, m.full_name as member_name, coalesce(m.member_code, m.enquiry_code) as client_code, p.name as plan_name,
  p.service_ids as plan_service_ids, tr.full_name as trainer_name, b.name as batch_name, st.full_name as deleted_by_name
from public.attendance_deletions d
left join public.members m on m.id = d.member_id
left join public.subscriptions s on s.id = d.subscription_id
left join public.plans p on p.id = s.plan_id
left join public.staff tr on tr.id = d.trainer_id
left join public.batches b on b.id = d.batch_id
left join public.staff st on st.id = d.deleted_by;

-- Receipt Register Log: each change to a receipt, with the receipt as it is now.
create view public.receipt_log_overview with (security_invoker = true) as
select rc.id as change_id, rc.changed_at, rc.old_values, rc.new_values, ch.full_name as changed_by_name, po.*
from public.receipt_changes rc
join public.payment_overview po on po.id = rc.payment_id
left join public.staff ch on ch.id = rc.changed_by;

create view public.course_order_overview with (security_invoker = true) as
select o.*, c.name as course_name, c.course_type, c.validity_days, m.full_name as member_name, coalesce(m.member_code, m.enquiry_code) as client_code
from public.course_orders o join public.courses c on c.id = o.course_id join public.members m on m.id = o.member_id;

-- ---------------------------------------------------------------------------
-- Row-level security
-- ---------------------------------------------------------------------------
alter table public.attendance_deletions enable row level security;
alter table public.courses enable row level security;
alter table public.course_orders enable row level security;
create policy attendance_deletions_read on public.attendance_deletions for select to authenticated using (app.is_desk(studio_id));
create policy courses_read on public.courses for select to authenticated using (app.in_studio(studio_id));
create policy courses_owner on public.courses for all to authenticated using (app.is_owner(studio_id)) with check (app.is_owner(studio_id));
create policy course_orders_read on public.course_orders for select to authenticated using (app.is_desk(studio_id) or app.is_self(member_id));
create policy course_orders_desk on public.course_orders for insert to authenticated with check (app.is_desk(studio_id));

-- ---------------------------------------------------------------------------
-- Upgrade / downgrade into personal training asks for a trainer (replaces the version in migration 7)
-- ---------------------------------------------------------------------------
create or replace function app.change_plan(p jsonb, p_kind text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare s public.subscriptions; pl public.plans; v_paid numeric; v_price numeric; v_new uuid; v_start date; v_end date;
        v_coupon jsonb; v_disc numeric = 0; v_coupon_id uuid; v_refund numeric = 0;
begin
  s = app.live_subscription((p->>'subscription_id')::uuid);
  select * into pl from public.plans where id = (p->>'plan_id')::uuid and studio_id = s.studio_id and active;
  if pl.id is null then raise exception 'Choose the membership to %', p_kind; end if;
  if pl.id = s.plan_id then raise exception 'Choose a different membership'; end if;
  v_paid = app.subscription_paid(s.id);
  v_start = case when p_kind = 'upgrade' then s.start_date else coalesce(nullif(p->>'start_date', '')::date, s.start_date) end;
  v_end = coalesce(nullif(p->>'end_date', '')::date, app.plan_end_date(v_start, pl.tenure_value, pl.tenure_unit));
  if v_end < v_start then raise exception 'The end date is before the start date'; end if;
  v_price = coalesce(nullif(p->>'selling_price', '')::numeric, greatest(pl.total_price - v_paid, 0));
  if v_price < 0 then raise exception 'The price can''t be negative'; end if;
  if v_price <> greatest(pl.total_price - v_paid, 0) and not app.can_discount(s.studio_id) then
    raise exception 'You are not allowed to change the price';
  end if;
  if pl.kind = 'pt' and coalesce(nullif(p->>'trainer_id', '')::uuid, s.trainer_id) is null then
    raise exception 'Assign a trainer for %', pl.name;
  end if;
  if p_kind = 'downgrade' then v_refund = greatest(v_paid - pl.total_price, 0); end if;
  if nullif(trim(p->>'coupon_code'), '') is not null then
    v_coupon = public.check_coupon(s.studio_id, p->>'coupon_code', pl.id, s.member_id, v_price);
    if not (v_coupon->>'ok')::boolean then raise exception '%', v_coupon->>'message'; end if;
    v_disc = (v_coupon->>'discount')::numeric; v_coupon_id = (v_coupon->>'coupon_id')::uuid;
  end if;
  insert into public.subscriptions (studio_id, member_id, plan_id, kind, start_date, base_end_date, trainer_id, second_trainer_ids,
    group_member_ids, base_price, selling_price, coupon_id, coupon_code, coupon_discount, previous_subscription_id, note, balance_due_date)
  values (s.studio_id, s.member_id, pl.id, pl.kind, v_start, v_end, coalesce(nullif(p->>'trainer_id', '')::uuid, s.trainer_id), s.second_trainer_ids,
    case when coalesce((p->>'group')::boolean, false) then s.group_member_ids else '{}' end,
    pl.total_price, v_price, v_coupon_id, case when v_coupon_id is null then null else upper(trim(p->>'coupon_code')) end, v_disc,
    s.id, nullif(p->>'note', ''), app.today(s.studio_id))
  returning id into v_new;
  update public.subscriptions set status = case when p_kind = 'upgrade' then 'upgraded' else 'downgraded' end where id = s.id;
  insert into public.subscription_changes (studio_id, kind, from_subscription_id, to_subscription_id, from_member_id, to_member_id,
    old_amount, new_amount, refund_amount, note)
  values (s.studio_id, p_kind, s.id, v_new, s.member_id, s.member_id, v_paid, pl.total_price, v_refund, nullif(p->>'note', ''));
  update public.follow_ups set status = 'done', response = 'Plan changed', response_kind = 'successful', responded_at = now()
  where subscription_id = s.id and type = 'Balance due' and status = 'open' and source = 'system';
  perform app.balance_follow_up(v_new);
  return v_new;
end $$;

-- Grants: logs and records that only change through the database's own functions stay read-only.
create or replace procedure app.apply_grants()
language plpgsql as $$
begin
  grant usage on schema public to authenticated, service_role;
  grant select, insert, update, delete on all tables in schema public to authenticated;
  grant all on all tables in schema public to service_role;
  grant all on all sequences in schema public to authenticated, service_role;
  revoke all on all tables in schema public from anon;
  revoke execute on all functions in schema public from public, anon;
  grant execute on all functions in schema public to authenticated, service_role;
  revoke insert, update, delete on public.activity_log, public.receipt_changes, public.member_medical,
    public.attendance_deletions from authenticated;
end $$;
call app.apply_grants();

-- ===== 20261008000009_classes.sql =====
-- Shaan Fitness app · 9. Batches & classes, appointments, programs, attendance reports
-- YDL's "Batches & Classes" menu (batches, class bookings and waiting list, classes calendar,
-- programs, class registers and feedback, Daily Booking Appointment) and "Attendance Reports"
-- (staff & trainer attendance, client traffic, check-ins leaderboard).

-- ---------------------------------------------------------------------------
-- Batches: front desk adds and edits them too (YDL "Add Batch" is a front-desk page)
-- ---------------------------------------------------------------------------
drop policy batches_owner on public.batches;
create policy batches_desk on public.batches for all to authenticated using (app.is_desk(studio_id)) with check (app.is_desk(studio_id));

-- A check-in during one of the client's fixed batches counts for that batch (YDL Batchwise Attendance).
create or replace function app.attendance_link_subscription()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_tz text; v_local time;
begin
  if new.subscription_id is null then
    select s.id into new.subscription_id from public.subscriptions s
    where s.member_id = new.member_id and new.date between s.start_date and s.end_date
      and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
    order by (s.kind = 'trial'), s.start_date desc
    limit 1;
  end if;
  if new.marked_by is null then new.marked_by = app.my_staff_id(new.studio_id); end if;
  if tg_op = 'INSERT' and new.batch_id is null and new.source in ('manual', 'biometric', 'qr', 'app', 'live') then
    select s.timezone into v_tz from public.studios s where s.id = new.studio_id;
    v_local = (new.check_in at time zone coalesce(v_tz, 'Asia/Kolkata'))::time;
    select b.id into new.batch_id
    from public.batch_members bm join public.batches b on b.id = bm.batch_id
    where bm.member_id = new.member_id and b.active
      and extract(isodow from new.date)::smallint = any (b.days)
      and (b.start_date is null or b.start_date <= new.date) and (b.end_date is null or b.end_date >= new.date)
      and v_local >= b.start_time - interval '30 minutes' and v_local <= b.end_time
      and not exists (select 1 from public.attendance a where a.member_id = new.member_id and a.date = new.date and a.batch_id = b.id)
    order by abs(extract(epoch from (v_local - b.start_time)))
    limit 1;
  end if;
  return new;
end $$;

-- ---------------------------------------------------------------------------
-- Class bookings (a batch on a date), the waiting list, cancellations and deletions
-- ---------------------------------------------------------------------------
create table public.class_bookings (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  batch_id uuid not null references public.batches(id) on delete restrict,
  member_id uuid not null references public.members(id) on delete cascade,
  subscription_id uuid references public.subscriptions(id) on delete set null,
  class_date date not null,
  status text not null default 'booked' check (status in ('booked', 'waiting', 'rejected')),
  from_waiting_list boolean not null default false,          -- YDL booking status "Approved"
  token text not null default upper(substr(md5(gen_random_uuid()::text), 1, 6)),
  source text not null default 'crm' check (source in ('crm', 'calendar', 'app')),
  booked_by uuid references public.staff(id) on delete set null,
  attendance_id uuid references public.attendance(id) on delete set null,
  cancelled_at timestamptz,
  cancelled_by uuid references public.staff(id) on delete set null,
  cancel_source text,
  deleted_at timestamptz,
  deleted_by uuid references public.staff(id) on delete set null,
  delete_source text,
  created_at timestamptz not null default now(),
  check (cancelled_at is null or deleted_at is null)
);
create unique index class_bookings_once on public.class_bookings (batch_id, member_id, class_date)
  where cancelled_at is null and deleted_at is null;
create index class_bookings_date_idx on public.class_bookings (studio_id, class_date);
create index class_bookings_member_idx on public.class_bookings (member_id, class_date);

-- One day's changes to a class: its name, time or trainer (YDL "Edit Class").
create table public.class_sessions (
  batch_id uuid not null references public.batches(id) on delete cascade,
  class_date date not null,
  studio_id uuid not null references public.studios(id) on delete cascade,
  title text,
  start_time time,
  end_time time,
  trainer_ids uuid[],
  updated_by uuid references public.staff(id) on delete set null,
  updated_at timestamptz not null default now(),
  primary key (batch_id, class_date),
  check (start_time is null or end_time is null or end_time > start_time)
);

-- Ratings clients give a class (YDL "Class Feedbacks").
create table public.class_feedback (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  booking_id uuid references public.class_bookings(id) on delete set null,
  batch_id uuid not null references public.batches(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  class_date date not null,
  rating smallint not null check (rating between 1 and 5),
  comment text,
  created_at timestamptz not null default now(),
  unique (batch_id, member_id, class_date)
);
create index class_feedback_studio_idx on public.class_feedback (studio_id, created_at desc);

-- ---------------------------------------------------------------------------
-- Programs: fixed online sessions with a meeting link (YDL "Program")
-- ---------------------------------------------------------------------------
create table public.programs (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  name text not null check (length(trim(name)) > 0),
  meeting_link text not null check (length(trim(meeting_link)) > 0),
  days smallint[] not null default '{1,2,3,4,5,6,7}',
  gender text not null default 'all' check (gender in ('all', 'male', 'female')),
  start_time time not null,
  end_time time not null,
  audience text not null default 'all' check (audience in
    ('all', 'paid', 'trial', 'paid_trial', 'enquiry', 'enquiry_trial', 'expired_trial', 'expired')),
  trainer_ids uuid[] not null default '{}',
  service_ids uuid[] not null default '{}',
  live boolean not null default false,
  active boolean not null default true,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (end_time > start_time)
);
create index programs_studio_idx on public.programs (studio_id, active);

create table public.program_attendance (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  program_id uuid not null references public.programs(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  date date not null,
  joined_at timestamptz not null default now(),
  left_at timestamptz,
  unique (program_id, member_id, date)
);
create index program_attendance_studio_idx on public.program_attendance (studio_id, date);

-- ---------------------------------------------------------------------------
-- Appointments (YDL "Daily Booking Appointment" › Schedule Appointment)
-- ---------------------------------------------------------------------------
create table public.appointments (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  title text not null check (length(trim(title)) > 0),
  batch_id uuid references public.batches(id) on delete set null,
  appointment_date date not null,
  start_time time not null,
  end_time time not null,
  member_id uuid not null references public.members(id) on delete cascade,
  handled_by uuid references public.staff(id) on delete set null,
  room_no text,
  status text not null default 'open' check (status in ('open', 'no_action', 'attended', 'no_show', 'cancelled')),
  notify_client boolean not null default true,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (end_time > start_time)
);
create index appointments_studio_date_idx on public.appointments (studio_id, appointment_date);
create index appointments_member_idx on public.appointments (member_id);

-- ---------------------------------------------------------------------------
-- Staff and trainer attendance (YDL "Staff & Trainer attendance")
-- ---------------------------------------------------------------------------
create table public.staff_attendance (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  staff_id uuid not null references public.staff(id) on delete cascade,
  date date not null,
  check_in timestamptz not null default now(),
  check_out timestamptz,
  source text not null default 'manual' check (source in ('manual', 'biometric', 'app')),
  marked_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  check (check_out is null or check_out >= check_in)
);
create index staff_attendance_studio_idx on public.staff_attendance (studio_id, date);
create index staff_attendance_staff_idx on public.staff_attendance (staff_id, date desc);

-- ---------------------------------------------------------------------------
-- Triggers
-- ---------------------------------------------------------------------------
create trigger programs_touch before update on public.programs for each row execute function app.touch_updated_at();
create trigger appointments_touch before update on public.appointments for each row execute function app.touch_updated_at();
create trigger programs_created_by before insert on public.programs for each row execute function app.fill_created_by();
create trigger appointments_created_by before insert on public.appointments for each row execute function app.fill_created_by();
create trigger class_bookings_log after update or delete on public.class_bookings for each row execute function app.log_activity();
create trigger appointments_log after update or delete on public.appointments for each row execute function app.log_activity();
create trigger programs_log after insert or update or delete on public.programs for each row execute function app.log_activity();
create trigger staff_attendance_log after update or delete on public.staff_attendance for each row execute function app.log_activity();

-- ---------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------
-- Coaches see the clients in their batches and classes (YDL coach app: batch members, bookings).
create or replace function app.in_my_batch(p_member uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.batch_members bm join public.batches b on b.id = bm.batch_id
    where bm.member_id = p_member and b.trainer_ids && array(select app.my_staff_ids())
  ) or exists (
    select 1 from public.class_bookings cb join public.batches b on b.id = cb.batch_id
    where cb.member_id = p_member and cb.deleted_at is null and b.trainer_ids && array(select app.my_staff_ids())
  );
$$;
grant execute on function app.in_my_batch(uuid) to authenticated, service_role;

drop policy members_read on public.members;
create policy members_read on public.members for select to authenticated
  using (app.can_see_client(studio_id, added_by, trainer_id) or app.in_care_team(id)
         or app.has_follow_up_for(id) or app.in_my_batch(id) or user_id = (select auth.uid()));

alter table public.class_bookings enable row level security;
alter table public.class_sessions enable row level security;
alter table public.class_feedback enable row level security;
alter table public.programs enable row level security;
alter table public.program_attendance enable row level security;
alter table public.appointments enable row level security;
alter table public.staff_attendance enable row level security;

-- Bookings change only through the functions below (they check capacity, plan limits and dates).
create policy class_bookings_read on public.class_bookings for select to authenticated
  using (app.is_desk(studio_id) or app.coaches_batch(batch_id) or app.is_self(member_id));

create policy class_sessions_read on public.class_sessions for select to authenticated using (app.in_studio(studio_id));

create policy class_feedback_read on public.class_feedback for select to authenticated
  using (app.is_desk(studio_id) or app.coaches_batch(batch_id) or app.is_self(member_id));
create policy class_feedback_self on public.class_feedback for insert to authenticated
  with check (app.is_self(member_id) and exists (
    select 1 from public.class_bookings cb where cb.batch_id = class_feedback.batch_id and cb.member_id = class_feedback.member_id
      and cb.class_date = class_feedback.class_date and cb.status = 'booked' and cb.cancelled_at is null and cb.deleted_at is null));
create policy class_feedback_desk_delete on public.class_feedback for delete to authenticated using (app.is_desk(studio_id));

create policy programs_read on public.programs for select to authenticated using (app.in_studio(studio_id));
create policy programs_desk on public.programs for all to authenticated using (app.is_desk(studio_id)) with check (app.is_desk(studio_id));
-- The program's trainer starts and ends its meeting.
create policy programs_trainer_update on public.programs for update to authenticated
  using (trainer_ids && array(select app.my_staff_ids())) with check (trainer_ids && array(select app.my_staff_ids()));

create policy program_attendance_read on public.program_attendance for select to authenticated
  using (app.is_staff(studio_id) or app.is_self(member_id));
create policy program_attendance_join on public.program_attendance for insert to authenticated
  with check (app.is_desk(studio_id) or app.is_self(member_id));

create policy appointments_read on public.appointments for select to authenticated
  using (app.is_desk(studio_id) or handled_by in (select app.my_staff_ids()) or app.is_self(member_id));
create policy appointments_desk on public.appointments for all to authenticated
  using (app.is_desk(studio_id)) with check (app.is_desk(studio_id));
create policy appointments_coach_update on public.appointments for update to authenticated
  using (handled_by in (select app.my_staff_ids())) with check (handled_by in (select app.my_staff_ids()));

create policy staff_attendance_read on public.staff_attendance for select to authenticated
  using (app.is_desk(studio_id) or staff_id in (select app.my_staff_ids()));
create policy staff_attendance_desk on public.staff_attendance for insert to authenticated with check (app.is_desk(studio_id));
create policy staff_attendance_desk_update on public.staff_attendance for update to authenticated
  using (app.is_desk(studio_id)) with check (app.is_desk(studio_id));
create policy staff_attendance_owner_delete on public.staff_attendance for delete to authenticated using (app.is_owner(studio_id));

-- ---------------------------------------------------------------------------
-- The class timetable for a date range: every batch on the days it runs, with
-- that day's changes, bookings, waiting list and fixed members.
-- ---------------------------------------------------------------------------
create or replace function public.class_schedule(p_studio uuid, p_from date, p_to date)
returns table (batch_id uuid, class_date date, batch_code text, batch_name text, title text, info text, room text,
               start_time time, end_time time, trainer_ids uuid[], trainer_names text, service_ids uuid[],
               capacity int, gender text, days smallint[], booked int, waiting int, enrolled int, changed boolean)
language sql stable security definer set search_path = '' as $$
  select b.id, g.d::date, b.batch_code, b.name, coalesce(cs.title, b.name), b.info, b.room,
    coalesce(cs.start_time, b.start_time), coalesce(cs.end_time, b.end_time), coalesce(cs.trainer_ids, b.trainer_ids),
    (select string_agg(st.full_name, ', ' order by st.full_name) from public.staff st where st.id = any (coalesce(cs.trainer_ids, b.trainer_ids))),
    b.service_ids, b.capacity, b.gender, b.days,
    (select count(*) from public.class_bookings cb where cb.batch_id = b.id and cb.class_date = g.d::date
       and cb.status = 'booked' and cb.cancelled_at is null and cb.deleted_at is null)::int,
    (select count(*) from public.class_bookings cb where cb.batch_id = b.id and cb.class_date = g.d::date
       and cb.status = 'waiting' and cb.cancelled_at is null and cb.deleted_at is null)::int,
    (select count(*) from public.batch_members bm where bm.batch_id = b.id)::int,
    cs.batch_id is not null
  from public.batches b
  cross join generate_series(p_from, p_to, interval '1 day') g(d)
  left join public.class_sessions cs on cs.batch_id = b.id and cs.class_date = g.d::date
  where b.studio_id = p_studio and b.active and app.in_studio(p_studio) and p_to - p_from <= 92
    and extract(isodow from g.d)::smallint = any (b.days)
    and (b.start_date is null or b.start_date <= g.d::date) and (b.end_date is null or b.end_date >= g.d::date)
  order by g.d, coalesce(cs.start_time, b.start_time), b.name;
$$;

-- A client by id or by member / enquiry code, in a studio.
create or replace function app.client_by_ref(p_studio uuid, p jsonb)
returns public.members language plpgsql stable security definer set search_path = '' as $$
declare m public.members; v_code text = upper(trim(coalesce(p->>'client_code', '')));
begin
  if nullif(p->>'member_id', '') is not null then
    select * into m from public.members where id = (p->>'member_id')::uuid and studio_id = p_studio and deleted_at is null;
  elsif v_code <> '' then
    select * into m from public.members
    where studio_id = p_studio and deleted_at is null and (upper(member_code) = v_code or upper(enquiry_code) = v_code)
    order by (upper(member_code) = v_code) desc nulls last limit 1;
  end if;
  if m.id is null then
    raise exception '%', case when v_code <> '' then 'No client with code ' || v_code else 'Choose the client' end;
  end if;
  return m;
end $$;

-- Book a client into a class. Staff (front desk, or the class's trainer) and the client themself can book.
-- When the class is full the booking goes on the waiting list.
create or replace function public.book_class(p jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare b public.batches; m public.members; v_date date; v_today date; v_staff boolean; v_sub uuid; v_limit int;
        v_booked int; v_status text = 'booked'; v_id uuid; v_settings jsonb; v_start time;
begin
  select * into b from public.batches where id = (p->>'batch_id')::uuid;
  if b.id is null or not app.in_studio(b.studio_id) then raise exception 'Class not found'; end if;
  if not b.active then raise exception 'This batch is deactivated'; end if;
  v_staff = app.is_desk(b.studio_id) or app.coaches_batch(b.id);
  m = app.client_by_ref(b.studio_id, p);
  if not v_staff and not app.is_self(m.id) then raise exception 'You can only book your own classes'; end if;
  v_today = app.today(b.studio_id);
  v_date = coalesce(nullif(p->>'class_date', '')::date, v_today);
  if not (extract(isodow from v_date)::smallint = any (b.days))
     or (b.start_date is not null and v_date < b.start_date) or (b.end_date is not null and v_date > b.end_date) then
    raise exception 'This batch has no class on %', to_char(v_date, 'DD-Mon-YYYY');
  end if;
  if b.gender <> 'all' and m.gender is not null and m.gender <> b.gender then
    raise exception 'This batch is for % only', case b.gender when 'male' then 'men' else 'women' end;
  end if;
  if exists (select 1 from public.class_bookings cb where cb.batch_id = b.id and cb.member_id = m.id and cb.class_date = v_date
             and cb.cancelled_at is null and cb.deleted_at is null) then
    raise exception '% is already booked for this class', m.full_name;
  end if;
  select s.id, pl.weekly_class_limit into v_sub, v_limit
  from public.subscriptions s join public.plans pl on pl.id = s.plan_id
  where s.member_id = m.id and s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and not s.mark_used
    and v_date between s.start_date and s.end_date
    and (cardinality(b.service_ids) = 0 or pl.service_ids && b.service_ids)
  order by (s.kind = 'trial'), s.end_date desc
  limit 1;
  if not v_staff then
    select s.settings->'booking' into v_settings from public.studios s where s.id = b.studio_id;
    select coalesce(cs.start_time, b.start_time) into v_start from (select 1) x
      left join public.class_sessions cs on cs.batch_id = b.id and cs.class_date = v_date;
    if v_date < v_today or (v_date = v_today and v_start <= (now() at time zone 'Asia/Kolkata')::time) then
      raise exception 'This class has already started';
    end if;
    if v_date > v_today + coalesce((v_settings->>'advance_days')::int, 7) then
      raise exception 'Classes can be booked up to % days ahead', coalesce((v_settings->>'advance_days')::int, 7);
    end if;
    if v_sub is null then raise exception 'No active membership covers this class'; end if;
    if exists (select 1 from public.freezes f where f.subscription_id = v_sub and f.status = 'approved' and v_date between f.start_date and f.end_date) then
      raise exception 'Your membership is frozen on that day';
    end if;
    if coalesce(v_limit, 0) > 0 and (select count(*) from public.class_bookings cb where cb.member_id = m.id
        and cb.cancelled_at is null and cb.deleted_at is null and cb.status in ('booked', 'waiting')
        and date_trunc('week', cb.class_date) = date_trunc('week', v_date)) >= v_limit then
      raise exception 'Your membership allows % classes a week', v_limit;
    end if;
  end if;
  select count(*) into v_booked from public.class_bookings cb
  where cb.batch_id = b.id and cb.class_date = v_date and cb.status = 'booked' and cb.cancelled_at is null and cb.deleted_at is null;
  if b.capacity is not null and v_booked >= b.capacity then
    if coalesce((p->>'waiting_list')::boolean, true) then v_status = 'waiting';
    else raise exception 'This class is full'; end if;
  end if;
  insert into public.class_bookings (studio_id, batch_id, member_id, subscription_id, class_date, status, source, booked_by)
  values (b.studio_id, b.id, m.id, v_sub, v_date, v_status,
          case when not v_staff then 'app' when p->>'source' = 'calendar' then 'calendar' else 'crm' end,
          case when v_staff then app.my_staff_id(b.studio_id) end)
  returning id into v_id;
  return v_id;
end $$;

-- Cancel bookings (client or staff). Clients must cancel before the studio's cut-off.
create or replace function public.cancel_class_bookings(p_ids uuid[], p_source text default null)
returns int language plpgsql security definer set search_path = '' as $$
declare cb public.class_bookings; v_n int = 0; v_staff boolean; v_cut int; v_start timestamptz;
begin
  for cb in select * from public.class_bookings where id = any (p_ids) for update loop
    if cb.cancelled_at is not null or cb.deleted_at is not null then continue; end if;
    v_staff = app.is_desk(cb.studio_id) or app.coaches_batch(cb.batch_id);
    if not v_staff and not app.is_self(cb.member_id) then raise exception 'You can''t cancel this booking'; end if;
    if cb.attendance_id is not null then raise exception 'A class the client has checked in to can''t be cancelled'; end if;
    if not v_staff then
      select coalesce((s.settings->'booking'->>'cancel_cutoff_hours')::int, 2) into v_cut from public.studios s where s.id = cb.studio_id;
      select (cb.class_date + coalesce(cs.start_time, b.start_time)) at time zone 'Asia/Kolkata' into v_start
      from public.batches b left join public.class_sessions cs on cs.batch_id = b.id and cs.class_date = cb.class_date where b.id = cb.batch_id;
      if now() > v_start - make_interval(hours => v_cut) then
        raise exception 'Bookings can be cancelled up to % hours before the class', v_cut;
      end if;
    end if;
    update public.class_bookings set cancelled_at = now(), cancelled_by = case when v_staff then app.my_staff_id(cb.studio_id) end,
      cancel_source = coalesce(nullif(p_source, ''), case when v_staff then 'CRM' else 'Client App' end)
    where id = cb.id;
    v_n = v_n + 1;
  end loop;
  return v_n;
end $$;

-- Delete bookings (front desk). They stay in the Deleted Class Register.
create or replace function public.delete_class_bookings(p_ids uuid[], p_source text default 'CRM')
returns int language plpgsql security definer set search_path = '' as $$
declare cb public.class_bookings; v_n int = 0;
begin
  for cb in select * from public.class_bookings where id = any (p_ids) for update loop
    if cb.deleted_at is not null then continue; end if;
    if not app.is_desk(cb.studio_id) then raise exception 'Only owner and front desk can delete bookings'; end if;
    update public.class_bookings set deleted_at = now(), deleted_by = app.my_staff_id(cb.studio_id),
      delete_source = coalesce(nullif(p_source, ''), 'CRM'), cancelled_at = null
    where id = cb.id;
    v_n = v_n + 1;
  end loop;
  return v_n;
end $$;

-- Waiting list: approve (books the client) or reject.
create or replace function public.decide_waiting_list(p_ids uuid[], p_approve boolean)
returns int language plpgsql security definer set search_path = '' as $$
declare cb public.class_bookings; v_n int = 0;
begin
  for cb in select * from public.class_bookings where id = any (p_ids) and cancelled_at is null and deleted_at is null for update loop
    if not (app.is_desk(cb.studio_id) or app.coaches_batch(cb.batch_id)) then raise exception 'You can''t change this booking'; end if;
    if cb.status <> 'waiting' then continue; end if;
    update public.class_bookings set status = case when p_approve then 'booked' else 'rejected' end, from_waiting_list = p_approve
    where id = cb.id;
    v_n = v_n + 1;
  end loop;
  return v_n;
end $$;

-- Check clients in to a class (YDL "Mark Customer Attendance" › Check In). Booked clients'
-- bookings are marked attended; clients without a booking (batchwise) are checked in to the batch.
create or replace function public.class_check_in(p_batch uuid, p_date date, p_member_ids uuid[])
returns int language plpgsql security definer set search_path = '' as $$
declare b public.batches; v_member uuid; v_att uuid; v_n int = 0; v_when timestamptz; v_start time; v_trainers uuid[];
begin
  select * into b from public.batches where id = p_batch;
  if b.id is null then raise exception 'Class not found'; end if;
  if not (app.is_desk(b.studio_id) or app.coaches_batch(b.id)) then raise exception 'Only staff can mark attendance'; end if;
  if p_date > app.today(b.studio_id) then raise exception 'Attendance can''t be marked for a future class'; end if;
  select coalesce(cs.start_time, b.start_time), coalesce(cs.trainer_ids, b.trainer_ids) into v_start, v_trainers
  from (select 1) x left join public.class_sessions cs on cs.batch_id = b.id and cs.class_date = p_date;
  v_when = case when p_date = app.today(b.studio_id) then now() else (p_date + v_start) at time zone 'Asia/Kolkata' end;
  foreach v_member in array p_member_ids loop
    if not exists (select 1 from public.members m where m.id = v_member and m.studio_id = b.studio_id and m.deleted_at is null) then
      raise exception 'Client not found';
    end if;
    select a.id into v_att from public.attendance a where a.member_id = v_member and a.date = p_date and a.batch_id = b.id;
    if v_att is null then
      insert into public.attendance (studio_id, member_id, batch_id, date, check_in, source, status, trainer_id, marked_by)
      values (b.studio_id, v_member, b.id, p_date, v_when, 'class', 'present', v_trainers[1], app.my_staff_id(b.studio_id))
      returning id into v_att;
      v_n = v_n + 1;
    end if;
    update public.class_bookings set attendance_id = v_att
    where batch_id = b.id and member_id = v_member and class_date = p_date and cancelled_at is null and deleted_at is null and status = 'booked';
  end loop;
  return v_n;
end $$;

-- Change one day's class: name, time and trainer (YDL "Edit Class" / "Class Details").
create or replace function public.save_class_session(p jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare b public.batches; v_date date = (p->>'class_date')::date;
begin
  select * into b from public.batches where id = (p->>'batch_id')::uuid;
  if b.id is null or not app.is_desk(b.studio_id) then raise exception 'Only owner and front desk can change a class'; end if;
  if nullif(p->>'start_time', '') is not null and nullif(p->>'end_time', '') is not null
     and (p->>'end_time')::time <= (p->>'start_time')::time then
    raise exception 'The class should end after it starts';
  end if;
  insert into public.class_sessions (batch_id, class_date, studio_id, title, start_time, end_time, trainer_ids, updated_by)
  values (b.id, v_date, b.studio_id, nullif(trim(p->>'title'), ''), nullif(p->>'start_time', '')::time, nullif(p->>'end_time', '')::time,
          case when p ? 'trainer_ids' then array(select jsonb_array_elements_text(p->'trainer_ids'))::uuid[] end, app.my_staff_id(b.studio_id))
  on conflict (batch_id, class_date) do update set title = excluded.title, start_time = excluded.start_time, end_time = excluded.end_time,
    trainer_ids = excluded.trainer_ids, updated_by = excluded.updated_by, updated_at = now();
end $$;

-- Book or change an appointment. The client is found by member or enquiry code.
create or replace function public.save_appointment(p jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_studio uuid = (p->>'studio_id')::uuid; a public.appointments; m public.members; v_id uuid = nullif(p->>'id', '')::uuid;
        v_start time; v_end time; v_date date; v_staff uuid;
begin
  if v_id is not null then
    select * into a from public.appointments where id = v_id;
    if a.id is null then raise exception 'Appointment not found'; end if;
    v_studio = a.studio_id;
  end if;
  if not (app.is_desk(v_studio) or (a.id is not null and a.handled_by in (select app.my_staff_ids()))) then
    raise exception 'Only owner and front desk can book appointments';
  end if;
  if nullif(trim(p->>'title'), '') is null then raise exception 'Enter the title'; end if;
  v_start = nullif(p->>'start_time', '')::time; v_end = nullif(p->>'end_time', '')::time;
  if v_start is null or v_end is null then raise exception 'Enter the start and end time'; end if;
  if v_start >= v_end then raise exception 'Appointment start time should be less than end time'; end if;
  v_date = coalesce(nullif(p->>'appointment_date', '')::date, a.appointment_date);
  if v_date is null then raise exception 'Choose the appointment date'; end if;
  if a.id is null or p ? 'client_code' or p ? 'member_id' then m = app.client_by_ref(v_studio, p); else select * into m from public.members where id = a.member_id; end if;
  v_staff = case when p ? 'handled_by' then nullif(p->>'handled_by', '')::uuid else a.handled_by end;
  if v_staff is not null and not exists (select 1 from public.staff s where s.id = v_staff and s.studio_id = v_studio) then
    raise exception 'Choose who the appointment is with';
  end if;
  if a.id is null then
    insert into public.appointments (studio_id, title, batch_id, appointment_date, start_time, end_time, member_id, handled_by, room_no, status, notify_client)
    values (v_studio, trim(p->>'title'), nullif(p->>'batch_id', '')::uuid, v_date, v_start, v_end, m.id, v_staff,
            nullif(trim(p->>'room_no'), ''), coalesce(nullif(p->>'status', ''), 'open'), coalesce((p->>'notify_client')::boolean, true))
    returning id into v_id;
    if coalesce((p->>'notify_client')::boolean, true) then
      insert into public.notifications (studio_id, member_id, title, body, sent_by)
      values (v_studio, m.id, 'Appointment booked',
              trim(p->>'title') || ' on ' || to_char(v_date, 'DD Mon YYYY') || ' at ' || to_char(v_start, 'HH12:MI AM')
              || coalesce(' with ' || (select s.full_name from public.staff s where s.id = v_staff), '')
              || coalesce(', room ' || nullif(trim(p->>'room_no'), ''), '') || '.',
              app.my_staff_id(v_studio));
    end if;
  else
    update public.appointments set title = trim(p->>'title'), appointment_date = v_date, start_time = v_start, end_time = v_end,
      member_id = m.id, handled_by = v_staff,
      batch_id = case when p ? 'batch_id' then nullif(p->>'batch_id', '')::uuid else batch_id end,
      room_no = case when p ? 'room_no' then nullif(trim(p->>'room_no'), '') else room_no end,
      status = coalesce(nullif(p->>'status', ''), status)
    where id = a.id;
  end if;
  return v_id;
end $$;

-- Staff check in / out: front desk for anyone, or a staff member for themself.
create or replace function public.staff_check_in(p_staff uuid, p_out boolean default false)
returns uuid language plpgsql security definer set search_path = '' as $$
declare s public.staff; v_id uuid; v_today date;
begin
  select * into s from public.staff where id = p_staff and active;
  if s.id is null then raise exception 'Staff not found'; end if;
  if not (app.is_desk(s.studio_id) or s.id in (select app.my_staff_ids())) then raise exception 'You can only mark your own attendance'; end if;
  v_today = app.today(s.studio_id);
  if p_out then
    update public.staff_attendance set check_out = now()
    where id = (select a.id from public.staff_attendance a where a.staff_id = s.id and a.date = v_today and a.check_out is null
                order by a.check_in desc limit 1)
    returning id into v_id;
    if v_id is null then raise exception '% isn''t checked in', s.full_name; end if;
  else
    if exists (select 1 from public.staff_attendance a where a.staff_id = s.id and a.date = v_today and a.check_out is null) then
      raise exception '% is already checked in', s.full_name;
    end if;
    insert into public.staff_attendance (studio_id, staff_id, date, check_in, source, marked_by)
    values (s.studio_id, s.id, v_today, now(), case when s.id in (select app.my_staff_ids()) then 'app' else 'manual' end, app.my_staff_id(s.studio_id))
    returning id into v_id;
  end if;
  return v_id;
end $$;

-- Staff & trainer attendance for a period: working days (the staff member's working days,
-- up to today), days present and days missed.
create or replace function public.staff_attendance_summary(p_studio uuid, p_group text, p_from date, p_to date)
returns table (staff_id uuid, staff_code text, full_name text, role text, working_days int, present_days int, missed_days int,
               first_in timestamptz, last_out timestamptz)
language sql stable security invoker set search_path = '' as $$
  select s.id, s.staff_code, s.full_name, s.role::text,
    (select count(*) from generate_series(p_from, least(p_to, app.today(p_studio)), interval '1 day') g
      where extract(isodow from g)::smallint = any (s.working_days))::int,
    (select count(distinct a.date) from public.staff_attendance a where a.staff_id = s.id and a.date between p_from and p_to)::int,
    (select count(*) from generate_series(p_from, least(p_to, app.today(p_studio)), interval '1 day') g
      where extract(isodow from g)::smallint = any (s.working_days)
        and not exists (select 1 from public.staff_attendance a where a.staff_id = s.id and a.date = g::date))::int,
    (select min(a.check_in) from public.staff_attendance a where a.staff_id = s.id and a.date between p_from and p_to),
    (select max(a.check_out) from public.staff_attendance a where a.staff_id = s.id and a.date between p_from and p_to)
  from public.staff s
  where s.studio_id = p_studio and s.active and app.is_desk(p_studio)
    and case p_group when 'trainer' then s.role = 'coach' when 'staff' then s.role in ('owner', 'front_desk') else true end
  order by s.full_name;
$$;

-- Clients ranked by check-ins in a period (YDL "Check-ins Leaderboard").
create or replace function public.checkin_leaderboard(p_studio uuid, p_from date, p_to date)
returns table (member_id uuid, member_name text, client_code text, member_gender text, member_country_code text, member_phone text,
               member_email text, total int, latest_in timestamptz, latest_out timestamptz, live_status text, current_plan_name text,
               current_end_date date)
language sql stable security invoker set search_path = '' as $$
  with c as (
    select a.member_id, count(*)::int as total, max(a.check_in) as latest_in,
      (array_agg(a.check_out order by a.check_in desc))[1] as latest_out
    from public.attendance a
    where a.studio_id = p_studio and a.date between p_from and p_to and a.status = 'present'
    group by a.member_id
  )
  select c.member_id, mo.full_name, mo.client_code, mo.gender, mo.country_code, mo.phone, mo.email, c.total, c.latest_in, c.latest_out,
    mo.live_status, mo.current_plan_name, mo.current_end_date
  from c join public.member_overview mo on mo.id = c.member_id
  order by c.total desc, c.latest_in desc;
$$;

-- ---------------------------------------------------------------------------
-- Views for the lists and registers
-- ---------------------------------------------------------------------------
-- Paid or pending, for a bill (the same rule as subscription_overview). Coaches see it without seeing receipts.
create or replace function app.payment_status(p_sub uuid)
returns text language sql stable security definer set search_path = '' as $$
  select case when s.total_amount - coalesce(sum(case when x.status = 'paid' and x.kind in ('payment', 'write_off') then x.amount
                                                      when x.status = 'paid' and x.kind = 'refund' then -x.amount else 0 end), 0) <= 0.009
              then 'paid' else 'pending' end
  from public.subscriptions s left join public.payments x on x.subscription_id = s.id and x.purpose = 'subscription'
  where s.id = p_sub
  group by s.id, s.total_amount;
$$;
grant execute on function app.payment_status(uuid) to authenticated, service_role;

create view public.batch_overview with (security_invoker = true) as
select b.*,
  (select string_agg(st.full_name, ', ' order by st.full_name) from public.staff st where st.id = any (b.trainer_ids)) as trainer_names,
  (select string_agg(coalesce(sv.custom_name, sv.name), ', ' order by sv.sort) from public.services sv where sv.id = any (b.service_ids)) as service_names,
  (select count(*) from public.batch_members bm where bm.batch_id = b.id)::int as member_count,
  exists (select 1 from public.class_bookings cb where cb.batch_id = b.id) or exists (select 1 from public.attendance a where a.batch_id = b.id)
    or exists (select 1 from public.subscriptions s where s.batch_id = b.id) as in_use
from public.batches b;

create view public.class_booking_overview with (security_invoker = true) as
select cb.*,
  m.full_name as member_name, coalesce(m.member_code, m.enquiry_code) as client_code, m.country_code as member_country_code,
  m.phone as member_phone, m.email as member_email, m.gender as member_gender,
  b.batch_code, b.name as batch_name, coalesce(cs.title, b.name) as class_name,
  coalesce(cs.start_time, b.start_time) as start_time, coalesce(cs.end_time, b.end_time) as end_time, b.days, b.service_ids,
  coalesce(cs.trainer_ids, b.trainer_ids) as trainer_ids,
  (select string_agg(st.full_name, ', ' order by st.full_name) from public.staff st where st.id = any (coalesce(cs.trainer_ids, b.trainer_ids))) as trainer_names,
  (select string_agg(coalesce(sv.custom_name, sv.name), ', ' order by sv.sort) from public.services sv where sv.id = any (b.service_ids)) as service_names,
  p.name as plan_name, s.end_date as subscription_end_date, case when s.id is null then null else app.payment_status(s.id) end as payment_status,
  case when s.id is null then null else app.subscription_state(s) end as subscription_state,
  bb.full_name as booked_by_name, cbn.full_name as cancelled_by_name, dbn.full_name as deleted_by_name,
  a.check_in, a.check_out,
  case when cb.deleted_at is not null then 'deleted' when cb.cancelled_at is not null then 'cancelled'
       when cb.status = 'waiting' then 'pending' when cb.status = 'rejected' then 'rejected'
       when cb.from_waiting_list then 'approved' else 'booked' end as booking_state
from public.class_bookings cb
join public.members m on m.id = cb.member_id
join public.batches b on b.id = cb.batch_id
left join public.class_sessions cs on cs.batch_id = cb.batch_id and cs.class_date = cb.class_date
left join public.subscriptions s on s.id = cb.subscription_id
left join public.plans p on p.id = s.plan_id
left join public.staff bb on bb.id = cb.booked_by
left join public.staff cbn on cbn.id = cb.cancelled_by
left join public.staff dbn on dbn.id = cb.deleted_by
left join public.attendance a on a.id = cb.attendance_id;

create view public.class_feedback_overview with (security_invoker = true) as
select f.*, m.full_name as member_name, coalesce(m.member_code, m.enquiry_code) as client_code,
  b.name as batch_name, b.batch_code, b.service_ids, coalesce(cs.title, b.name) as class_name,
  coalesce(cs.trainer_ids, b.trainer_ids) as trainer_ids,
  (select string_agg(st.full_name, ', ' order by st.full_name) from public.staff st where st.id = any (coalesce(cs.trainer_ids, b.trainer_ids))) as trainer_names,
  (select string_agg(coalesce(sv.custom_name, sv.name), ', ' order by sv.sort) from public.services sv where sv.id = any (b.service_ids)) as service_names
from public.class_feedback f
join public.members m on m.id = f.member_id
join public.batches b on b.id = f.batch_id
left join public.class_sessions cs on cs.batch_id = f.batch_id and cs.class_date = f.class_date;

-- Every check-in with the client, the batch and the plan (Client Attendance, Batchwise Attendance).
create view public.checkin_overview with (security_invoker = true) as
select a.*, m.full_name as member_name, coalesce(m.member_code, m.enquiry_code) as client_code, m.country_code as member_country_code,
  m.phone as member_phone, m.email as member_email, m.gender as member_gender, m.level as member_level, m.photo_url as member_photo,
  case when m.date_of_birth is null then null else extract(year from age(a.date, m.date_of_birth))::int end as member_age,
  extract(hour from a.check_in at time zone st.timezone)::int as checkin_hour,
  b.name as batch_name, b.batch_code, b.service_ids as batch_service_ids,
  (select string_agg(x.full_name, ', ' order by x.full_name) from public.staff x where x.id = any (b.trainer_ids)) as conducted_by,
  (select string_agg(coalesce(sv.custom_name, sv.name), ', ' order by sv.sort) from public.services sv where sv.id = any (b.service_ids)) as batch_service_names,
  p.id as plan_id, p.name as plan_name, p.service_ids as plan_service_ids, s.end_date as subscription_end_date,
  case when s.id is null then null else app.payment_status(s.id) end as payment_status,
  case when s.id is null then null else app.subscription_state(s) end as subscription_state,
  tr.full_name as trainer_name
from public.attendance a
join public.members m on m.id = a.member_id
join public.studios st on st.id = a.studio_id
left join public.batches b on b.id = a.batch_id
left join public.subscriptions s on s.id = a.subscription_id
left join public.plans p on p.id = s.plan_id
left join public.staff tr on tr.id = a.trainer_id;

create view public.program_overview with (security_invoker = true) as
select pr.*,
  (select string_agg(st.full_name, ', ' order by st.full_name) from public.staff st where st.id = any (pr.trainer_ids)) as trainer_names,
  (select count(*) from public.program_attendance pa where pa.program_id = pr.id)::int as attendance_count
from public.programs pr;

create view public.program_attendance_overview with (security_invoker = true) as
select pa.*, pr.name as program_name, pr.meeting_link, pr.start_time, pr.end_time,
  m.full_name as member_name, coalesce(m.member_code, m.enquiry_code) as client_code, m.country_code as member_country_code,
  m.phone as member_phone, m.gender as member_gender
from public.program_attendance pa
join public.programs pr on pr.id = pa.program_id
join public.members m on m.id = pa.member_id;

create view public.appointment_overview with (security_invoker = true) as
select ap.*, m.full_name as member_name, coalesce(m.member_code, m.enquiry_code) as client_code, m.kind as member_kind,
  m.country_code as member_country_code, m.phone as member_phone,
  h.full_name as handled_by_name, h.photo_url as handled_by_photo, cb.full_name as created_by_name,
  b.name as batch_name
from public.appointments ap
join public.members m on m.id = ap.member_id
left join public.staff h on h.id = ap.handled_by
left join public.staff cb on cb.id = ap.created_by
left join public.batches b on b.id = ap.batch_id;

create view public.staff_attendance_overview with (security_invoker = true) as
select sa.*, s.full_name as staff_name, s.staff_code, s.role::text as staff_role, mb.full_name as marked_by_name
from public.staff_attendance sa
join public.staff s on s.id = sa.staff_id
left join public.staff mb on mb.id = sa.marked_by;

-- ---------------------------------------------------------------------------
-- Public pictures (batch banners; gallery and banners later): "studio-media" bucket,
-- readable by the apps, written by owner and front desk. Paths: <studio>/<folder>/<file>.
-- ---------------------------------------------------------------------------
do $$
begin
  if to_regclass('storage.buckets') is null then return; end if;
  insert into storage.buckets (id, name, public) values ('studio-media', 'studio-media', true) on conflict (id) do nothing;
  execute $p$ drop policy if exists studio_media_write on storage.objects $p$;
  execute $p$ create policy studio_media_write on storage.objects for insert to authenticated
    with check (bucket_id = 'studio-media' and app.is_desk((split_part(name, '/', 1))::uuid)) $p$;
  execute $p$ drop policy if exists studio_media_update on storage.objects $p$;
  execute $p$ create policy studio_media_update on storage.objects for update to authenticated
    using (bucket_id = 'studio-media' and app.is_desk((split_part(name, '/', 1))::uuid)) $p$;
  execute $p$ drop policy if exists studio_media_delete on storage.objects $p$;
  execute $p$ create policy studio_media_delete on storage.objects for delete to authenticated
    using (bucket_id = 'studio-media' and app.is_desk((split_part(name, '/', 1))::uuid)) $p$;
end $$;

-- ---------------------------------------------------------------------------
-- Grants: bookings change only through the functions above.
-- ---------------------------------------------------------------------------
create or replace procedure app.apply_grants()
language plpgsql as $$
begin
  grant usage on schema public to authenticated, service_role;
  grant select, insert, update, delete on all tables in schema public to authenticated;
  grant all on all tables in schema public to service_role;
  grant all on all sequences in schema public to authenticated, service_role;
  revoke all on all tables in schema public from anon;
  revoke execute on all functions in schema public from public, anon;
  grant execute on all functions in schema public to authenticated, service_role;
  revoke insert, update, delete on public.activity_log, public.receipt_changes, public.member_medical,
    public.attendance_deletions, public.class_bookings from authenticated;
end $$;
call app.apply_grants();

-- ===== 20261009000010_team.sql =====
-- Shaan Fitness app · 10. Team: staff, trainers, access control, targets, payroll; coupons and combo offers
-- YDL "Staff" (accounts, access control, targets), "Trainers" (trainers, client transformations,
-- leave requests), "Accounts › Payroll", "Memberships › Coupon / Combo Offer", holidays for payroll.

-- ---------------------------------------------------------------------------
-- Staff: YDL employee type (drives access control), shift time for late marks
-- ---------------------------------------------------------------------------
alter table public.staff
  add column access_type text check (access_type in
    ('owner', 'manager', 'floor_manager', 'admin', 'sales', 'front_desk_exec', 'helper', 'sales_manager', 'hr')),
  add column shift_start time,
  add column shift_end time,
  add column deleted_at timestamptz;
update public.staff set access_type = case role when 'owner' then 'owner' when 'front_desk' then 'front_desk_exec' end
where access_type is null and role in ('owner', 'front_desk');
-- One account per email and kind (the owner can also be a trainer with the same email).
create unique index staff_email_role_uq on public.staff (studio_id, lower(email), role) where deleted_at is null and email is not null;

-- YDL staff designations (an editable dropdown list).
insert into public.list_items (studio_id, list, label, sort)
select s.id, 'staff_designation', d.label, d.sort
from public.studios s cross join (values ('Sales Head', 1), ('Sales Executive', 2), ('Housekeeping', 3), ('Security', 4), ('Valet', 5),
  ('Team Owner', 6), ('Score Keeper', 7)) as d(label, sort)
where not exists (select 1 from public.list_items x where x.studio_id = s.id and x.list = 'staff_designation');

-- ---------------------------------------------------------------------------
-- Access control (YDL "Staff Accounts Access Control"): what each employee type may do.
-- Stored in studios.settings.access_control; until the owner saves it, Shaan Fitness's
-- own YDL settings (read on 9 Oct 2026) apply. The owner can always do everything.
-- ---------------------------------------------------------------------------
create or replace function app.default_access_control()
returns jsonb language sql immutable as $acl$ select '{"manager":{"enquiry":["add","edit","delete","change","view"],"members":["add","edit","delete","change","view"],"traffic_insight":["on"],"members_insight":["on"],"subscription_insight":["on"],"bounced_insight":["on"],"notices":["on"],"plans":["add","edit","delete"],"batches":["add","edit","delete","view","activate"],"programs":["add","edit","delete","view"],"program_attendance":["view"],"batch_attendance":["view"],"class_attendance":["view"],"class_capacity":["view"],"class_calendar":["view"],"customer_attendance":["delete"],"subscriptions":["add","edit_date","edit","delete","upgrade","transfer","freeze","extend","downgrade","edit_bill","billing_screen","cancel_payments","receipt_date","receipt_price","bill_rep","upgrade_amount"],"allow_edit_subscription":["on"],"allow_extend":["on"],"allow_freeze":["on"],"coupons":["on"],"broadcast":["on"],"transformations":["on"],"community":["on"],"trainers":["add","edit","view","leave"],"fitness_center":["add","edit","view"],"staff_accounts":["add","edit","view"],"targets":["add","edit","delete","view_listing","view_page"],"rules":["on"],"feedback":["on"],"transfer_client":["on"],"biometric":["on"],"dashboard_cards":["today","month","year","balance","active_gym","active_pt","expired_gym","expired_pt","open_enquiries","active_members"]},"floor_manager":{"enquiry":["add","view"],"members":["add","edit","change","view"],"traffic_insight":["on"],"members_insight":["on"],"subscription_insight":["on"],"bounced_insight":["on"],"batches":["add","edit","delete","view","activate"],"programs":["add","edit","delete","view"],"program_attendance":["view"],"batch_attendance":["view"],"class_attendance":["view"],"class_capacity":["view"],"class_calendar":["view"],"customer_attendance":["delete"],"subscriptions":["add","edit","upgrade","freeze","downgrade","billing_screen","cancel_payments","receipt_price","upgrade_amount"],"allow_edit_subscription":["on"],"allow_extend":["on"],"allow_freeze":["on"],"coupons":["on"],"trainers":["add","view","leave"],"fitness_center":["edit","view"],"staff_accounts":["edit","view"],"targets":["add","edit","delete","view_listing","view_page"],"biometric":["on"],"dashboard_cards":["today","month","year","balance","active_gym","active_pt","expired_gym","expired_pt","open_enquiries","active_members"]},"front_desk_exec":{"enquiry":["add","view"],"members":["add","edit","change","view"],"traffic_insight":["on"],"members_insight":["on"],"subscription_insight":["on"],"bounced_insight":["on"],"batches":["add","edit","delete","view","activate"],"programs":["add","edit","delete","view"],"program_attendance":["view"],"batch_attendance":["view"],"class_attendance":["view"],"class_capacity":["view"],"class_calendar":["view"],"customer_attendance":["delete"],"subscriptions":["add","edit_date","edit","upgrade","freeze","billing_screen","receipt_date","receipt_price","upgrade_amount"],"allow_edit_subscription":["on"],"allow_extend":["on"],"allow_freeze":["on"],"trainers":["add","view","leave"],"fitness_center":["edit","view"],"staff_accounts":["edit","view"],"targets":["add","edit","delete","view_listing","view_page"],"dashboard_cards":["today","month","year","balance","active_gym","active_pt","expired_gym","expired_pt","open_enquiries","active_members"]},"sales":{"enquiry":["add","view"],"members":["add","edit","change","view"],"traffic_insight":["on"],"members_insight":["on"],"subscription_insight":["on"],"bounced_insight":["on"],"batches":["add","edit","delete","view","activate"],"programs":["add","edit","delete","view"],"program_attendance":["view"],"batch_attendance":["view"],"class_attendance":["view"],"class_capacity":["view"],"class_calendar":["view"],"customer_attendance":["delete"],"subscriptions":["add","edit","upgrade","freeze","downgrade","billing_screen","cancel_payments","receipt_price","upgrade_amount"],"allow_edit_subscription":["on"],"allow_extend":["on"],"allow_freeze":["on"],"coupons":["on"],"trainers":["add","view","leave"],"fitness_center":["edit","view"],"staff_accounts":["edit","view"],"targets":["add","edit","delete","view_listing","view_page"],"dashboard_cards":["today","month","year","balance","active_gym","active_pt","expired_gym","expired_pt","open_enquiries","active_members"]},"helper":{"enquiry":["add","view"],"members":["add","edit","change","view"],"traffic_insight":["on"],"members_insight":["on"],"subscription_insight":["on"],"bounced_insight":["on"],"batches":["add","edit","delete","view","activate"],"programs":["add","edit","delete","view"],"program_attendance":["view"],"batch_attendance":["view"],"class_attendance":["view"],"class_capacity":["view"],"class_calendar":["view"],"customer_attendance":["delete"],"subscriptions":["add","edit","upgrade","freeze","downgrade","billing_screen","cancel_payments","receipt_price","upgrade_amount"],"allow_edit_subscription":["on"],"allow_extend":["on"],"allow_freeze":["on"],"coupons":["on"],"trainers":["add","view","leave"],"fitness_center":["edit","view"],"staff_accounts":["edit","view"],"targets":["add","edit","delete","view_listing","view_page"],"dashboard_cards":["today","month","year","balance","active_gym","active_pt","expired_gym","expired_pt","open_enquiries","active_members"]},"sales_manager":{"enquiry":["add","view"],"members":["add","edit","change","view"],"traffic_insight":["on"],"members_insight":["on"],"subscription_insight":["on"],"bounced_insight":["on"],"batches":["add","edit","delete","view","activate"],"programs":["add","edit","delete","view"],"program_attendance":["view"],"batch_attendance":["view"],"class_attendance":["view"],"class_capacity":["view"],"class_calendar":["view"],"customer_attendance":["delete"],"subscriptions":["add","edit","upgrade","freeze","downgrade","billing_screen","cancel_payments","receipt_price","upgrade_amount"],"allow_edit_subscription":["on"],"allow_extend":["on"],"allow_freeze":["on"],"coupons":["on"],"trainers":["add","view","leave"],"fitness_center":["edit","view"],"staff_accounts":["edit","view"],"targets":["add","edit","delete","view_listing","view_page"],"dashboard_cards":["today","month","year","balance","active_gym","active_pt","expired_gym","expired_pt","open_enquiries","active_members"]},"admin":{"enquiry":["add","edit","delete","change","view"],"members":["add","edit","delete","change","view"],"traffic_insight":["on"],"members_insight":["on"],"subscription_insight":["on"],"bounced_insight":["on"],"notices":["on"],"plans":["add","edit","delete"],"batches":["add","edit","delete","view","activate"],"programs":["add","edit","delete","view"],"program_attendance":["view"],"batch_attendance":["view"],"class_attendance":["view"],"class_capacity":["view"],"class_calendar":["view"],"customer_attendance":["delete"],"subscriptions":["add","edit_date","edit","delete","upgrade","transfer","freeze","extend","downgrade","edit_bill","billing_screen","cancel_payments","receipt_date","receipt_price","upgrade_amount"],"allow_edit_subscription":["on"],"allow_extend":["on"],"allow_freeze":["on"],"coupons":["on"],"broadcast":["on"],"transformations":["on"],"community":["on"],"trainers":["add","edit","view","leave"],"fitness_center":["add","edit","view"],"staff_accounts":["add","edit","view"],"targets":["add","edit","delete","view_listing","view_page"],"rules":["on"],"feedback":["on"],"transfer_client":["on"],"biometric":["on"],"dashboard_cards":["today","month","year","balance","active_gym","active_pt","expired_gym","expired_pt","open_enquiries","active_members"]},"hr":{"enquiry":["add","edit","delete","change","view"],"members":["add","edit","delete","change","view"],"traffic_insight":["on"],"members_insight":["on"],"subscription_insight":["on"],"bounced_insight":["on"],"notices":["on"],"plans":["add","edit","delete"],"batches":["add","edit","delete","view","activate"],"programs":["add","edit","delete","view"],"program_attendance":["view"],"batch_attendance":["view"],"class_attendance":["view"],"class_capacity":["view"],"class_calendar":["view"],"customer_attendance":["delete"],"subscriptions":["add","edit_date","edit","delete","upgrade","transfer","freeze","extend","downgrade","edit_bill","billing_screen","cancel_payments","receipt_date","receipt_price","upgrade_amount"],"allow_edit_subscription":["on"],"allow_extend":["on"],"allow_freeze":["on"],"coupons":["on"],"broadcast":["on"],"transformations":["on"],"community":["on"],"trainers":["add","edit","view","leave"],"fitness_center":["add","edit","view"],"staff_accounts":["add","edit","view"],"targets":["add","edit","delete","view_listing","view_page"],"rules":["on"],"feedback":["on"],"transfer_client":["on"],"biometric":["on"],"dashboard_cards":["today","month","year","balance","active_gym","active_pt","expired_gym","expired_pt","open_enquiries","active_members"]},"nav_off":{"admin":["Traffic Analysis","Members Analysis","Enquiry FollowUp Stage Analysis","Collection Analysis","Subscriptions Analysis","Renewal Analysis","Follow up Analysis","Conversion Analysis","Enquiry Analysis","Enquiry Conversion Report","Expense Analysis","Profit & Loss Analysis","Billing Analysis","Sales Leaderboard","Daily Collection Analysis","PT Analysis","Leaderboard","Revenue Forecast","Weight Loss Analysis","Lead Source Analysis","Collection Report","Receipt Register","Subscriptions Register","Cash Register","Session Register","Recorded Session Register","Deleted Session Register","Coupon Code Register","Expired Membership Register","Expired Session Register","Balance Due Register","TAX Register","Write Off Register","Deleted Subscription Register","Trial Register","Cancel Subscription Register","Transfer Register","Freeze Register","Upgrade Register","Extension Register","Downgrade Register","Course Orders","Receipt Register Log","Recurring Payments Register","Classes Point deduction on Booking"],"hr":["Traffic Analysis","Members Analysis","Enquiry FollowUp Stage Analysis","Collection Analysis","Subscriptions Analysis","Renewal Analysis","Follow up Analysis","Conversion Analysis","Enquiry Analysis","Enquiry Conversion Report","Expense Analysis","Profit & Loss Analysis","Billing Analysis","Sales Leaderboard","Daily Collection Analysis","PT Analysis","Leaderboard","Revenue Forecast","Weight Loss Analysis","Lead Source Analysis","Collection Report","Receipt Register","Subscriptions Register","Cash Register","Session Register","Recorded Session Register","Deleted Session Register","Coupon Code Register","Expired Membership Register","Expired Session Register","Balance Due Register","TAX Register","Write Off Register","Deleted Subscription Register","Trial Register","Cancel Subscription Register","Transfer Register","Freeze Register","Upgrade Register","Extension Register","Downgrade Register","Course Orders","Receipt Register Log","Recurring Payments Register","Classes Point deduction on Booking"]}}'::jsonb $acl$;

create or replace function app.access_control(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce((select s.settings->'access_control' from public.studios s where s.id = p_studio), app.default_access_control());
$$;

-- True when the signed-in person may do p_sub of p_key ('on' for single switches).
create or replace function app.can(p_studio uuid, p_key text, p_sub text default 'on')
returns boolean language sql stable security definer set search_path = '' as $$
  select app.is_owner(p_studio) or exists (
    select 1 from public.staff s
    where s.studio_id = p_studio and s.user_id = (select auth.uid()) and s.active and s.deleted_at is null and s.role = 'front_desk'
      and coalesce(app.access_control(p_studio) -> coalesce(s.access_type, 'front_desk_exec') -> p_key, '[]'::jsonb) ? p_sub
  );
$$;

create or replace function app.require(p_studio uuid, p_key text, p_sub text, p_what text)
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.can(p_studio, p_key, p_sub) then raise exception 'You don''t have permission to %. Ask the owner (Staff › Staff Access Control).', p_what; end if;
end $$;

-- The signed-in staff member's rights, for the app to show or hide pages and buttons.
create or replace function public.my_access(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case
    when app.is_owner(p_studio) then jsonb_build_object('owner', true)
    else jsonb_build_object('owner', false, 'type', s.access_type,
      'rights', coalesce(app.access_control(p_studio) -> coalesce(s.access_type, 'front_desk_exec'), '{}'::jsonb),
      'nav_off', coalesce(app.access_control(p_studio) -> 'nav_off' -> coalesce(s.access_type, 'front_desk_exec'), '[]'::jsonb))
  end
  from (select 1) x left join public.staff s
    on s.studio_id = p_studio and s.user_id = (select auth.uid()) and s.active and s.deleted_at is null and s.role = 'front_desk';
$$;

-- The owner saves the matrix.
create or replace function public.save_access_control(p_studio uuid, p_acl jsonb)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change access control'; end if;
  if jsonb_typeof(p_acl) <> 'object' then raise exception 'Access control must be an object'; end if;
  update public.studios set settings = jsonb_set(settings, '{access_control}', p_acl, true) where id = p_studio;
end $$;

grant execute on function app.default_access_control(), app.access_control(uuid), app.can(uuid, text, text),
  app.require(uuid, text, text, text) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Plans, coupons, combo offers, batches, programs follow access control
-- ---------------------------------------------------------------------------
drop policy plans_owner on public.plans;
create policy plans_add on public.plans for insert to authenticated with check (app.can(studio_id, 'plans', 'add'));
create policy plans_edit on public.plans for update to authenticated using (app.can(studio_id, 'plans', 'edit')) with check (app.can(studio_id, 'plans', 'edit'));
create policy plans_delete on public.plans for delete to authenticated using (app.can(studio_id, 'plans', 'delete'));

drop policy coupons_owner on public.coupons;
create policy coupons_manage on public.coupons for all to authenticated using (app.can(studio_id, 'coupons')) with check (app.can(studio_id, 'coupons'));
create trigger coupons_created_by before insert on public.coupons for each row execute function app.fill_created_by();
alter table public.coupons add constraint coupons_name_check check (length(trim(name)) > 0),
  add constraint coupons_code_check check (code ~ '^[A-Za-z0-9_-]{2,30}$');
create unique index coupons_code_ci on public.coupons (studio_id, upper(code));

alter table public.combo_offers add column plan_prices jsonb not null default '{}'::jsonb;
alter table public.combo_offers add constraint combo_offers_name_check check (length(trim(name)) > 0);
drop policy combos_owner on public.combo_offers;
create policy combos_manage on public.combo_offers for all to authenticated using (app.can(studio_id, 'plans', 'add')) with check (app.can(studio_id, 'plans', 'add'));
create trigger combo_offers_created_by before insert on public.combo_offers for each row execute function app.fill_created_by();

drop policy batches_desk on public.batches;
create policy batches_add on public.batches for insert to authenticated with check (app.can(studio_id, 'batches', 'add'));
create policy batches_edit on public.batches for update to authenticated
  using (app.can(studio_id, 'batches', 'edit') or app.can(studio_id, 'batches', 'activate'))
  with check (app.can(studio_id, 'batches', 'edit') or app.can(studio_id, 'batches', 'activate'));
create policy batches_delete on public.batches for delete to authenticated using (app.can(studio_id, 'batches', 'delete'));

drop policy programs_desk on public.programs;
create policy programs_add on public.programs for insert to authenticated with check (app.can(studio_id, 'programs', 'add'));
create policy programs_edit on public.programs for update to authenticated using (app.can(studio_id, 'programs', 'edit')) with check (app.can(studio_id, 'programs', 'edit'));
create policy programs_delete on public.programs for delete to authenticated using (app.can(studio_id, 'programs', 'delete'));

-- ---------------------------------------------------------------------------
-- Staff and trainer accounts
-- ---------------------------------------------------------------------------
drop policy staff_owner_insert on public.staff;
drop policy staff_owner_update on public.staff;
create policy staff_desk_insert on public.staff for insert to authenticated with check (app.is_desk(studio_id));
create policy staff_desk_update on public.staff for update to authenticated using (app.is_desk(studio_id)) with check (app.is_desk(studio_id));

-- Who may add or change which account. Runs as the caller, so the database's own
-- functions (which check rights themselves) are not stopped here.
create or replace function app.guard_staff()
returns trigger language plpgsql set search_path = '' as $$
begin
  if current_user::text <> 'authenticated' or app.is_owner(new.studio_id) then return new; end if;
  if new.role in ('owner', 'doctor') or new.access_type = 'owner' or (tg_op = 'UPDATE' and old.role in ('owner', 'doctor')) then
    raise exception 'Only the owner can add or change owner and doctor accounts';
  end if;
  if tg_op = 'INSERT' then
    perform app.require(new.studio_id, case when new.role = 'coach' then 'trainers' else 'staff_accounts' end, 'add',
      case when new.role = 'coach' then 'add trainers' else 'add staff accounts' end);
    if new.user_id is not null then raise exception 'Logins are linked automatically'; end if;
  else
    perform app.require(new.studio_id, case when new.role = 'coach' then 'trainers' else 'staff_accounts' end, 'edit',
      case when new.role = 'coach' then 'edit trainers' else 'edit staff accounts' end);
    if new.user_id is distinct from old.user_id then raise exception 'Logins are linked automatically'; end if;
    if old.user_id = (select auth.uid()) and (new.permissions is distinct from old.permissions or new.access_type is distinct from old.access_type
        or new.role is distinct from old.role or new.active is distinct from old.active) then
      raise exception 'You can''t change your own access';
    end if;
    if new.role is distinct from old.role then raise exception 'A staff account can''t become a trainer (add a trainer instead)'; end if;
  end if;
  return new;
end $$;
create trigger staff_guard before insert or update on public.staff for each row execute function app.guard_staff();

-- Link a login that already exists (same email or mobile) to a staff record.
create or replace function public.link_staff_login(p_staff uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare s public.staff; v_user uuid;
begin
  select * into s from public.staff where id = p_staff;
  if s.id is null or not app.is_desk(s.studio_id) then raise exception 'Staff not found'; end if;
  if s.user_id is not null then return true; end if;
  select u.id into v_user from auth.users u
  where (s.email is not null and lower(u.email) = lower(s.email))
     or (u.phone is not null and (app.same_phone(s.country_code || coalesce(s.phone, ''), u.phone) or app.same_phone(s.phone, u.phone)))
  order by u.created_at limit 1;
  if v_user is null then return false; end if;
  update public.staff set user_id = v_user where id = s.id;
  return true;
end $$;

-- Manual check-in and check-out times (YDL "Add Check In & Check Out Time").
create or replace function public.staff_add_time(p_staff uuid, p_in timestamptz, p_out timestamptz)
returns uuid language plpgsql security definer set search_path = '' as $$
declare s public.staff; v_id uuid; v_tz text;
begin
  select * into s from public.staff where id = p_staff and deleted_at is null;
  if s.id is null then raise exception 'Staff not found'; end if;
  perform app.require(s.studio_id, case when s.role = 'coach' then 'trainers' else 'staff_accounts' end, 'view', 'mark attendance');
  if p_in is null then raise exception 'Enter the check in date and time'; end if;
  if p_out is not null and p_out < p_in then raise exception 'Check out is before check in'; end if;
  if p_in > now() + interval '5 minutes' then raise exception 'Check in can''t be in the future'; end if;
  select st.timezone into v_tz from public.studios st where st.id = s.studio_id;
  insert into public.staff_attendance (studio_id, staff_id, date, check_in, check_out, source, marked_by)
  values (s.studio_id, s.id, (p_in at time zone coalesce(v_tz, 'Asia/Kolkata'))::date, p_in, p_out, 'manual', app.my_staff_id(s.studio_id))
  returning id into v_id;
  return v_id;
end $$;

-- Delete a trainer or staff account, moving their clients and work to someone else first
-- (YDL "Delete & Migrate"). The record is kept, marked deleted, so old bills keep the name.
create or replace function public.delete_staff(p_staff uuid, p_to uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare s public.staff; t public.staff;
begin
  select * into s from public.staff where id = p_staff and deleted_at is null;
  if s.id is null then raise exception 'Staff not found'; end if;
  if not app.is_owner(s.studio_id) then raise exception 'Only the owner can delete trainers and staff'; end if;
  if s.role = 'owner' and (select count(*) from public.staff x where x.studio_id = s.studio_id and x.role = 'owner' and x.active and x.deleted_at is null) <= 1 then
    raise exception 'The last owner can''t be deleted';
  end if;
  if s.user_id = (select auth.uid()) and s.role = 'owner' then raise exception 'You can''t delete your own owner account'; end if;
  if p_to is not null then
    select * into t from public.staff where id = p_to and studio_id = s.studio_id and active and deleted_at is null;
    if t.id is null or t.id = s.id then raise exception 'Choose who takes over'; end if;
    update public.members set trainer_id = t.id where trainer_id = s.id;
    update public.members set added_by = t.id where added_by = s.id;
    update public.subscriptions set trainer_id = t.id where trainer_id = s.id and status = 'live' and deleted_at is null and cancelled_at is null;
    update public.subscriptions set client_rep_id = t.id where client_rep_id = s.id and status = 'live' and deleted_at is null and cancelled_at is null;
    update public.batches set trainer_ids = array_append(array_remove(trainer_ids, s.id), t.id) where s.id = any (trainer_ids) and not (t.id = any (trainer_ids));
    update public.batches set trainer_ids = array_remove(trainer_ids, s.id) where s.id = any (trainer_ids);
    update public.programs set trainer_ids = array_append(array_remove(trainer_ids, s.id), t.id) where s.id = any (trainer_ids) and not (t.id = any (trainer_ids));
    update public.programs set trainer_ids = array_remove(trainer_ids, s.id) where s.id = any (trainer_ids);
    update public.follow_ups set assigned_to = t.id where assigned_to = s.id and status = 'open';
    update public.appointments set handled_by = t.id where handled_by = s.id and appointment_date >= app.today(s.studio_id) and status = 'open';
    update public.care_team set staff_id = t.id where staff_id = s.id
      and not exists (select 1 from public.care_team c2 where c2.member_id = care_team.member_id and c2.staff_id = t.id);
  end if;
  update public.staff set active = false, deleted_at = now(), user_id = null where id = s.id;
end $$;

-- ---------------------------------------------------------------------------
-- Client transformations (shown in the member app). Clients' consent is required.
-- ---------------------------------------------------------------------------
create table public.transformations (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  image_url text,
  client_name text not null check (length(trim(client_name)) > 0),
  member_id uuid references public.members(id) on delete set null,
  period_value int not null check (period_value > 0),
  period_unit text not null default 'months' check (period_unit in ('days', 'weeks', 'months', 'years')),
  trainer_id uuid references public.staff(id) on delete set null,
  title text not null check (length(trim(title)) > 0),
  description text not null check (length(trim(description)) > 0),
  consent boolean not null default false check (consent),
  show_in_app boolean not null default true,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create index transformations_studio_idx on public.transformations (studio_id, created_at desc);
create trigger transformations_created_by before insert on public.transformations for each row execute function app.fill_created_by();
create trigger transformations_log after update or delete on public.transformations for each row execute function app.log_activity();

-- ---------------------------------------------------------------------------
-- Leave requests (YDL "Trainer Leave Requests")
-- ---------------------------------------------------------------------------
create table public.leave_requests (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  staff_id uuid not null references public.staff(id) on delete cascade,
  start_date date not null,
  end_date date not null,
  mode text not null default 'full' check (mode in ('full', 'morning_half', 'evening_half')),
  days numeric(5,1) generated always as ((end_date - start_date + 1) * case when mode = 'full' then 1 else 0.5 end) stored,
  paid boolean,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  reason text,
  cancelled boolean not null default false,
  decided_by uuid references public.staff(id) on delete set null,
  decided_at timestamptz,
  created_at timestamptz not null default now(),
  check (end_date >= start_date)
);
create index leave_requests_studio_idx on public.leave_requests (studio_id, start_date);
create trigger leave_requests_log after update or delete on public.leave_requests for each row execute function app.log_activity();

create or replace function public.decide_leave(p_ids uuid[], p_status text, p_paid boolean default null)
returns int language plpgsql security definer set search_path = '' as $$
declare l public.leave_requests; v_n int = 0;
begin
  if p_status not in ('approved', 'rejected') then raise exception 'Approve or reject'; end if;
  for l in select * from public.leave_requests where id = any (p_ids) for update loop
    perform app.require(l.studio_id, 'trainers', 'leave', 'decide leave requests');
    if l.cancelled then continue; end if;
    update public.leave_requests set status = p_status, paid = case when p_status = 'approved' then coalesce(p_paid, false) end,
      decided_by = app.my_staff_id(l.studio_id), decided_at = now() where id = l.id;
    v_n = v_n + 1;
  end loop;
  return v_n;
end $$;

create or replace function public.cancel_leave(p_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare l public.leave_requests;
begin
  select * into l from public.leave_requests where id = p_id;
  if l.id is null or not (l.staff_id in (select app.my_staff_ids()) or app.can(l.studio_id, 'trainers', 'leave')) then raise exception 'Leave request not found'; end if;
  update public.leave_requests set cancelled = true where id = l.id;
end $$;

-- ---------------------------------------------------------------------------
-- Staff/Trainer targets with up to five commission slabs (YDL "Staff/Trainer Target")
-- ---------------------------------------------------------------------------
create table public.staff_targets (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  staff_id uuid not null references public.staff(id) on delete cascade,
  year smallint not null check (year between 2020 and 2100),
  month smallint not null check (month between 1 and 12),
  target_type text check (target_type in ('pt', 'general', 'both', 'new_pt', 'new_general', 'renew_pt', 'renew_general')),
  commission_type text check (commission_type in ('flat', 'percentage')),
  tiers jsonb not null default '[]'::jsonb check (jsonb_typeof(tiers) = 'array' and jsonb_array_length(tiers) between 1 and 5),
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create unique index staff_targets_once on public.staff_targets (staff_id, year, month, coalesce(target_type, ''));
create trigger staff_targets_created_by before insert on public.staff_targets for each row execute function app.fill_created_by();
create trigger staff_targets_log after update or delete on public.staff_targets for each row execute function app.log_activity();

-- Sales that count for a target: bills where the person is the bill rep or the trainer, that month.
create or replace function app.target_sales(t public.staff_targets)
returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce(sum(s.net_amount), 0)
  from public.subscriptions s
  where s.studio_id = t.studio_id and s.deleted_at is null and s.cancelled_at is null and s.kind in ('gym', 'pt')
    and s.invoice_date >= make_date(t.year, t.month, 1) and s.invoice_date < (make_date(t.year, t.month, 1) + interval '1 month')::date
    and (s.bill_rep_id = t.staff_id or s.trainer_id = t.staff_id)
    and case t.target_type
      when 'pt' then s.kind = 'pt' when 'general' then s.kind = 'gym'
      when 'new_pt' then s.kind = 'pt' and not s.is_renewal when 'new_general' then s.kind = 'gym' and not s.is_renewal
      when 'renew_pt' then s.kind = 'pt' and s.is_renewal when 'renew_general' then s.kind = 'gym' and s.is_renewal
      else true end;
$$;

create view public.target_overview with (security_invoker = true) as
select t.*, s.full_name as staff_name, s.staff_code, s.role::text as staff_role, cb.full_name as created_by_name,
  ach.sales as achieved,
  (select max(i) from generate_series(1, jsonb_array_length(t.tiers)) i where ach.sales >= (t.tiers -> (i - 1) ->> 'target')::numeric) as tier_reached,
  coalesce((select case t.commission_type
      when 'percentage' then round(ach.sales * coalesce((t.tiers -> (i - 1) ->> 'commission')::numeric, 0) / 100, 2)
      else coalesce((t.tiers -> (i - 1) ->> 'commission')::numeric, 0) end
    from generate_series(1, jsonb_array_length(t.tiers)) i where ach.sales >= (t.tiers -> (i - 1) ->> 'target')::numeric
    order by i desc limit 1), 0) as commission_earned
from public.staff_targets t
join public.staff s on s.id = t.staff_id
left join public.staff cb on cb.id = t.created_by
cross join lateral (select app.target_sales(t) as sales) ach;

-- ---------------------------------------------------------------------------
-- Holidays (YDL "Fitness Center Holiday"; payroll counts declared holidays)
-- ---------------------------------------------------------------------------
create table public.holidays (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  event_date date not null,
  title text not null check (length(trim(title)) > 0),
  holiday_type text,
  audience text not null default 'customer',
  is_holiday boolean not null default true,
  send_wish boolean not null default false,
  wish_text text,
  active boolean not null default true,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create index holidays_studio_idx on public.holidays (studio_id, event_date);
create trigger holidays_created_by before insert on public.holidays for each row execute function app.fill_created_by();

-- ---------------------------------------------------------------------------
-- Payroll (YDL "Payroll Calculator" and "Payroll Register")
-- ---------------------------------------------------------------------------
create table public.payroll_entries (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  staff_id uuid not null references public.staff(id) on delete cascade,
  from_date date not null,
  to_date date not null,
  paid_date date not null,
  paid_days numeric(5,1) not null default 0,
  present_days int not null default 0,
  absent_days numeric(5,1) not null default 0,
  late_days int not null default 0,
  paid_leaves numeric(5,1) not null default 0,
  holidays int not null default 0,
  basic_salary numeric(12,2) not null default 0,
  pt_commission numeric(12,2) not null default 0,
  sales_commission numeric(12,2) not null default 0,
  bonus numeric(12,2) not null default 0,
  deduction numeric(12,2) not null default 0,
  payable numeric(12,2) not null default 0,
  mode text,
  expense_id uuid references public.expenses(id) on delete set null,
  note text,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  check (to_date >= from_date)
);
create index payroll_entries_studio_idx on public.payroll_entries (studio_id, from_date);
create trigger payroll_entries_log after update or delete on public.payroll_entries for each row execute function app.log_activity();

-- Everyone's pay for a period from attendance, leave, holidays, targets and pay settings.
-- Per-day rate = monthly pay ÷ calendar days in the period (weekly pay ÷ 7; daily pay as is).
create or replace function public.payroll_calculate(p_studio uuid, p_from date, p_to date)
returns table (staff_id uuid, full_name text, staff_code text, role text, pay_per text, basic_pay numeric, calendar_days int,
               working_days int, holidays int, present_days int, paid_leaves numeric, unpaid_leaves numeric, absent_days numeric,
               late_days int, paid_days numeric, basic_salary numeric, pt_commission numeric, sales_commission numeric,
               deduction numeric, payable numeric)
language plpgsql stable security definer set search_path = '' as $$
declare v_to date; v_tz text; v_tgrace int; v_sgrace int;
begin
  perform app.require(p_studio, 'payroll', 'view_calculator', 'see the payroll calculator');
  if p_to < p_from or p_to - p_from > 62 then raise exception 'Choose a period of up to two months'; end if;
  v_to = least(p_to, app.today(p_studio));
  select st.timezone, coalesce((st.settings->'payroll'->>'trainer_grace_minutes')::int, 0), coalesce((st.settings->'payroll'->>'staff_grace_minutes')::int, 0)
    into v_tz, v_tgrace, v_sgrace from public.studios st where st.id = p_studio;
  return query
  with base as (
    select s.*, coalesce(sp.basic_pay, 0) as pay, coalesce(sp.pay_per, 'month') as per, coalesce(sp.deduct_for_absent, false) as deduct,
      coalesce(sp.late_penalty, 0) as penalty
    from public.staff s left join public.staff_payroll sp on sp.staff_id = s.id
    where s.studio_id = p_studio and s.active and s.deleted_at is null and s.role in ('owner', 'front_desk', 'coach')
      and (s.role <> 'owner' or coalesce(sp.basic_pay, 0) > 0)
  ), calc as (
    select b.*,
      (p_to - p_from + 1) as cal,
      (select count(*) from generate_series(p_from, v_to, interval '1 day') g where extract(isodow from g)::smallint = any (b.working_days)
         and exists (select 1 from public.holidays h where h.studio_id = p_studio and h.active and h.is_holiday and h.event_date = g::date))::int as hol,
      (select count(*) from generate_series(p_from, v_to, interval '1 day') g where extract(isodow from g)::smallint = any (b.working_days)
         and not exists (select 1 from public.holidays h where h.studio_id = p_studio and h.active and h.is_holiday and h.event_date = g::date))::int as work,
      (select count(distinct a.date) from public.staff_attendance a where a.staff_id = b.id and a.date between p_from and v_to)::int as present,
      (select coalesce(sum((least(l.end_date, v_to) - greatest(l.start_date, p_from) + 1) * case when l.mode = 'full' then 1 else 0.5 end), 0)
         from public.leave_requests l where l.staff_id = b.id and l.status = 'approved' and not l.cancelled and l.paid
           and l.start_date <= v_to and l.end_date >= p_from) as pleave,
      (select coalesce(sum((least(l.end_date, v_to) - greatest(l.start_date, p_from) + 1) * case when l.mode = 'full' then 1 else 0.5 end), 0)
         from public.leave_requests l where l.staff_id = b.id and l.status = 'approved' and not l.cancelled and not coalesce(l.paid, false)
           and l.start_date <= v_to and l.end_date >= p_from) as uleave,
      (select count(*) from (select a.date, min(a.check_in) as first_in from public.staff_attendance a
          where a.staff_id = b.id and a.date between p_from and v_to group by a.date) d
        where b.shift_start is not null
          and (d.first_in at time zone coalesce(v_tz, 'Asia/Kolkata'))::time
              > b.shift_start + make_interval(mins => case when b.role = 'coach' then v_tgrace else v_sgrace end))::int as late,
      (select coalesce(sum(o.commission_earned), 0) from public.target_overview o where o.staff_id = b.id
         and make_date(o.year, o.month, 1) between date_trunc('month', p_from)::date and p_to and o.target_type in ('pt', 'new_pt', 'renew_pt')) as ptc,
      (select coalesce(sum(o.commission_earned), 0) from public.target_overview o where o.staff_id = b.id
         and make_date(o.year, o.month, 1) between date_trunc('month', p_from)::date and p_to and (o.target_type is null or o.target_type not in ('pt', 'new_pt', 'renew_pt'))) as salesc
    from base b
  ), fin as (
    select c.*, greatest(c.work - c.present - c.pleave, 0)::numeric as absent,
      case c.per when 'day' then c.pay when 'week' then c.pay / 7 else c.pay / greatest(c.cal, 1) end as per_day
    from calc c
  )
  select f.id, f.full_name, f.staff_code, f.role::text, f.per, f.pay, f.cal, f.work, f.hol, f.present, f.pleave, f.uleave, f.absent, f.late,
    (f.cal - f.absent)::numeric,
    round(case f.per when 'day' then f.pay * (f.present + f.pleave + f.hol) when 'week' then f.pay * f.cal / 7.0 else f.pay end, 2),
    round(f.ptc, 2), round(f.salesc, 2),
    round(case when f.per <> 'day' and f.deduct then f.per_day * f.absent else 0 end + f.penalty * f.late, 2),
    round(case f.per when 'day' then f.pay * (f.present + f.pleave + f.hol) when 'week' then f.pay * f.cal / 7.0 else f.pay end
      + f.ptc + f.salesc - (case when f.per <> 'day' and f.deduct then f.per_day * f.absent else 0 end + f.penalty * f.late), 2)
  from fin f
  order by f.role <> 'owner', f.full_name;
end $$;

-- Save calculated pay into the Payroll Register (and, if asked, as a Salary expense).
--   p: {from_date, to_date, paid_date, mode, as_expense, rows: [{staff_id, ...numbers, bonus, note}]}
create or replace function public.add_payroll(p_studio uuid, p jsonb)
returns int language plpgsql security definer set search_path = '' as $$
declare r jsonb; v_n int = 0; v_exp uuid; v_name text; v_pay numeric;
begin
  perform app.require(p_studio, 'payroll', 'add', 'add to the payroll register');
  for r in select * from jsonb_array_elements(p->'rows') loop
    select s.full_name into v_name from public.staff s where s.id = (r->>'staff_id')::uuid and s.studio_id = p_studio;
    if v_name is null then raise exception 'Staff not found'; end if;
    v_pay = coalesce((r->>'payable')::numeric, 0);
    v_exp = null;
    if coalesce((p->>'as_expense')::boolean, false) and v_pay > 0 then
      insert into public.expenses (studio_id, title, category, expense_date, payment_type, amount, gst_amount, final_amount, note, created_by)
      values (p_studio, 'Salary · ' || v_name || ' · ' || to_char((p->>'from_date')::date, 'Mon YYYY'), 'Salary',
              coalesce(nullif(p->>'paid_date', '')::date, app.today(p_studio)), coalesce(nullif(p->>'mode', ''), 'CASH'), v_pay, 0, v_pay,
              nullif(r->>'note', ''), app.my_staff_id(p_studio))
      returning id into v_exp;
    end if;
    insert into public.payroll_entries (studio_id, staff_id, from_date, to_date, paid_date, paid_days, present_days, absent_days, late_days,
      paid_leaves, holidays, basic_salary, pt_commission, sales_commission, bonus, deduction, payable, mode, expense_id, note, created_by)
    values (p_studio, (r->>'staff_id')::uuid, (p->>'from_date')::date, (p->>'to_date')::date, coalesce(nullif(p->>'paid_date', '')::date, app.today(p_studio)),
      coalesce((r->>'paid_days')::numeric, 0), coalesce((r->>'present_days')::int, 0), coalesce((r->>'absent_days')::numeric, 0),
      coalesce((r->>'late_days')::int, 0), coalesce((r->>'paid_leaves')::numeric, 0), coalesce((r->>'holidays')::int, 0),
      coalesce((r->>'basic_salary')::numeric, 0), coalesce((r->>'pt_commission')::numeric, 0), coalesce((r->>'sales_commission')::numeric, 0),
      coalesce((r->>'bonus')::numeric, 0), coalesce((r->>'deduction')::numeric, 0), v_pay, nullif(p->>'mode', ''), v_exp, nullif(r->>'note', ''),
      app.my_staff_id(p_studio));
    v_n = v_n + 1;
  end loop;
  return v_n;
end $$;

create or replace function public.save_payroll_settings(p_studio uuid, p_trainer_grace int, p_staff_grace int)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform app.require(p_studio, 'payroll', 'edit_settings', 'change payroll settings');
  if p_trainer_grace < 0 or p_staff_grace < 0 or p_trainer_grace > 240 or p_staff_grace > 240 then raise exception 'Grace period is 0 to 240 minutes'; end if;
  update public.studios set settings = jsonb_set(settings, '{payroll}', coalesce(settings->'payroll', '{}'::jsonb)
    || jsonb_build_object('trainer_grace_minutes', p_trainer_grace, 'staff_grace_minutes', p_staff_grace), true) where id = p_studio;
end $$;

create view public.payroll_entry_overview with (security_invoker = true) as
select pe.*, s.full_name as staff_name, s.staff_code, s.role::text as staff_role, cb.full_name as created_by_name
from public.payroll_entries pe
join public.staff s on s.id = pe.staff_id
left join public.staff cb on cb.id = pe.created_by;

-- ---------------------------------------------------------------------------
-- Subscriptions & Payments rights (YDL access control) checked where the change happens.
-- Only front-desk staff are checked; the owner can do everything.
-- ---------------------------------------------------------------------------
create or replace function app.is_limited_staff(p_studio uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select (select auth.uid()) is not null and not app.is_owner(p_studio) and app.has_role(p_studio, array['front_desk']::public.staff_role[]);
$$;

create or replace function app.guard_subscription_rights()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if not app.is_limited_staff(new.studio_id) then return new; end if;
  if tg_op = 'INSERT' then
    if new.previous_subscription_id is null then perform app.require(new.studio_id, 'subscriptions', 'add', 'add subscriptions'); end if;
    return new;
  end if;
  if (new.deleted_at is distinct from old.deleted_at or new.cancelled_at is distinct from old.cancelled_at) then
    perform app.require(new.studio_id, 'subscriptions', 'delete', 'delete or cancel subscriptions');
  end if;
  if new.selling_price is distinct from old.selling_price then perform app.require(new.studio_id, 'subscriptions', 'edit_bill', 'edit the bill amount'); end if;
  if new.start_date is distinct from old.start_date or new.base_end_date is distinct from old.base_end_date then
    perform app.require(new.studio_id, 'subscriptions', 'edit_date', 'edit subscription dates');
  end if;
  if new.bill_rep_id is distinct from old.bill_rep_id then perform app.require(new.studio_id, 'subscriptions', 'bill_rep', 'change the bill rep'); end if;
  if new.trainer_id is distinct from old.trainer_id or new.second_trainer_ids is distinct from old.second_trainer_ids or new.note is distinct from old.note
     or new.mark_used is distinct from old.mark_used then
    perform app.require(new.studio_id, 'subscriptions', 'edit', 'edit subscriptions');
    perform app.require(new.studio_id, 'allow_edit_subscription', 'on', 'edit subscriptions directly');
  end if;
  return new;
end $$;
create trigger subscriptions_rights before insert or update on public.subscriptions for each row execute function app.guard_subscription_rights();

create or replace function app.guard_change_rights()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if app.is_limited_staff(new.studio_id) then
    perform app.require(new.studio_id, 'subscriptions', new.kind, new.kind || ' subscriptions');
  end if;
  return new;
end $$;
create trigger subscription_changes_rights before insert on public.subscription_changes for each row execute function app.guard_change_rights();

-- Without "Allow Freeze" / "Allow Extension" a freeze or extension becomes a request for the owner, with no fee.
create or replace function app.guard_freeze_rights()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_key text = case tg_table_name when 'freezes' then 'freeze' else 'extend' end;
begin
  if not app.is_limited_staff(new.studio_id) then return new; end if;
  perform app.require(new.studio_id, 'subscriptions', v_key, case v_key when 'freeze' then 'freeze subscriptions' else 'extend subscriptions' end);
  if not app.can(new.studio_id, case v_key when 'freeze' then 'allow_freeze' else 'allow_extend' end) then
    if new.fee > 0 or new.payment_id is not null then
      raise exception 'Your % goes to the owner as a request, so it can''t take a fee. Leave the fee empty.', case v_key when 'freeze' then 'freeze' else 'extension' end;
    end if;
    new.status = 'requested';
    new.requested_by = (select auth.uid());
  end if;
  return new;
end $$;
create trigger freezes_rights before insert on public.freezes for each row execute function app.guard_freeze_rights();
create trigger extensions_rights before insert on public.extensions for each row execute function app.guard_freeze_rights();

-- The owner approves or rejects freeze and extension requests.
create or replace function public.decide_request(p_kind text, p_id uuid, p_approve boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare v_studio uuid;
begin
  if p_kind = 'freeze' then select studio_id into v_studio from public.freezes where id = p_id and status = 'requested';
  elsif p_kind = 'extension' then select studio_id into v_studio from public.extensions where id = p_id and status = 'requested';
  else raise exception 'Unknown request'; end if;
  if v_studio is null then raise exception 'Request not found'; end if;
  if not app.is_owner(v_studio) then raise exception 'Only the owner decides requests'; end if;
  if p_kind = 'freeze' then
    update public.freezes set status = case when p_approve then 'approved' else 'rejected' end, decided_by = app.my_staff_id(v_studio) where id = p_id;
  else
    update public.extensions set status = case when p_approve then 'approved' else 'rejected' end where id = p_id;
  end if;
end $$;

create or replace function app.guard_payment_rights()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if not app.is_limited_staff(new.studio_id) then return new; end if;
  if new.status = 'cancelled' and old.status <> 'cancelled' then perform app.require(new.studio_id, 'subscriptions', 'cancel_payments', 'cancel receipts'); end if;
  if new.receipt_date is distinct from old.receipt_date then perform app.require(new.studio_id, 'subscriptions', 'receipt_date', 'change receipt dates'); end if;
  if new.amount is distinct from old.amount then perform app.require(new.studio_id, 'subscriptions', 'receipt_price', 'change receipt amounts'); end if;
  return new;
end $$;
create trigger payments_rights before update on public.payments for each row execute function app.guard_payment_rights();

-- ---------------------------------------------------------------------------
-- Views
-- ---------------------------------------------------------------------------
create view public.staff_overview with (security_invoker = true) as
select s.*, (s.user_id is not null) as has_login,
  att.check_in as today_check_in, att.check_out as today_check_out,
  (select count(*) from public.members m where m.trainer_id = s.id and m.deleted_at is null)::int as client_count
from public.staff s
left join lateral (
  select a.check_in, a.check_out from public.staff_attendance a
  where a.staff_id = s.id and a.date = app.today(s.studio_id) order by a.check_in desc limit 1
) att on true
where s.deleted_at is null;

create view public.coupon_overview with (security_invoker = true) as
select c.*, coalesce(sv.custom_name, sv.name) as service_name, p.name as plan_name, m.full_name as member_name,
  coalesce(m.member_code, m.enquiry_code) as member_code, cb.full_name as created_by_name,
  (select count(*) from public.subscriptions s where s.coupon_id = c.id and s.deleted_at is null and s.cancelled_at is null)::int as used_count
from public.coupons c
left join public.services sv on sv.id = c.service_id
left join public.plans p on p.id = c.plan_id
left join public.members m on m.id = c.member_id
left join public.staff cb on cb.id = c.created_by;

create view public.transformation_overview with (security_invoker = true) as
select t.*, s.full_name as trainer_name, s.staff_code as trainer_code, s.photo_url as trainer_photo
from public.transformations t left join public.staff s on s.id = t.trainer_id;

create view public.leave_overview with (security_invoker = true) as
select l.*, s.full_name as staff_name, s.staff_code, s.role::text as staff_role, s.phone as staff_phone, s.email as staff_email,
  d.full_name as decided_by_name
from public.leave_requests l
join public.staff s on s.id = l.staff_id
left join public.staff d on d.id = l.decided_by;

-- ---------------------------------------------------------------------------
-- Access rules for the new tables
-- ---------------------------------------------------------------------------
alter table public.transformations enable row level security;
alter table public.leave_requests enable row level security;
alter table public.staff_targets enable row level security;
alter table public.holidays enable row level security;
alter table public.payroll_entries enable row level security;

create policy transformations_read on public.transformations for select to authenticated
  using (app.is_staff(studio_id) or (show_in_app and app.in_studio(studio_id)));
create policy transformations_manage on public.transformations for all to authenticated
  using (app.can(studio_id, 'transformations') or (trainer_id in (select app.my_staff_ids()) and app.has_role(studio_id, array['coach']::public.staff_role[])))
  with check (app.can(studio_id, 'transformations') or (trainer_id in (select app.my_staff_ids()) and app.has_role(studio_id, array['coach']::public.staff_role[])));

create policy leave_read on public.leave_requests for select to authenticated
  using (app.can(studio_id, 'trainers', 'leave') or staff_id in (select app.my_staff_ids()));
create policy leave_request on public.leave_requests for insert to authenticated
  with check (status = 'pending' and paid is null and decided_by is null
    and (staff_id in (select app.my_staff_ids()) or app.can(studio_id, 'trainers', 'leave')));

create policy targets_read on public.staff_targets for select to authenticated
  using (app.can(studio_id, 'targets', 'view_listing') or staff_id in (select app.my_staff_ids()));
create policy targets_add on public.staff_targets for insert to authenticated with check (app.can(studio_id, 'targets', 'add'));
create policy targets_edit on public.staff_targets for update to authenticated using (app.can(studio_id, 'targets', 'edit')) with check (app.can(studio_id, 'targets', 'edit'));
create policy targets_delete on public.staff_targets for delete to authenticated using (app.can(studio_id, 'targets', 'delete'));

create policy holidays_read on public.holidays for select to authenticated using (app.in_studio(studio_id));
create policy holidays_desk on public.holidays for all to authenticated using (app.is_desk(studio_id)) with check (app.is_desk(studio_id));

create policy payroll_read on public.payroll_entries for select to authenticated using (app.can(studio_id, 'payroll', 'view_register'));
create policy payroll_delete on public.payroll_entries for delete to authenticated using (app.can(studio_id, 'payroll', 'delete'));

-- ---------------------------------------------------------------------------
-- Grants: changes that go through the functions above stay read-only in the tables.
-- ---------------------------------------------------------------------------
create or replace procedure app.apply_grants()
language plpgsql as $$
begin
  grant usage on schema public to authenticated, service_role;
  grant select, insert, update, delete on all tables in schema public to authenticated;
  grant all on all tables in schema public to service_role;
  grant all on all sequences in schema public to authenticated, service_role;
  revoke all on all tables in schema public from anon;
  revoke execute on all functions in schema public from public, anon;
  grant execute on all functions in schema public to authenticated, service_role;
  revoke insert, update, delete on public.activity_log, public.receipt_changes, public.member_medical,
    public.attendance_deletions, public.class_bookings from authenticated;
  revoke insert, update on public.payroll_entries from authenticated;
  revoke update on public.leave_requests from authenticated;
end $$;
call app.apply_grants();

-- ===== 20261009000011_site.sql =====
-- Shaan Fitness app · 11. Website, joining and logins
-- One address for everything: the public website, the member and coach app, and the CRM.
--  * The website reads one safe summary (studio contact, plans, timings, coaches, consented
--    results). Never a member's or staff member's personal details.
--  * A login joins a staff or client record only by a verified email or mobile number.
--  * Someone who joins on the website becomes an enquiry with a follow-up for the front desk.

-- ---------------------------------------------------------------------------
-- Website settings (Settings › Website): words, links and what the site shows.
-- ---------------------------------------------------------------------------
create or replace function app.default_website()
returns jsonb language sql immutable as $$
  select '{
    "hero_title": null, "hero_text": null, "about": null, "hero_image_url": null,
    "opening_hours": null, "whatsapp": null, "instagram": null, "facebook": null, "youtube": null, "map_url": null,
    "show_prices": true, "show_timings": true, "show_trainers": true, "show_results": true
  }'::jsonb;
$$;

create or replace function public.save_website(p_studio uuid, p jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare v_web jsonb; v_s jsonb := coalesce(p->'studio', '{}'::jsonb); k text;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change the website'; end if;
  select coalesce(settings->'website', '{}'::jsonb) into v_web from public.studios where id = p_studio;
  for k in select jsonb_object_keys(app.default_website()) loop
    if (p->'website') ? k then
      v_web := v_web || jsonb_build_object(k, case
        when k like 'show_%' then to_jsonb(coalesce((p->'website'->>k)::boolean, true))
        else to_jsonb(nullif(left(trim(p->'website'->>k), 2000), '')) end);
    end if;
  end loop;
  if coalesce(v_web->>'map_url', '') <> '' and v_web->>'map_url' !~ '^https://' then raise exception 'The map link must start with https://'; end if;
  if coalesce(v_web->>'hero_image_url', '') <> '' and v_web->>'hero_image_url' !~ '^https://|^http://127\.0\.0\.1' then raise exception 'The picture link must start with https://'; end if;
  update public.studios set
    settings = jsonb_set(settings, '{website}', v_web),
    tag_line = case when v_s ? 'tag_line' then nullif(trim(v_s->>'tag_line'), '') else tag_line end,
    description = case when v_s ? 'description' then nullif(trim(v_s->>'description'), '') else description end,
    mobile = case when v_s ? 'mobile' then nullif(trim(v_s->>'mobile'), '') else mobile end,
    landline = case when v_s ? 'landline' then nullif(trim(v_s->>'landline'), '') else landline end,
    email = case when v_s ? 'email' then nullif(trim(v_s->>'email'), '') else email end,
    street1 = case when v_s ? 'street1' then nullif(trim(v_s->>'street1'), '') else street1 end,
    street2 = case when v_s ? 'street2' then nullif(trim(v_s->>'street2'), '') else street2 end,
    city = case when v_s ? 'city' then nullif(trim(v_s->>'city'), '') else city end,
    state = case when v_s ? 'state' then nullif(trim(v_s->>'state'), '') else state end,
    pincode = case when v_s ? 'pincode' then nullif(trim(v_s->>'pincode'), '') else pincode end
  where id = p_studio;
end $$;

-- ---------------------------------------------------------------------------
-- What the public website shows. Open to everyone, so it lists fields one by one.
-- ---------------------------------------------------------------------------
create or replace function public.site_info(p_slug text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.studios; w jsonb; v_today date;
begin
  select * into s from public.studios st
  where st.active and (p_slug is null or st.slug = p_slug)
  order by st.created_at limit 1;
  if s.id is null then return null; end if;
  w := app.default_website() || coalesce(s.settings->'website', '{}'::jsonb);
  v_today := (now() at time zone coalesce(s.timezone, 'Asia/Kolkata'))::date;
  return jsonb_build_object(
    'studio', jsonb_build_object(
      'name', s.name, 'branch', s.branch_name, 'slug', s.slug, 'tag_line', s.tag_line, 'description', s.description,
      'mobile', s.mobile, 'landline', s.landline, 'email', s.email, 'street1', s.street1, 'street2', s.street2,
      'city', s.city, 'state', s.state, 'pincode', s.pincode, 'facilities', to_jsonb(s.facilities),
      'logo_url', s.logo_url, 'currency', s.currency,
      'theme', coalesce(s.settings->'themes'->>'member', 'club')),
    'website', w,
    'services', (
      select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'name', coalesce(nullif(v.custom_name, ''), v.name), 'banner_url', v.banner_url)
                                order by v.sort, v.name), '[]'::jsonb)
      from public.services v where v.studio_id = s.id and v.active and v.show_in_app),
    'plans', case when coalesce((w->>'show_prices')::boolean, true) then (
      select coalesce(jsonb_agg(jsonb_build_object(
          'id', p.id, 'name', p.name, 'kind', p.kind, 'tenure_value', p.tenure_value, 'tenure_unit', p.tenure_unit,
          'session_count', p.session_count, 'unlimited_sessions', p.unlimited_sessions, 'is_free_trial', p.is_free_trial,
          'price', p.price, 'discount_price', p.discount_price, 'total_price', p.total_price, 'image_url', p.image_url,
          'description', p.description,
          'services', (select coalesce(jsonb_agg(coalesce(nullif(v.custom_name, ''), v.name) order by v.sort), '[]'::jsonb)
                       from public.services v where v.id = any (p.service_ids)))
        order by p.app_sequence, p.kind, p.total_price), '[]'::jsonb)
      from public.plans p where p.studio_id = s.id and p.active and p.show_in_app) else '[]'::jsonb end,
    'batches', case when coalesce((w->>'show_timings')::boolean, true) then (
      select coalesce(jsonb_agg(jsonb_build_object(
          'id', b.id, 'name', b.name, 'start_time', b.start_time, 'end_time', b.end_time, 'days', to_jsonb(b.days), 'gender', b.gender,
          'services', (select coalesce(jsonb_agg(coalesce(nullif(v.custom_name, ''), v.name) order by v.sort), '[]'::jsonb)
                       from public.services v where v.id = any (b.service_ids)))
        order by b.start_time, b.name), '[]'::jsonb)
      from public.batches b
      where b.studio_id = s.id and b.active
        and (b.end_date is null or b.end_date >= v_today)) else '[]'::jsonb end,
    'trainers', case when coalesce((w->>'show_trainers')::boolean, true) then (
      select coalesce(jsonb_agg(jsonb_build_object(
          'id', t.id, 'name', t.full_name, 'title', t.title, 'designation', t.designation, 'years_experience', t.years_experience,
          'star', t.star_trainer, 'photo_url', case when t.photo_url ~ '^https?://' then t.photo_url end,
          'services', (select coalesce(jsonb_agg(coalesce(nullif(v.custom_name, ''), v.name) order by v.sort), '[]'::jsonb)
                       from public.services v where v.id = any (t.service_ids)))
        order by t.star_trainer desc, t.years_experience desc nulls last, t.full_name), '[]'::jsonb)
      from public.staff t
      where t.studio_id = s.id and t.role = 'coach' and t.active and t.deleted_at is null and t.show_in_member_app) else '[]'::jsonb end,
    'results', case when coalesce((w->>'show_results')::boolean, true) then (
      select coalesce(jsonb_agg(jsonb_build_object(
          'id', r.id, 'client_name', r.client_name, 'image_url', r.image_url, 'period_value', r.period_value, 'period_unit', r.period_unit,
          'title', r.title, 'description', r.description,
          'trainer', (select t.full_name from public.staff t where t.id = r.trainer_id))
        order by r.created_at desc), '[]'::jsonb)
      from public.transformations r where r.studio_id = s.id and r.consent and r.show_in_app) else '[]'::jsonb end
  );
end $$;
revoke all on function public.site_info(text) from public;
grant execute on function public.site_info(text) to anon, authenticated;

-- ---------------------------------------------------------------------------
-- Logins: link only what has been verified.
-- An email counts once its owner clicked the confirmation link; a mobile number once
-- its one-time code was entered. Until then the login reaches nothing.
-- ---------------------------------------------------------------------------
alter table public.profiles
  add column if not exists privacy_accepted_at timestamptz,
  add column if not exists privacy_version text;

create or replace function app.link_user(p_id uuid, p_phone text, p_email text, p_name text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id, phone, email, full_name) values (p_id, p_phone, p_email, p_name)
  on conflict (id) do update set
    phone = coalesce(excluded.phone, public.profiles.phone),
    email = coalesce(excluded.email, public.profiles.email),
    full_name = coalesce(public.profiles.full_name, excluded.full_name);

  update public.staff s set user_id = p_id
  where s.user_id is null and s.active
    and ((p_phone is not null and app.same_phone(s.country_code || coalesce(s.phone, ''), p_phone))
      or (p_phone is not null and app.same_phone(s.phone, p_phone))
      or (p_email is not null and lower(s.email) = lower(p_email)));

  update public.members m set user_id = p_id
  where m.user_id is null and m.deleted_at is null
    and ((p_phone is not null and app.same_phone(m.phone, p_phone))
      or (p_email is not null and lower(m.email) = lower(p_email)));
end $$;

-- Someone new who joined on the website: an enquiry, and a follow-up so the front desk calls.
create or replace function app.join_from_website(p_user uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  u record; v_studio uuid; v_member uuid; v_first text; v_last text; v_phone text; v_gender text;
  v_dupe text; v_interest text; v_services uuid[]; v_plan text;
begin
  select au.id, au.email, au.email_confirmed_at, au.raw_user_meta_data as meta into u from auth.users au where au.id = p_user;
  if u.id is null or coalesce(u.meta->>'signup', '') <> 'website' then return; end if;
  if exists (select 1 from public.staff where user_id = p_user)
     or exists (select 1 from public.members where user_id = p_user and deleted_at is null) then return; end if;

  select id into v_studio from public.studios where slug = u.meta->>'studio' and active;
  if v_studio is null then select id into v_studio from public.studios where active order by created_at limit 1; end if;
  if v_studio is null then return; end if;

  v_first := left(coalesce(nullif(trim(u.meta->>'first_name'), ''), nullif(split_part(trim(coalesce(u.meta->>'full_name', '')), ' ', 1), ''), 'New client'), 60);
  v_last := left(nullif(trim(u.meta->>'last_name'), ''), 60);
  v_phone := right(app.digits(u.meta->>'phone'), 10);
  v_gender := case when u.meta->>'gender' in ('male', 'female', 'other') then u.meta->>'gender' end;
  v_interest := left(nullif(trim(u.meta->>'interest'), ''), 120);
  select coalesce(array_agg(v.id), '{}') into v_services from public.services v
  where v.studio_id = v_studio and v_interest is not null and lower(coalesce(nullif(v.custom_name, ''), v.name)) = lower(v_interest);
  if coalesce(u.meta->>'plan', '') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    select p.name into v_plan from public.plans p where p.id = (u.meta->>'plan')::uuid and p.studio_id = v_studio and p.active;
  end if;

  insert into public.members (studio_id, user_id, kind, first_name, last_name, email, phone, gender,
                              source_promotion, enquiry_date, interested_service_ids)
  values (v_studio, p_user, 'enquiry', v_first, v_last, case when u.email_confirmed_at is not null then u.email end,
          v_phone, v_gender, 'Website', (now() at time zone 'Asia/Kolkata')::date, v_services)
  returning id into v_member;

  select string_agg(coalesce(m.member_code, m.enquiry_code, '') || ' ' || m.full_name, ', ') into v_dupe
  from public.members m
  where m.studio_id = v_studio and m.id <> v_member and m.deleted_at is null and v_phone is not null and app.same_phone(m.phone, v_phone);

  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, source)
  values (v_studio, v_member, 'Enquiry', now(), 'open', 'Phone',
          'Joined on the website' || coalesce('. Interested in ' || v_interest, '') || coalesce('. Chose the plan ' || v_plan, '')
          || '. Call to welcome them and book a trial.'
          || case when v_dupe is not null then ' Same mobile as ' || v_dupe || ': if it''s the same person, add this email ('
               || coalesce(u.email, '') || ') to that client and their login moves there.' else '' end,
          'system');
end $$;

create or replace function app.link_new_user()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_email text; v_phone text;
begin
  if tg_op = 'UPDATE'
     and new.email_confirmed_at is not distinct from old.email_confirmed_at
     and new.phone_confirmed_at is not distinct from old.phone_confirmed_at
     and new.email is not distinct from old.email
     and new.phone is not distinct from old.phone then
    return new;
  end if;
  v_email := case when new.email_confirmed_at is not null then new.email end;
  v_phone := case when new.phone_confirmed_at is not null then new.phone end;
  perform app.link_user(new.id, v_phone, v_email, new.raw_user_meta_data->>'full_name');
  if new.raw_user_meta_data ? 'privacy_version' then
    update public.profiles set privacy_version = left(new.raw_user_meta_data->>'privacy_version', 40),
                               privacy_accepted_at = coalesce(privacy_accepted_at, new.created_at)
    where id = new.id and privacy_version is null;
  end if;
  if v_email is not null or v_phone is not null then
    -- Never let a problem here stop someone from signing up.
    begin
      perform app.join_from_website(new.id);
    exception when others then
      raise warning 'Shaan Fitness: could not make the website enquiry for %: %', new.id, sqlerrm;
    end;
  end if;
  return new;
end $$;

-- Part 1's on_auth_user_created trigger already runs app.link_new_user() for new logins; this one
-- runs it again when an email or mobile number gets verified. (Supabase lets us add triggers to
-- auth.users but not drop them, so it's only created when missing.)
do $t$ begin
  if not exists (select 1 from pg_trigger where tgname = 'on_auth_user_verified' and tgrelid = 'auth.users'::regclass) then
    create trigger on_auth_user_verified after update of email_confirmed_at, phone_confirmed_at, email, phone on auth.users
      for each row execute function app.link_new_user();
  end if;
end $t$;

-- Owner-made staff logins also wait for a verified email before they're linked automatically
-- (the owner can still link one by hand from the staff list).
create or replace function app.relink_existing_users()
returns void language plpgsql security definer set search_path = '' as $$
declare u record;
begin
  for u in select id, case when phone_confirmed_at is not null then phone end as phone,
                  case when email_confirmed_at is not null then email end as email,
                  raw_user_meta_data->>'full_name' as name from auth.users loop
    perform app.link_user(u.id, u.phone, u.email, u.name);
  end loop;
end $$;

-- When the front desk puts a verified email or mobile on a client, that person's login moves
-- there; an empty website enquiry it sat on is retired.
create or replace function app.members_relink()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_user uuid; v_old uuid;
begin
  if new.user_id is not null or new.deleted_at is not null then return new; end if;
  if tg_op = 'UPDATE' and new.email is not distinct from old.email and new.phone is not distinct from old.phone then return new; end if;
  select au.id into v_user from auth.users au
  where (new.email is not null and au.email_confirmed_at is not null and lower(au.email) = lower(new.email))
     or (new.phone is not null and au.phone_confirmed_at is not null and app.same_phone(new.phone, au.phone))
  order by au.created_at limit 1;
  if v_user is null then return new; end if;
  for v_old in
    select m.id from public.members m
    where m.user_id = v_user and m.studio_id = new.studio_id and m.id <> new.id and m.deleted_at is null
      and m.kind = 'enquiry' and m.source_promotion = 'Website'
      and not exists (select 1 from public.subscriptions s where s.member_id = m.id)
  loop
    update public.members set user_id = null, deleted_at = now() where id = v_old;
    update public.follow_ups set status = 'done', response_note = 'Joined with ' || new.full_name || '''s record', responded_at = now()
    where member_id = v_old and status = 'open';
  end loop;
  if exists (select 1 from public.members m where m.user_id = v_user and m.studio_id = new.studio_id and m.id <> new.id and m.deleted_at is null) then
    return new;
  end if;
  new.user_id := v_user;
  return new;
end $$;
drop trigger if exists members_relink on public.members;
create trigger members_relink before insert or update of email, phone on public.members
  for each row execute function app.members_relink();

-- ---------------------------------------------------------------------------
-- From the member app: "Book a free trial" / "Call me back" / "I want this plan".
-- ---------------------------------------------------------------------------
create or replace function public.request_callback(p_member uuid, p_what text, p_note text default null)
returns text language plpgsql security definer set search_path = '' as $$
declare m public.members; v_type text; v_text text;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or m.user_id is distinct from auth.uid() then raise exception 'You can only ask for yourself'; end if;
  if p_what not in ('trial', 'callback', 'plan') then raise exception 'Unknown request'; end if;
  v_type := case p_what when 'trial' then 'Assign Trial' when 'plan' then 'Ready To Sign Up' else 'Enquiry' end;
  v_text := case p_what when 'trial' then 'Asked for a free trial in the app'
                        when 'plan' then 'Wants to join' || coalesce(': ' || left(nullif(trim(p_note), ''), 160), '')
                        else 'Asked for a call back in the app' end;
  if exists (select 1 from public.follow_ups f where f.member_id = m.id and f.status = 'open' and f.type = v_type
             and f.source = 'system' and f.created_at > now() - interval '1 day') then
    return 'already';
  end if;
  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, source)
  values (m.studio_id, m.id, v_type, now(), 'open', 'Phone', v_text, 'system');
  return 'sent';
end $$;
revoke all on function public.request_callback(uuid, text, text) from public, anon;
grant execute on function public.request_callback(uuid, text, text) to authenticated;
revoke all on function public.save_website(uuid, jsonb) from public, anon;
grant execute on function public.save_website(uuid, jsonb) to authenticated;

-- ===== 20261009000012_center.sql =====
-- Shaan Fitness app · 12. Fitness Center and App Settings (YDL replica part 5)
-- YDL's "Fitness Center" menu (My Fitness Centers with its four-step profile, Fitness Center
-- Settings, Invoice Settings, Biometric Manager and Extended Biometric Manager, DLT OTP Manager,
-- Email Manager, Holiday, Equipment, Notices, Rules, Currency, Feedback) and "App Settings"
-- (On/Off Permission, Services List, Gallery, Action Items, Quick Action Items, Banners,
-- Social Links & QR, Measurement Settings). Defaults are Shaan Fitness's own YDL values,
-- read on 9 October 2026.

-- ---------------------------------------------------------------------------
-- Fitness center profile: address details and timings live on the studio (the website shows
-- them); billing, bank, owner and manager details are owner-only (studio_private).
-- ---------------------------------------------------------------------------
alter table public.studios
  add column if not exists locality text,
  add column if not exists landmark text;

create table public.studio_private (
  studio_id uuid primary key references public.studios(id) on delete cascade,
  company_name text,
  billing jsonb not null default '{}'::jsonb,   -- address1, address2, city, state, pincode, country
  company_pan text,
  bank jsonb not null default '{}'::jsonb,      -- account_no, holder, ifsc, bank_name, branch
  owner jsonb not null default '{}'::jsonb,     -- name, email, mobile
  manager jsonb not null default '{}'::jsonb,   -- name, email, mobile
  support jsonb not null default '{}'::jsonb,   -- email, mobile, toll_free
  updated_at timestamptz not null default now()
);
alter table public.studio_private enable row level security;
create policy studio_private_owner on public.studio_private for all to authenticated
  using (app.is_owner(studio_id)) with check (app.is_owner(studio_id));
create trigger studio_private_log after insert or update or delete on public.studio_private for each row execute function app.log_activity();

-- Passwords and API keys (SMTP password, SMS vendor key): written, never read back by the app.
create table public.studio_secrets (
  studio_id uuid not null references public.studios(id) on delete cascade,
  key text not null check (key in ('smtp_password', 'otp_vendor_api_key')),
  value text not null,
  updated_at timestamptz not null default now(),
  primary key (studio_id, key)
);
alter table public.studio_secrets enable row level security;   -- no policies: only the functions below touch it
revoke all on public.studio_secrets from anon, authenticated;

-- ---------------------------------------------------------------------------
-- Default settings sections (YDL values for Shaan Fitness)
-- ---------------------------------------------------------------------------
create or replace function app.default_center_settings()
returns jsonb language sql immutable as $$ select '{
  "sms_on_enquiry": true, "sms_on_expiry": true, "sms_on_birthday": true, "email_on_bill": true,
  "app_live_traffic": true, "app_diet_plan": true, "app_workout_plan": true, "app_cardio_plan": true,
  "freeze_membership": true, "multi_centre_sessions": false,
  "bio_deactivate_on_balance": true, "bio_deactivate_on_expiry": true, "has_essl": true, "essl_server": "ETIME",
  "bio_serial": "CUB7235300639", "bio_serial_two": null, "bio_block_pt_expiry": false, "bio_email_alert": true,
  "bio_alert_email": "shaanfitnessgym@gmail.com",
  "vital_block_pt_expiry": false, "has_vital": false,
  "vital_device_id": null, "vital_mqtt_client_id": null, "vital_display_message": null, "vital_display_ou_id": null,
  "vital_device_id_two": null, "vital_mqtt_client_id_two": null, "vital_display_message_two": null, "vital_display_ou_id_two": null,
  "website_url": "https://whatsapp.com/channel/0029VauYch34Y9lhmttjwv0l", "web_app_url": null,
  "android_app_url": "https://play.google.com/store/apps/details?id=com.ydl.shaanfitness",
  "ios_app_url": "https://apps.apple.com/app/shaan-fitness/id6479194523",
  "export_emails": null, "class_limiter": true, "auto_approve_challenge": false, "auto_approve_community": false,
  "dashboard_design": "H", "nav_left_align": false, "checkin_search_by": null,
  "pt_request_cancel_only": false, "pt_cancel_access": ["Head Trainer", "Owner"],
  "enrollment_terms": null, "upgrade_block_days": 0,
  "push_to_coaches": ["CLASSBOOKED", "CLASSCANCELLED", "WAITINGLIST", "FREEZED", "MAKEPAY"],
  "custom_exercise_only": true, "share_custom_exercise": false,
  "exercise_coach": ["anatomy", "youtube", "gif"], "exercise_customer": ["anatomy", "youtube", "gif"]
}'::jsonb $$;

create or replace function app.default_app_settings()
returns jsonb language sql immutable as $$ select '{
  "is_online_training": false, "allow_workout": true, "is_allow_cardio": true, "volume": true, "is_allow_PT": true,
  "is_QR_Tab_Allowed": true, "is_Diet_PlanAllowed": true, "is_woplan_allowed": true, "can_view_parq_form": true,
  "allow_recipes": true, "is_show_batchInfo": true, "show_appointment": false, "live_gym_traffic": true,
  "show_diary": true, "show_diary_video": true, "trainer_prefix_name": "SFT", "customer_prefix_name": "SF",
  "fc_allow_freeze_memberships": true, "can_add_food": true, "can_edit_meal": true, "show_calories_breakdown": true,
  "can_book_appointment": true, "can_trainer_call": false, "can_whatsapp_trainer": false, "can_refer_friend": true,
  "ecommerce_banner": null, "can_sign_up": true, "show_browse_planoption": true, "show_slot_datewise_orderhistory": true,
  "cartnote_address_support": true, "show_subscription_price": true, "fc_allow_link_external_check_in": true,
  "show_challenge_player": true, "hide_pincode": false, "is_reference_code_compulsory": false, "whatsapp_link_url": null,
  "allow_ecommerce": true, "navigate_to_services_page": false, "is_signup_on_boarding_flow": true, "allow_recipe": true,
  "is_glucose_tracker_on": true, "allow_ydl_articles": true, "show_class": true, "is_habit_tracker_on": true,
  "show_membership_plans": true, "is_attendance_report_visible": false, "allow_expired_checkin": false,
  "show_terms_and_condition": false, "show_my_subscriptions": true, "can_set_goal": true, "show_diet_pdf": false,
  "show_workout_pdf": false, "can_change_diet_plan": false, "can_change_workout_plan": false, "show_diet_plan_history": true,
  "show_other_home_page": true, "can_see_payment_details": true, "show_subscription_payment_details": true,
  "show_diet_upcoming_plans": false, "show_membership_plans_prices": true, "show_subscription_plans_prices": true,
  "is_wellness_coach": false, "custom_screen_banner": null,
  "terms_active": true, "privacy_url": "/privacy", "terms_url": "/privacy", "terms_message": null
}'::jsonb $$;

create or replace function app.default_biometric_settings()
returns jsonb language sql immutable as $$ select '{
  "block_users_expired": true, "checkout_mode": "alternate", "block_users_balance": false, "block_users_freeze": false,
  "record_customer_checkout": false, "single_staff_checkin": false, "single_trainer_checkin": false,
  "allow_pt_access": true, "checkout_minutes": 90, "alert_email": "shaanfitnessgym@gmail.com"
}'::jsonb $$;

create or replace function app.default_otp_settings()
returns jsonb language sql immutable as $$ select '{
  "operator": null, "principal_entity_id": null, "sms_header_id": null, "sms_template_id": null, "vendor_otp_template_id": null,
  "customer_app_name": null, "customer_app_hash": null, "trainer_app_name": null, "trainer_app_hash": null,
  "otp_length": 6, "otp_expiry_minutes": 10, "sender_id": null, "otp_message": null,
  "whatsapp_otp": false, "firebase": false, "truecaller": false, "international_otp": false
}'::jsonb $$;

create or replace function app.default_email_settings()
returns jsonb language sql immutable as $$ select '{"host": null, "port": 587, "security": "TLS", "username": null, "sender_name": null}'::jsonb $$;

-- YDL "Measurements Settings": which measurements the app asks for, in what order.
create or replace function app.default_measurement_settings()
returns jsonb language sql immutable as $$
  select jsonb_agg(jsonb_build_object('key', k, 'order', o, 'on', o2 <= 33) order by o2)
  from (values
    ('height', 1, 1), ('weight_kg', 2, 2), ('resting_heart_rate', 3, 3), ('general_body_fat', 4, 4), ('blood_presure', 5, 5),
    ('bmi', 6, 6), ('bmr', 7, 7), ('visceral_fat', 8, 8), ('sub_cutaneous_fat', 9, 9), ('body_metabolic_age', 10, 10),
    ('muscle_mass', 11, 11), ('knees', 1, 12), ('calves', 2, 13), ('upper_arm', 3, 14), ('forearm', 4, 15), ('neck', 5, 16),
    ('shoulder', 6, 17), ('upper_abdomen', 7, 18), ('lower_abdomen', 8, 19), ('wrist', 9, 20), ('bust', 10, 21), ('chest', 11, 22),
    ('waist', 23, 23), ('hips', 24, 24), ('midway', 25, 25), ('thighs', 26, 26), ('deviation_note', 16, 27), ('image', 17, 28),
    ('image_two', 18, 29), ('image_three', 19, 30),
    ('trunk_fat', 20, 34), ('fat_free_weight', 21, 35), ('protein_bar', 22, 36), ('trunk_muscle_mass', 23, 37),
    ('left_arm_muscle_mass', 24, 38), ('left_leg_fat', 25, 39), ('bone_mass', 26, 40), ('body_water', 27, 41), ('right_arm_fat', 28, 42),
    ('right_arm_muscle_mass', 29, 43), ('right_leg_fat', 30, 44), ('left_leg_muscle_mass', 31, 45), ('skeletal_muscle', 32, 46),
    ('upper_arm_left', 33, 47), ('upper_arm_right', 34, 48), ('forearm_left', 35, 49), ('forearm_right', 36, 50), ('under_bust', 37, 51),
    ('upper_waist', 38, 52), ('lower_waist', 39, 53), ('abdomen', 40, 54), ('rib_cage', 41, 55), ('back_width', 42, 56), ('glutes', 43, 57),
    ('love_handles', 44, 58), ('mid_thigh_left', 45, 59), ('mid_thigh_right', 46, 60), ('face', 47, 61), ('jawline', 48, 62),
    ('wrist_left', 49, 63), ('wrist_right', 50, 64), ('thigh_left', 51, 65), ('thigh_right', 52, 66), ('knee_left', 53, 67),
    ('knee_right', 54, 68), ('calf_left', 55, 69), ('calf_right', 56, 70), ('ankle_left', 57, 71), ('ankle_right', 58, 72),
    ('resting_metabolism', 59, 73), ('subcut_fat_trunk', 60, 74), ('subcut_fat_arms', 61, 75), ('subcut_fat_legs', 62, 76),
    ('skele_muscle_body', 63, 77), ('skele_muscle_trunk', 64, 78), ('skele_muscle_arms', 65, 79), ('skele_muscle_legs', 66, 80),
    ('left_lower_thigh', 67, 81), ('right_lower_thigh', 68, 82), ('abs_upper', 69, 83), ('abs_mid', 70, 84), ('abs_lower', 71, 85)
  ) as m(k, o, o2);
$$;

-- Fill the new sections on existing studios (keeping anything already there).
update public.studios set settings = settings
  || jsonb_build_object('center', app.default_center_settings() || coalesce(settings->'center', '{}'::jsonb))
  || jsonb_build_object('app', app.default_app_settings() || coalesce(settings->'app', '{}'::jsonb))
  || jsonb_build_object('biometric', app.default_biometric_settings() || coalesce(settings->'biometric', '{}'::jsonb))
  || jsonb_build_object('otp', app.default_otp_settings() || coalesce(settings->'otp', '{}'::jsonb))
  || jsonb_build_object('email', app.default_email_settings() || coalesce(settings->'email', '{}'::jsonb))
  || jsonb_build_object('measurements', coalesce(settings->'measurements', app.default_measurement_settings()));

-- A new studio (a new branch, or a fresh setup) starts with every section filled in.
create or replace function app.studio_setting_defaults()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.settings := new.settings
    || jsonb_build_object('center', app.default_center_settings() || coalesce(new.settings->'center', '{}'::jsonb))
    || jsonb_build_object('app', app.default_app_settings() || coalesce(new.settings->'app', '{}'::jsonb))
    || jsonb_build_object('biometric', app.default_biometric_settings() || coalesce(new.settings->'biometric', '{}'::jsonb))
    || jsonb_build_object('otp', app.default_otp_settings() || coalesce(new.settings->'otp', '{}'::jsonb))
    || jsonb_build_object('email', app.default_email_settings() || coalesce(new.settings->'email', '{}'::jsonb))
    || jsonb_build_object('measurements', coalesce(new.settings->'measurements', app.default_measurement_settings()));
  return new;
end $$;
create trigger studios_setting_defaults before insert on public.studios for each row execute function app.studio_setting_defaults();

-- Social links live with the website settings (one place for Instagram, Facebook, WhatsApp…).
create or replace function app.default_website()
returns jsonb language sql immutable as $$
  select '{
    "hero_title": null, "hero_text": null, "about": null, "hero_image_url": null,
    "opening_hours": null, "whatsapp": null, "instagram": null, "facebook": null, "youtube": null, "map_url": null,
    "twitter": null, "linkedin": null, "video": null,
    "show_prices": true, "show_timings": true, "show_trainers": true, "show_results": true
  }'::jsonb;
$$;



-- ---------------------------------------------------------------------------
-- Saving settings
-- ---------------------------------------------------------------------------
-- Only keys the section knows are kept.
create or replace function app.pick(p_defaults jsonb, p jsonb)
returns jsonb language sql immutable as $$
  select coalesce(jsonb_object_agg(k, p->k), '{}'::jsonb) from jsonb_object_keys(p_defaults) k where p ? k;
$$;

create or replace function public.save_studio_section(p_studio uuid, p_section text, p jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare v_cur jsonb; v_new jsonb; v_def jsonb; k text;
begin
  case p_section
    when 'center' then perform app.require(p_studio, 'fitness_center', 'edit', 'change the fitness center settings'); v_def := app.default_center_settings();
    when 'biometric' then perform app.require(p_studio, 'biometric', 'on', 'change the biometric settings'); v_def := app.default_biometric_settings();
    when 'app' then
      if not app.can(p_studio, 'app_settings', 'on') then raise exception 'Only the owner can change the app settings'; end if;
      v_def := app.default_app_settings();
    when 'otp' then
      if not app.is_owner(p_studio) then raise exception 'Only the owner can change the OTP settings'; end if;
      v_def := app.default_otp_settings();
    when 'email' then
      if not app.is_owner(p_studio) then raise exception 'Only the owner can change the email settings'; end if;
      v_def := app.default_email_settings();
    when 'invoice', 'receipt' then
      perform app.require(p_studio, 'fitness_center', 'edit', 'change the invoice settings');
      v_def := '{"mode": "automatic", "start": 1, "width": 5, "zero_fill": true, "applicable_from": null, "restart": "year", "prefix": "", "suffix": ""}'::jsonb;
      if p ? 'mode' and p->>'mode' not in ('automatic', 'manual') then raise exception 'Choose Automatic or Manual'; end if;
      if p ? 'start' and coalesce((p->>'start')::bigint, 0) < 1 then raise exception 'The starting number must be 1 or more'; end if;
      if p ? 'width' and coalesce((p->>'width')::int, 0) not between 1 and 10 then raise exception 'The width must be between 1 and 10'; end if;
      if p ? 'restart' and coalesce(p->>'restart', 'none') not in ('year', 'financial_year', 'month', 'none') then raise exception 'Unknown restart period'; end if;
    when 'timings' then
      perform app.require(p_studio, 'fitness_center', 'edit', 'change the timings');
      if jsonb_typeof(p->'days') <> 'array' or jsonb_typeof(p->'sessions') <> 'array' then raise exception 'Timings need open days and sessions'; end if;
      if jsonb_array_length(p->'sessions') = 0 then raise exception 'Enter at least Session 1'; end if;
      if exists (select 1 from jsonb_array_elements(p->'sessions') x
                 where coalesce(x->>'from', '') !~ '^\d{2}:\d{2}$' or coalesce(x->>'to', '') !~ '^\d{2}:\d{2}$' or x->>'to' <= x->>'from') then
        raise exception 'Each session needs a start and an end time, and must end after it starts';
      end if;
      -- The open days are also the studio's working days (payroll, bookings).
      update public.studios set settings = jsonb_set(jsonb_set(settings, '{timings}',
        jsonb_build_object('days', p->'days', 'sessions', p->'sessions')), '{working_days}', p->'days') where id = p_studio;
      return;
    when 'measurements' then
      if not app.can(p_studio, 'app_settings', 'on') then raise exception 'Only the owner can change the measurement settings'; end if;
      if jsonb_typeof(p->'items') <> 'array' then raise exception 'Nothing to save'; end if;
      update public.studios set settings = jsonb_set(settings, '{measurements}', (
        select coalesce(jsonb_agg(jsonb_build_object('key', d->>'key', 'order', coalesce((x->>'order')::int, (d->>'order')::int),
                                                     'on', coalesce((x->>'on')::boolean, (d->>'on')::boolean)) order by ord), '[]'::jsonb)
        from jsonb_array_elements(app.default_measurement_settings()) with ordinality as dd(d, ord)
        left join lateral (select y from jsonb_array_elements(p->'items') y where y->>'key' = d->>'key' limit 1) yy(x) on true))
      where id = p_studio;
      return;
    else raise exception 'Unknown settings section %', p_section;
  end case;
  select coalesce(settings->p_section, '{}'::jsonb) into v_cur from public.studios where id = p_studio;
  v_new := v_def || v_cur || app.pick(v_def, p);
  update public.studios set settings = jsonb_set(settings, array[p_section], v_new) where id = p_studio;
end $$;

-- Basic information and address (steps 1 and 2 of the fitness center profile).
create or replace function public.save_center_info(p_studio uuid, p jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare v_name text;
begin
  perform app.require(p_studio, 'fitness_center', 'edit', 'edit the fitness center');
  if p ? 'name' then
    v_name := nullif(trim(p->>'name'), '');
    if v_name is null then raise exception 'Enter the fitness center name'; end if;
  end if;
  if p ? 'capacity' and coalesce((p->>'capacity')::int, 0) < 1 then raise exception 'Enter the fitness center capacity'; end if;
  if p ? 'mobile' and coalesce(app.digits(p->>'mobile'), '') = '' then raise exception 'Enter the mobile number'; end if;
  if p ? 'street1' then
    if coalesce(trim(p->>'street1'), '') = '' or coalesce(trim(p->>'street2'), '') = '' or coalesce(trim(p->>'locality'), '') = ''
       or coalesce(trim(p->>'city'), '') = '' or coalesce(trim(p->>'state'), '') = '' or coalesce(trim(p->>'country'), '') = ''
       or coalesce(trim(p->>'pincode'), '') = '' then
      raise exception 'Fill in every address field marked *';
    end if;
  end if;
  update public.studios set
    name = coalesce(v_name, name),
    tag_line = case when p ? 'tag_line' then nullif(trim(p->>'tag_line'), '') else tag_line end,
    description = case when p ? 'description' then nullif(trim(p->>'description'), '') else description end,
    capacity = case when p ? 'capacity' then (p->>'capacity')::int else capacity end,
    email = case when p ? 'email' then nullif(trim(p->>'email'), '') else email end,
    mobile = case when p ? 'mobile' then nullif(trim(p->>'mobile'), '') else mobile end,
    landline = case when p ? 'landline' then nullif(trim(p->>'landline'), '') else landline end,
    facilities = case when p ? 'facilities' then array(select jsonb_array_elements_text(p->'facilities')) else facilities end,
    street1 = case when p ? 'street1' then trim(p->>'street1') else street1 end,
    street2 = case when p ? 'street2' then trim(p->>'street2') else street2 end,
    locality = case when p ? 'locality' then trim(p->>'locality') else locality end,
    branch_name = case when p ? 'locality' then trim(p->>'locality') else branch_name end,
    landmark = case when p ? 'landmark' then nullif(trim(p->>'landmark'), '') else landmark end,
    city = case when p ? 'city' then trim(p->>'city') else city end,
    state = case when p ? 'state' then trim(p->>'state') else state end,
    country = case when p ? 'country' then trim(p->>'country') else country end,
    pincode = case when p ? 'pincode' then trim(p->>'pincode') else pincode end
  where id = p_studio;
  -- Fitness center categories are the services the center offers.
  if p ? 'service_ids' then
    update public.services set active = (id = any (array(select (jsonb_array_elements_text(p->'service_ids'))::uuid)))
    where studio_id = p_studio;
  end if;
end $$;

-- Step 4: primary contacts, billing, bank and owner details (owner only). GST goes to invoices.
create or replace function public.save_center_private(p_studio uuid, p jsonb)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can see or change billing, bank and owner details'; end if;
  if coalesce(trim(p->>'company_name'), '') = '' then raise exception 'Enter the company name'; end if;
  if coalesce((p->>'gst_registered')::boolean, false) and coalesce(trim(p->>'gst_number'), '') = '' then raise exception 'Enter the GST number'; end if;
  if coalesce(trim(p->'support'->>'email'), '') = '' then raise exception 'Enter the support email'; end if;
  insert into public.studio_private (studio_id, company_name, billing, company_pan, bank, owner, manager, support, updated_at)
  values (p_studio, trim(p->>'company_name'), coalesce(p->'billing', '{}'), nullif(trim(p->>'company_pan'), ''),
          coalesce(p->'bank', '{}'), coalesce(p->'owner', '{}'), coalesce(p->'manager', '{}'), coalesce(p->'support', '{}'), now())
  on conflict (studio_id) do update set company_name = excluded.company_name, billing = excluded.billing, company_pan = excluded.company_pan,
    bank = excluded.bank, owner = excluded.owner, manager = excluded.manager, support = excluded.support, updated_at = now();
  update public.studios set settings = jsonb_set(settings, '{gst}', coalesce(settings->'gst', '{}'::jsonb) || jsonb_build_object(
    'enabled', coalesce((p->>'gst_registered')::boolean, false), 'number', nullif(trim(p->>'gst_number'), '')))
  where id = p_studio;
end $$;

create or replace function public.save_currency(p_studio uuid, p_currency text, p_tax text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change the currency'; end if;
  if coalesce(p_currency, '') !~ '^[A-Z]{3}$' then raise exception 'Choose a currency'; end if;
  update public.studios set currency = p_currency, tax_label = coalesce(nullif(trim(p_tax), ''), 'GST') where id = p_studio;
end $$;

create or replace function public.set_studio_secret(p_studio uuid, p_key text, p_value text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change this'; end if;
  if p_key not in ('smtp_password', 'otp_vendor_api_key') then raise exception 'Unknown setting'; end if;
  if coalesce(p_value, '') = '' then
    delete from public.studio_secrets where studio_id = p_studio and key = p_key;
  else
    insert into public.studio_secrets (studio_id, key, value) values (p_studio, p_key, p_value)
    on conflict (studio_id, key) do update set value = excluded.value, updated_at = now();
  end if;
end $$;

-- Which secrets are set (never their values).
create or replace function public.studio_secret_status(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when app.is_owner(p_studio) then coalesce((select jsonb_object_agg(key, updated_at) from public.studio_secrets where studio_id = p_studio), '{}'::jsonb) end;
$$;

-- ---------------------------------------------------------------------------
-- Fitness Center Settings that take effect now
-- ---------------------------------------------------------------------------
create or replace function app.center_setting(p_studio uuid, p_key text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(s.settings->'center'->p_key, app.default_center_settings()->p_key) from public.studios s where s.id = p_studio;
$$;

-- "Freeze Memberships: No" stops new freezes (from the desk and the member app).
create or replace function app.freeze_allowed()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if coalesce((app.center_setting(new.studio_id, 'freeze_membership'))::boolean, true) = false then
    raise exception 'Freezing memberships is switched off (Fitness Center › Fitness Center Settings)';
  end if;
  return new;
end $$;
create trigger freezes_allowed before insert on public.freezes for each row execute function app.freeze_allowed();

-- "Block Membership Upgrade After no of Days": upgrades only within that many days of the start.
create or replace function app.upgrade_allowed()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_days int; v_start date;
begin
  if new.kind <> 'upgrade' then return new; end if;
  v_days := coalesce((app.center_setting(new.studio_id, 'upgrade_block_days'))::int, 0);
  if v_days <= 0 then return new; end if;
  select start_date into v_start from public.subscriptions where id = new.from_subscription_id;
  if app.today(new.studio_id) - v_start > v_days then
    raise exception 'Upgrades are allowed only within % days of the start (Fitness Center › Fitness Center Settings)', v_days;
  end if;
  return new;
end $$;
create trigger subscription_changes_upgrade_allowed before insert on public.subscription_changes for each row execute function app.upgrade_allowed();

-- ---------------------------------------------------------------------------
-- Biometric devices (YDL "Add Biometric Device") and device-wide operations
-- ---------------------------------------------------------------------------
alter table public.biometric_devices
  add column if not exists storage_types text[] not null default '{customers}',
  add column if not exists scan_type text not null default 'finger' check (scan_type in ('finger', 'face', 'face_ex', 'face_finger')),
  add column if not exists expiry_rule boolean not null default true,
  add column if not exists server text not null default 'ETIME';

create table public.device_operations (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  device_id uuid not null references public.biometric_devices(id) on delete cascade,
  operation text not null check (operation in ('clear_logs', 'restart', 'reset_op_stamp', 'unblock_active')),
  status text not null default 'queued' check (status in ('queued', 'sent', 'done', 'failed')),
  result text,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create index device_operations_idx on public.device_operations (studio_id, status, created_at);
create trigger device_operations_created_by before insert on public.device_operations for each row execute function app.fill_created_by();
alter table public.device_operations enable row level security;
create policy device_operations_read on public.device_operations for select to authenticated using (app.can(studio_id, 'biometric'));
create policy device_operations_add on public.device_operations for insert to authenticated with check (app.can(studio_id, 'biometric') and status = 'queued');

drop policy if exists devices_owner on public.biometric_devices;
create policy devices_manage on public.biometric_devices for all to authenticated
  using (app.can(studio_id, 'biometric')) with check (app.can(studio_id, 'biometric'));


-- ---------------------------------------------------------------------------
-- Holidays (YDL "Add Event Notice"), Notices, Rules, Equipment, Feedback
-- ---------------------------------------------------------------------------
alter table public.holidays add column if not exists notified_at timestamptz;
drop trigger if exists holidays_log on public.holidays;
create trigger holidays_log after update or delete on public.holidays for each row execute function app.log_activity();

create table public.notices (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  title text not null check (length(trim(title)) > 0),
  description text not null check (length(trim(description)) > 0),
  audience text not null default 'customer' check (audience in ('customer', 'trainer')),
  active boolean not null default true,
  notified_at timestamptz,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create index notices_studio_idx on public.notices (studio_id, created_at desc);
create trigger notices_created_by before insert on public.notices for each row execute function app.fill_created_by();
create trigger notices_log after update or delete on public.notices for each row execute function app.log_activity();

create table public.rules (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  title text not null check (length(trim(title)) > 0),
  description text not null check (length(trim(description)) > 0),
  active boolean not null default true,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create index rules_studio_idx on public.rules (studio_id, created_at desc);
create trigger rules_created_by before insert on public.rules for each row execute function app.fill_created_by();
create trigger rules_log after update or delete on public.rules for each row execute function app.log_activity();

create table public.equipment (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  name text not null check (length(trim(name)) > 0),
  serial_number text not null check (length(trim(serial_number)) > 0),
  purchase_date date not null,
  status text not null default 'working' check (status in ('working', 'faulty', 'inactive')),
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create index equipment_studio_idx on public.equipment (studio_id, purchase_date desc);
create trigger equipment_created_by before insert on public.equipment for each row execute function app.fill_created_by();
create trigger equipment_log after update or delete on public.equipment for each row execute function app.log_activity();

-- Feedback members send from the app (YDL "Feedback Listing").
create table public.app_feedback (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  feedback_no bigint generated always as identity,
  member_id uuid not null references public.members(id) on delete cascade,
  feedback text not null check (length(trim(feedback)) between 1 and 2000),
  created_at timestamptz not null default now()
);
create index app_feedback_studio_idx on public.app_feedback (studio_id, created_at desc);

-- Feedback Listing: each message with the client's name and email (only rows the reader may see).
create view public.app_feedback_overview with (security_invoker = true) as
select f.id, f.studio_id, f.feedback_no, f.member_id, f.feedback, f.created_at, m.full_name, m.email, m.member_code
from public.app_feedback f join public.members m on m.id = f.member_id;

create or replace function public.send_feedback(p_member uuid, p_text text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare m public.members; v_id uuid;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or m.user_id is distinct from auth.uid() then raise exception 'You can only send feedback for yourself'; end if;
  if coalesce(trim(p_text), '') = '' then raise exception 'Write your feedback first'; end if;
  if (select count(*) from public.app_feedback where member_id = m.id and created_at > now() - interval '1 day') >= 5 then
    raise exception 'You''ve sent a lot of feedback today. Please try again tomorrow.';
  end if;
  insert into public.app_feedback (studio_id, member_id, feedback) values (m.studio_id, m.id, left(trim(p_text), 2000)) returning id into v_id;
  return v_id;
end $$;

-- In-app notifications to every member (holiday wishes, notices). Returns how many were sent.
create or replace function public.notify_members(p_studio uuid, p_kind text, p_id uuid)
returns int language plpgsql security definer set search_path = '' as $$
declare v_title text; v_body text; v_n int;
begin
  if p_kind = 'notice' then
    perform app.require(p_studio, 'notices', 'on', 'send notices');
    select title, description into v_title, v_body from public.notices where id = p_id and studio_id = p_studio and active;
    if v_title is null then raise exception 'Only active notices can be sent'; end if;
    if (select audience from public.notices where id = p_id) = 'trainer' then
      update public.notices set notified_at = now() where id = p_id;
      return 0;   -- trainers see their notices in the coach app
    end if;
    update public.notices set notified_at = now() where id = p_id;
  elsif p_kind = 'holiday' then
    if not app.is_desk(p_studio) then raise exception 'Not allowed'; end if;
    select title, coalesce(nullif(trim(wish_text), ''), title || ' · ' || to_char(event_date, 'DD Mon YYYY')) into v_title, v_body
    from public.holidays where id = p_id and studio_id = p_studio and active;
    if v_title is null then raise exception 'Only active holidays can be sent'; end if;
    update public.holidays set notified_at = now() where id = p_id;
  else
    raise exception 'Unknown notification';
  end if;
  insert into public.notifications (studio_id, member_id, title, body, sent_by)
  select p_studio, m.id, v_title, v_body, app.my_staff_id(p_studio)
  from public.members m where m.studio_id = p_studio and m.kind = 'member' and m.deleted_at is null;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- ---------------------------------------------------------------------------
-- App Settings: gallery, action items and quick action items, banners
-- ---------------------------------------------------------------------------
create table public.gallery_images (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  image_url text not null,
  is_gallery boolean not null default true,
  is_offer boolean not null default false,
  login_screen text check (login_screen in ('NUMBER_LOGIN', 'SLIDER_LOGIN')),
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  check (is_gallery or is_offer)
);
create trigger gallery_created_by before insert on public.gallery_images for each row execute function app.fill_created_by();

create table public.app_actions (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  kind text not null check (kind in ('action', 'quick')),
  name text not null check (length(trim(name)) > 0),
  icon text,
  color text not null default '#000000' check (color ~ '^#[0-9a-fA-F]{6}$'),
  active boolean not null default true,
  link text,
  show_to text not null default 'both' check (show_to in ('both', 'paid', 'free', 'active_pt', 'general_no_pt', 'all_expired')),
  link_id text,
  action_id text,
  ordering int not null default 0,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create index app_actions_idx on public.app_actions (studio_id, kind, ordering);
create trigger app_actions_created_by before insert on public.app_actions for each row execute function app.fill_created_by();
create trigger app_actions_log after update or delete on public.app_actions for each row execute function app.log_activity();

create table public.app_banners (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  name text not null check (length(trim(name)) > 0),
  image_url text not null,
  web_url text,
  active boolean not null default true,
  external_link boolean not null default false,
  link text,
  categories text[] not null default '{}',
  show_to text not null default 'both' check (show_to in ('both', 'paid', 'free', 'active_pt', 'general_no_pt', 'all_expired')),
  meta_description text,
  meta_keywords text,
  ordering int not null default 0,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create index app_banners_idx on public.app_banners (studio_id, ordering);
create trigger app_banners_created_by before insert on public.app_banners for each row execute function app.fill_created_by();
create trigger app_banners_log after update or delete on public.app_banners for each row execute function app.log_activity();



-- ---------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------
alter table public.notices enable row level security;
alter table public.rules enable row level security;
alter table public.equipment enable row level security;
alter table public.app_feedback enable row level security;
alter table public.gallery_images enable row level security;
alter table public.app_actions enable row level security;
alter table public.app_banners enable row level security;

create policy notices_read on public.notices for select to authenticated using (app.is_desk(studio_id) or (app.in_studio(studio_id) and active));
create policy notices_manage on public.notices for all to authenticated using (app.can(studio_id, 'notices')) with check (app.can(studio_id, 'notices'));
create policy rules_read on public.rules for select to authenticated using (app.is_desk(studio_id) or (app.in_studio(studio_id) and active));
create policy rules_manage on public.rules for all to authenticated using (app.can(studio_id, 'rules')) with check (app.can(studio_id, 'rules'));
create policy equipment_desk on public.equipment for all to authenticated using (app.is_desk(studio_id)) with check (app.is_desk(studio_id));
create policy feedback_read on public.app_feedback for select to authenticated using (app.can(studio_id, 'feedback') or app.is_self(member_id));
create policy gallery_read on public.gallery_images for select to authenticated using (app.in_studio(studio_id));
create policy gallery_manage on public.gallery_images for all to authenticated using (app.can(studio_id, 'app_settings')) with check (app.can(studio_id, 'app_settings'));
create policy actions_read on public.app_actions for select to authenticated using (app.in_studio(studio_id));
create policy actions_owner on public.app_actions for all to authenticated using (app.can(studio_id, 'app_settings')) with check (app.can(studio_id, 'app_settings'));
create policy banners_read on public.app_banners for select to authenticated using (app.in_studio(studio_id));
create policy banners_manage on public.app_banners for all to authenticated using (app.can(studio_id, 'app_settings')) with check (app.can(studio_id, 'app_settings'));

-- Services List (App Settings): owner, or staff with App Settings rights.
create policy services_app_settings on public.services for update to authenticated
  using (app.can(studio_id, 'app_settings')) with check (app.can(studio_id, 'app_settings'));

-- Front desk with Fitness Center rights may edit the center (through save_center_info); the
-- studios row itself stays owner-only for direct writes.

revoke all on function public.save_studio_section(uuid, text, jsonb) from public, anon;
revoke all on function public.save_center_info(uuid, jsonb) from public, anon;
revoke all on function public.save_center_private(uuid, jsonb) from public, anon;
revoke all on function public.save_currency(uuid, text, text) from public, anon;
revoke all on function public.set_studio_secret(uuid, text, text) from public, anon;
revoke all on function public.studio_secret_status(uuid) from public, anon;
revoke all on function public.send_feedback(uuid, text) from public, anon;
revoke all on function public.notify_members(uuid, text, uuid) from public, anon;
grant execute on function public.save_studio_section(uuid, text, jsonb), public.save_center_info(uuid, jsonb),
  public.save_center_private(uuid, jsonb), public.save_currency(uuid, text, text), public.set_studio_secret(uuid, text, text),
  public.studio_secret_status(uuid), public.send_feedback(uuid, text), public.notify_members(uuid, text, uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- The website shows the center's own timings and full address when set.
-- ---------------------------------------------------------------------------
create or replace function public.site_info(p_slug text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.studios; w jsonb; v_today date;
begin
  select * into s from public.studios st
  where st.active and (p_slug is null or st.slug = p_slug)
  order by st.created_at limit 1;
  if s.id is null then return null; end if;
  w := app.default_website() || coalesce(s.settings->'website', '{}'::jsonb);
  v_today := (now() at time zone coalesce(s.timezone, 'Asia/Kolkata'))::date;
  return jsonb_build_object(
    'studio', jsonb_build_object(
      'name', s.name, 'branch', s.branch_name, 'slug', s.slug, 'tag_line', s.tag_line, 'description', s.description,
      'mobile', s.mobile, 'landline', s.landline, 'email', s.email, 'street1', s.street1, 'street2', s.street2,
      'locality', s.locality, 'landmark', s.landmark,
      'city', s.city, 'state', s.state, 'pincode', s.pincode, 'facilities', to_jsonb(s.facilities),
      'logo_url', s.logo_url, 'currency', s.currency,
      'theme', coalesce(s.settings->'themes'->>'member', 'club'),
      'timings', s.settings->'timings',
      'can_sign_up', coalesce((s.settings->'app'->>'can_sign_up')::boolean, true)),
    'website', w,
    'services', (
      select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'name', coalesce(nullif(v.custom_name, ''), v.name), 'banner_url', v.banner_url)
                                order by v.sort, v.name), '[]'::jsonb)
      from public.services v where v.studio_id = s.id and v.active and v.show_in_app),
    'plans', case when coalesce((w->>'show_prices')::boolean, true) then (
      select coalesce(jsonb_agg(jsonb_build_object(
          'id', p.id, 'name', p.name, 'kind', p.kind, 'tenure_value', p.tenure_value, 'tenure_unit', p.tenure_unit,
          'session_count', p.session_count, 'unlimited_sessions', p.unlimited_sessions, 'is_free_trial', p.is_free_trial,
          'price', p.price, 'discount_price', p.discount_price, 'total_price', p.total_price, 'image_url', p.image_url,
          'description', p.description,
          'services', (select coalesce(jsonb_agg(coalesce(nullif(v.custom_name, ''), v.name) order by v.sort), '[]'::jsonb)
                       from public.services v where v.id = any (p.service_ids)))
        order by p.app_sequence, p.kind, p.total_price), '[]'::jsonb)
      from public.plans p where p.studio_id = s.id and p.active and p.show_in_app) else '[]'::jsonb end,
    'batches', case when coalesce((w->>'show_timings')::boolean, true) then (
      select coalesce(jsonb_agg(jsonb_build_object(
          'id', b.id, 'name', b.name, 'start_time', b.start_time, 'end_time', b.end_time, 'days', to_jsonb(b.days), 'gender', b.gender,
          'services', (select coalesce(jsonb_agg(coalesce(nullif(v.custom_name, ''), v.name) order by v.sort), '[]'::jsonb)
                       from public.services v where v.id = any (b.service_ids)))
        order by b.start_time, b.name), '[]'::jsonb)
      from public.batches b
      where b.studio_id = s.id and b.active
        and (b.end_date is null or b.end_date >= v_today)) else '[]'::jsonb end,
    'trainers', case when coalesce((w->>'show_trainers')::boolean, true) then (
      select coalesce(jsonb_agg(jsonb_build_object(
          'id', t.id, 'name', t.full_name, 'title', t.title, 'designation', t.designation, 'years_experience', t.years_experience,
          'star', t.star_trainer, 'photo_url', case when t.photo_url ~ '^https?://' then t.photo_url end,
          'services', (select coalesce(jsonb_agg(coalesce(nullif(v.custom_name, ''), v.name) order by v.sort), '[]'::jsonb)
                       from public.services v where v.id = any (t.service_ids)))
        order by t.star_trainer desc, t.years_experience desc nulls last, t.full_name), '[]'::jsonb)
      from public.staff t
      where t.studio_id = s.id and t.role = 'coach' and t.active and t.deleted_at is null and t.show_in_member_app) else '[]'::jsonb end,
    'results', case when coalesce((w->>'show_results')::boolean, true) then (
      select coalesce(jsonb_agg(jsonb_build_object(
          'id', r.id, 'client_name', r.client_name, 'image_url', r.image_url, 'period_value', r.period_value, 'period_unit', r.period_unit,
          'title', r.title, 'description', r.description,
          'trainer', (select t.full_name from public.staff t where t.id = r.trainer_id))
        order by r.created_at desc), '[]'::jsonb)
      from public.transformations r where r.studio_id = s.id and r.consent and r.show_in_app) else '[]'::jsonb end
  );
end $$;
revoke all on function public.site_info(text) from public;
grant execute on function public.site_info(text) to anon, authenticated;

-- ---------------------------------------------------------------------------
-- Grants (as in part 4, plus: stored passwords are unreachable, feedback is added only
-- through send_feedback, device operations are never edited, and the website summary
-- stays open to visitors).
-- ---------------------------------------------------------------------------
create or replace procedure app.apply_grants()
language plpgsql as $$
begin
  grant usage on schema public to authenticated, service_role;
  grant select, insert, update, delete on all tables in schema public to authenticated;
  grant all on all tables in schema public to service_role;
  grant all on all sequences in schema public to authenticated, service_role;
  revoke all on all tables in schema public from anon;
  revoke execute on all functions in schema public from public, anon;
  grant execute on all functions in schema public to authenticated, service_role;
  revoke insert, update, delete on public.activity_log, public.receipt_changes, public.member_medical,
    public.attendance_deletions, public.class_bookings from authenticated;
  revoke insert, update on public.payroll_entries from authenticated;
  revoke update on public.leave_requests from authenticated;
  revoke all on public.studio_secrets from authenticated;
  revoke insert, update, delete on public.app_feedback from authenticated;
  revoke update, delete on public.device_operations from authenticated;
  grant execute on function public.site_info(text) to anon;
end $$;
call app.apply_grants();

-- ===== 20261011000013_analysis.sql =====
-- Shaan Fitness app · 13. Analysis: YDL's twenty analysis reports
-- Each report is one read-only function that returns its page's numbers as JSON, worked out
-- in the studio's own time zone. Each checks who is asking first: the owner always; front desk
-- staff only on the pages YDL gives them (Traffic, Members, Enquiry FollowUp Stage, Follow up,
-- Conversion, Enquiry and Daily Collection), unless the owner hid the page for their employee type.
--
-- Shared meanings (same as the dashboard and registers):
--   collection   = receipts (payments, not write-offs or refunds) that are not cancelled, by receipt date
--   a sale/bill  = a gym or PT subscription that is not deleted or cancelled, by invoice date
--   new/renewal  = the subscription's is_renewal flag (a client's first gym or first PT plan is new)
--   a conversion = a new (not renewal) gym or PT subscription
--   live         = a subscription that is active or frozen today

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------
create or replace function app.analysis_require(p_studio uuid, p_page text, p_desk boolean default false, p_key text default null)
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if app.is_owner(p_studio) then return; end if;
  if p_desk and exists (
    select 1 from public.staff s
    where s.studio_id = p_studio and s.user_id = (select auth.uid()) and s.active and s.deleted_at is null and s.role = 'front_desk'
      and not (coalesce(app.access_control(p_studio) -> 'nav_off' -> coalesce(s.access_type, 'front_desk_exec'), '[]'::jsonb) ? p_page)
      and (p_key is null or (coalesce(app.access_control(p_studio) -> coalesce(s.access_type, 'front_desk_exec') -> p_key, '[]'::jsonb) ? 'on'))
  ) then return; end if;
  raise exception 'You don''t have access to %. Ask the owner (Staff › Staff Access Control).', p_page using errcode = '42501';
end $$;

-- YDL's age bands; null outside them or when the date of birth is missing.
create or replace function app.age_group(p_dob date, p_today date)
returns text language sql immutable as $$
  select case
    when p_dob is null then null
    when a between 18 and 24 then '18-24' when a between 25 and 34 then '25-34' when a between 35 and 44 then '35-44'
    when a between 45 and 54 then '45-54' when a between 55 and 64 then '55-64' end
  from (select extract(year from age(p_today, p_dob))::int as a) x;
$$;

create or replace function app.member_levels(p_studio uuid)
returns text[] language sql stable security definer set search_path = '' as $$
  select coalesce((select array_agg(l.label order by l.sort) from public.list_items l
                   where l.studio_id = p_studio and l.list = 'member_level' and l.active),
                  array['Beginner', 'Intermediate', 'Advanced']);
$$;

-- Months of a year that have started (12 for past years) — YDL divides by these for averages.
create or replace function app.months_elapsed(p_studio uuid, p_year int)
returns int language sql stable security definer set search_path = '' as $$
  select case
    when p_year < extract(year from app.today(p_studio))::int then 12
    when p_year > extract(year from app.today(p_studio))::int then 0
    else extract(month from app.today(p_studio))::int end;
$$;

grant execute on function app.analysis_require(uuid, text, boolean, text), app.age_group(date, date), app.member_levels(uuid),
  app.months_elapsed(uuid, int) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 1. Traffic Analysis (YDL /gym-traffic/)
-- ---------------------------------------------------------------------------
create or replace function public.analysis_traffic(p_studio uuid, p_from date, p_to date,
  p_genders text[] default '{}', p_ages text[] default '{}', p_levels text[] default '{}', p_week text default 'current')
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_today date; v_tz text; v_cap int; v_mon date; v_levels text[];
begin
  perform app.analysis_require(p_studio, 'Traffic Analysis', true, 'traffic_insight');
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Choose a date range'; end if;
  if p_to - p_from > 731 then raise exception 'Choose a range of up to two years'; end if;
  select s.timezone, s.capacity into v_tz, v_cap from public.studios s where s.id = p_studio;
  v_today := app.today(p_studio);
  v_mon := v_today - (extract(isodow from v_today)::int - 1) - case when p_week = 'last' then 7 else 0 end;
  v_levels := app.member_levels(p_studio);
  return (
    with m as (
      select m.id, m.gender, app.age_group(m.date_of_birth, v_today) as age, m.level
      from public.members m
      where m.studio_id = p_studio and m.deleted_at is null
        and (cardinality(coalesce(p_genders, '{}')) = 0 or m.gender = any (p_genders))
        and (cardinality(coalesce(p_ages, '{}')) = 0 or app.age_group(m.date_of_birth, v_today) = any (p_ages))
        and (cardinality(coalesce(p_levels, '{}')) = 0 or m.level = any (p_levels))
    ), a as (
      select a.member_id, a.date, a.check_out, m.gender, m.age, m.level,
             extract(hour from a.check_in at time zone v_tz)::int as h
      from public.attendance a join m on m.id = a.member_id
      where a.studio_id = p_studio and a.status = 'present'
    ), r as (select * from a where a.date between p_from and p_to)
    select jsonb_build_object(
      'today', v_today,
      'present', (select jsonb_build_object('total', count(*), 'male', count(*) filter (where gender = 'male'),
                    'female', count(*) filter (where gender = 'female'), 'other', count(*) filter (where gender = 'other'))
                  from a where a.date = v_today and a.check_out is null),
      'capacity', v_cap,
      'all_total', (select count(*) from a),
      'all_unique', (select count(distinct member_id) from a),
      'range_total', (select count(*) from r),
      'range_unique', (select count(distinct member_id) from r),
      'days', p_to - p_from + 1,
      'daily', (select coalesce(jsonb_agg(jsonb_build_object('date', g.d, 'n', coalesce(c.n, 0)) order by g.d), '[]'::jsonb)
                from (select d::date as d from generate_series(p_from::timestamp, p_to::timestamp, interval '1 day') d) g
                left join (select date, count(*) as n from r group by date) c on c.date = g.d),
      'parts', (select jsonb_build_object(
                  'morning', count(*) filter (where h >= 5 and h < 12), 'afternoon', count(*) filter (where h >= 12 and h < 17),
                  'evening', count(*) filter (where h >= 17 and h < 21), 'late_night', count(*) filter (where h >= 21 or h < 5)) from r),
      'gender', (select jsonb_build_object('male', count(*) filter (where gender = 'male'), 'female', count(*) filter (where gender = 'female'),
                   'other', count(*) filter (where gender = 'other'), 'unknown', count(*) filter (where gender is null)) from r),
      'ages', (select jsonb_agg(x order by k) from (
                 select g.g as k, jsonb_build_object('label', g.g, 'total', count(r.member_id),
                   'male', count(r.member_id) filter (where r.gender = 'male'), 'female', count(r.member_id) filter (where r.gender = 'female'),
                   'other', count(r.member_id) filter (where r.gender = 'other')) as x
                 from unnest(array['18-24', '25-34', '35-44', '45-54', '55-64']) g(g) left join r on r.age = g.g group by g.g) t),
      'levels', (select jsonb_agg(x order by k) from (
                 select g.i as k, jsonb_build_object('label', g.g, 'total', count(r.member_id),
                   'male', count(r.member_id) filter (where r.gender = 'male'), 'female', count(r.member_id) filter (where r.gender = 'female'),
                   'other', count(r.member_id) filter (where r.gender = 'other')) as x
                 from unnest(v_levels) with ordinality g(g, i) left join r on r.level = g.g group by g.g, g.i) t),
      'week_start', v_mon,
      'week', (select jsonb_agg(x order by k) from (
                 select g.d as k, jsonb_build_object('date', g.d, 'total', count(a.member_id),
                   'male', count(a.member_id) filter (where a.gender = 'male'), 'female', count(a.member_id) filter (where a.gender = 'female'),
                   'other', count(a.member_id) filter (where a.gender = 'other'), 'unknown', count(a.member_id) filter (where a.member_id is not null and a.gender is null)) as x
                 from (select (v_mon + i) as d from generate_series(0, 6) i) g left join a on a.date = g.d group by g.d) t)
    )
  );
end $$;

-- ---------------------------------------------------------------------------
-- 2. Members Analysis (YDL /gym-members-report/)
-- ---------------------------------------------------------------------------
create or replace function public.analysis_members(p_studio uuid, p_year int)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_today date; v_levels text[];
begin
  perform app.analysis_require(p_studio, 'Members Analysis', true, 'members_insight');
  v_today := app.today(p_studio);
  v_levels := app.member_levels(p_studio);
  return (
    with m as (
      select m.id, m.gender, m.level, app.age_group(m.date_of_birth, v_today) as age,
             coalesce(m.joined_on, (m.converted_at at time zone 'Asia/Kolkata')::date, m.created_at::date) as joined
      from public.members m where m.studio_id = p_studio and m.kind = 'member' and m.deleted_at is null
    ), s as (
      select s.member_id, s.start_date, s.end_date, app.subscription_state(s) as st
      from public.subscriptions s join m on m.id = s.member_id
      where s.kind in ('gym', 'pt') and s.deleted_at is null and s.cancelled_at is null
    ), live as (
      select distinct member_id from s where st in ('active', 'frozen')
    ), bounced as (   -- members with no live or upcoming plan: days since their last plan ended
      select s.member_id, greatest(v_today - max(s.end_date), 0) as days
      from s group by s.member_id
      having not bool_or(s.st in ('active', 'frozen', 'pending'))
    ), att as (
      select a.member_id, max(a.date) as last_date
      from public.attendance a join m on m.id = a.member_id where a.status = 'present' group by a.member_id
    ), firsts as (
      select member_id, min(start_date) as first_start from s group by member_id
    ), st as (
      select m.*, (l.member_id is not null) as is_live,
        case when t.member_id is null then 'never' when t.last_date >= v_today - 14 then 'active' else 'inactive' end as checkins
      from m left join live l on l.member_id = m.id left join att t on t.member_id = m.id
    )
    select jsonb_build_object(
      'today', v_today,
      'members', (select jsonb_build_object('total', count(*), 'male', count(*) filter (where gender = 'male'),
                    'female', count(*) filter (where gender = 'female'), 'other', count(*) filter (where gender = 'other')) from st),
      'live', (select jsonb_build_object('total', count(*), 'male', count(*) filter (where gender = 'male'),
                 'female', count(*) filter (where gender = 'female'), 'other', count(*) filter (where gender = 'other')) from st where is_live),
      'bounced', (select jsonb_build_object('d7', count(*) filter (where days <= 7), 'd15', count(*) filter (where days <= 15),
                    'd30', count(*) filter (where days <= 30), 'over30', count(*) filter (where days > 30)) from bounced),
      'new_30', (select count(*) from m where joined > v_today - 30 and joined <= v_today),
      'status', (select jsonb_object_agg(c, jsonb_build_object('total', n, 'male', nm, 'female', nf, 'other', no_)) from (
                   select c.c, count(st.id) as n, count(st.id) filter (where st.gender = 'male') as nm,
                     count(st.id) filter (where st.gender = 'female') as nf, count(st.id) filter (where st.gender = 'other') as no_
                   from unnest(array['active', 'inactive', 'never']) c(c) left join st on st.checkins = c.c group by c.c) t),
      'ages', (select jsonb_agg(x order by k) from (
                 select g.g as k, jsonb_build_object('label', g.g, 'total', count(m.id), 'male', count(m.id) filter (where m.gender = 'male'),
                   'female', count(m.id) filter (where m.gender = 'female'), 'other', count(m.id) filter (where m.gender = 'other')) as x
                 from unnest(array['18-24', '25-34', '35-44', '45-54', '55-64']) g(g) left join m on m.age = g.g group by g.g) t),
      'levels', (select jsonb_agg(x order by k) from (
                 select g.i as k, jsonb_build_object('label', g.g, 'total', count(m.id), 'male', count(m.id) filter (where m.gender = 'male'),
                   'female', count(m.id) filter (where m.gender = 'female'), 'other', count(m.id) filter (where m.gender = 'other')) as x
                 from unnest(v_levels) with ordinality g(g, i) left join m on m.level = g.g group by g.g, g.i) t),
      'year', p_year,
      'months', (select jsonb_agg(jsonb_build_object('month', k,
                   'new_active', case when ms > v_today then 0 else (select count(*) from firsts f where f.first_start between ms and me) end,
                   'all_active', case when ms > v_today then 0 else (select count(distinct s.member_id) from s
                                   where s.start_date <= me and s.end_date >= ms and s.st not in ('transferred', 'upgraded', 'downgraded')) end) order by k)
                 from (select k, make_date(p_year, k, 1) as ms, (make_date(p_year, k, 1) + interval '1 month')::date - 1 as me
                       from generate_series(1, 12) k) mm)
    )
  );
end $$;

-- ---------------------------------------------------------------------------
-- 3. Enquiry FollowUp Stage Analysis (YDL /gym-enquiry-report/)
--    Stage of each open enquiry: on a trial, expected to join (convertibility "Expected"), or still in follow-up.
-- ---------------------------------------------------------------------------
create or replace function public.analysis_enquiry_stages(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_today date; v_levels text[]; v_expected text[];
begin
  perform app.analysis_require(p_studio, 'Enquiry FollowUp Stage Analysis', true);
  v_today := app.today(p_studio);
  v_levels := app.member_levels(p_studio);
  select coalesce(array_agg(lower(l.label)), '{}') || array['expected'] into v_expected
  from public.list_items l where l.studio_id = p_studio and l.list = 'convertibility' and l.kind = 'expected';
  return (
    with e as (
      select m.id, m.gender, m.level, m.lead_status, m.enquiry_date, app.age_group(m.date_of_birth, v_today) as age,
        case when m.lead_status <> 'open' then null
             when exists (select 1 from public.subscriptions s where s.member_id = m.id and s.kind = 'trial' and s.deleted_at is null and s.cancelled_at is null) then 'trial'
             when lower(coalesce(m.convertibility, '')) = any (v_expected) then 'expected'
             else 'followup' end as stage
      from public.members m where m.studio_id = p_studio and m.kind = 'enquiry' and m.deleted_at is null
    )
    select jsonb_build_object(
      'enquiries', (select jsonb_build_object('total', count(*), 'male', count(*) filter (where gender = 'male'),
                      'female', count(*) filter (where gender = 'female'), 'other', count(*) filter (where gender = 'other')) from e),
      'stages', (select jsonb_object_agg(c, jsonb_build_object('total', n, 'male', nm, 'female', nf, 'other', no_)) from (
                   select c.c, count(e.id) as n, count(e.id) filter (where e.gender = 'male') as nm,
                     count(e.id) filter (where e.gender = 'female') as nf, count(e.id) filter (where e.gender = 'other') as no_
                   from unnest(array['followup', 'trial', 'expected']) c(c) left join e on e.stage = c.c group by c.c) t),
      'not_interested', (select count(*) from e where lead_status = 'not_interested'),
      'new_30', (select count(*) from e where enquiry_date > v_today - 30 and enquiry_date <= v_today),
      'ages', (select jsonb_agg(x order by k) from (
                 select g.g as k, jsonb_build_object('label', g.g, 'total', count(e.id), 'male', count(e.id) filter (where e.gender = 'male'),
                   'female', count(e.id) filter (where e.gender = 'female'), 'other', count(e.id) filter (where e.gender = 'other')) as x
                 from unnest(array['18-24', '25-34', '35-44', '45-54', '55-64']) g(g) left join e on e.age = g.g group by g.g) t),
      'levels', (select jsonb_agg(x order by k) from (
                 select g.i as k, jsonb_build_object('label', g.g, 'total', count(e.id), 'male', count(e.id) filter (where e.gender = 'male'),
                   'female', count(e.id) filter (where e.gender = 'female'), 'other', count(e.id) filter (where e.gender = 'other')) as x
                 from unnest(v_levels) with ordinality g(g, i) left join e on e.level = g.g group by g.g, g.i) t)
    )
  );
end $$;

-- ---------------------------------------------------------------------------
-- Collections for a period, split the way YDL's Collection, Billing and P&L pages split them.
-- p_filter (Billing Analysis): plan, service, created_by, mode, status (paid|cancelled), client_rep,
-- gender, sub_status (active|pending|expired), batch.
-- ---------------------------------------------------------------------------
create or replace function app.collection_rows(p_studio uuid, p_from date, p_to date, p_filter jsonb default '{}')
returns table (amount numeric, mode text, purpose text, kind text, is_renewal boolean, source text, bill_rep uuid, client_rep uuid,
               added_by uuid, receipt_date date, subscription_id uuid, member_id uuid)
language sql stable security definer set search_path = '' as $$
  select x.amount, coalesce(nullif(trim(x.mode), ''), 'Not given'), x.purpose,
    case when x.purpose <> 'subscription' or s.id is null then 'other' when s.kind = 'trial' then 'gym' else s.kind end,
    coalesce(s.is_renewal, false), coalesce(nullif(trim(m.source_promotion), ''), 'Unknown'),
    coalesce(x.bill_rep_id, s.bill_rep_id), s.client_rep_id, x.added_by, x.receipt_date, s.id, x.member_id
  from public.payments x
  join public.members m on m.id = x.member_id
  left join public.subscriptions s on s.id = x.subscription_id
  left join public.plans p on p.id = s.plan_id
  where x.studio_id = p_studio and x.kind = 'payment' and x.receipt_date between p_from and p_to
    and x.status = case when coalesce(p_filter->>'status', '') = 'cancelled' then 'cancelled' else 'paid' end
    and (coalesce(p_filter->>'plan', '') = '' or s.plan_id = (p_filter->>'plan')::uuid)
    and (coalesce(p_filter->>'service', '') = '' or (p_filter->>'service')::uuid = any (p.service_ids))
    and (coalesce(p_filter->>'created_by', '') = '' or x.added_by = (p_filter->>'created_by')::uuid)
    and (coalesce(p_filter->>'mode', '') = '' or lower(x.mode) = lower(p_filter->>'mode'))
    and (coalesce(p_filter->>'client_rep', '') = '' or s.client_rep_id = (p_filter->>'client_rep')::uuid)
    and (coalesce(p_filter->>'bill_rep', '') = '' or coalesce(x.bill_rep_id, s.bill_rep_id) = (p_filter->>'bill_rep')::uuid)
    and (coalesce(p_filter->>'gender', '') = '' or m.gender = p_filter->>'gender')
    and (coalesce(p_filter->>'batch', '') = '' or s.batch_id = (p_filter->>'batch')::uuid)
    and (coalesce(p_filter->>'sub_status', '') = '' or (s.id is not null and case p_filter->>'sub_status'
           when 'active' then app.subscription_state(s) in ('active', 'frozen')
           when 'pending' then app.subscription_state(s) = 'pending'
           when 'expired' then app.subscription_state(s) in ('expired', 'used') else true end));
$$;
revoke execute on function app.collection_rows(uuid, date, date, jsonb) from public;

-- Gym/PT × new/renewal, by payment mode and by the client's source of promotion.
create or replace function app.collection_summary(p_studio uuid, p_from date, p_to date, p_filter jsonb default '{}')
returns jsonb language sql stable security definer set search_path = '' as $$
  with x as (select * from app.collection_rows(p_studio, p_from, p_to, p_filter))
  select jsonb_build_object(
    'services', (select jsonb_build_object(
        'gym_new', coalesce(sum(amount) filter (where kind = 'gym' and not is_renewal), 0),
        'gym_renewal', coalesce(sum(amount) filter (where kind = 'gym' and is_renewal), 0),
        'pt_new', coalesce(sum(amount) filter (where kind = 'pt' and not is_renewal), 0),
        'pt_renewal', coalesce(sum(amount) filter (where kind = 'pt' and is_renewal), 0),
        'other', coalesce(sum(amount) filter (where kind = 'other'), 0),
        'total', coalesce(sum(amount), 0), 'receipts', count(*)) from x),
    'modes', (select coalesce(jsonb_agg(jsonb_build_object('label', mode, 'amount', amt, 'n', n) order by amt desc, mode), '[]'::jsonb)
              from (select mode, sum(amount) as amt, count(*) as n from x group by mode) t),
    'promotion', (select coalesce(jsonb_agg(jsonb_build_object('label', source, 'amount', amt, 'n', n) order by amt desc, source), '[]'::jsonb)
                  from (select source, sum(amount) as amt, count(*) as n from x group by source) t)
  );
$$;
revoke execute on function app.collection_summary(uuid, date, date, jsonb) from public;

-- Collections per staff member (bill rep, client rep or receipt maker), split gym/PT × new/renewal.
create or replace function app.collection_by_staff(p_studio uuid, p_from date, p_to date, p_filter jsonb, p_by text)
returns jsonb language sql stable security definer set search_path = '' as $$
  with x as (select *, case p_by when 'bill_rep' then bill_rep when 'client_rep' then client_rep else added_by end as who
             from app.collection_rows(p_studio, p_from, p_to, p_filter))
  select coalesce(jsonb_agg(jsonb_build_object('staff_id', t.who, 'name', coalesce(st.full_name, 'Not set'), 'staff_code', st.staff_code,
           'role', st.role, 'pt_renewal', t.pt_r, 'pt_new', t.pt_n, 'gym_renewal', t.gym_r, 'gym_new', t.gym_n, 'other', t.oth, 'total', t.total)
         order by t.total desc, st.full_name), '[]'::jsonb)
  from (select who, coalesce(sum(amount) filter (where kind = 'pt' and is_renewal), 0) as pt_r, coalesce(sum(amount) filter (where kind = 'pt' and not is_renewal), 0) as pt_n,
          coalesce(sum(amount) filter (where kind = 'gym' and is_renewal), 0) as gym_r, coalesce(sum(amount) filter (where kind = 'gym' and not is_renewal), 0) as gym_n,
          coalesce(sum(amount) filter (where kind = 'other'), 0) as oth, sum(amount) as total
        from x group by who) t
  left join public.staff st on st.id = t.who;
$$;
revoke execute on function app.collection_by_staff(uuid, date, date, jsonb, text) from public;

-- ---------------------------------------------------------------------------
-- 4. Collection Analysis (YDL /gym-collection-analysis/): one side of "This v/s That".
-- ---------------------------------------------------------------------------
create or replace function public.analysis_collection(p_studio uuid, p_from date, p_to date, p_client_rep uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.analysis_require(p_studio, 'Collection Analysis');
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Choose a date range'; end if;
  return app.collection_summary(p_studio, p_from, p_to,
    case when p_client_rep is null then '{}'::jsonb else jsonb_build_object('client_rep', p_client_rep) end);
end $$;

-- ---------------------------------------------------------------------------
-- 5. Subscriptions Analysis (YDL /gym-subscription-analysis/)
-- ---------------------------------------------------------------------------
create or replace function public.analysis_subscriptions(p_studio uuid, p_year int, p_from date default null, p_to date default null,
  p_client_rep uuid default null, p_gender text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_n int;
begin
  perform app.analysis_require(p_studio, 'Subscriptions Analysis', true, 'subscription_insight');
  v_n := greatest(app.months_elapsed(p_studio, p_year), 1);
  return (
    with y as (
      select s.kind, extract(month from s.invoice_date)::int as k
      from public.subscriptions s
      where s.studio_id = p_studio and s.kind in ('gym', 'pt') and s.deleted_at is null and s.cancelled_at is null
        and s.invoice_date >= make_date(p_year, 1, 1) and s.invoice_date < make_date(p_year + 1, 1, 1)
    ), months as (
      select k, count(y.k) filter (where y.kind = 'gym') as gym, count(y.k) filter (where y.kind = 'pt') as pt
      from generate_series(1, 12) k left join y using (k) group by k
    ), o as (
      select o.plan_id, o.state, o.total_amount, o.paid_amount, o.balance_amount
      from public.subscription_overview o
      where o.studio_id = p_studio and o.kind in ('gym', 'pt', 'trial') and o.deleted_at is null and o.cancelled_at is null
        and (p_from is null or o.invoice_date >= p_from) and (p_to is null or o.invoice_date <= p_to)
        and (p_client_rep is null or o.client_rep_id = p_client_rep)
        and (coalesce(p_gender, '') = '' or o.member_gender = p_gender)
    )
    select jsonb_build_object(
      'year', p_year, 'months_elapsed', v_n,
      'months', (select jsonb_agg(jsonb_build_object('month', k, 'gym', gym, 'pt', pt, 'total', gym + pt) order by k) from months),
      'average', (select jsonb_build_object('total', round(sum(gym + pt)::numeric / v_n, 1), 'gym', round(sum(gym)::numeric / v_n, 1),
                    'pt', round(sum(pt)::numeric / v_n, 1)) from months),
      'max', (select jsonb_build_object('month', k, 'total', gym + pt) from months order by gym + pt desc, k limit 1),
      'plans', (select coalesce(jsonb_agg(jsonb_build_object('plan_id', p.id, 'name', p.name, 'active_plan', p.active,
                   'subscriptions', t.n, 'active', t.act, 'pending', t.pen, 'inactive', t.ina,
                   'billing', t.bill, 'received', t.paid, 'balance', t.bal) order by t.n desc, p.name), '[]'::jsonb)
                from public.plans p
                join (select plan_id, count(*) as n, count(*) filter (where state in ('active', 'frozen')) as act,
                        count(*) filter (where state = 'pending') as pen, count(*) filter (where state in ('expired', 'used')) as ina,
                        sum(total_amount) as bill, sum(paid_amount) as paid, sum(balance_amount) as bal
                      from o group by plan_id) t on t.plan_id = p.id)
    )
  );
end $$;

-- ---------------------------------------------------------------------------
-- 6. Follow up Analysis (YDL /followup-analysis/), by due date.
-- ---------------------------------------------------------------------------
create or replace function public.analysis_follow_ups(p_studio uuid, p_from date, p_to date, p_staff uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_tz text;
begin
  perform app.analysis_require(p_studio, 'Follow up Analysis', true);
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Choose a date range'; end if;
  select s.timezone into v_tz from public.studios s where s.id = p_studio;
  return (
    with f as (
      select f.status, f.assigned_to,
        case
          when k.kind in ('enquiry', 'balance_due', 'renewal', 'birthday', 'anniversary', 'feedback', 'freeze', 'measurement', 'pt_renewal', 'irregular') then k.kind
          when k.kind in ('trial', 'pt_trial') then 'trial'
          when lower(f.type) = 'commitment' then 'commitment'
          else 'other' end as grp
      from public.follow_ups f
      join public.members m on m.id = f.member_id and m.deleted_at is null
      left join public.list_items k on k.studio_id = f.studio_id and k.list = 'followup_type' and k.label = f.type
      where f.studio_id = p_studio and (f.due_at at time zone v_tz)::date between p_from and p_to
        and (p_staff is null or f.assigned_to = p_staff)
    )
    select jsonb_build_object(
      'status', (select jsonb_build_object('open', count(*) filter (where status = 'open'), 'successful', count(*) filter (where status = 'successful'),
                   'not_interested', count(*) filter (where status = 'not_interested'), 'done', count(*) filter (where status = 'done'), 'total', count(*)) from f),
      'types', (select jsonb_object_agg(g, n) from (
                  select g.g, count(f.grp) as n
                  from unnest(array['enquiry', 'balance_due', 'renewal', 'birthday', 'anniversary', 'feedback', 'freeze', 'measurement',
                                    'pt_renewal', 'irregular', 'trial', 'other', 'commitment']) g(g)
                  left join f on f.grp = g.g group by g.g) t),
      'staff', (select coalesce(jsonb_agg(jsonb_build_object('staff_id', t.assigned_to, 'name', coalesce(st.full_name, 'Not assigned'),
                   'open', t.o, 'successful', t.s, 'not_interested', t.ni, 'done', t.d, 'total', t.n) order by t.n desc, st.full_name), '[]'::jsonb)
                from (select assigned_to, count(*) filter (where status = 'open') as o, count(*) filter (where status = 'successful') as s,
                        count(*) filter (where status = 'not_interested') as ni, count(*) filter (where status = 'done') as d, count(*) as n
                      from f group by assigned_to) t
                left join public.staff st on st.id = t.assigned_to)
    )
  );
end $$;

-- ---------------------------------------------------------------------------
-- 7. Conversion Analysis (YDL /conversion-analysis/)
-- ---------------------------------------------------------------------------
create or replace function public.analysis_conversion(p_studio uuid, p_year int)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.analysis_require(p_studio, 'Conversion Analysis', true);
  return (
    with e as (
      select m.id, m.enquiry_date from public.members m
      where m.studio_id = p_studio and m.deleted_at is null and m.enquiry_code is not null
    ), c as (
      select s.member_id, s.kind, s.invoice_date, s.total_amount
      from public.subscriptions s
      where s.studio_id = p_studio and s.kind in ('gym', 'pt') and not s.is_renewal and s.deleted_at is null and s.cancelled_at is null
        and s.invoice_date >= make_date(p_year, 1, 1) and s.invoice_date < make_date(p_year + 1, 1, 1)
    ), mm as (
      select k, make_date(p_year, k, 1) as ms, (make_date(p_year, k, 1) + interval '1 month')::date - 1 as me from generate_series(1, 12) k
    )
    select jsonb_build_object(
      'year', p_year,
      'ratio', (select jsonb_build_object('enquiries', count(*), 'converted', count(*) filter (where m.kind = 'member'))
                from public.members m where m.studio_id = p_studio and m.deleted_at is null and m.enquiry_code is not null),
      'months', (select jsonb_agg(jsonb_build_object('month', mm.k,
                   'enquiries', (select count(*) from e where e.enquiry_date between mm.ms and mm.me),
                   'same_month', (select jsonb_build_object('n', count(*), 'amount', coalesce(sum(c.total_amount), 0))
                                  from c join e on e.id = c.member_id where c.invoice_date between mm.ms and mm.me and e.enquiry_date between mm.ms and mm.me),
                   'overall', (select jsonb_build_object('n', count(*), 'amount', coalesce(sum(c.total_amount), 0)) from c where c.invoice_date between mm.ms and mm.me),
                   'gym', (select jsonb_build_object('n', count(*), 'amount', coalesce(sum(c.total_amount), 0)) from c where c.kind = 'gym' and c.invoice_date between mm.ms and mm.me),
                   'pt', (select jsonb_build_object('n', count(*), 'amount', coalesce(sum(c.total_amount), 0)) from c where c.kind = 'pt' and c.invoice_date between mm.ms and mm.me)
                 ) order by mm.k) from mm)
    )
  );
end $$;

-- One side of "This v/s That": conversions in a period, optionally for one client rep.
create or replace function public.analysis_conversion_compare(p_studio uuid, p_from date, p_to date, p_staff uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.analysis_require(p_studio, 'Conversion Analysis', true);
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Choose a date range'; end if;
  return (
    with c as (
      select s.id, s.member_id, s.created_at, m.gender, coalesce(nullif(trim(m.source_promotion), ''), 'Unknown') as source,
        (select count(*) from public.follow_ups f where f.member_id = s.member_id and f.created_at <= s.created_at) as fus
      from public.subscriptions s join public.members m on m.id = s.member_id and m.deleted_at is null
      where s.studio_id = p_studio and s.kind in ('gym', 'pt') and not s.is_renewal and s.deleted_at is null and s.cancelled_at is null
        and s.invoice_date between p_from and p_to and (p_staff is null or s.client_rep_id = p_staff)
    )
    select jsonb_build_object(
      'total', (select count(*) from c), 'male', (select count(*) from c where gender = 'male'),
      'female', (select count(*) from c where gender = 'female'), 'other', (select count(*) from c where gender = 'other'),
      'sources', (select coalesce(jsonb_agg(jsonb_build_object('label', source, 'n', n) order by n desc, source), '[]'::jsonb)
                  from (select source, count(*) as n from c group by source) t),
      'followups', (select jsonb_build_object('b0_1', count(*) filter (where fus <= 1), 'b2_5', count(*) filter (where fus between 2 and 5),
                      'b6_10', count(*) filter (where fus between 6 and 10), 'over10', count(*) filter (where fus > 10)) from c)
    )
  );
end $$;

-- ---------------------------------------------------------------------------
-- 8. Enquiry Analysis (YDL /enquiry-analysis/)
--    "Bounced" enquiries: open ones nobody has touched (no follow-up due ahead) for 15 days or more.
-- ---------------------------------------------------------------------------
create or replace function public.analysis_enquiries(p_studio uuid, p_year int)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_today date; v_tz text; v_n int;
begin
  perform app.analysis_require(p_studio, 'Enquiry Analysis', true);
  v_today := app.today(p_studio);
  select s.timezone into v_tz from public.studios s where s.id = p_studio;
  v_n := greatest(app.months_elapsed(p_studio, p_year), 1);
  return (
    with cur as (
      select m.id, m.gender, m.lead_status, m.enquiry_date,
        v_today - greatest(m.enquiry_date, coalesce((select max(greatest((f.due_at at time zone v_tz)::date, coalesce((f.responded_at at time zone v_tz)::date, '-infinity'::date)))
                                                     from public.follow_ups f where f.member_id = m.id and (f.due_at at time zone v_tz)::date <= v_today), m.enquiry_date)) as idle,
        exists (select 1 from public.follow_ups f where f.member_id = m.id and f.status = 'open' and (f.due_at at time zone v_tz)::date >= v_today) as planned
      from public.members m where m.studio_id = p_studio and m.kind = 'enquiry' and m.deleted_at is null
    ), added as (
      select m.enquiry_date from public.members m
      where m.studio_id = p_studio and m.deleted_at is null and m.enquiry_code is not null
    ), b as (select idle from cur where lead_status = 'open' and not planned and idle >= 15)
    select jsonb_build_object(
      'year', p_year, 'months_elapsed', v_n,
      'total', (select count(*) from cur), 'open', (select count(*) from cur where lead_status = 'open'),
      'not_interested', (select count(*) from cur where lead_status = 'not_interested'),
      'bounced', (select jsonb_build_object('d15_30', count(*) filter (where idle < 30), 'd30_60', count(*) filter (where idle >= 30 and idle < 60),
                    'd60_90', count(*) filter (where idle >= 60 and idle < 90), 'over90', count(*) filter (where idle >= 90)) from b),
      'new_30', (select count(*) from added where enquiry_date > v_today - 30 and enquiry_date <= v_today),
      'gender', (select jsonb_build_object(
                   'total', jsonb_build_object('male', count(*) filter (where gender = 'male'), 'female', count(*) filter (where gender = 'female'), 'other', count(*) filter (where gender = 'other')),
                   'open', jsonb_build_object('male', count(*) filter (where gender = 'male' and lead_status = 'open'), 'female', count(*) filter (where gender = 'female' and lead_status = 'open'),
                                              'other', count(*) filter (where gender = 'other' and lead_status = 'open')),
                   'not_interested', jsonb_build_object('male', count(*) filter (where gender = 'male' and lead_status = 'not_interested'),
                                              'female', count(*) filter (where gender = 'female' and lead_status = 'not_interested'),
                                              'other', count(*) filter (where gender = 'other' and lead_status = 'not_interested'))) from cur),
      'months', (select jsonb_agg(jsonb_build_object('month', k, 'n', (select count(*) from added a where extract(year from a.enquiry_date) = p_year
                   and extract(month from a.enquiry_date) = k)) order by k) from generate_series(1, 12) k),
      'average', (select round(count(*)::numeric / v_n, 1) from added a where extract(year from a.enquiry_date) = p_year)
    )
  );
end $$;

-- One side of "This v/s That": enquiries added in a period, optionally by one staff member.
create or replace function public.analysis_enquiry_compare(p_studio uuid, p_from date, p_to date, p_staff uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.analysis_require(p_studio, 'Enquiry Analysis', true);
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Choose a date range'; end if;
  return (
    with e as (
      select m.id, m.gender, m.kind, coalesce(nullif(trim(m.source_promotion), ''), 'Unknown') as source,
        coalesce(nullif(initcap(trim(m.city)), ''), 'Not given') as city,
        (select count(*) from public.follow_ups f where f.member_id = m.id) as fus
      from public.members m
      where m.studio_id = p_studio and m.deleted_at is null and m.enquiry_code is not null
        and m.enquiry_date between p_from and p_to and (p_staff is null or m.added_by = p_staff)
    )
    select jsonb_build_object(
      'total', (select count(*) from e), 'male', (select count(*) from e where gender = 'male'),
      'female', (select count(*) from e where gender = 'female'), 'other', (select count(*) from e where gender = 'other'),
      'converted', (select count(*) from e where kind = 'member'),
      'sources', (select coalesce(jsonb_agg(jsonb_build_object('label', source, 'n', n) order by n desc, source), '[]'::jsonb)
                  from (select source, count(*) as n from e group by source) t),
      'followups', (select jsonb_build_object('b0_1', count(*) filter (where fus <= 1), 'b2_5', count(*) filter (where fus between 2 and 5),
                      'b6_10', count(*) filter (where fus between 6 and 10), 'over10', count(*) filter (where fus > 10)) from e),
      'locations', (select coalesce(jsonb_agg(jsonb_build_object('label', city, 'n', n) order by n desc, city), '[]'::jsonb)
                    from (select city, count(*) as n from e group by city) t)
    )
  );
end $$;

-- ---------------------------------------------------------------------------
-- 9. Enquiry Conversion Report (YDL /staff-conversion-analysis/): per staff member.
--    Enquiries they added in the period and how many joined; bills where they are the client rep.
-- ---------------------------------------------------------------------------
create or replace function public.analysis_enquiry_conversion(p_studio uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.analysis_require(p_studio, 'Enquiry Conversion Report');
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Choose a date range'; end if;
  return (
    with e as (
      select m.added_by as who, count(*) as enq, count(*) filter (where m.kind = 'member') as conv
      from public.members m
      where m.studio_id = p_studio and m.deleted_at is null and m.enquiry_code is not null and m.enquiry_date between p_from and p_to
      group by m.added_by
    ), s as (
      select o.client_rep_id as who, count(*) as units, count(*) filter (where o.kind = 'pt') as pt_n,
        coalesce(sum(o.total_amount) filter (where o.kind = 'pt'), 0) as pt_amt, count(*) filter (where o.kind = 'gym') as gym_n,
        coalesce(sum(o.total_amount) filter (where o.kind = 'gym'), 0) as gym_amt,
        sum(o.total_amount) as sale, sum(o.paid_amount) as received, sum(o.balance_amount) as balance
      from public.subscription_overview o
      where o.studio_id = p_studio and o.kind in ('gym', 'pt') and o.deleted_at is null and o.cancelled_at is null
        and o.invoice_date between p_from and p_to
      group by o.client_rep_id
    ), j as (   -- one row per person (or "not set"), from either side
      select who, sum(enq) as enq, sum(conv) as conv, sum(units) as units, sum(pt_n) as pt_n, sum(pt_amt) as pt_amt,
        sum(gym_n) as gym_n, sum(gym_amt) as gym_amt, sum(sale) as sale, sum(received) as received, sum(balance) as balance
      from (select who, enq, conv, 0 as units, 0 as pt_n, 0 as pt_amt, 0 as gym_n, 0 as gym_amt, 0 as sale, 0 as received, 0 as balance from e
            union all
            select who, 0, 0, units, pt_n, pt_amt, gym_n, gym_amt, sale, received, balance from s) u
      group by who
    )
    select coalesce(jsonb_agg(jsonb_build_object('staff_id', j.who, 'name', coalesce(st.full_name, 'Not set'), 'staff_code', st.staff_code,
             'enquiries', j.enq, 'conversions', j.conv, 'units', j.units, 'pt_units', j.pt_n, 'pt_amount', j.pt_amt,
             'gym_units', j.gym_n, 'gym_amount', j.gym_amt, 'sale', j.sale, 'received', j.received, 'balance', j.balance)
           order by j.sale desc, j.enq desc, st.full_name), '[]'::jsonb)
    from j left join public.staff st on st.id = j.who
  );
end $$;

-- ---------------------------------------------------------------------------
-- Expenses for a period, the way YDL splits them: salary (Payroll Register, plus Salary
-- expenses typed by hand) and vendor expenses (everything else on the Expense page).
-- ---------------------------------------------------------------------------
create or replace function app.expense_rows(p_studio uuid, p_from date, p_to date)
returns table (d date, amount numeric, salary boolean, staff_id uuid, vendor_id uuid, category text)
language sql stable security definer set search_path = '' as $$
  select pe.paid_date, pe.payable, true, pe.staff_id, null::uuid, 'Salary'
  from public.payroll_entries pe
  where pe.studio_id = p_studio and pe.paid_date between p_from and p_to
  union all
  select e.expense_date, e.final_amount, lower(e.category) in ('salary', 'advance salary'), null, e.vendor_id, e.category
  from public.expenses e
  where e.studio_id = p_studio and e.expense_date between p_from and p_to
    and not exists (select 1 from public.payroll_entries pe where pe.expense_id = e.id);
$$;
revoke execute on function app.expense_rows(uuid, date, date) from public;

-- ---------------------------------------------------------------------------
-- 10. Expense Analysis (YDL /gym-expense-analysis/)
-- ---------------------------------------------------------------------------
create or replace function public.analysis_expenses(p_studio uuid, p_year int)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.analysis_require(p_studio, 'Expense Analysis');
  return (
    with x as (select extract(month from d)::int as k, amount from app.expense_rows(p_studio, make_date(p_year, 1, 1), make_date(p_year, 12, 31))),
    months as (select k, coalesce(sum(x.amount), 0) as amount, count(x.k) as n from generate_series(1, 12) k left join x using (k) group by k)
    select jsonb_build_object(
      'year', p_year,
      'months', (select jsonb_agg(jsonb_build_object('month', k, 'amount', amount, 'n', n) order by k) from months),
      'year_avg', (select jsonb_build_object('amount', round(sum(amount) / 12, 2), 'n', sum(n)) from months),
      'quarters', (select jsonb_agg(jsonb_build_object('quarter', q, 'amount', round(a / 3, 2), 'n', n) order by q) from (
                     select (k - 1) / 3 + 1 as q, sum(amount) as a, sum(n) as n from months group by 1) t)
    )
  );
end $$;

-- One side of "This v/s That".
create or replace function public.analysis_expense_compare(p_studio uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.analysis_require(p_studio, 'Expense Analysis');
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Choose a date range'; end if;
  return (
    with x as (
      select r.*, st.role, st.employee_type, st.access_type, v.name as vendor
      from app.expense_rows(p_studio, p_from, p_to) r
      left join public.staff st on st.id = r.staff_id
      left join public.vendors v on v.id = r.vendor_id
    ), sal as (
      select amount, case when role in ('coach', 'doctor') then 'trainer' when role is not null then 'staff' else 'unlinked' end as who,
        case when role in ('coach', 'doctor') then coalesce(nullif(employee_type, ''), case when role = 'doctor' then 'Doctor' else 'Trainer' end)
             when role = 'owner' then 'Gym Owner'
             else case access_type when 'manager' then 'Manager' when 'floor_manager' then 'Floor Manager' when 'admin' then 'Admin'
                    when 'sales' then 'Sales' when 'helper' then 'Helper' when 'sales_manager' then 'Sales Manager' when 'hr' then 'HR'
                    else 'Front Desk Executive' end end as type
      from x where salary
    )
    select jsonb_build_object(
      'salary', (select coalesce(sum(amount), 0) from x where salary),
      'vendor', (select coalesce(sum(amount), 0) from x where not salary),
      'total', (select coalesce(sum(amount), 0) from x),
      'trainer', (select coalesce(sum(amount), 0) from sal where who = 'trainer'),
      'staff', (select coalesce(sum(amount), 0) from sal where who = 'staff'),
      'unlinked', (select coalesce(sum(amount), 0) from sal where who = 'unlinked'),
      'staff_types', (select coalesce(jsonb_agg(jsonb_build_object('label', type, 'amount', a) order by a desc, type), '[]'::jsonb)
                      from (select type, sum(amount) as a from sal where who = 'staff' group by type) t),
      'trainer_types', (select coalesce(jsonb_agg(jsonb_build_object('label', type, 'amount', a) order by a desc, type), '[]'::jsonb)
                        from (select type, sum(amount) as a from sal where who = 'trainer' group by type) t),
      'vendors', (select coalesce(jsonb_agg(jsonb_build_object('label', vendor, 'amount', a) order by a desc, vendor), '[]'::jsonb)
                  from (select vendor, sum(amount) as a from x where not salary and vendor is not null group by vendor) t),
      'non_registered', (select coalesce(sum(amount), 0) from x where not salary and vendor is null),
      'categories', (select coalesce(jsonb_agg(jsonb_build_object('label', category, 'amount', a) order by a desc, category), '[]'::jsonb)
                     from (select category, sum(amount) as a from x where not salary group by category) t)
    )
  );
end $$;

-- ---------------------------------------------------------------------------
-- 11. Profit & Loss Analysis (YDL /profit-loss-analysis/)
-- ---------------------------------------------------------------------------
create or replace function public.analysis_profit_loss(p_studio uuid, p_year int)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.analysis_require(p_studio, 'Profit & Loss Analysis');
  return (
    with c as (select extract(month from receipt_date)::int as k, amount, kind, is_renewal
               from app.collection_rows(p_studio, make_date(p_year, 1, 1), make_date(p_year, 12, 31), '{}')),
    x as (select extract(month from d)::int as k, amount, salary from app.expense_rows(p_studio, make_date(p_year, 1, 1), make_date(p_year, 12, 31))),
    months as (
      select k,
        (select coalesce(sum(amount), 0) from c where c.k = g.k and c.kind <> 'other' and not c.is_renewal) as new,
        (select coalesce(sum(amount), 0) from c where c.k = g.k and c.kind <> 'other' and c.is_renewal) as renewal,
        (select coalesce(sum(amount), 0) from c where c.k = g.k and c.kind = 'other') as other,
        (select coalesce(sum(amount), 0) from x where x.k = g.k and x.salary) as salary,
        (select coalesce(sum(amount), 0) from x where x.k = g.k and not x.salary) as vendor
      from generate_series(1, 12) g(k)
    )
    select jsonb_build_object(
      'year', p_year,
      'months', (select jsonb_agg(jsonb_build_object('month', k, 'new', new, 'renewal', renewal, 'other', other, 'collection', new + renewal + other,
                   'salary', salary, 'vendor', vendor, 'expense', salary + vendor, 'profit', new + renewal + other - salary - vendor) order by k) from months),
      'totals', (select jsonb_build_object('collection', sum(new + renewal + other), 'expense', sum(salary + vendor),
                   'profit', sum(new + renewal + other - salary - vendor)) from months)
    )
  );
end $$;

-- Targets set for staff in the months a period touches, with what they achieved (Staff › Targets).
create or replace function app.targets_in(p_studio uuid, p_from date, p_to date, p_roles text[] default null)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('staff_id', t.staff_id, 'name', t.staff_name, 'staff_code', t.staff_code, 'role', t.staff_role,
           'year', t.year, 'month', t.month, 'target_type', t.target_type, 'achieved', t.achieved, 'tier_reached', t.tier_reached,
           'commission', t.commission_earned,
           'targets', (select jsonb_agg((x ->> 'target')::numeric order by i) from jsonb_array_elements(t.tiers) with ordinality e(x, i)),
           'highest', (select max((x ->> 'target')::numeric) from jsonb_array_elements(t.tiers) x))
         order by t.staff_name, t.year, t.month), '[]'::jsonb)
  from public.target_overview t
  where t.studio_id = p_studio and make_date(t.year, t.month, 1) <= p_to
    and (make_date(t.year, t.month, 1) + interval '1 month')::date > p_from
    and (p_roles is null or t.staff_role = any (p_roles));
$$;
revoke execute on function app.targets_in(uuid, date, date, text[]) from public;

-- ---------------------------------------------------------------------------
-- 12. Billing Analysis (YDL /customers/payments-graph/) and 13. Sales Leaderboard (/sales-leaderboard/)
-- ---------------------------------------------------------------------------
create or replace function public.analysis_billing(p_studio uuid, p_from date, p_to date, p_filter jsonb default '{}')
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_f jsonb := coalesce(p_filter, '{}');
begin
  perform app.analysis_require(p_studio, 'Billing Analysis');
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Choose a date range'; end if;
  return (
    with o as (
      select o.* from public.subscription_overview o
      left join public.plans p on p.id = o.plan_id
      where o.studio_id = p_studio and o.kind in ('gym', 'pt', 'trial') and o.deleted_at is null and o.cancelled_at is null
        and o.invoice_date between p_from and p_to
        and (coalesce(v_f->>'plan', '') = '' or o.plan_id = (v_f->>'plan')::uuid)
        and (coalesce(v_f->>'service', '') = '' or (v_f->>'service')::uuid = any (p.service_ids))
        and (coalesce(v_f->>'created_by', '') = '' or o.created_by = (v_f->>'created_by')::uuid)
        and (coalesce(v_f->>'client_rep', '') = '' or o.client_rep_id = (v_f->>'client_rep')::uuid)
        and (coalesce(v_f->>'gender', '') = '' or o.member_gender = v_f->>'gender')
        and (coalesce(v_f->>'batch', '') = '' or o.batch_id = (v_f->>'batch')::uuid)
        and (coalesce(v_f->>'sub_status', '') = '' or case v_f->>'sub_status' when 'active' then o.state in ('active', 'frozen')
               when 'pending' then o.state = 'pending' when 'expired' then o.state in ('expired', 'used') else true end)
    ), hi as (
      select (x->>'staff_id')::uuid as staff_id, max((x->>'highest')::numeric) as highest
      from jsonb_array_elements(app.targets_in(p_studio, p_from, p_to)) x group by 1
    )
    select app.collection_summary(p_studio, p_from, p_to, v_f) || jsonb_build_object(
      'plans', (select coalesce(jsonb_agg(jsonb_build_object('plan_id', t.plan_id, 'name', t.plan_name, 'subscriptions', t.n, 'active', t.act,
                   'pending', t.pen, 'inactive', t.ina, 'new', t.nw, 'renewal', t.rn, 'paid', t.paid, 'bill', t.bill) order by t.n desc, t.plan_name), '[]'::jsonb)
                from (select plan_id, plan_name, count(*) as n, count(*) filter (where state in ('active', 'frozen')) as act,
                        count(*) filter (where state = 'pending') as pen, count(*) filter (where state in ('expired', 'used')) as ina,
                        count(*) filter (where not is_renewal) as nw, count(*) filter (where is_renewal) as rn,
                        sum(paid_amount) as paid, sum(total_amount) as bill from o group by plan_id, plan_name) t),
      'billing', (select coalesce(sum(total_amount), 0) from o),
      'balance', (select coalesce(sum(balance_amount), 0) from o),
      'bill_rep', (select coalesce(jsonb_agg(r.r || jsonb_build_object('highest', hi.highest,
                      'pct', case when coalesce(hi.highest, 0) > 0 then round((r.r->>'total')::numeric * 100 / hi.highest, 1) end) order by r.i), '[]'::jsonb)
                   from jsonb_array_elements(app.collection_by_staff(p_studio, p_from, p_to, v_f, 'bill_rep')) with ordinality r(r, i)
                   left join hi on hi.staff_id = (r.r->>'staff_id')::uuid),
      'client_rep', app.collection_by_staff(p_studio, p_from, p_to, v_f, 'client_rep'),
      'created_by', app.collection_by_staff(p_studio, p_from, p_to, v_f, 'added_by'),
      'targets', app.targets_in(p_studio, p_from, p_to)
    )
  );
end $$;

-- ---------------------------------------------------------------------------
-- 14. Daily Collection Analysis (YDL /daily-collection-analysis/): one row per day of a month.
-- ---------------------------------------------------------------------------
create or replace function public.analysis_daily_collection(p_studio uuid, p_year int, p_month int,
  p_created_by uuid default null, p_bill_rep uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_from date; v_to date; v_f jsonb;
begin
  perform app.analysis_require(p_studio, 'Daily Collection Analysis', true);
  if p_month not between 1 and 12 then raise exception 'Choose a month'; end if;
  v_from := make_date(p_year, p_month, 1);
  v_to := (v_from + interval '1 month')::date - 1;
  v_f := jsonb_strip_nulls(jsonb_build_object('created_by', p_created_by, 'bill_rep', p_bill_rep));
  return (
    with pay as (select * from app.collection_rows(p_studio, v_from, v_to, v_f)),
    subs as (
      select s.invoice_date as d, s.kind, s.is_renewal, s.total_amount, (m.enquiry_code is not null and m.enquiry_date = s.invoice_date) as spot
      from public.subscriptions s join public.members m on m.id = s.member_id
      where s.studio_id = p_studio and s.kind in ('gym', 'pt') and s.deleted_at is null and s.cancelled_at is null
        and s.invoice_date between v_from and v_to
        and (p_created_by is null or s.created_by = p_created_by) and (p_bill_rep is null or s.bill_rep_id = p_bill_rep)
    ), enq as (
      select m.enquiry_date as d from public.members m
      where m.studio_id = p_studio and m.deleted_at is null and m.enquiry_code is not null and m.enquiry_date between v_from and v_to
        and (p_created_by is null or m.added_by = p_created_by)
    ), days as (
      select g.d::date as d from generate_series(v_from::timestamp, v_to::timestamp, interval '1 day') g(d)
    ), rows_ as (
      select days.d,
        (select count(*) from enq where enq.d = days.d) as enquiries,
        (select coalesce(sum(total_amount), 0) from subs where subs.d = days.d) as billing,
        (select coalesce(sum(amount), 0) from pay where pay.receipt_date = days.d) as received,
        (select jsonb_build_object('amount', coalesce(sum(total_amount), 0), 'n', count(*)) from subs where subs.d = days.d and spot and not is_renewal) as spot,
        (select count(*) from subs where subs.d = days.d and kind = 'gym' and not is_renewal) as conv_gym,
        (select count(*) from subs where subs.d = days.d and kind = 'pt' and not is_renewal) as conv_pt,
        (select jsonb_build_object('amount', coalesce(sum(amount), 0), 'n', count(*)) from pay where pay.receipt_date = days.d and kind = 'gym' and not is_renewal) as new_gym,
        (select jsonb_build_object('amount', coalesce(sum(amount), 0), 'n', count(*)) from pay where pay.receipt_date = days.d and kind = 'pt' and not is_renewal) as new_pt,
        (select jsonb_build_object('amount', coalesce(sum(amount), 0), 'n', count(*)) from pay where pay.receipt_date = days.d and kind = 'gym' and is_renewal) as ren_gym,
        (select jsonb_build_object('amount', coalesce(sum(amount), 0), 'n', count(*)) from pay where pay.receipt_date = days.d and kind = 'pt' and is_renewal) as ren_pt
      from days
    )
    select jsonb_build_object(
      'from', v_from, 'to', v_to,
      'summary', jsonb_build_object(
        'enquiries', (select count(*) from enq),
        'open_enquiries', (select count(*) from public.members m where m.studio_id = p_studio and m.kind = 'enquiry' and m.lead_status = 'open' and m.deleted_at is null),
        'billing', (select coalesce(sum(total_amount), 0) from subs),
        'received', (select coalesce(sum(amount), 0) from pay),
        'conv_gym', (select count(*) from subs where kind = 'gym' and not is_renewal),
        'conv_pt', (select count(*) from subs where kind = 'pt' and not is_renewal),
        'new_gym', (select jsonb_build_object('amount', coalesce(sum(amount), 0), 'n', count(*)) from pay where kind = 'gym' and not is_renewal),
        'new_pt', (select jsonb_build_object('amount', coalesce(sum(amount), 0), 'n', count(*)) from pay where kind = 'pt' and not is_renewal),
        'ren_gym', (select jsonb_build_object('amount', coalesce(sum(amount), 0), 'n', count(*)) from pay where kind = 'gym' and is_renewal),
        'ren_pt', (select jsonb_build_object('amount', coalesce(sum(amount), 0), 'n', count(*)) from pay where kind = 'pt' and is_renewal)),
      'days', (select jsonb_agg(to_jsonb(r) order by r.d) from rows_ r)
    )
  );
end $$;

-- ---------------------------------------------------------------------------
-- 15. PT Analysis (YDL /pt-analysis/)
-- ---------------------------------------------------------------------------
create or replace function public.analysis_pt(p_studio uuid, p_trainer uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_today date;
begin
  perform app.analysis_require(p_studio, 'PT Analysis');
  v_today := app.today(p_studio);
  return (
    with pt as (
      select s.id, s.member_id, s.trainer_id, s.start_date, s.end_date, app.subscription_state(s) as st, m.gender
      from public.subscriptions s join public.members m on m.id = s.member_id and m.deleted_at is null
      where s.studio_id = p_studio and s.kind = 'pt' and s.deleted_at is null and s.cancelled_at is null
        and (p_trainer is null or s.trainer_id = p_trainer)
    ), mem as (   -- each PT client: live now, or how long since their last PT plan ended
      select member_id, min(gender) as gender, bool_or(st in ('active', 'frozen', 'pending')) as live,
        greatest(v_today - max(end_date), 0) as days, min(start_date) as first_start
      from pt group by member_id
    )
    select jsonb_build_object(
      'total', (select count(*) from pt),
      'active', (select count(*) from pt where st in ('active', 'frozen')),
      'inactive', (select count(*) from mem where not live),
      'bounced', (select jsonb_build_object('d0_15', count(*) filter (where days < 15), 'd15_30', count(*) filter (where days >= 15 and days < 30),
                    'd30_60', count(*) filter (where days >= 30 and days < 60), 'd60_90', count(*) filter (where days >= 60 and days < 90),
                    'over90', count(*) filter (where days >= 90)) from mem where not live),
      'new_30', (select count(*) from mem where first_start > v_today - 30 and first_start <= v_today),
      'gender', jsonb_build_object(
        'total', (select jsonb_build_object('male', count(*) filter (where gender = 'male'), 'female', count(*) filter (where gender = 'female'),
                    'other', count(*) filter (where gender = 'other')) from pt),
        'active', (select jsonb_build_object('male', count(*) filter (where gender = 'male'), 'female', count(*) filter (where gender = 'female'),
                     'other', count(*) filter (where gender = 'other')) from pt where st in ('active', 'frozen')),
        'inactive', (select jsonb_build_object('male', count(*) filter (where gender = 'male'), 'female', count(*) filter (where gender = 'female'),
                       'other', count(*) filter (where gender = 'other')) from mem where not live)),
      'trainers', (select coalesce(jsonb_agg(jsonb_build_object('staff_id', st.id, 'name', coalesce(st.full_name, 'No trainer'), 'staff_code', st.staff_code,
                     'current', coalesce(st.active and st.deleted_at is null, true),
                     'total', t.n, 'active', t.act, 'inactive', t.ina) order by t.n desc, st.full_name), '[]'::jsonb)
                   from (select trainer_id, count(*) as n, count(*) filter (where pt.st in ('active', 'frozen')) as act,
                           count(*) filter (where pt.st in ('expired', 'used')) as ina from pt group by trainer_id) t
                   left join public.staff st on st.id = t.trainer_id)
    )
  );
end $$;

-- ---------------------------------------------------------------------------
-- 16. Leaderboard (YDL /tr-sales-leaderboard/): trainers' sales for a month and their targets.
--     Sales count the way Staff › Targets does: bills where the trainer is the bill rep or the trainer.
-- ---------------------------------------------------------------------------
create or replace function public.analysis_leaderboard(p_studio uuid, p_year int, p_month int)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_from date; v_to date;
begin
  perform app.analysis_require(p_studio, 'Leaderboard');
  if p_month not between 1 and 12 then raise exception 'Choose a month'; end if;
  v_from := make_date(p_year, p_month, 1);
  v_to := (v_from + interval '1 month')::date - 1;
  return (
    with tr as (
      select st.id, st.full_name, st.staff_code from public.staff st
      where st.studio_id = p_studio and st.role in ('coach', 'doctor') and st.deleted_at is null
    ), b as (
      select tr.id, s.kind, s.is_renewal, s.net_amount
      from tr join public.subscriptions s on (s.bill_rep_id = tr.id or s.trainer_id = tr.id)
      where s.studio_id = p_studio and s.kind in ('gym', 'pt') and s.deleted_at is null and s.cancelled_at is null
        and s.invoice_date between v_from and v_to
    )
    select jsonb_build_object(
      'from', v_from, 'to', v_to,
      'board', (select coalesce(jsonb_agg(jsonb_build_object('staff_id', tr.id, 'name', tr.full_name, 'staff_code', tr.staff_code,
                   'sales', t.total, 'pt_renewal', t.pt_r, 'pt_new', t.pt_n, 'gym_renewal', t.gym_r, 'gym_new', t.gym_n) order by t.total desc, tr.full_name), '[]'::jsonb)
                from (select id, sum(net_amount) as total, coalesce(sum(net_amount) filter (where kind = 'pt' and is_renewal), 0) as pt_r,
                        coalesce(sum(net_amount) filter (where kind = 'pt' and not is_renewal), 0) as pt_n,
                        coalesce(sum(net_amount) filter (where kind = 'gym' and is_renewal), 0) as gym_r,
                        coalesce(sum(net_amount) filter (where kind = 'gym' and not is_renewal), 0) as gym_n from b group by id) t
                join tr on tr.id = t.id),
      'targets', app.targets_in(p_studio, v_from, v_to, array['coach', 'doctor'])
    )
  );
end $$;

-- ---------------------------------------------------------------------------
-- 17. Revenue Forecast (YDL /revenue-forecast/): the next twelve months.
--     Renewals: gym and PT plans ending that month that haven't been renewed, at what the client paid last time.
--     Balance: unpaid balances by their scheduled payment date (overdue and undated ones count this month).
-- ---------------------------------------------------------------------------
create or replace function public.analysis_revenue_forecast(p_studio uuid, p_category uuid default null, p_created_by uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_start date;
begin
  perform app.analysis_require(p_studio, 'Revenue Forecast');
  v_start := date_trunc('month', app.today(p_studio))::date;
  return (
    with mm as (
      select i, (v_start + make_interval(months => i))::date as ms, (v_start + make_interval(months => i + 1))::date - 1 as me
      from generate_series(0, 11) i
    ), ren as (
      select s.end_date, s.total_amount, p.service_ids
      from public.subscriptions s join public.plans p on p.id = s.plan_id
      where s.studio_id = p_studio and s.kind in ('gym', 'pt') and s.status = 'live' and s.deleted_at is null and s.cancelled_at is null
        and s.end_date >= v_start and s.end_date < (v_start + interval '12 months')::date
        and (p_category is null or p_category = any (p.service_ids)) and (p_created_by is null or s.created_by = p_created_by)
        and not exists (select 1 from public.subscriptions r where r.member_id = s.member_id and r.kind = s.kind and r.id <> s.id
                          and r.start_date > s.start_date and r.deleted_at is null and r.cancelled_at is null)
    ), bal as (
      select greatest(coalesce(o.balance_due_date, v_start), v_start) as due, o.balance_amount
      from public.subscription_overview o join public.plans p on p.id = o.plan_id
      where o.studio_id = p_studio and o.balance_amount > 0 and o.deleted_at is null and o.cancelled_at is null
        and o.status = 'live' and o.state not in ('transferred', 'upgraded', 'downgraded')
        and (p_category is null or p_category = any (p.service_ids)) and (p_created_by is null or o.created_by = p_created_by)
    ), cats as (
      select sv.id, coalesce(nullif(sv.custom_name, ''), sv.name) as name, sv.sort
      from public.services sv where sv.studio_id = p_studio and sv.active
    )
    select jsonb_build_object(
      'categories', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name) order by sort, name), '[]'::jsonb) from cats),
      'months', (select jsonb_agg(jsonb_build_object('month', mm.ms,
                   'renewal', (select jsonb_build_object('amount', coalesce(sum(total_amount), 0), 'n', count(*)) from ren where end_date between mm.ms and mm.me),
                   'balance', (select jsonb_build_object('amount', coalesce(sum(balance_amount), 0), 'n', count(*)) from bal where due between mm.ms and mm.me),
                   'by_category', (select coalesce(jsonb_object_agg(cats.id, jsonb_build_object('amount', coalesce(c.amt, 0), 'n', coalesce(c.n, 0))), '{}'::jsonb)
                                   from cats left join lateral (select sum(ren.total_amount) as amt, count(*) as n from ren
                                     where ren.end_date between mm.ms and mm.me and cats.id = any (ren.service_ids)) c on true)
                 ) order by mm.i) from mm)
    )
  );
end $$;

-- ---------------------------------------------------------------------------
-- 18. Lead Source Analysis (YDL /lead-source-analysis/), by enquiry date.
--     Spot conversion: joined the day they enquired. Prices come from their first gym or PT bill.
-- ---------------------------------------------------------------------------
create or replace function public.analysis_lead_sources(p_studio uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_tz text;
begin
  perform app.analysis_require(p_studio, 'Lead Source Analysis');
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Choose a date range'; end if;
  select s.timezone into v_tz from public.studios s where s.id = p_studio;
  return (
    with e as (
      select m.id, m.kind, m.lead_status, coalesce(nullif(trim(m.source_promotion), ''), 'Unknown') as source,
        m.kind = 'member' and coalesce((m.converted_at at time zone v_tz)::date, m.joined_on) <= m.enquiry_date as spot,
        f.base_price, f.net_amount
      from public.members m
      left join lateral (select s.base_price, s.net_amount from public.subscriptions s
                         where s.member_id = m.id and s.kind in ('gym', 'pt') and s.deleted_at is null and s.cancelled_at is null
                         order by s.invoice_date, s.created_at limit 1) f on m.kind = 'member'
      where m.studio_id = p_studio and m.deleted_at is null and m.enquiry_code is not null and m.enquiry_date between p_from and p_to
    ), g as (
      select source, count(*) as total, count(*) filter (where kind = 'enquiry' and lead_status = 'open') as open,
        count(*) filter (where kind = 'enquiry' and lead_status = 'not_interested') as ni,
        count(*) filter (where spot) as spot, count(*) filter (where kind = 'member' and not spot) as followup,
        count(*) filter (where kind = 'member') as conv,
        coalesce(sum(base_price) filter (where kind = 'member'), 0) as base, coalesce(sum(net_amount) filter (where kind = 'member'), 0) as sale
      from e group by source
    )
    select jsonb_build_object(
      'rows', (select coalesce(jsonb_agg(jsonb_build_object('source', source, 'total', total, 'open', open, 'not_interested', ni, 'spot', spot,
                 'followup', followup, 'conversions', conv, 'pct', round(conv * 100.0 / nullif(total, 0), 2), 'base_price', base, 'sale_price', sale)
               order by total desc, source), '[]'::jsonb) from g),
      'total', (select jsonb_build_object('total', coalesce(sum(total), 0), 'open', coalesce(sum(open), 0), 'not_interested', coalesce(sum(ni), 0),
                 'spot', coalesce(sum(spot), 0), 'followup', coalesce(sum(followup), 0), 'conversions', coalesce(sum(conv), 0),
                 'pct', round(sum(conv) * 100.0 / nullif(sum(total), 0), 2), 'base_price', coalesce(sum(base), 0), 'sale_price', coalesce(sum(sale), 0)) from g)
    )
  );
end $$;

-- ---------------------------------------------------------------------------
-- 19. Branch Analysis (YDL /multi-branch-analysis/): one row per branch (Shaan Fitness has one).
-- ---------------------------------------------------------------------------
create or replace function public.analysis_branches(p_studio uuid, p_from date default null, p_to date default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_today date;
begin
  perform app.analysis_require(p_studio, 'Branch Analysis');
  v_today := app.today(p_studio);
  return (
    select jsonb_agg(jsonb_build_object(
      'studio_id', st.id, 'name', st.name, 'branch', st.branch_name, 'area', coalesce(nullif(st.locality, ''), st.street2, st.city),
      'open_enquiries', (select count(*) from public.members m where m.studio_id = st.id and m.kind = 'enquiry' and m.lead_status = 'open' and m.deleted_at is null),
      'enquiries_today', (select count(*) from public.members m where m.studio_id = st.id and m.enquiry_code is not null and m.deleted_at is null and m.enquiry_date = v_today),
      'enquiries_yesterday', (select count(*) from public.members m where m.studio_id = st.id and m.enquiry_code is not null and m.deleted_at is null and m.enquiry_date = v_today - 1),
      'collection_today', (select coalesce(sum(x.amount), 0) from public.payments x where x.studio_id = st.id and x.kind = 'payment' and x.status = 'paid' and x.receipt_date = v_today),
      'collection_yesterday', (select coalesce(sum(x.amount), 0) from public.payments x where x.studio_id = st.id and x.kind = 'payment' and x.status = 'paid' and x.receipt_date = v_today - 1),
      'collection', (select coalesce(sum(x.amount), 0) from public.payments x where x.studio_id = st.id and x.kind = 'payment' and x.status = 'paid'
                       and (p_from is null or x.receipt_date >= p_from) and (p_to is null or x.receipt_date <= p_to)),
      'balance', (select coalesce(sum(o.balance_amount), 0) from public.subscription_overview o where o.studio_id = st.id and o.deleted_at is null and o.cancelled_at is null
                    and o.kind in ('gym', 'pt', 'trial') and (p_from is null or o.invoice_date >= p_from) and (p_to is null or o.invoice_date <= p_to)),
      'billing', (select coalesce(sum(o.total_amount), 0) from public.subscription_overview o where o.studio_id = st.id and o.deleted_at is null and o.cancelled_at is null
                    and o.kind in ('gym', 'pt', 'trial') and (p_from is null or o.invoice_date >= p_from) and (p_to is null or o.invoice_date <= p_to))
    ) order by st.name)
    from public.studios st where st.id = p_studio
  );
end $$;

call app.apply_grants();

-- ===== 20261011000014_training.sql =====
-- Shaan Fitness app · 14. Workouts, diet and body measurements (YDL App Settings › Workouts & Diet)
-- Workout plans: a few days a week, each day a list of exercises with sets, reps or time.
-- Diet plans: meals by time of day, for every day or for a weekday, each item with its macros.
-- Coaches and the front desk assign them to clients; members see them in the app, tick off
-- exercises and add their measurements. Progress photos are seen only by the owner, the
-- client's own coach and doctor, and the client.

-- ---------------------------------------------------------------------------
-- Dropdown lists (editable in Settings › Lists)
-- ---------------------------------------------------------------------------
create or replace function app.default_training_lists()
returns table (list text, label text, sort int)
language sql immutable as $$
  with src(list, items) as (values
    ('exercise_type', array['Weight Training','Cardio','Stretching','Power Yoga','Yoga','Zumba','Crossfit','Functional','Free Body','Core',
                            'Strength Training','Aerobic Training','Abdominal conditioning','Meditation & Relaxation','Rest']),
    ('body_part', array['Chest','Shoulder','Arms','Triceps','Back','Biceps','Full Legs','Quadriceps','Calves','Hamstrings','Cardio','Abs',
                        'Glutes','Forearms','Traps','Lower Back','Full Body','Neck']),
    ('workout_goal', array['Fat Loss','Muscle Gain','Weight Gain','General Fitness','Over all fitness','Sports Specific','Marathon Training',
                           'Lean Toning','ABS','Strength building','Calisthenics','Stamina building','Maintain Weight']),
    ('plan_level', array['General','Beginner','Intermediate','Advanced']),
    ('meal_time', array['Early Morning','Breakfast','Mid Morning','Lunch','Evening Snack','Pre Workout','Post Workout','Dinner','Bed Time']),
    ('food_unit', array['g','ml','piece','cup','bowl','katori','glass','tbsp','tsp','slice','scoop','serving'])
  )
  select s.list, x.item, (x.ord * 10)::int from src s, unnest(s.items) with ordinality as x(item, ord);
$$;

create or replace function app.seed_training_lists()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.list_items (studio_id, list, label, sort)
  select new.id, d.list, d.label, d.sort from app.default_training_lists() d
  on conflict (studio_id, list, label) do nothing;
  return new;
end $$;
drop trigger if exists studios_seed_training on public.studios;
create trigger studios_seed_training after insert on public.studios for each row execute function app.seed_training_lists();

insert into public.list_items (studio_id, list, label, sort)
select s.id, d.list, d.label, d.sort from public.studios s cross join app.default_training_lists() d
where not exists (select 1 from public.list_items x where x.studio_id = s.id and x.list = d.list)
on conflict (studio_id, list, label) do nothing;

-- ---------------------------------------------------------------------------
-- Who may look at and work on a client's training
-- ---------------------------------------------------------------------------
-- Staff who can see the client (same rule as the client lists).
create or replace function app.sees_member(p_member uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.members m
    where m.id = p_member and m.deleted_at is null
      and (app.can_see_client(m.studio_id, m.added_by, m.trainer_id) or app.in_care_team(m.id) or app.has_follow_up_for(m.id))
  );
$$;

-- The owner, front desk who can see the client, and the client's own coaches.
create or replace function app.trains_member(p_member uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.in_care_team(p_member, array['coach']::public.care_role[]) or exists (
    select 1 from public.members m
    where m.id = p_member and m.deleted_at is null and app.can_see_client(m.studio_id, m.added_by, m.trainer_id)
  );
$$;

-- A coach's app switches (Trainers › Allow Workout / Allow Diet in Coach App). Owner and front desk always.
create or replace function app.may_plan(p_studio uuid, p_switch text)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.is_desk(p_studio) or exists (
    select 1 from public.staff s
    where s.studio_id = p_studio and s.user_id = (select auth.uid()) and s.active and s.role = 'coach'
      and coalesce((s.permissions->>p_switch)::boolean, true)
  );
$$;

grant execute on function app.sees_member(uuid), app.trains_member(uuid), app.may_plan(uuid, text) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Exercises: YDL's "General Exercise List" (shared, studio_id null) plus the studio's own
-- ---------------------------------------------------------------------------
create table public.exercises (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid references public.studios(id) on delete cascade,
  name text not null check (length(trim(name)) > 0),
  exercise_type text not null,
  body_part text not null,
  equipment text,
  instructions text,
  image_url text,
  video_url text,
  active boolean not null default true,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create unique index exercises_name_uq on public.exercises (coalesce(studio_id, '00000000-0000-0000-0000-000000000000'::uuid), lower(name));
create index exercises_studio_idx on public.exercises (studio_id, body_part);

-- "Exclude in App": general exercises a studio hides from its coaches and members.
create table public.exercise_exclusions (
  studio_id uuid not null references public.studios(id) on delete cascade,
  exercise_id uuid not null references public.exercises(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (studio_id, exercise_id)
);

-- ---------------------------------------------------------------------------
-- Workout plans
-- ---------------------------------------------------------------------------
create table public.workout_plans (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  name text not null check (length(trim(name)) > 0),
  goal text not null,
  level text not null default 'General',
  trainer_id uuid references public.staff(id) on delete set null,     -- "Assign By Trainer"
  days_per_week smallint not null check (days_per_week between 1 and 7),
  total_days int check (total_days is null or total_days > 0),
  instructions text,                                                  -- "Important Instruction"
  is_public boolean not null default false,                           -- members can browse it in the app
  active boolean not null default true,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index workout_plans_studio_idx on public.workout_plans (studio_id, active);

create table public.workout_plan_items (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  plan_id uuid not null references public.workout_plans(id) on delete cascade,
  day smallint not null check (day between 1 and 7),
  seq int not null default 0,
  exercise_id uuid references public.exercises(id) on delete set null,
  exercise_name text not null check (length(trim(exercise_name)) > 0),
  exercise_type text,
  body_part text,
  sets int check (sets is null or sets between 0 and 100),
  reps int check (reps is null or reps between 0 and 1000),
  time numeric(8,2) check (time is null or time >= 0),
  time_unit text not null default 'secs' check (time_unit in ('secs', 'mins', 'hours')),
  weight_kg numeric(6,2) check (weight_kg is null or weight_kg >= 0),
  rest_secs int check (rest_secs is null or rest_secs >= 0),
  notes text,
  created_at timestamptz not null default now()
);
create index workout_plan_items_plan_idx on public.workout_plan_items (plan_id, day, seq);

-- ---------------------------------------------------------------------------
-- Foods, recipes and diet plans
-- ---------------------------------------------------------------------------
-- Macros are for the stated quantity of the food (e.g. 100 g, or 1 piece).
create table public.foods (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid references public.studios(id) on delete cascade,      -- null: the general list
  name text not null check (length(trim(name)) > 0),
  quantity numeric(8,2) not null default 100 check (quantity > 0),
  unit text not null default 'g',
  calories numeric(8,2) not null default 0 check (calories >= 0),
  protein numeric(8,2) not null default 0 check (protein >= 0),
  fats numeric(8,2) not null default 0 check (fats >= 0),
  carbs numeric(8,2) not null default 0 check (carbs >= 0),
  fibre numeric(8,2) not null default 0 check (fibre >= 0),
  is_veg boolean not null default true,
  is_verified boolean not null default false,
  active boolean not null default true,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create unique index foods_name_uq on public.foods (coalesce(studio_id, '00000000-0000-0000-0000-000000000000'::uuid), lower(name));

create table public.recipes (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  name text not null check (length(trim(name)) > 0),
  quantity numeric(8,2) not null default 1 check (quantity > 0),
  unit text not null default 'serving',
  calories numeric(8,2) not null default 0 check (calories >= 0),
  protein numeric(8,2) not null default 0 check (protein >= 0),
  fats numeric(8,2) not null default 0 check (fats >= 0),
  carbs numeric(8,2) not null default 0 check (carbs >= 0),
  fibre numeric(8,2) not null default 0 check (fibre >= 0),
  prep_time_mins int check (prep_time_mins is null or prep_time_mins >= 0),
  ingredients text,
  method text,
  notes text,
  image_url text,
  pdf_url text,
  is_veg boolean not null default true,
  member_id uuid references public.members(id) on delete cascade,    -- a client's own recipe, waiting for the gym to verify it
  is_verified boolean not null default false,
  active boolean not null default true,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create index recipes_studio_idx on public.recipes (studio_id, is_verified);

create table public.diet_plans (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  name text not null check (length(trim(name)) > 0),
  goal text not null default 'General Fitness',
  level text not null default 'General',
  trainer_id uuid references public.staff(id) on delete set null,
  calories_target int check (calories_target is null or calories_target > 0),
  instructions text,
  is_public boolean not null default false,
  active boolean not null default true,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index diet_plans_studio_idx on public.diet_plans (studio_id, active);

create table public.diet_plan_items (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  plan_id uuid not null references public.diet_plans(id) on delete cascade,
  weekday smallint not null default 0 check (weekday between 0 and 7),  -- 0 = every day, 1-7 = Monday-Sunday
  meal text not null,
  meal_time time,
  seq int not null default 0,
  food_id uuid references public.foods(id) on delete set null,
  recipe_id uuid references public.recipes(id) on delete set null,
  item_name text not null check (length(trim(item_name)) > 0),
  quantity numeric(8,2) check (quantity is null or quantity > 0),
  unit text,
  calories numeric(8,2) not null default 0,
  protein numeric(8,2) not null default 0,
  fats numeric(8,2) not null default 0,
  carbs numeric(8,2) not null default 0,
  fibre numeric(8,2) not null default 0,
  notes text,
  created_at timestamptz not null default now()
);
create index diet_plan_items_plan_idx on public.diet_plan_items (plan_id, weekday, meal_time, seq);

-- ---------------------------------------------------------------------------
-- A client's plans, workout ticks and measurements
-- ---------------------------------------------------------------------------
create table public.member_workouts (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  plan_id uuid not null references public.workout_plans(id) on delete cascade,
  weekdays smallint[] not null check (cardinality(weekdays) between 1 and 7 and weekdays <@ array[1,2,3,4,5,6,7]::smallint[]),
  start_date date not null default current_date,
  end_date date,
  goal text,
  level text,
  assigned_by uuid references public.staff(id) on delete set null,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create unique index member_workouts_one_active on public.member_workouts (member_id) where active;
create index member_workouts_plan_idx on public.member_workouts (plan_id);

create table public.member_diets (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  plan_id uuid not null references public.diet_plans(id) on delete cascade,
  start_date date not null default current_date,
  end_date date,
  assigned_by uuid references public.staff(id) on delete set null,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create unique index member_diets_one_active on public.member_diets (member_id) where active;
create index member_diets_plan_idx on public.member_diets (plan_id);

create table public.workout_logs (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  item_id uuid not null references public.workout_plan_items(id) on delete cascade,
  date date not null,
  sets_done int check (sets_done is null or sets_done >= 0),
  reps_done int check (reps_done is null or reps_done >= 0),
  weight_kg numeric(6,2) check (weight_kg is null or weight_kg >= 0),
  created_at timestamptz not null default now(),
  unique (member_id, item_id, date)
);
create index workout_logs_member_idx on public.workout_logs (member_id, date desc);

-- Measurements: the studio's Measurement Settings decide which fields are asked for.
-- Body circumferences are in inches, height in cm, weight and masses in kg.
create table public.measurements (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  measured_on date not null default current_date,
  vals jsonb not null default '{}'::jsonb check (jsonb_typeof(vals) = 'object'),
  weight_kg numeric(6,2),
  height_cm numeric(6,2),
  note text,
  recorded_by uuid references public.staff(id) on delete set null,   -- null when the client added it in the app
  created_at timestamptz not null default now()
);
create index measurements_member_idx on public.measurements (member_id, measured_on desc);
create index measurements_studio_idx on public.measurements (studio_id, measured_on);

create table public.measurement_photos (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  measurement_id uuid not null references public.measurements(id) on delete cascade,
  path text not null,
  created_at timestamptz not null default now()
);
create index measurement_photos_member_idx on public.measurement_photos (member_id, created_at desc);

-- ---------------------------------------------------------------------------
-- Triggers
-- ---------------------------------------------------------------------------
create trigger exercises_fill before insert on public.exercises for each row when (new.studio_id is not null) execute function app.fill_created_by();
create trigger workout_plans_fill before insert on public.workout_plans for each row execute function app.fill_created_by();
create trigger workout_plans_touch before update on public.workout_plans for each row execute function app.touch_updated_at();
create trigger diet_plans_fill before insert on public.diet_plans for each row execute function app.fill_created_by();
create trigger diet_plans_touch before update on public.diet_plans for each row execute function app.touch_updated_at();
create trigger foods_fill before insert on public.foods for each row when (new.studio_id is not null) execute function app.fill_created_by();
create trigger recipes_fill before insert on public.recipes for each row execute function app.fill_created_by();
create trigger workout_plans_log after insert or update or delete on public.workout_plans for each row execute function app.log_activity();
create trigger diet_plans_log after insert or update or delete on public.diet_plans for each row execute function app.log_activity();
create trigger member_workouts_log after insert or update on public.member_workouts for each row execute function app.log_activity();
create trigger member_diets_log after insert or update on public.member_diets for each row execute function app.log_activity();
create trigger measurements_log after delete on public.measurements for each row execute function app.log_activity();

-- Items belong to their plan's studio, and a workout day fits the plan's week.
create or replace function app.check_plan_item()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_studio uuid; v_days int;
begin
  if tg_table_name = 'workout_plan_items' then
    select p.studio_id, p.days_per_week into v_studio, v_days from public.workout_plans p where p.id = new.plan_id;
    if new.day > v_days then raise exception 'This plan has % day(s) a week; there is no Day %', v_days, new.day; end if;
    if new.exercise_id is not null and (new.exercise_type is null or new.body_part is null) then
      select coalesce(new.exercise_type, e.exercise_type), coalesce(new.body_part, e.body_part) into new.exercise_type, new.body_part
      from public.exercises e where e.id = new.exercise_id;
    end if;
  else
    select p.studio_id into v_studio from public.diet_plans p where p.id = new.plan_id;
  end if;
  new.studio_id := v_studio;
  return new;
end $$;
create trigger workout_plan_items_check before insert or update on public.workout_plan_items for each row execute function app.check_plan_item();
create trigger diet_plan_items_check before insert or update on public.diet_plan_items for each row execute function app.check_plan_item();

-- Only the owner and front desk can mark foods and recipes verified. Staff recipes start verified;
-- a client's own recipe waits for the gym.
create or replace function app.guard_verified()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if (select auth.uid()) is null then return new; end if;
  if tg_op = 'INSERT' then
    if tg_table_name = 'recipes' then
      -- (a separate IF: foods have no member_id)
      if new.member_id is null then new.is_verified := true; else new.is_verified := false; end if;
    elsif not app.is_desk(new.studio_id) then new.is_verified := false;
    end if;
  elsif new.is_verified is distinct from old.is_verified and not app.is_desk(new.studio_id) then
    raise exception 'Only the owner or front desk can verify';
  end if;
  return new;
end $$;
create trigger foods_verified before insert or update on public.foods for each row when (new.studio_id is not null) execute function app.guard_verified();
create trigger recipes_verified before insert or update on public.recipes for each row execute function app.guard_verified();

-- A workout tick belongs to the client's own plan.
create or replace function app.check_workout_log()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  select m.studio_id into new.studio_id from public.members m where m.id = new.member_id;
  if not exists (
    select 1 from public.workout_plan_items i join public.member_workouts w on w.plan_id = i.plan_id and w.member_id = new.member_id
    where i.id = new.item_id
  ) then raise exception 'That exercise is not in this client''s workout plan'; end if;
  if new.date > app.today(new.studio_id) then raise exception 'You can''t tick off a future workout'; end if;
  return new;
end $$;
create trigger workout_logs_check before insert or update on public.workout_logs for each row execute function app.check_workout_log();

-- ---------------------------------------------------------------------------
-- Access rules
-- ---------------------------------------------------------------------------
alter table public.exercises enable row level security;
alter table public.exercise_exclusions enable row level security;
alter table public.workout_plans enable row level security;
alter table public.workout_plan_items enable row level security;
alter table public.foods enable row level security;
alter table public.recipes enable row level security;
alter table public.diet_plans enable row level security;
alter table public.diet_plan_items enable row level security;
alter table public.member_workouts enable row level security;
alter table public.member_diets enable row level security;
alter table public.workout_logs enable row level security;
alter table public.measurements enable row level security;
alter table public.measurement_photos enable row level security;

create policy exercises_read on public.exercises for select to authenticated using (studio_id is null or app.in_studio(studio_id));
create policy exercises_write on public.exercises for all to authenticated
  using (studio_id is not null and app.has_role(studio_id, array['owner', 'front_desk', 'coach']::public.staff_role[]))
  with check (studio_id is not null and app.has_role(studio_id, array['owner', 'front_desk', 'coach']::public.staff_role[]));
create policy exercise_exclusions_read on public.exercise_exclusions for select to authenticated using (app.in_studio(studio_id));
create policy exercise_exclusions_write on public.exercise_exclusions for all to authenticated
  using (app.has_role(studio_id, array['owner', 'front_desk', 'coach']::public.staff_role[]))
  with check (app.has_role(studio_id, array['owner', 'front_desk', 'coach']::public.staff_role[]));

-- Plans: every staff member reads them; members read the ones assigned to them and public ones.
create or replace function app.can_read_workout_plan(p_plan uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.workout_plans p where p.id = p_plan and (
      app.is_staff(p.studio_id)
      or (p.is_public and p.active and app.in_studio(p.studio_id))
      or exists (select 1 from public.member_workouts w join public.members m on m.id = w.member_id
                 where w.plan_id = p.id and m.user_id = (select auth.uid())))
  );
$$;
create or replace function app.can_edit_workout_plan(p_plan uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.workout_plans p where p.id = p_plan and (
      app.is_desk(p.studio_id)
      or (app.may_plan(p.studio_id, 'allow_workout') and (p.created_by in (select app.my_staff_ids()) or p.trainer_id in (select app.my_staff_ids()))))
  );
$$;
create or replace function app.can_read_diet_plan(p_plan uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.diet_plans p where p.id = p_plan and (
      app.is_staff(p.studio_id)
      or (p.is_public and p.active and app.in_studio(p.studio_id))
      or exists (select 1 from public.member_diets w join public.members m on m.id = w.member_id
                 where w.plan_id = p.id and m.user_id = (select auth.uid())))
  );
$$;
create or replace function app.can_edit_diet_plan(p_plan uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.diet_plans p where p.id = p_plan and (
      app.is_desk(p.studio_id)
      or (app.may_plan(p.studio_id, 'allow_diet') and (p.created_by in (select app.my_staff_ids()) or p.trainer_id in (select app.my_staff_ids()))))
  );
$$;
grant execute on function app.can_read_workout_plan(uuid), app.can_edit_workout_plan(uuid), app.can_read_diet_plan(uuid), app.can_edit_diet_plan(uuid)
  to authenticated, service_role;

-- A plan assigned to the signed-in member (now or before).
create or replace function app.assigned_plan(p_kind text, p_plan uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select case when p_kind = 'workout' then exists (
      select 1 from public.member_workouts w join public.members m on m.id = w.member_id where w.plan_id = p_plan and m.user_id = (select auth.uid()))
    else exists (
      select 1 from public.member_diets w join public.members m on m.id = w.member_id where w.plan_id = p_plan and m.user_id = (select auth.uid()))
    end;
$$;
grant execute on function app.assigned_plan(text, uuid) to authenticated, service_role;
-- The read rules use the row's own columns, so a new plan can be read back as it is saved (insert … returning).
create policy workout_plans_read on public.workout_plans for select to authenticated
  using (app.is_staff(studio_id) or (is_public and active and app.in_studio(studio_id)) or app.assigned_plan('workout', id));
create policy workout_plans_insert on public.workout_plans for insert to authenticated with check (app.may_plan(studio_id, 'allow_workout'));
create policy workout_plans_update on public.workout_plans for update to authenticated using (app.can_edit_workout_plan(id)) with check (app.may_plan(studio_id, 'allow_workout'));
create policy workout_plans_delete on public.workout_plans for delete to authenticated using (app.can_edit_workout_plan(id));
create policy workout_items_read on public.workout_plan_items for select to authenticated using (app.can_read_workout_plan(plan_id));
create policy workout_items_write on public.workout_plan_items for all to authenticated using (app.can_edit_workout_plan(plan_id)) with check (app.can_edit_workout_plan(plan_id));

create policy diet_plans_read on public.diet_plans for select to authenticated
  using (app.is_staff(studio_id) or (is_public and active and app.in_studio(studio_id)) or app.assigned_plan('diet', id));
create policy diet_plans_insert on public.diet_plans for insert to authenticated with check (app.may_plan(studio_id, 'allow_diet'));
create policy diet_plans_update on public.diet_plans for update to authenticated using (app.can_edit_diet_plan(id)) with check (app.may_plan(studio_id, 'allow_diet'));
create policy diet_plans_delete on public.diet_plans for delete to authenticated using (app.can_edit_diet_plan(id));
create policy diet_items_read on public.diet_plan_items for select to authenticated using (app.can_read_diet_plan(plan_id));
create policy diet_items_write on public.diet_plan_items for all to authenticated using (app.can_edit_diet_plan(plan_id)) with check (app.can_edit_diet_plan(plan_id));

create policy foods_read on public.foods for select to authenticated using (studio_id is null or app.in_studio(studio_id));
create policy foods_write on public.foods for all to authenticated
  using (studio_id is not null and app.has_role(studio_id, array['owner', 'front_desk', 'coach']::public.staff_role[]))
  with check (studio_id is not null and app.has_role(studio_id, array['owner', 'front_desk', 'coach']::public.staff_role[]));

create policy recipes_read on public.recipes for select to authenticated
  using (app.is_staff(studio_id) or (app.in_studio(studio_id) and is_verified and active) or app.is_self(member_id));
create policy recipes_staff on public.recipes for all to authenticated
  using (app.has_role(studio_id, array['owner', 'front_desk', 'coach']::public.staff_role[]))
  with check (app.has_role(studio_id, array['owner', 'front_desk', 'coach']::public.staff_role[]));
create policy recipes_member_insert on public.recipes for insert to authenticated with check (member_id is not null and app.is_self(member_id) and not is_verified);
create policy recipes_member_update on public.recipes for update to authenticated using (app.is_self(member_id) and not is_verified) with check (app.is_self(member_id) and not is_verified);
create policy recipes_member_delete on public.recipes for delete to authenticated using (app.is_self(member_id) and not is_verified);

-- Assignments go through assign_workout / assign_diet; anyone who can see the client reads them.
create policy member_workouts_read on public.member_workouts for select to authenticated using (app.sees_member(member_id) or app.is_self(member_id));
create policy member_diets_read on public.member_diets for select to authenticated using (app.sees_member(member_id) or app.is_self(member_id));

create policy workout_logs_read on public.workout_logs for select to authenticated using (app.sees_member(member_id) or app.is_self(member_id));
create policy workout_logs_write on public.workout_logs for all to authenticated
  using (app.is_self(member_id) or app.trains_member(member_id)) with check (app.is_self(member_id) or app.trains_member(member_id));

-- Measurements are added through save_measurement (it checks the values).
create policy measurements_read on public.measurements for select to authenticated using (app.sees_member(member_id) or app.is_self(member_id));
create policy measurements_delete on public.measurements for delete to authenticated
  using (app.is_owner(studio_id) or recorded_by in (select app.my_staff_ids()) or (recorded_by is null and app.is_self(member_id)));
create policy measurement_photos_read on public.measurement_photos for select to authenticated
  using (app.is_owner(studio_id) or app.in_care_team(member_id) or app.is_self(member_id));
create policy measurement_photos_delete on public.measurement_photos for delete to authenticated
  using (app.is_owner(studio_id) or app.is_self(member_id));

-- ---------------------------------------------------------------------------
-- Copying days, duplicating plans, assigning, measurements
-- ---------------------------------------------------------------------------
-- YDL "Copy Exercise for Day" and "Copy From Another Workout": adds the source day's exercises to a day.
create or replace function public.copy_workout_day(p_plan uuid, p_from_plan uuid, p_from_day int, p_to_day int)
returns int language plpgsql security definer set search_path = '' as $$
declare n int; v_seq int;
begin
  if not app.can_edit_workout_plan(p_plan) then raise exception 'You can''t change this workout plan'; end if;
  if not app.can_read_workout_plan(p_from_plan) then raise exception 'Workout plan not found'; end if;
  if (select studio_id from public.workout_plans where id = p_plan) is distinct from (select studio_id from public.workout_plans where id = p_from_plan) then
    raise exception 'Copy from a plan of this fitness center';
  end if;
  if p_plan = p_from_plan and p_from_day = p_to_day then raise exception 'Choose a different day to copy to'; end if;
  select coalesce(max(seq), 0) into v_seq from public.workout_plan_items where plan_id = p_plan and day = p_to_day;
  insert into public.workout_plan_items (studio_id, plan_id, day, seq, exercise_id, exercise_name, exercise_type, body_part, sets, reps, time, time_unit, weight_kg, rest_secs, notes)
  select i.studio_id, p_plan, p_to_day, v_seq + i.seq, i.exercise_id, i.exercise_name, i.exercise_type, i.body_part, i.sets, i.reps, i.time, i.time_unit, i.weight_kg, i.rest_secs, i.notes
  from public.workout_plan_items i where i.plan_id = p_from_plan and i.day = p_from_day
  order by i.seq;
  get diagnostics n = row_count;
  if n = 0 then raise exception 'Day % has no exercises to copy', p_from_day; end if;
  return n;
end $$;

create or replace function public.copy_diet_day(p_plan uuid, p_from_plan uuid, p_from_weekday int, p_to_weekday int)
returns int language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  if not app.can_edit_diet_plan(p_plan) then raise exception 'You can''t change this diet plan'; end if;
  if not app.can_read_diet_plan(p_from_plan) then raise exception 'Diet plan not found'; end if;
  if (select studio_id from public.diet_plans where id = p_plan) is distinct from (select studio_id from public.diet_plans where id = p_from_plan) then
    raise exception 'Copy from a plan of this fitness center';
  end if;
  if p_plan = p_from_plan and p_from_weekday = p_to_weekday then raise exception 'Choose a different day to copy to'; end if;
  insert into public.diet_plan_items (studio_id, plan_id, weekday, meal, meal_time, seq, food_id, recipe_id, item_name, quantity, unit, calories, protein, fats, carbs, fibre, notes)
  select i.studio_id, p_plan, p_to_weekday, i.meal, i.meal_time, i.seq, i.food_id, i.recipe_id, i.item_name, i.quantity, i.unit, i.calories, i.protein, i.fats, i.carbs, i.fibre, i.notes
  from public.diet_plan_items i where i.plan_id = p_from_plan and i.weekday = p_from_weekday;
  get diagnostics n = row_count;
  if n = 0 then raise exception 'That day has no meals to copy'; end if;
  return n;
end $$;

-- A copy of a plan (with every day), e.g. to adapt one client's diet for another.
create or replace function public.duplicate_plan(p_kind text, p_plan uuid, p_name text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_new uuid; v_studio uuid;
begin
  if p_kind = 'workout' then
    select studio_id into v_studio from public.workout_plans where id = p_plan;
    if v_studio is null or not app.can_read_workout_plan(p_plan) or not app.may_plan(v_studio, 'allow_workout') then raise exception 'You can''t copy this workout plan'; end if;
    insert into public.workout_plans (studio_id, name, goal, level, trainer_id, days_per_week, total_days, instructions, created_by)
    select studio_id, coalesce(nullif(trim(p_name), ''), name || ' (copy)'), goal, level, trainer_id, days_per_week, total_days, instructions, app.my_staff_id(studio_id)
    from public.workout_plans where id = p_plan returning id into v_new;
    insert into public.workout_plan_items (studio_id, plan_id, day, seq, exercise_id, exercise_name, exercise_type, body_part, sets, reps, time, time_unit, weight_kg, rest_secs, notes)
    select studio_id, v_new, day, seq, exercise_id, exercise_name, exercise_type, body_part, sets, reps, time, time_unit, weight_kg, rest_secs, notes
    from public.workout_plan_items where plan_id = p_plan;
  elsif p_kind = 'diet' then
    select studio_id into v_studio from public.diet_plans where id = p_plan;
    if v_studio is null or not app.can_read_diet_plan(p_plan) or not app.may_plan(v_studio, 'allow_diet') then raise exception 'You can''t copy this diet plan'; end if;
    insert into public.diet_plans (studio_id, name, goal, level, trainer_id, calories_target, instructions, created_by)
    select studio_id, coalesce(nullif(trim(p_name), ''), name || ' (copy)'), goal, level, trainer_id, calories_target, instructions, app.my_staff_id(studio_id)
    from public.diet_plans where id = p_plan returning id into v_new;
    insert into public.diet_plan_items (studio_id, plan_id, weekday, meal, meal_time, seq, food_id, recipe_id, item_name, quantity, unit, calories, protein, fats, carbs, fibre, notes)
    select studio_id, v_new, weekday, meal, meal_time, seq, food_id, recipe_id, item_name, quantity, unit, calories, protein, fats, carbs, fibre, notes
    from public.diet_plan_items where plan_id = p_plan;
  else
    raise exception 'Unknown plan kind';
  end if;
  return v_new;
end $$;

-- YDL "Add Workout": the client's weight and height, goal, level, plan and workout days.
create or replace function public.assign_workout(p_member uuid, p_plan uuid, p_weekdays int[], p_weight numeric default null,
  p_height_cm numeric default null, p_goal text default null, p_level text default null, p_start date default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare m public.members; p public.workout_plans; v_id uuid; v_days smallint[];
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  select * into p from public.workout_plans where id = p_plan;
  if m.id is null or p.id is null or p.studio_id <> m.studio_id then raise exception 'Client or workout plan not found'; end if;
  if not app.trains_member(p_member) or not app.may_plan(m.studio_id, 'allow_workout') then
    raise exception 'You can''t assign workouts to this client';
  end if;
  if not p.active then raise exception 'This workout plan is deactivated'; end if;
  select array_agg(distinct d order by d)::smallint[] into v_days from unnest(p_weekdays) d where d between 1 and 7;
  if coalesce(cardinality(v_days), 0) = 0 then raise exception 'Choose the workout days'; end if;
  update public.member_workouts set active = false, end_date = coalesce(end_date, app.today(m.studio_id)) where member_id = p_member and active;
  insert into public.member_workouts (studio_id, member_id, plan_id, weekdays, start_date, goal, level, assigned_by)
  values (m.studio_id, p_member, p_plan, v_days, coalesce(p_start, app.today(m.studio_id)), coalesce(nullif(p_goal, ''), p.goal),
          coalesce(nullif(p_level, ''), p.level), app.my_staff_id(m.studio_id))
  returning id into v_id;
  if p_weight is not null or p_height_cm is not null then
    perform public.save_measurement(jsonb_build_object('member_id', p_member,
      'values', jsonb_strip_nulls(jsonb_build_object('weight_kg', p_weight, 'height', p_height_cm)), 'note', 'With the workout plan'));
  end if;
  return v_id;
end $$;

create or replace function public.assign_diet(p_member uuid, p_plan uuid, p_start date default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare m public.members; p public.diet_plans; v_id uuid;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  select * into p from public.diet_plans where id = p_plan;
  if m.id is null or p.id is null or p.studio_id <> m.studio_id then raise exception 'Client or diet plan not found'; end if;
  if not app.trains_member(p_member) or not app.may_plan(m.studio_id, 'allow_diet') then raise exception 'You can''t assign diets to this client'; end if;
  if not p.active then raise exception 'This diet plan is deactivated'; end if;
  update public.member_diets set active = false, end_date = coalesce(end_date, app.today(m.studio_id)) where member_id = p_member and active;
  insert into public.member_diets (studio_id, member_id, plan_id, start_date, assigned_by)
  values (m.studio_id, p_member, p_plan, coalesce(p_start, app.today(m.studio_id)), app.my_staff_id(m.studio_id))
  returning id into v_id;
  return v_id;
end $$;

-- Ends a client's current workout or diet.
create or replace function public.end_member_plan(p_kind text, p_member uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare v_studio uuid;
begin
  select studio_id into v_studio from public.members where id = p_member;
  if not app.trains_member(p_member) then raise exception 'You can''t change this client''s plans'; end if;
  if p_kind = 'workout' then
    update public.member_workouts set active = false, end_date = app.today(v_studio) where member_id = p_member and active;
  elsif p_kind = 'diet' then
    update public.member_diets set active = false, end_date = app.today(v_studio) where member_id = p_member and active;
  else raise exception 'Unknown plan kind'; end if;
end $$;

-- Keys a measurement may have (YDL's 82), and the ones that hold text.
create or replace function app.measurement_keys()
returns text[] language sql immutable as $$
  select array_agg(x->>'key') from jsonb_array_elements(app.default_measurement_settings()) x
  where x->>'key' not in ('image', 'image_two', 'image_three');
$$;

-- Adds a measurement. p: member_id, measured_on, values {key: value}, note, photos [storage paths].
-- Staff who train the client, or the client, may add one. BMI fills in from weight and height.
create or replace function public.save_measurement(p jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare m public.members; v_vals jsonb := '{}'::jsonb; k text; v jsonb; n numeric; v_id uuid; v_date date; v_height numeric; v_weight numeric;
  v_self boolean; v_path text;
begin
  select * into m from public.members where id = (p->>'member_id')::uuid and deleted_at is null;
  if m.id is null then raise exception 'Client not found'; end if;
  v_self := app.is_self(m.id);
  if not (v_self or app.trains_member(m.id)) then raise exception 'You can''t add measurements for this client'; end if;
  v_date := coalesce(nullif(p->>'measured_on', '')::date, app.today(m.studio_id));
  if v_date > app.today(m.studio_id) then raise exception 'The date can''t be in the future'; end if;
  for k, v in select * from jsonb_each(coalesce(p->'values', '{}'::jsonb)) loop
    continue when v is null or v = 'null'::jsonb or trim(v #>> '{}') = '';
    if not (k = any (app.measurement_keys())) then raise exception 'Unknown measurement: %', k; end if;
    if k in ('blood_presure', 'deviation_note') then
      if length(v #>> '{}') > 500 then raise exception 'Keep % under 500 characters', k; end if;
      v_vals := v_vals || jsonb_build_object(k, trim(v #>> '{}'));
    else
      begin n := (v #>> '{}')::numeric;
      exception when others then raise exception 'Enter a number for %', replace(k, '_', ' '); end;
      if n < 0 or n > 1000 then raise exception 'Check the value for %', replace(k, '_', ' '); end if;
      if k = 'weight_kg' and (n < 10 or n > 350) then raise exception 'Weight should be in kg (10 to 350)'; end if;
      if k = 'height' and (n < 50 or n > 260) then raise exception 'Height should be in cm (50 to 260)'; end if;
      v_vals := v_vals || jsonb_build_object(k, round(n, 2));
    end if;
  end loop;
  if v_vals = '{}'::jsonb and coalesce(jsonb_array_length(p->'photos'), 0) = 0 then raise exception 'Enter at least one measurement'; end if;
  v_weight := (v_vals->>'weight_kg')::numeric;
  v_height := coalesce((v_vals->>'height')::numeric,
    (select x.height_cm from public.measurements x where x.member_id = m.id and x.height_cm is not null order by x.measured_on desc, x.created_at desc limit 1));
  if v_weight is not null and v_height is not null and not v_vals ? 'bmi' then
    v_vals := v_vals || jsonb_build_object('bmi', round(v_weight / ((v_height / 100) ^ 2), 1));
  end if;
  insert into public.measurements (studio_id, member_id, measured_on, vals, weight_kg, height_cm, note, recorded_by)
  values (m.studio_id, m.id, v_date, v_vals, v_weight, (v_vals->>'height')::numeric, nullif(trim(p->>'note'), ''),
          case when v_self then null else app.my_staff_id(m.studio_id) end)
  returning id into v_id;
  for v_path in select jsonb_array_elements_text(coalesce(p->'photos', '[]'::jsonb)) loop
    if split_part(v_path, '/', 1) <> m.studio_id::text or split_part(v_path, '/', 2) <> m.id::text then raise exception 'Photo is not this client''s'; end if;
    insert into public.measurement_photos (studio_id, member_id, measurement_id, path) values (m.studio_id, m.id, v_id, v_path);
  end loop;
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Weight Loss Analysis (YDL "Client Weight Loss List"): first and latest weight in the dates.
-- p_filter: gender, client_type, source, employment, lead (convertibility), rep (added_by),
-- coach (trainer_id), batch, ages [], lead_status [], search.
-- ---------------------------------------------------------------------------
create or replace function public.analysis_weight_loss(p_studio uuid, p_from date, p_to date, p_filter jsonb default '{}')
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_f jsonb := coalesce(p_filter, '{}'); v_today date;
begin
  -- Owner; front desk unless the page is hidden for them; coaches see their own clients.
  if app.is_owner(p_studio) then null;
  elsif app.has_role(p_studio, array['front_desk']::public.staff_role[]) then perform app.analysis_require(p_studio, 'Weight Loss Analysis', true);
  elsif not app.has_role(p_studio, array['coach']::public.staff_role[]) then
    raise exception 'You don''t have access to Weight Loss Analysis.' using errcode = '42501';
  end if;
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Choose a date range'; end if;
  v_today := app.today(p_studio);
  return (
    with w as (
      select x.member_id, x.measured_on, x.weight_kg, x.created_at, (x.vals->>'waist')::numeric as waist
      from public.measurements x
      where x.studio_id = p_studio and x.weight_kg is not null and x.measured_on between p_from and p_to
    ), per as (
      select member_id, count(*) as n,
        (array_agg(weight_kg order by measured_on, created_at))[1] as first_w, (array_agg(measured_on order by measured_on, created_at))[1] as first_d,
        (array_agg(weight_kg order by measured_on desc, created_at desc))[1] as last_w, (array_agg(measured_on order by measured_on desc, created_at desc))[1] as last_d,
        (array_agg(waist order by measured_on, created_at) filter (where waist is not null))[1] as first_waist,
        (array_agg(waist order by measured_on desc, created_at desc) filter (where waist is not null))[1] as last_waist
      from w group by member_id
    ), rows_ as (
      select m.id, m.full_name, coalesce(m.member_code, m.enquiry_code) as code, m.country_code, m.phone, m.email, m.gender, m.kind,
        tr.full_name as coach, per.*
      from per join public.members m on m.id = per.member_id and m.deleted_at is null
      left join public.staff tr on tr.id = m.trainer_id
      where (app.can_see_client(m.studio_id, m.added_by, m.trainer_id) or app.in_care_team(m.id))
        and (coalesce(v_f->>'gender', '') = '' or m.gender = v_f->>'gender')
        and (coalesce(v_f->>'client_type', '') = '' or m.kind = v_f->>'client_type')
        and (coalesce(v_f->>'source', '') = '' or m.source_promotion = v_f->>'source')
        and (coalesce(v_f->>'employment', '') = '' or m.employment_status = v_f->>'employment')
        and (coalesce(v_f->>'lead', '') = '' or lower(m.convertibility) like lower(v_f->>'lead') || '%')
        and (coalesce(v_f->>'rep', '') = '' or m.added_by = (v_f->>'rep')::uuid)
        and (coalesce(v_f->>'coach', '') = '' or m.trainer_id = (v_f->>'coach')::uuid)
        and (coalesce(v_f->>'batch', '') = '' or exists (select 1 from public.batch_members bm where bm.member_id = m.id and bm.batch_id = (v_f->>'batch')::uuid))
        and (jsonb_array_length(coalesce(v_f->'ages', '[]')) = 0 or app.age_group(m.date_of_birth, v_today) in (select jsonb_array_elements_text(v_f->'ages')))
        and (jsonb_array_length(coalesce(v_f->'lead_status', '[]')) = 0 or m.lead_status in (select jsonb_array_elements_text(v_f->'lead_status')))
        and (coalesce(v_f->>'search', '') = '' or m.full_name ilike '%' || (v_f->>'search') || '%' or m.phone like '%' || (v_f->>'search') || '%'
             or m.email ilike '%' || (v_f->>'search') || '%')
    )
    select coalesce(jsonb_agg(jsonb_build_object('member_id', id, 'name', full_name, 'code', code, 'country_code', country_code, 'phone', phone, 'email', email,
             'gender', gender, 'kind', kind, 'coach', coach, 'count', n, 'first_date', first_d, 'first_weight', first_w, 'last_date', last_d, 'last_weight', last_w,
             'lost', round(first_w - last_w, 2), 'lost_pct', round((first_w - last_w) * 100 / nullif(first_w, 0), 1),
             'waist_lost', round(first_waist - last_waist, 2)) order by (first_w - last_w) desc, full_name), '[]'::jsonb)
    from rows_
  );
end $$;

-- ---------------------------------------------------------------------------
-- Progress photos: private files, <studio_id>/<member_id>/<file>
-- ---------------------------------------------------------------------------
do $$
begin
  if to_regclass('storage.buckets') is null then return; end if;
  insert into storage.buckets (id, name, public) values ('progress-photos', 'progress-photos', false) on conflict (id) do nothing;
  execute $p$ drop policy if exists progress_photos_read on storage.objects $p$;
  execute $p$ create policy progress_photos_read on storage.objects for select to authenticated
    using (bucket_id = 'progress-photos' and (app.is_owner((split_part(name, '/', 1))::uuid)
           or app.in_care_team((split_part(name, '/', 2))::uuid) or app.is_self((split_part(name, '/', 2))::uuid))) $p$;
  execute $p$ drop policy if exists progress_photos_write on storage.objects $p$;
  execute $p$ create policy progress_photos_write on storage.objects for insert to authenticated
    with check (bucket_id = 'progress-photos' and (app.trains_member((split_part(name, '/', 2))::uuid) or app.is_self((split_part(name, '/', 2))::uuid))) $p$;
  execute $p$ drop policy if exists progress_photos_delete on storage.objects $p$;
  execute $p$ create policy progress_photos_delete on storage.objects for delete to authenticated
    using (bucket_id = 'progress-photos' and (app.is_owner((split_part(name, '/', 1))::uuid) or app.is_self((split_part(name, '/', 2))::uuid))) $p$;
end $$;

-- ---------------------------------------------------------------------------
-- The general exercise list (names, type and body part; studios add pictures and their own)
-- ---------------------------------------------------------------------------
insert into public.exercises (studio_id, name, exercise_type, body_part, equipment)
select null, x.name, x.t, x.b, x.e from (values
  ('Barbell Bench Press (Flat)', 'Weight Training', 'Chest', 'Barbell'), ('Barbell Bench Press (Incline)', 'Weight Training', 'Chest', 'Barbell'),
  ('Barbell Bench Press (Decline)', 'Weight Training', 'Chest', 'Barbell'), ('Dumbbell Bench Press (Flat)', 'Weight Training', 'Chest', 'Dumbbells'),
  ('Dumbbell Bench Press (Incline)', 'Weight Training', 'Chest', 'Dumbbells'), ('Dumbbell Fly (Flat)', 'Weight Training', 'Chest', 'Dumbbells'),
  ('Dumbbell Fly (Incline)', 'Weight Training', 'Chest', 'Dumbbells'), ('Cable Crossover', 'Weight Training', 'Chest', 'Cable'),
  ('Pec Deck', 'Weight Training', 'Chest', 'Machine'), ('Chest Press Machine', 'Weight Training', 'Chest', 'Machine'),
  ('Dumbbell Pullover', 'Weight Training', 'Chest', 'Dumbbell'), ('Push-up', 'Free Body', 'Chest', null), ('Incline Push-up', 'Free Body', 'Chest', null),
  ('Decline Push-up', 'Free Body', 'Chest', null), ('Chest Dips', 'Free Body', 'Chest', 'Dip bars'),
  ('Lat Pull Down (Wide Grip)', 'Weight Training', 'Back', 'Cable'), ('Lat Pull Down (Close Grip)', 'Weight Training', 'Back', 'Cable'),
  ('Seated Cable Row', 'Weight Training', 'Back', 'Cable'), ('Bent Over Barbell Row', 'Weight Training', 'Back', 'Barbell'),
  ('Bent Over Dumbbell Row', 'Weight Training', 'Back', 'Dumbbells'), ('Single Arm Dumbbell Row', 'Weight Training', 'Back', 'Dumbbell'),
  ('T-Bar Row', 'Weight Training', 'Back', 'Barbell'), ('Machine Row', 'Weight Training', 'Back', 'Machine'), ('Pull-up', 'Free Body', 'Back', 'Pull-up bar'),
  ('Chin-up', 'Free Body', 'Back', 'Pull-up bar'), ('Assisted Pull-up', 'Weight Training', 'Back', 'Machine'), ('Deadlift', 'Strength Training', 'Back', 'Barbell'),
  ('Rack Pull', 'Strength Training', 'Back', 'Barbell'), ('Straight Arm Pulldown', 'Weight Training', 'Back', 'Cable'),
  ('Back Extension', 'Weight Training', 'Lower Back', 'Hyperextension bench'), ('Good Morning', 'Weight Training', 'Lower Back', 'Barbell'),
  ('Barbell Overhead Press', 'Weight Training', 'Shoulder', 'Barbell'), ('Dumbbell Shoulder Press', 'Weight Training', 'Shoulder', 'Dumbbells'),
  ('Arnold Press', 'Weight Training', 'Shoulder', 'Dumbbells'), ('Machine Shoulder Press', 'Weight Training', 'Shoulder', 'Machine'),
  ('Dumbbell Lateral Raise', 'Weight Training', 'Shoulder', 'Dumbbells'), ('Cable Lateral Raise', 'Weight Training', 'Shoulder', 'Cable'),
  ('Dumbbell Front Raise', 'Weight Training', 'Shoulder', 'Dumbbells'), ('Rear Delt Fly', 'Weight Training', 'Shoulder', 'Dumbbells'),
  ('Reverse Pec Deck', 'Weight Training', 'Shoulder', 'Machine'), ('Upright Row', 'Weight Training', 'Shoulder', 'Barbell'), ('Face Pull', 'Weight Training', 'Shoulder', 'Cable'),
  ('Barbell Shrug', 'Weight Training', 'Traps', 'Barbell'), ('Dumbbell Shrug', 'Weight Training', 'Traps', 'Dumbbells'),
  ('Barbell Biceps Curl', 'Weight Training', 'Biceps', 'Barbell'), ('EZ Bar Curl', 'Weight Training', 'Biceps', 'EZ bar'),
  ('Dumbbell Biceps Curl', 'Weight Training', 'Biceps', 'Dumbbells'), ('Dumbbell Hammer Curl', 'Weight Training', 'Biceps', 'Dumbbells'),
  ('Preacher Curl', 'Weight Training', 'Biceps', 'EZ bar'), ('Concentration Curl', 'Weight Training', 'Biceps', 'Dumbbell'),
  ('Incline Dumbbell Curl', 'Weight Training', 'Biceps', 'Dumbbells'), ('Cable Biceps Curl', 'Weight Training', 'Biceps', 'Cable'),
  ('Triceps Pushdown (Rope)', 'Weight Training', 'Triceps', 'Cable'), ('Triceps Pushdown (Bar)', 'Weight Training', 'Triceps', 'Cable'),
  ('Overhead Dumbbell Triceps Extension', 'Weight Training', 'Triceps', 'Dumbbell'), ('Skull Crusher', 'Weight Training', 'Triceps', 'EZ bar'),
  ('Close Grip Bench Press', 'Weight Training', 'Triceps', 'Barbell'), ('Bench Dips', 'Free Body', 'Triceps', 'Bench'),
  ('Triceps Kickback', 'Weight Training', 'Triceps', 'Dumbbell'), ('Cable Overhead Triceps Extension', 'Weight Training', 'Triceps', 'Cable'),
  ('Wrist Curl', 'Weight Training', 'Forearms', 'Dumbbells'), ('Reverse Wrist Curl', 'Weight Training', 'Forearms', 'Dumbbells'),
  ('Farmer''s Walk', 'Functional', 'Forearms', 'Dumbbells'),
  ('Barbell Back Squat', 'Strength Training', 'Quadriceps', 'Barbell'), ('Front Squat', 'Strength Training', 'Quadriceps', 'Barbell'),
  ('Goblet Squat', 'Weight Training', 'Quadriceps', 'Dumbbell'), ('Leg Press', 'Weight Training', 'Quadriceps', 'Machine'),
  ('Hack Squat', 'Weight Training', 'Quadriceps', 'Machine'), ('Leg Extension', 'Weight Training', 'Quadriceps', 'Machine'),
  ('Bodyweight Squat', 'Free Body', 'Quadriceps', null), ('Sumo Squat', 'Weight Training', 'Full Legs', 'Dumbbell'),
  ('Walking Lunges', 'Weight Training', 'Full Legs', 'Dumbbells'), ('Bulgarian Split Squat', 'Weight Training', 'Full Legs', 'Dumbbells'),
  ('Step-up', 'Weight Training', 'Full Legs', 'Box'), ('Romanian Deadlift', 'Weight Training', 'Hamstrings', 'Barbell'),
  ('Lying Leg Curl', 'Weight Training', 'Hamstrings', 'Machine'), ('Seated Leg Curl', 'Weight Training', 'Hamstrings', 'Machine'),
  ('Standing Calf Raise', 'Weight Training', 'Calves', 'Machine'), ('Seated Calf Raise', 'Weight Training', 'Calves', 'Machine'),
  ('Hip Thrust', 'Weight Training', 'Glutes', 'Barbell'), ('Glute Bridge', 'Free Body', 'Glutes', null), ('Cable Glute Kickback', 'Weight Training', 'Glutes', 'Cable'),
  ('Hip Abduction Machine', 'Weight Training', 'Glutes', 'Machine'), ('Hip Adduction Machine', 'Weight Training', 'Full Legs', 'Machine'),
  ('Crunches', 'Core', 'Abs', null), ('Bicycle Crunch', 'Core', 'Abs', null), ('Reverse Crunch', 'Core', 'Abs', null), ('Cable Crunch', 'Core', 'Abs', 'Cable'),
  ('Plank', 'Core', 'Abs', null), ('Side Plank', 'Core', 'Abs', null), ('Hanging Leg Raise', 'Core', 'Abs', 'Pull-up bar'), ('Lying Leg Raise', 'Core', 'Abs', null),
  ('Russian Twist', 'Core', 'Abs', null), ('Ab Wheel Rollout', 'Core', 'Abs', 'Ab wheel'), ('Dead Bug', 'Core', 'Abs', null), ('Bird Dog', 'Core', 'Lower Back', null),
  ('Flutter Kicks', 'Core', 'Abs', null), ('V-up', 'Core', 'Abs', null), ('Mountain Climbers', 'Core', 'Full Body', null),
  ('Treadmill Walk', 'Cardio', 'Cardio', 'Treadmill'), ('Treadmill Run', 'Cardio', 'Cardio', 'Treadmill'), ('Exercise Bike', 'Cardio', 'Cardio', 'Bike'),
  ('Spin Bike', 'Cardio', 'Cardio', 'Spin bike'), ('Cross Trainer', 'Cardio', 'Cardio', 'Elliptical'), ('Rowing Machine', 'Cardio', 'Cardio', 'Rower'),
  ('Stair Climber', 'Cardio', 'Cardio', 'Stair climber'), ('Skipping Rope', 'Cardio', 'Cardio', 'Rope'), ('Jumping Jacks', 'Cardio', 'Full Body', null),
  ('Burpees', 'Cardio', 'Full Body', null), ('High Knees', 'Cardio', 'Cardio', null), ('Butt Kicks', 'Cardio', 'Cardio', null),
  ('Box Jumps', 'Functional', 'Full Legs', 'Box'), ('Battle Ropes', 'Functional', 'Full Body', 'Battle ropes'), ('Kettlebell Swing', 'Functional', 'Full Body', 'Kettlebell'),
  ('Kettlebell Goblet Squat', 'Functional', 'Quadriceps', 'Kettlebell'), ('Sled Push', 'Functional', 'Full Body', 'Sled'), ('Medicine Ball Slam', 'Functional', 'Full Body', 'Medicine ball'),
  ('Wall Ball', 'Functional', 'Full Body', 'Medicine ball'), ('Turkish Get-up', 'Functional', 'Full Body', 'Kettlebell'), ('TRX Row', 'Functional', 'Back', 'Suspension trainer'),
  ('Bear Crawl', 'Functional', 'Full Body', null),
  ('Hamstring Stretch', 'Stretching', 'Hamstrings', null), ('Quadriceps Stretch', 'Stretching', 'Quadriceps', null), ('Chest Stretch', 'Stretching', 'Chest', null),
  ('Shoulder Stretch', 'Stretching', 'Shoulder', null), ('Triceps Stretch', 'Stretching', 'Triceps', null), ('Cat-Cow Stretch', 'Stretching', 'Lower Back', null),
  ('Hip Flexor Stretch', 'Stretching', 'Glutes', null), ('Calf Stretch', 'Stretching', 'Calves', null), ('Cobra Stretch', 'Stretching', 'Abs', null),
  ('Butterfly Stretch', 'Stretching', 'Full Legs', null), ('Neck Stretch', 'Stretching', 'Neck', null), ('Child''s Pose', 'Stretching', 'Lower Back', null),
  ('Surya Namaskar', 'Yoga', 'Full Body', null), ('Tadasana', 'Yoga', 'Full Body', null), ('Vrikshasana', 'Yoga', 'Full Legs', null),
  ('Bhujangasana', 'Yoga', 'Lower Back', null), ('Trikonasana', 'Yoga', 'Full Body', null), ('Adho Mukha Svanasana', 'Yoga', 'Full Body', null),
  ('Setu Bandhasana', 'Yoga', 'Glutes', null), ('Shavasana', 'Meditation & Relaxation', 'Full Body', null),
  ('Anulom Vilom', 'Meditation & Relaxation', 'Full Body', null), ('Kapalbhati', 'Meditation & Relaxation', 'Abs', null)
) as x(name, t, b, e)
on conflict do nothing;

-- ---------------------------------------------------------------------------
-- The general food list: typical values for the stated quantity (check packaged foods against their label)
-- ---------------------------------------------------------------------------
insert into public.foods (studio_id, name, quantity, unit, calories, protein, fats, carbs, fibre, is_veg, is_verified)
select null, x.name, x.q, x.u, x.kcal, x.p, x.f, x.c, x.fi, x.veg, true from (values
  ('Rice, white (cooked)', 100, 'g', 130, 2.7, 0.3, 28.2, 0.4, true), ('Rice, brown (cooked)', 100, 'g', 112, 2.3, 0.8, 23.5, 1.8, true),
  ('Phulka / roti (no oil)', 1, 'piece', 85, 3.1, 0.4, 17.6, 2.6, true), ('Chapati (with oil)', 1, 'piece', 120, 3.5, 3.5, 18.5, 2.8, true),
  ('Idli', 1, 'piece', 58, 1.6, 0.4, 12.0, 0.6, true), ('Plain dosa', 1, 'piece', 165, 3.9, 4.8, 26.5, 1.1, true),
  ('Upma', 100, 'g', 115, 2.9, 4.3, 16.5, 1.4, true), ('Poha (cooked)', 100, 'g', 130, 2.5, 3.5, 22.0, 1.0, true),
  ('Oats (dry)', 100, 'g', 389, 16.9, 6.9, 66.3, 10.6, true), ('Brown bread', 1, 'slice', 70, 3.0, 1.0, 12.0, 1.9, true),
  ('White bread', 1, 'slice', 66, 2.3, 0.8, 12.5, 0.6, true), ('Ragi flour', 100, 'g', 328, 7.3, 1.3, 72.0, 11.5, true),
  ('Moong dal (cooked)', 100, 'g', 105, 7.0, 0.4, 19.2, 7.6, true), ('Masoor dal (cooked)', 100, 'g', 116, 9.0, 0.4, 20.1, 7.9, true),
  ('Toor dal (cooked)', 100, 'g', 121, 6.8, 0.4, 23.3, 6.7, true), ('Chickpeas / chana (boiled)', 100, 'g', 164, 8.9, 2.6, 27.4, 7.6, true),
  ('Rajma (boiled)', 100, 'g', 127, 8.7, 0.5, 22.8, 6.4, true), ('Moong sprouts', 100, 'g', 30, 3.0, 0.2, 5.9, 1.8, true),
  ('Soya chunks (dry)', 100, 'g', 345, 52.0, 0.5, 33.0, 13.0, true), ('Roasted chana', 100, 'g', 369, 22.5, 5.2, 58.1, 16.8, true),
  ('Peanuts (raw)', 100, 'g', 567, 25.8, 49.2, 16.1, 8.5, true),
  ('Egg, whole', 1, 'piece', 72, 6.3, 4.8, 0.4, 0, false), ('Egg white', 1, 'piece', 17, 3.6, 0.1, 0.2, 0, false),
  ('Milk, toned', 100, 'ml', 58, 3.1, 3.0, 4.7, 0, true), ('Milk, whole (cow)', 100, 'ml', 61, 3.2, 3.3, 4.8, 0, true),
  ('Curd / dahi', 100, 'g', 61, 3.5, 3.3, 4.7, 0, true), ('Greek yogurt, plain (non-fat)', 100, 'g', 59, 10.2, 0.4, 3.6, 0, true),
  ('Paneer', 100, 'g', 265, 18.3, 20.8, 1.2, 0, true), ('Buttermilk / chaas', 100, 'ml', 40, 3.3, 0.9, 4.8, 0, true),
  ('Ghee', 1, 'tsp', 45, 0, 5.0, 0, 0, true), ('Butter', 10, 'g', 72, 0.1, 8.1, 0, 0, true),
  ('Whey protein (check your brand)', 1, 'scoop', 120, 24.0, 1.5, 3.0, 0, true),
  ('Chicken breast (cooked)', 100, 'g', 165, 31.0, 3.6, 0, 0, false), ('Mutton / goat (cooked)', 100, 'g', 143, 27.1, 3.0, 0, 0, false),
  ('Fish fillet, lean (cooked)', 100, 'g', 128, 26.2, 2.7, 0, 0, false), ('Prawns (cooked)', 100, 'g', 99, 24.0, 0.3, 0.2, 0, false),
  ('Banana', 1, 'piece', 105, 1.3, 0.4, 27.0, 3.1, true), ('Apple', 1, 'piece', 95, 0.5, 0.3, 25.0, 4.4, true),
  ('Orange', 1, 'piece', 62, 1.2, 0.2, 15.4, 3.1, true), ('Papaya', 100, 'g', 43, 0.5, 0.3, 10.8, 1.7, true),
  ('Watermelon', 100, 'g', 30, 0.6, 0.2, 7.6, 0.4, true), ('Guava', 100, 'g', 68, 2.6, 1.0, 14.3, 5.4, true),
  ('Mango', 100, 'g', 60, 0.8, 0.4, 15.0, 1.6, true), ('Pomegranate', 100, 'g', 83, 1.7, 1.2, 18.7, 4.0, true),
  ('Grapes', 100, 'g', 69, 0.7, 0.2, 18.1, 0.9, true), ('Pineapple', 100, 'g', 50, 0.5, 0.1, 13.1, 1.4, true),
  ('Dates', 100, 'g', 282, 2.5, 0.4, 75.0, 8.0, true),
  ('Spinach', 100, 'g', 23, 2.9, 0.4, 3.6, 2.2, true), ('Broccoli', 100, 'g', 34, 2.8, 0.4, 6.6, 2.6, true),
  ('Cucumber', 100, 'g', 15, 0.7, 0.1, 3.6, 0.5, true), ('Tomato', 100, 'g', 18, 0.9, 0.2, 3.9, 1.2, true),
  ('Carrot', 100, 'g', 41, 0.9, 0.2, 9.6, 2.8, true), ('Onion', 100, 'g', 40, 1.1, 0.1, 9.3, 1.7, true),
  ('Potato (boiled)', 100, 'g', 87, 1.9, 0.1, 20.1, 1.8, true), ('Sweet potato (boiled)', 100, 'g', 76, 1.4, 0.1, 17.7, 2.5, true),
  ('Beetroot', 100, 'g', 43, 1.6, 0.2, 9.6, 2.8, true), ('Cabbage', 100, 'g', 25, 1.3, 0.1, 5.8, 2.5, true),
  ('Cauliflower', 100, 'g', 25, 1.9, 0.3, 5.0, 2.0, true), ('Green beans', 100, 'g', 31, 1.8, 0.2, 7.0, 2.7, true),
  ('Okra / bhindi', 100, 'g', 33, 1.9, 0.2, 7.5, 3.2, true), ('Bottle gourd / lauki', 100, 'g', 14, 0.6, 0, 3.4, 0.5, true),
  ('Mushroom', 100, 'g', 22, 3.1, 0.3, 3.3, 1.0, true), ('Green peas (boiled)', 100, 'g', 84, 5.4, 0.2, 15.6, 5.5, true),
  ('Sweet corn (boiled)', 100, 'g', 96, 3.4, 1.5, 21.0, 2.4, true),
  ('Almonds', 100, 'g', 579, 21.2, 49.9, 21.6, 12.5, true), ('Walnuts', 100, 'g', 654, 15.2, 65.2, 13.7, 6.7, true),
  ('Cashews', 100, 'g', 553, 18.2, 43.9, 30.2, 3.3, true), ('Flax seeds', 100, 'g', 534, 18.3, 42.2, 28.9, 27.3, true),
  ('Chia seeds', 100, 'g', 486, 16.5, 30.7, 42.1, 34.4, true), ('Pumpkin seeds', 100, 'g', 559, 30.2, 49.1, 10.7, 6.0, true),
  ('Peanut butter', 100, 'g', 588, 25.1, 50.4, 19.6, 6.0, true),
  ('Cooking oil', 1, 'tsp', 45, 0, 5.0, 0, 0, true), ('Sugar', 1, 'tsp', 20, 0, 0, 5.0, 0, true), ('Honey', 1, 'tbsp', 64, 0.1, 0, 17.3, 0, true),
  ('Jaggery', 100, 'g', 383, 0.4, 0.1, 95.0, 0, true), ('Tea with milk and 1 tsp sugar', 1, 'cup', 64, 2.3, 2.3, 8.5, 0, true),
  ('Black coffee', 1, 'cup', 2, 0.3, 0, 0, 0, true), ('Coconut water', 100, 'ml', 19, 0.7, 0.2, 3.7, 1.1, true)
) as x(name, q, u, kcal, p, f, c, fi, veg)
on conflict do nothing;

call app.apply_grants();

-- ===== 20261011000015_messaging.sql =====
-- Shaan Fitness app · 15. Notifications, WhatsApp, SMS and email (YDL "Notification & WhatsApp")
-- Every outgoing message (automatic or bulk) is written to one outbox, public.messages. A sender
-- (a Supabase Edge Function, set up with the gym's own WhatsApp / SMS / email accounts) picks up
-- queued messages and marks them sent or failed; until it is connected, messages wait in the
-- queue and the history shows them as waiting. App notifications go straight to the member app.

-- ---------------------------------------------------------------------------
-- Secrets for the message services (write-only, like the SMTP password)
-- ---------------------------------------------------------------------------
alter table public.studio_secrets drop constraint if exists studio_secrets_key_check;
alter table public.studio_secrets add constraint studio_secrets_key_check
  check (key in ('smtp_password', 'otp_vendor_api_key', 'whatsapp_token', 'sms_api_key', 'email_api_key'));

create or replace function public.set_studio_secret(p_studio uuid, p_key text, p_value text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change this'; end if;
  if p_key not in ('smtp_password', 'otp_vendor_api_key', 'whatsapp_token', 'sms_api_key', 'email_api_key') then raise exception 'Unknown setting'; end if;
  if coalesce(p_value, '') = '' then
    delete from public.studio_secrets where studio_id = p_studio and key = p_key;
  else
    insert into public.studio_secrets (studio_id, key, value) values (p_studio, p_key, p_value)
    on conflict (studio_id, key) do update set value = excluded.value, updated_at = now();
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- Settings (YDL WhatsApp Settings as Shaan Fitness has them; SMS and email sending)
-- ---------------------------------------------------------------------------
create or replace function app.default_whatsapp_settings()
returns jsonb language sql immutable as $$ select '{
  "provider": "none", "instance_id": null, "number": null,
  "birthday": true, "balance_due": true, "on_expiry": true, "before_expiry": true, "after_expiry": true, "irregular": true,
  "on_enquiry": true, "on_bill": true, "on_paid_balance": false,
  "auto_resend": true, "internationalization": true, "customized_bill": true,
  "salutation": "Dear", "before_expiry_days": 3, "after_expiry_days": 7, "irregular_days": 10,
  "birthday_template": "", "irregular_template": "", "enquiry_template": "", "customized_bill_template": "",
  "suffix_bill": "Feel free to contact us in case of any queries.",
  "suffix_before_expiry": "Renew Immediately to continue using the services.",
  "suffix_after_expiry": "Renew Immediately to continue using the services.",
  "suffix_on_expiry": "Renew Immediately to continue using the services.",
  "suffix_balance_due": "Renew Immediately to continue using the services.",
  "suffix_paid_balance": "Thank you for your payment."
}'::jsonb $$;

create or replace function app.default_sms_settings()
returns jsonb language sql immutable as $$ select '{
  "provider": "none", "sender_id": null, "entity_id": null,
  "on_enquiry": false, "on_birthday": false, "before_expiry": false, "on_expiry": false, "on_bill": false,
  "templates": []
}'::jsonb $$;

create or replace function app.whatsapp_setting(p_studio uuid, p_key text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(s.settings->'whatsapp'->p_key, app.default_whatsapp_settings()->p_key) from public.studios s where s.id = p_studio;
$$;
create or replace function app.sms_setting(p_studio uuid, p_key text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(s.settings->'sms'->p_key, app.default_sms_settings()->p_key) from public.studios s where s.id = p_studio;
$$;

-- Save the WhatsApp or SMS settings (owner, or front desk with Broadcast SMS & WhatsApp).
create or replace function public.save_message_settings(p_studio uuid, p_channel text, p jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare v_def jsonb; v_new jsonb; k text;
begin
  perform app.require(p_studio, 'broadcast', 'on', 'change the message settings');
  if p_channel = 'whatsapp' then v_def := app.default_whatsapp_settings();
  elsif p_channel = 'sms' then v_def := app.default_sms_settings();
  else raise exception 'Unknown channel'; end if;
  if (p ? 'provider') and not app.is_owner(p_studio) then raise exception 'Only the owner can connect a message service'; end if;
  select coalesce(settings->p_channel, '{}'::jsonb) into v_new from public.studios where id = p_studio;
  for k in select jsonb_object_keys(p) loop
    if not (v_def ? k) then raise exception 'Unknown setting: %', k; end if;
    v_new := v_new || jsonb_build_object(k, p->k);
  end loop;
  if p_channel = 'whatsapp' then
    if coalesce(v_new->>'provider', 'none') not in ('none', 'ultramsg', 'greenapi', 'cloud_api') then raise exception 'Unknown WhatsApp service'; end if;
    if coalesce(v_new->>'salutation', 'Dear') not in ('Dear', 'Hello', 'Respected', 'Hi', 'Hey', 'Greetings') then raise exception 'Unknown salutation'; end if;
    if coalesce((v_new->>'before_expiry_days')::int, 3) not between 1 and 60 or coalesce((v_new->>'after_expiry_days')::int, 7) not between 1 and 60
       or coalesce((v_new->>'irregular_days')::int, 10) not between 3 and 90 then
      raise exception 'Days should be between 1 and 60 (irregular: 3 to 90)';
    end if;
  else
    if coalesce(v_new->>'provider', 'none') not in ('none', 'msg91', 'fast2sms', 'textlocal') then raise exception 'Unknown SMS service'; end if;
    if v_new->>'sender_id' is not null and v_new->>'sender_id' !~ '^[A-Za-z]{6}$' then raise exception 'The sender ID (header) is 6 letters, e.g. SHAANF'; end if;
    if jsonb_typeof(coalesce(v_new->'templates', '[]'::jsonb)) <> 'array' then raise exception 'Templates should be a list'; end if;
  end if;
  update public.studios set settings = jsonb_set(settings, array[p_channel], v_new) where id = p_studio;
end $$;

-- ---------------------------------------------------------------------------
-- The outbox
-- ---------------------------------------------------------------------------
create table public.message_campaigns (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  channel text not null check (channel in ('whatsapp', 'sms', 'email')),
  title text,
  body text not null,
  template_id text,
  audience text,
  total int not null default 0,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create index message_campaigns_studio_idx on public.message_campaigns (studio_id, channel, created_at desc);

create table public.messages (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  channel text not null check (channel in ('whatsapp', 'sms', 'email')),
  member_id uuid references public.members(id) on delete set null,
  to_name text,
  to_address text not null check (length(trim(to_address)) > 0),
  subject text,
  body text not null check (length(trim(body)) > 0),
  source text not null check (source in ('birthday', 'balance_due', 'on_expiry', 'before_expiry', 'after_expiry', 'irregular',
                                         'enquiry', 'bill', 'paid_balance', 'bulk', 'test', 'single')),
  campaign_id uuid references public.message_campaigns(id) on delete set null,
  template_id text,                       -- the DLT template for an SMS
  dedupe_key text,                        -- one automatic message per client, kind and day
  status text not null default 'queued' check (status in ('queued', 'sending', 'sent', 'failed')),
  error text,
  attempts int not null default 0,
  send_after timestamptz not null default now(),
  sent_at timestamptz,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create unique index messages_dedupe_uq on public.messages (studio_id, channel, dedupe_key) where dedupe_key is not null;
create index messages_studio_idx on public.messages (studio_id, channel, created_at desc);
create index messages_queue_idx on public.messages (send_after) where status = 'queued';
create index messages_campaign_idx on public.messages (campaign_id) where campaign_id is not null;

-- SMS credits bought (YDL "Recharge History"); the balance is credits less SMS sent.
create table public.sms_recharges (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  credits int not null check (credits > 0),
  amount numeric(12,2) not null default 0 check (amount >= 0),
  paid_on date not null default current_date,
  reference text,
  note text,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create index sms_recharges_studio_idx on public.sms_recharges (studio_id, paid_on desc);
create trigger sms_recharges_fill before insert on public.sms_recharges for each row execute function app.fill_created_by();

alter table public.message_campaigns enable row level security;
alter table public.messages enable row level security;
alter table public.sms_recharges enable row level security;
create policy message_campaigns_read on public.message_campaigns for select to authenticated using (app.can(studio_id, 'broadcast', 'on'));
create policy messages_read on public.messages for select to authenticated using (app.can(studio_id, 'broadcast', 'on'));
create policy sms_recharges_read on public.sms_recharges for select to authenticated using (app.can(studio_id, 'broadcast', 'on'));
create policy sms_recharges_owner on public.sms_recharges for all to authenticated using (app.is_owner(studio_id)) with check (app.is_owner(studio_id));
-- Messages are written only by the functions below (and the sender, with the service key).

-- ---------------------------------------------------------------------------
-- Writing messages
-- ---------------------------------------------------------------------------
-- The client's WhatsApp / SMS number (country code and number, digits only) or email.
create or replace function app.member_address(m public.members, p_channel text)
returns text language sql immutable as $$
  select case
    when p_channel = 'email' then nullif(lower(trim(m.email)), '')
    when length(regexp_replace(coalesce(m.phone, ''), '\D', '', 'g')) >= 6
      then regexp_replace(coalesce(m.country_code, '+91'), '\D', '', 'g') || regexp_replace(m.phone, '\D', '', 'g')
  end;
$$;

-- {cust_first_name} and the others: the client, the fitness center, and any extra values given.
create or replace function app.render_message(p_text text, m public.members, p_extra jsonb default '{}')
returns text language plpgsql stable security definer set search_path = '' as $$
declare s public.studios; v text := coalesce(p_text, ''); k text; x jsonb;
begin
  select * into s from public.studios where id = m.studio_id;
  x := jsonb_build_object(
    'cust_first_name', coalesce(m.first_name, ''), 'cust_last_name', coalesce(m.last_name, ''), 'cust_name', coalesce(m.full_name, ''),
    'fitness_center_name', coalesce(s.name, ''), 'fitness_center_phone', coalesce(s.mobile, ''),
    'website_url', coalesce(app.center_setting(s.id, 'website_url') #>> '{}', app.center_setting(s.id, 'web_app_url') #>> '{}', ''),
    'web_app_url', coalesce(app.center_setting(s.id, 'web_app_url') #>> '{}', app.center_setting(s.id, 'website_url') #>> '{}', ''),
    'salutation', coalesce(app.whatsapp_setting(s.id, 'salutation') #>> '{}', 'Dear')
  ) || coalesce(p_extra, '{}'::jsonb);
  for k in select jsonb_object_keys(x) loop
    v := replace(v, '{' || k || '}', coalesce(x->>k, ''));
  end loop;
  return trim(regexp_replace(v, '[ \t]+\n', E'\n', 'g'));
end $$;

-- Puts one message in the outbox (skipped quietly if the client has no number or email,
-- or the same automatic message already went out today).
create or replace function app.queue_message(m public.members, p_channel text, p_source text, p_body text,
  p_subject text default null, p_dedupe text default null, p_campaign uuid default null, p_template text default null, p_by uuid default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_to text := app.member_address(m, p_channel); v_id uuid;
begin
  if v_to is null or nullif(trim(p_body), '') is null then return null; end if;
  insert into public.messages (studio_id, channel, member_id, to_name, to_address, subject, body, source, campaign_id, template_id, dedupe_key, created_by)
  values (m.studio_id, p_channel, m.id, m.full_name, v_to, p_subject, p_body, p_source, p_campaign, p_template, p_dedupe, p_by)
  on conflict (studio_id, channel, dedupe_key) where dedupe_key is not null do nothing
  returning id into v_id;
  return v_id;
end $$;

-- The standard WhatsApp texts (as YDL sends them), with the gym's own templates and suffixes.
create or replace function app.whatsapp_text(p_kind text, m public.members, p jsonb default '{}')
returns text language plpgsql stable security definer set search_path = '' as $$
declare w jsonb; v_tpl text; v_hi text; v_text text; v_app text;
begin
  select app.default_whatsapp_settings() || coalesce(s.settings->'whatsapp', '{}'::jsonb) into w from public.studios s where s.id = m.studio_id;
  v_app := nullif(trim(coalesce(app.center_setting(m.studio_id, 'web_app_url') #>> '{}', '')), '');
  v_hi := (w->>'salutation') || ' ' || trim(coalesce(m.first_name, '') || ' ' || coalesce(m.last_name, '')) || ',';
  v_tpl := nullif(trim(coalesce(w->>(p_kind || '_template'), '')), '');
  v_text := case p_kind
    when 'birthday' then coalesce(v_tpl, v_hi || ' Hope your special day brings you all that your heart desire! Happy Birthday From {fitness_center_name} Family.')
    when 'irregular' then coalesce(v_tpl, 'Hi {cust_first_name} {cust_last_name}, ' || E'\n\n' || 'It has been long time you have visited our center. ' || E'\n\n'
                                              || 'Please visit us and let us restart this wonderful journey together - {fitness_center_name}')
    when 'enquiry' then coalesce(v_tpl, 'Welcome To {fitness_center_name}, We are glad to know that you are interested in our services.' || E'\n\n'
                                            || case when v_app is not null then 'Our App : {web_app_url}' || E'\n' else '' end
                                            || 'Visit Our Website : {website_url}' || E'\n' || 'Call Us : {fitness_center_phone}')
    when 'bill' then case when (w->>'customized_bill')::boolean and nullif(trim(coalesce(w->>'customized_bill_template', '')), '') is not null
                          then w->>'customized_bill_template'
                          else v_hi || E'\n\n' || 'Thanks for subscribing ''{membership}'', Your Total Billing Amount is Rs. {total_amount}. '
                               || case when v_app is not null then 'You can see your plan and receipts in our app : ' || E'\n' || '{web_app_url}' else '' end
                               || E'\n' || coalesce(w->>'suffix_bill', '') end
    when 'before_expiry' then v_hi || E'\n' || 'Your Membership Plan ({membership}) is expiring in {days} Days ({end_date}). ' || coalesce(w->>'suffix_before_expiry', '')
    when 'on_expiry' then v_hi || E'\n' || 'Your Membership Plan ({membership}) is expiring today. ' || coalesce(w->>'suffix_on_expiry', '')
    when 'after_expiry' then v_hi || E'\n' || 'Your Membership Plan ({membership}) has expired {days} Days ago. ' || coalesce(w->>'suffix_after_expiry', '')
    when 'balance_due' then v_hi || E'\n' || 'A balance of Rs. {balance_amount} is due for your Membership Plan ({membership}). ' || coalesce(w->>'suffix_balance_due', '')
    when 'paid_balance' then v_hi || E'\n' || 'We have received Rs. {amount} for your Membership Plan ({membership}). Balance remaining: Rs. {balance_amount}. '
                                 || coalesce(w->>'suffix_paid_balance', '')
  end;
  return app.render_message(v_text, m, p);
end $$;

-- A bill's balance (total less payments and write-offs).
create or replace function app.sub_balance(p_sub uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select greatest(s.total_amount - coalesce((
    select sum(case when x.kind = 'payment' then x.amount when x.kind = 'refund' then -x.amount when x.kind = 'write_off' then x.amount else 0 end)
    from public.payments x where x.subscription_id = s.id and x.status = 'paid' and x.purpose = 'subscription'), 0), 0)
  from public.subscriptions s where s.id = p_sub;
$$;

-- Fewer decimals in amounts: 3000 not 3000.00.
create or replace function app.money_text(p numeric)
returns text language sql immutable as $$ select trim(trailing '.' from trim(trailing '0' from to_char(round(coalesce(p, 0), 2), 'FM999999999990.00'))) $$;

-- ---------------------------------------------------------------------------
-- Automatic messages: scheduled (birthday, expiry, balance due, irregular) and on events
-- ---------------------------------------------------------------------------
-- Queues one kind of scheduled message for a studio, for today (YDL "SYSTEM - …" messages).
create or replace function app.queue_scheduled(p_studio uuid, p_kind text)
returns int language plpgsql security definer set search_path = '' as $$
declare v_today date := app.today(p_studio); v_n int := 0; r record; mem public.members; v_days int;
begin
  if not coalesce((app.whatsapp_setting(p_studio, p_kind) #>> '{}')::boolean, false) then return 0; end if;
  if p_kind = 'birthday' then
    for mem in select m.* from public.members m
      where m.studio_id = p_studio and m.kind = 'member' and m.deleted_at is null and m.active and m.date_of_birth is not null
        and (to_char(m.date_of_birth, 'MM-DD') = to_char(v_today, 'MM-DD')
             or (to_char(m.date_of_birth, 'MM-DD') = '02-29' and to_char(v_today, 'MM-DD') = '02-28' and to_char(v_today, 'YYYY')::int % 4 <> 0))
    loop
      if app.queue_message(mem, 'whatsapp', 'birthday', app.whatsapp_text('birthday', mem), null, 'birthday:' || mem.id || ':' || v_today) is not null then v_n := v_n + 1; end if;
    end loop;
  elsif p_kind in ('before_expiry', 'on_expiry', 'after_expiry') then
    v_days := case p_kind when 'on_expiry' then 0 when 'before_expiry' then (app.whatsapp_setting(p_studio, 'before_expiry_days') #>> '{}')::int
                          else -(app.whatsapp_setting(p_studio, 'after_expiry_days') #>> '{}')::int end;
    for r in select m as mem, p.name as plan_name, s.end_date as sub_end, s.id as sub_id from public.subscriptions s
      join public.members m on m.id = s.member_id and m.deleted_at is null and m.active
      join public.plans p on p.id = s.plan_id
      where s.studio_id = p_studio and s.kind in ('gym', 'pt') and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
        and s.end_date = v_today + v_days
        and not exists (select 1 from public.subscriptions n where n.member_id = s.member_id and n.kind in ('gym', 'pt') and n.id <> s.id
                        and n.deleted_at is null and n.cancelled_at is null and n.end_date > s.end_date)
    loop
      if app.queue_message(r.mem, 'whatsapp', p_kind,
           app.whatsapp_text(p_kind, r.mem, jsonb_build_object('membership', r.plan_name, 'days', abs(v_days), 'end_date', to_char(r.sub_end, 'DD-Mon-YYYY'))),
           null, p_kind || ':' || r.sub_id || ':' || v_today) is not null then v_n := v_n + 1; end if;
    end loop;
  elsif p_kind = 'balance_due' then
    -- On the payment date set on the bill (or a week after the bill), then every 7 days while a balance remains.
    for r in select m as mem, p.name as plan_name, s.id as sub_id, app.sub_balance(s.id) as bal from public.subscriptions s
      join public.members m on m.id = s.member_id and m.deleted_at is null and m.active
      join public.plans p on p.id = s.plan_id
      where s.studio_id = p_studio and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
        and v_today >= coalesce(s.balance_due_date, s.invoice_date + 7)
        and (v_today - coalesce(s.balance_due_date, s.invoice_date + 7)) % 7 = 0
        and app.sub_balance(s.id) > 0.009
    loop
      if app.queue_message(r.mem, 'whatsapp', 'balance_due',
           app.whatsapp_text('balance_due', r.mem, jsonb_build_object('membership', r.plan_name, 'balance_amount', app.money_text(r.bal))),
           null, 'balance_due:' || r.sub_id || ':' || v_today) is not null then v_n := v_n + 1; end if;
    end loop;
  elsif p_kind = 'irregular' then
    v_days := (app.whatsapp_setting(p_studio, 'irregular_days') #>> '{}')::int;
    for mem in select m.* from public.members m
      join lateral (select s.start_date from public.subscriptions s where s.member_id = m.id and s.kind in ('gym', 'pt') and s.deleted_at is null
                    and s.cancelled_at is null and s.status = 'live' and v_today between s.start_date and s.end_date order by s.start_date limit 1) cur on true
      where m.studio_id = p_studio and m.deleted_at is null and m.active
        and coalesce((select max(a.date) from public.attendance a where a.member_id = m.id and a.status = 'present'), cur.start_date) = v_today - v_days
    loop
      if app.queue_message(mem, 'whatsapp', 'irregular', app.whatsapp_text('irregular', mem), null, 'irregular:' || mem.id || ':' || v_today) is not null then v_n := v_n + 1; end if;
    end loop;
  else
    raise exception 'Unknown message kind %', p_kind;
  end if;
  return v_n;
end $$;

-- Runs every hour: each kind at its YDL time in the studio's own time zone (Birthday 4 AM, Balance Due 5 AM,
-- Before Expiry 6 AM, After Expiry 7 AM, On Expiry and Irregular 8 AM). Safe to run more than once.
create or replace function app.run_message_schedule(p_hour int default null)
returns int language plpgsql security definer set search_path = '' as $$
declare s record; v_hour int; v_n int := 0; k text;
begin
  for s in select id, coalesce(timezone, 'Asia/Kolkata') as tz from public.studios where active loop
    v_hour := coalesce(p_hour, extract(hour from now() at time zone s.tz)::int);
    for k in select unnest(case v_hour when 4 then array['birthday'] when 5 then array['balance_due'] when 6 then array['before_expiry']
                                       when 7 then array['after_expiry'] when 8 then array['on_expiry', 'irregular'] else array[]::text[] end) loop
      v_n := v_n + app.queue_scheduled(s.id, k);
    end loop;
    -- Auto Resend: failed messages are retried a few hours later, up to three times.
    if coalesce((app.whatsapp_setting(s.id, 'auto_resend') #>> '{}')::boolean, false) then
      update public.messages set status = 'queued', send_after = now(), error = null
      where studio_id = s.id and channel = 'whatsapp' and status = 'failed' and attempts < 3 and created_at > now() - interval '2 days'
        and coalesce(sent_at, created_at) < now() - interval '2 hours';
    end if;
  end loop;
  return v_n;
end $$;

-- New enquiry: the welcome message (YDL "MESSAGE ON ENQUIRY").
create or replace function app.message_on_enquiry()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.kind = 'enquiry' and coalesce((app.whatsapp_setting(new.studio_id, 'on_enquiry') #>> '{}')::boolean, false) then
    perform app.queue_message(new, 'whatsapp', 'enquiry', app.whatsapp_text('enquiry', new), null, 'enquiry:' || new.id);
  end if;
  return null;
end $$;
drop trigger if exists members_message_on_enquiry on public.members;
create trigger members_message_on_enquiry after insert on public.members for each row execute function app.message_on_enquiry();

-- New bill: sent when the billing finishes (so the first payment is counted).
create or replace function app.message_on_bill()
returns trigger language plpgsql security definer set search_path = '' as $$
declare m public.members; v_plan text;
begin
  if new.kind = 'trial' or new.deleted_at is not null or new.cancelled_at is not null then return null; end if;
  if not coalesce((app.whatsapp_setting(new.studio_id, 'on_bill') #>> '{}')::boolean, false) then return null; end if;
  select * into m from public.members where id = new.member_id;
  select name into v_plan from public.plans where id = new.plan_id;
  perform app.queue_message(m, 'whatsapp', 'bill', app.whatsapp_text('bill', m, jsonb_build_object(
    'membership', v_plan, 'total_amount', app.money_text(new.total_amount), 'start_date', to_char(new.start_date, 'DD-Mon-YYYY'),
    'end_date', to_char(new.end_date, 'DD-Mon-YYYY'), 'balance_amount', app.money_text(app.sub_balance(new.id)), 'receipt_link',
    coalesce(app.center_setting(new.studio_id, 'web_app_url') #>> '{}', ''))), null, 'bill:' || new.id);
  return null;
end $$;
drop trigger if exists subscriptions_message_on_bill on public.subscriptions;
create constraint trigger subscriptions_message_on_bill after insert on public.subscriptions
  deferrable initially deferred for each row execute function app.message_on_bill();

-- A balance paid later (not with the bill itself).
create or replace function app.message_on_payment()
returns trigger language plpgsql security definer set search_path = '' as $$
declare m public.members; s public.subscriptions; v_plan text;
begin
  if new.kind <> 'payment' or new.status <> 'paid' or new.purpose <> 'subscription' or new.subscription_id is null then return null; end if;
  if not coalesce((app.whatsapp_setting(new.studio_id, 'on_paid_balance') #>> '{}')::boolean, false) then return null; end if;
  select * into s from public.subscriptions where id = new.subscription_id;
  if s.created_at >= now() then return null; end if;      -- paid with the bill: the bill message covers it
  select * into m from public.members where id = new.member_id;
  select name into v_plan from public.plans where id = s.plan_id;
  perform app.queue_message(m, 'whatsapp', 'paid_balance', app.whatsapp_text('paid_balance', m, jsonb_build_object(
    'membership', v_plan, 'amount', app.money_text(new.amount), 'balance_amount', app.money_text(app.sub_balance(s.id)))), null, 'paid:' || new.id);
  return null;
end $$;
drop trigger if exists payments_message_on_payment on public.payments;
create trigger payments_message_on_payment after insert on public.payments for each row execute function app.message_on_payment();

-- ---------------------------------------------------------------------------
-- Sending from the pages
-- ---------------------------------------------------------------------------
-- Clients by YDL's lists: Notification "Select Group Of User" and Email / SMS "Members Status".
create or replace function app.audience(p_studio uuid, p_group text, p_service uuid default null)
returns setof uuid language sql stable security definer set search_path = '' as $$
  select o.id from public.member_overview o
  where o.studio_id = p_studio and o.active
    and case p_group
      when 'all' then true
      when 'enquiry' then o.kind = 'enquiry'
      when 'enquiry_male' then o.kind = 'enquiry' and o.gender = 'male'
      when 'enquiry_female' then o.kind = 'enquiry' and o.gender = 'female'
      when 'enquiry_open' then o.kind = 'enquiry' and o.lead_status = 'open'
      when 'enquiry_not_interested' then o.kind = 'enquiry' and o.lead_status = 'not_interested'
      when 'members' then o.kind = 'member'
      when 'male' then o.kind = 'member' and o.gender = 'male'
      when 'female' then o.kind = 'member' and o.gender = 'female'
      when 'active' then o.kind = 'member' and o.live_status in ('active', 'pending')
      when 'expired_membership' then o.kind = 'member' and o.live_status = 'inactive'
      else false end
    and (p_service is null or p_service = any (coalesce(o.current_service_ids, '{}'::uuid[])));
$$;

-- YDL "Send Notification": an app notification to a group (p_dry: just count them).
create or replace function public.notify_group(p_studio uuid, p_group text, p_service uuid, p_title text, p_body text, p_dry boolean default false)
returns int language plpgsql security definer set search_path = '' as $$
declare v_n int;
begin
  perform app.require(p_studio, 'notices', 'on', 'send notifications');
  if p_dry then return (select count(*) from app.audience(p_studio, p_group, p_service)); end if;
  if nullif(trim(p_title), '') is null or nullif(trim(p_body), '') is null then raise exception 'Enter the Message Title and Message Body'; end if;
  insert into public.notifications (studio_id, member_id, title, body, sent_by)
  select p_studio, a, trim(p_title), trim(p_body), app.my_staff_id(p_studio) from app.audience(p_studio, p_group, p_service) a;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- WhatsApp, SMS or email to chosen clients (or a group). One message per client, with {cust_first_name} filled in.
create or replace function public.queue_messages(p_studio uuid, p_channel text, p_member_ids uuid[], p_body text, p_subject text default null,
  p_template_id text default null, p_group text default null, p_dry boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ids uuid[]; v_campaign uuid; v_n int := 0; v_skip int := 0; m public.members; v_by uuid := app.my_staff_id(p_studio);
begin
  perform app.require(p_studio, 'broadcast', 'on', 'send WhatsApp, SMS or email');
  if p_channel not in ('whatsapp', 'sms', 'email') then raise exception 'Unknown channel'; end if;
  v_ids := case when p_group is not null then array(select app.audience(p_studio, p_group)) else coalesce(p_member_ids, '{}') end;
  if p_dry then
    return jsonb_build_object('total', (select count(*) from public.members x where x.id = any (v_ids) and x.studio_id = p_studio and x.deleted_at is null),
      'reachable', (select count(*) from public.members x where x.id = any (v_ids) and x.studio_id = p_studio and x.deleted_at is null and app.member_address(x, p_channel) is not null));
  end if;
  if nullif(trim(p_body), '') is null then raise exception 'Write the message'; end if;
  if p_channel = 'email' and nullif(trim(p_subject), '') is null then raise exception 'Enter the email subject'; end if;
  if p_channel = 'sms' and nullif(trim(p_template_id), '') is null then raise exception 'Choose the DLT template'; end if;
  if cardinality(v_ids) = 0 then raise exception 'Choose who to send it to'; end if;
  if cardinality(v_ids) > 1 then
    insert into public.message_campaigns (studio_id, channel, title, body, template_id, audience, created_by)
    values (p_studio, p_channel, nullif(trim(p_subject), ''), trim(p_body), p_template_id, coalesce(p_group, 'selected'), v_by) returning id into v_campaign;
  end if;
  for m in select * from public.members x where x.id = any (v_ids) and x.studio_id = p_studio and x.deleted_at is null loop
    if app.queue_message(m, p_channel, case when v_campaign is null then 'single' else 'bulk' end, app.render_message(p_body, m),
         case when p_subject is null then null else app.render_message(p_subject, m) end, null, v_campaign, p_template_id, v_by) is null then
      v_skip := v_skip + 1;
    else
      v_n := v_n + 1;
    end if;
  end loop;
  if v_campaign is not null then update public.message_campaigns set total = v_n where id = v_campaign; end if;
  return jsonb_build_object('queued', v_n, 'skipped', v_skip, 'campaign_id', v_campaign);
end $$;

-- QR Manager "Send Test Message".
create or replace function public.send_test_message(p_studio uuid, p_channel text, p_to text, p_body text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_to text;
begin
  perform app.require(p_studio, 'broadcast', 'on', 'send test messages');
  if p_channel not in ('whatsapp', 'sms', 'email') then raise exception 'Unknown channel'; end if;
  v_to := case when p_channel = 'email' then lower(trim(p_to)) else regexp_replace(coalesce(p_to, ''), '\D', '', 'g') end;
  if p_channel <> 'email' and length(v_to) not between 10 and 15 then raise exception 'Enter the mobile number with its country code, e.g. 91 98481 20185'; end if;
  if p_channel = 'email' and v_to !~ '^[^@ ]+@[^@ ]+\.[^@ ]+$' then raise exception 'Enter a valid email address'; end if;
  if nullif(trim(p_body), '') is null then raise exception 'Write the message'; end if;
  insert into public.messages (studio_id, channel, to_address, body, source, created_by)
  values (p_studio, p_channel, v_to, trim(p_body), 'test', app.my_staff_id(p_studio)) returning id into v_id;
  return v_id;
end $$;

-- Messages History "Resend Selected / Today / Yesterday / All Failed" (failed ones; selected ones whatever their state).
create or replace function public.resend_messages(p_studio uuid, p_channel text, p_scope text, p_ids uuid[] default null)
returns int language plpgsql security definer set search_path = '' as $$
declare v_today date := app.today(p_studio); v_n int; v_tz text;
begin
  perform app.require(p_studio, 'broadcast', 'on', 'resend messages');
  select coalesce(timezone, 'Asia/Kolkata') into v_tz from public.studios where id = p_studio;
  update public.messages x set status = 'queued', send_after = now(), error = null
  where x.studio_id = p_studio and x.channel = p_channel and x.status <> 'queued'
    and case p_scope
      when 'selected' then x.id = any (coalesce(p_ids, '{}'))
      when 'today' then x.status = 'failed' and (x.created_at at time zone v_tz)::date = v_today
      when 'yesterday' then x.status = 'failed' and (x.created_at at time zone v_tz)::date = v_today - 1
      when 'failed' then x.status = 'failed'
      else false end;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- The history page's counts (YDL "Total Today / Success Today / Failed Today" and the 7 days).
create or replace function public.message_stats(p_studio uuid, p_channel text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_today date := app.today(p_studio); v_tz text;
begin
  perform app.require(p_studio, 'broadcast', 'on', 'see the message history');
  select coalesce(timezone, 'Asia/Kolkata') into v_tz from public.studios where id = p_studio;
  return (
    select jsonb_build_object(
      'today_total', count(*) filter (where d = v_today), 'today_sent', count(*) filter (where d = v_today and status = 'sent'),
      'today_failed', count(*) filter (where d = v_today and status = 'failed'),
      'week_total', count(*), 'week_sent', count(*) filter (where status = 'sent'), 'week_failed', count(*) filter (where status = 'failed'),
      'queued', (select count(*) from public.messages q where q.studio_id = p_studio and q.channel = p_channel and q.status in ('queued', 'sending')),
      'sms_credits', (select coalesce(sum(credits), 0) from public.sms_recharges r where r.studio_id = p_studio),
      'sms_used', (select count(*) from public.messages u where u.studio_id = p_studio and u.channel = 'sms' and u.status = 'sent'))
    from (select (x.created_at at time zone v_tz)::date as d, x.status from public.messages x
          where x.studio_id = p_studio and x.channel = p_channel and x.created_at >= (v_today - 6)::timestamp at time zone v_tz) t
  );
end $$;

-- Bulk campaigns with how many went out (SMS "Bulk Campaigns History").
create or replace function public.message_campaign_list(p_studio uuid, p_channel text)
returns table (id uuid, title text, body text, template_id text, audience text, total int, sent bigint, failed bigint, waiting bigint, created_at timestamptz, created_by_name text)
language sql stable security definer set search_path = '' as $$
  select c.id, c.title, c.body, c.template_id, c.audience, c.total,
    count(x.id) filter (where x.status = 'sent'), count(x.id) filter (where x.status = 'failed'), count(x.id) filter (where x.status in ('queued', 'sending')),
    c.created_at, st.full_name
  from public.message_campaigns c
  left join public.messages x on x.campaign_id = c.id
  left join public.staff st on st.id = c.created_by
  where c.studio_id = p_studio and c.channel = p_channel and app.can(p_studio, 'broadcast', 'on')
  group by c.id, st.full_name
  order by c.created_at desc
  limit 500;
$$;

-- The member app: notifications, newest first; marking them read.
create or replace function public.mark_notifications_read(p_ids uuid[] default null)
returns int language plpgsql security definer set search_path = '' as $$
declare v_n int;
begin
  update public.notifications n set read_at = now()
  where n.read_at is null and app.is_self(n.member_id) and (p_ids is null or n.id = any (p_ids));
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- ---------------------------------------------------------------------------
-- The hourly schedule (Supabase has pg_cron; plain Postgres for tests doesn't)
-- ---------------------------------------------------------------------------
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-messages';
      perform cron.schedule('shaan-messages', '0 * * * *', 'select app.run_message_schedule()');
    exception when others then
      raise notice 'Hourly messages not scheduled (%). Turn on pg_cron in Supabase › Database › Extensions, then run this file again.', sqlerrm;
    end;
  end if;
end $$;

revoke all on function public.save_message_settings(uuid, text, jsonb), public.notify_group(uuid, text, uuid, text, text, boolean),
  public.queue_messages(uuid, text, uuid[], text, text, text, text, boolean), public.send_test_message(uuid, text, text, text),
  public.resend_messages(uuid, text, text, uuid[]), public.message_stats(uuid, text), public.message_campaign_list(uuid, text),
  public.mark_notifications_read(uuid[]) from public, anon;
grant execute on function public.save_message_settings(uuid, text, jsonb), public.notify_group(uuid, text, uuid, text, text, boolean),
  public.queue_messages(uuid, text, uuid[], text, text, text, text, boolean), public.send_test_message(uuid, text, text, text),
  public.resend_messages(uuid, text, text, uuid[]), public.message_stats(uuid, text), public.message_campaign_list(uuid, text),
  public.mark_notifications_read(uuid[]) to authenticated;
revoke all on function app.run_message_schedule(int), app.queue_scheduled(uuid, text) from public, anon, authenticated;
grant execute on function app.run_message_schedule(int), app.queue_scheduled(uuid, text) to service_role;

call app.apply_grants();

-- ===== 20261012000016_community.sql =====
-- Shaan Fitness app · 16. Community and challenges (YDL App Settings › Community and › Challenges)
-- Members post photos and thoughts in the community; the gym accepts or declines them (or they go
-- live at once when "Auto approve community" is on). Challenges run between two dates with optional
-- daily tasks worth points; members join from the app, log their tasks and post, and teams compete.
-- Other members see first names on leaderboards and posts, never phone numbers or other details.

-- ---------------------------------------------------------------------------
-- Challenges
-- ---------------------------------------------------------------------------
create table public.challenges (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  name text not null check (length(trim(name)) > 0),
  description text,
  video_url text check (video_url is null or video_url ~* '^https://'),
  image_url text,
  start_date date not null,
  end_date date not null,
  terms text not null check (length(trim(terms)) > 0),
  has_tasks boolean not null default false,
  client_level text,                                   -- YDL "Client Challenge Level" (LEVEL 0 to LEVEL 3)
  active boolean not null default true,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (end_date >= start_date)
);
create index challenges_studio_idx on public.challenges (studio_id, start_date desc);

create table public.challenge_tasks (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  challenge_id uuid not null references public.challenges(id) on delete cascade,
  title text not null check (length(trim(title)) > 0),
  description text,
  target numeric(10,2) check (target is null or target > 0),
  unit text not null default 'reps' check (unit in ('reps', 'secs', 'mins', 'km', 'kg', 'steps', 'litres', 'times')),
  points int not null default 10 check (points between 0 and 1000),
  day int check (day is null or day >= 1),            -- null: every day of the challenge
  seq int not null default 0,
  created_at timestamptz not null default now()
);
create index challenge_tasks_challenge_idx on public.challenge_tasks (challenge_id, seq);

create table public.challenge_teams (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  challenge_id uuid not null references public.challenges(id) on delete cascade,
  name text not null check (length(trim(name)) > 0),
  active boolean not null default true,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create unique index challenge_teams_name_uq on public.challenge_teams (challenge_id, lower(name));

create table public.challenge_participants (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  challenge_id uuid not null references public.challenges(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  team_id uuid references public.challenge_teams(id) on delete set null,
  added_by uuid references public.staff(id) on delete set null,   -- null: joined from the app
  joined_at timestamptz not null default now(),
  unique (challenge_id, member_id)
);
create index challenge_participants_member_idx on public.challenge_participants (member_id);

create table public.challenge_entries (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  challenge_id uuid not null references public.challenges(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  task_id uuid references public.challenge_tasks(id) on delete cascade,
  date date not null,
  value numeric(10,2) not null check (value >= 0),
  points int not null default 0,
  note text,
  recorded_by uuid references public.staff(id) on delete set null, -- null: the member logged it
  created_at timestamptz not null default now(),
  unique (challenge_id, member_id, task_id, date)
);
create index challenge_entries_challenge_idx on public.challenge_entries (challenge_id, member_id);

-- ---------------------------------------------------------------------------
-- Community posts (and challenge posts) and claps
-- ---------------------------------------------------------------------------
create table public.community_posts (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  challenge_id uuid references public.challenges(id) on delete cascade,
  author_member_id uuid references public.members(id) on delete cascade,
  author_staff_id uuid references public.staff(id) on delete set null,
  body text,
  media_path text,
  media_type text check (media_type in ('image', 'video')),
  status text not null default 'pending' check (status in ('pending', 'active', 'declined')),
  decided_by uuid references public.staff(id) on delete set null,
  decided_at timestamptz,
  created_at timestamptz not null default now(),
  deleted_at timestamptz,
  check (author_member_id is not null or author_staff_id is not null),
  check (nullif(trim(body), '') is not null or media_path is not null),
  check ((media_path is null) = (media_type is null))
);
create index community_posts_studio_idx on public.community_posts (studio_id, status, created_at desc) where deleted_at is null;
create index community_posts_challenge_idx on public.community_posts (challenge_id) where challenge_id is not null;

create table public.post_claps (
  post_id uuid not null references public.community_posts(id) on delete cascade,
  user_id uuid not null default auth.uid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (post_id, user_id)
);

-- ---------------------------------------------------------------------------
-- Rules on writes
-- ---------------------------------------------------------------------------
create trigger challenges_fill before insert on public.challenges for each row execute function app.fill_created_by();
create trigger challenges_touch before update on public.challenges for each row execute function app.touch_updated_at();
create trigger challenges_log after insert or update or delete on public.challenges for each row execute function app.log_activity();
create trigger challenge_teams_fill before insert on public.challenge_teams for each row execute function app.fill_created_by();

-- Child rows take their challenge's studio.
create or replace function app.challenge_child()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  select c.studio_id into new.studio_id from public.challenges c where c.id = new.challenge_id;
  if new.studio_id is null then raise exception 'Challenge not found'; end if;
  return new;
end $$;
create trigger challenge_tasks_child before insert or update on public.challenge_tasks for each row execute function app.challenge_child();
create trigger challenge_teams_child before insert or update on public.challenge_teams for each row execute function app.challenge_child();

-- A team belongs to the participant's challenge.
create or replace function app.check_participant()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  select c.studio_id into new.studio_id from public.challenges c where c.id = new.challenge_id;
  if not exists (select 1 from public.members m where m.id = new.member_id and m.studio_id = new.studio_id and m.deleted_at is null) then
    raise exception 'Client not found';
  end if;
  if new.team_id is not null and not exists (select 1 from public.challenge_teams t where t.id = new.team_id and t.challenge_id = new.challenge_id) then
    raise exception 'That team is in another challenge';
  end if;
  return new;
end $$;
create trigger challenge_participants_check before insert or update on public.challenge_participants for each row execute function app.check_participant();

-- An entry is a participant's, on a day of the challenge (not in the future); its points come from the task.
create or replace function app.check_entry()
returns trigger language plpgsql security definer set search_path = '' as $$
declare c public.challenges; t public.challenge_tasks;
begin
  select * into c from public.challenges where id = new.challenge_id;
  new.studio_id := c.studio_id;
  if not exists (select 1 from public.challenge_participants p where p.challenge_id = c.id and p.member_id = new.member_id) then
    raise exception 'Join the challenge first';
  end if;
  if new.date < c.start_date or new.date > c.end_date then raise exception 'That day is outside the challenge (% to %)', c.start_date, c.end_date; end if;
  if new.date > app.today(c.studio_id) then raise exception 'You can''t log a future day'; end if;
  if new.task_id is not null then
    select * into t from public.challenge_tasks where id = new.task_id and challenge_id = c.id;
    if t.id is null then raise exception 'That task is not in this challenge'; end if;
    if t.day is not null and new.date <> c.start_date + (t.day - 1) then raise exception 'That task is for Day %', t.day; end if;
    new.points := case when t.target is null or new.value >= t.target then t.points else 0 end;
  elsif tg_op = 'INSERT' and new.recorded_by is null and not app.is_staff(c.studio_id) then
    new.points := 0;   -- members can't award themselves free points
  end if;
  return new;
end $$;
create trigger challenge_entries_check before insert or update on public.challenge_entries for each row execute function app.check_entry();

-- Posts: the author's studio; staff posts go live; members' wait for approval unless auto-approve is on.
create or replace function app.check_post()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_auto boolean;
begin
  if new.author_member_id is not null then
    select m.studio_id into new.studio_id from public.members m where m.id = new.author_member_id;
  else
    select s.studio_id into new.studio_id from public.staff s where s.id = new.author_staff_id;
  end if;
  if new.challenge_id is not null then
    if not exists (select 1 from public.challenges c where c.id = new.challenge_id and c.studio_id = new.studio_id) then raise exception 'Challenge not found'; end if;
    if new.author_member_id is not null and not exists (select 1 from public.challenge_participants p where p.challenge_id = new.challenge_id and p.member_id = new.author_member_id) then
      raise exception 'Join the challenge first';
    end if;
  end if;
  if new.media_path is not null and split_part(new.media_path, '/', 1) <> new.studio_id::text then raise exception 'That picture is not this gym''s'; end if;
  if new.author_staff_id is not null then
    new.status := 'active';
  else
    v_auto := coalesce((app.center_setting(new.studio_id, case when new.challenge_id is null then 'auto_approve_community' else 'auto_approve_challenge' end) #>> '{}')::boolean, false);
    new.status := case when v_auto then 'active' else 'pending' end;
  end if;
  return new;
end $$;
create trigger community_posts_check before insert on public.community_posts for each row execute function app.check_post();

-- ---------------------------------------------------------------------------
-- Access rules
-- ---------------------------------------------------------------------------
alter table public.challenges enable row level security;
alter table public.challenge_tasks enable row level security;
alter table public.challenge_teams enable row level security;
alter table public.challenge_participants enable row level security;
alter table public.challenge_entries enable row level security;
alter table public.community_posts enable row level security;
alter table public.post_claps enable row level security;

-- Staff see every challenge; members see the active ones of their gym.
create policy challenges_read on public.challenges for select to authenticated using (app.is_staff(studio_id) or (active and app.in_studio(studio_id)));
create policy challenges_desk on public.challenges for all to authenticated using (app.is_desk(studio_id)) with check (app.is_desk(studio_id));
create policy challenge_tasks_read on public.challenge_tasks for select to authenticated
  using (exists (select 1 from public.challenges c where c.id = challenge_id and (app.is_staff(c.studio_id) or (c.active and app.in_studio(c.studio_id)))));
create policy challenge_tasks_desk on public.challenge_tasks for all to authenticated
  using (exists (select 1 from public.challenges c where c.id = challenge_id and app.is_desk(c.studio_id)))
  with check (exists (select 1 from public.challenges c where c.id = challenge_id and app.is_desk(c.studio_id)));
create policy challenge_teams_read on public.challenge_teams for select to authenticated using (app.in_studio(studio_id));
create policy challenge_teams_desk on public.challenge_teams for all to authenticated
  using (exists (select 1 from public.challenges c where c.id = challenge_id and app.is_desk(c.studio_id)))
  with check (exists (select 1 from public.challenges c where c.id = challenge_id and app.is_desk(c.studio_id)));
-- Who joined: staff, and each member their own row (others appear only by first name on leaderboards).
create policy challenge_participants_read on public.challenge_participants for select to authenticated using (app.is_staff(studio_id) or app.is_self(member_id));
create policy challenge_participants_desk on public.challenge_participants for all to authenticated using (app.is_desk(studio_id)) with check (app.is_desk(studio_id));
create policy challenge_entries_read on public.challenge_entries for select to authenticated using (app.is_staff(studio_id) or app.is_self(member_id));
create policy challenge_entries_write on public.challenge_entries for all to authenticated
  using (app.has_role(studio_id, array['owner', 'front_desk', 'coach']::public.staff_role[]) or app.is_self(member_id))
  with check (app.has_role(studio_id, array['owner', 'front_desk', 'coach']::public.staff_role[]) or (app.is_self(member_id) and recorded_by is null));
-- Posts are read through community_feed (it adds author names); the table itself: staff, and the author.
create policy community_posts_read on public.community_posts for select to authenticated
  using (app.is_staff(studio_id) or app.is_self(author_member_id) or (status = 'active' and deleted_at is null and app.in_studio(studio_id)));
create policy community_posts_member_insert on public.community_posts for insert to authenticated
  with check (author_member_id is not null and app.is_self(author_member_id) and author_staff_id is null);
create policy community_posts_staff_insert on public.community_posts for insert to authenticated
  with check (author_staff_id is not null and author_staff_id in (select app.my_staff_ids()) and author_member_id is null and app.is_desk(studio_id));
-- Accept / decline / delete go through decide_posts; an author may delete their own post.
create policy community_posts_author_delete on public.community_posts for delete to authenticated using (app.is_self(author_member_id));
create policy post_claps_read on public.post_claps for select to authenticated using (user_id = (select auth.uid()) or app.is_staff(studio_id));
create policy post_claps_own on public.post_claps for all to authenticated using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- A clap is on a live post of the person's own gym.
create or replace function app.check_clap()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  select p.studio_id into new.studio_id from public.community_posts p where p.id = new.post_id and p.status = 'active' and p.deleted_at is null;
  if new.studio_id is null or not app.in_studio(new.studio_id) then raise exception 'Post not found'; end if;
  return new;
end $$;
create trigger post_claps_check before insert on public.post_claps for each row execute function app.check_clap();

-- ---------------------------------------------------------------------------
-- Functions for the pages and the member app
-- ---------------------------------------------------------------------------
-- A name other members may see: first name and the initial of the last.
create or replace function app.public_name(m public.members)
returns text language sql immutable as $$
  select trim(coalesce(m.first_name, '') || coalesce(' ' || left(nullif(trim(m.last_name), ''), 1) || '.', ''));
$$;

-- The feed: posts with author, claps and whether I clapped. Staff can filter by status; members see
-- live posts and their own.
create or replace function public.community_feed(p_studio uuid, p_status text default 'active', p_challenge uuid default null,
  p_search text default null, p_limit int default 100, p_before timestamptz default null)
returns table (id uuid, challenge_id uuid, author_name text, author_is_staff boolean, author_member_id uuid, is_mine boolean, body text,
  media_path text, media_type text, status text, claps bigint, clapped boolean, created_at timestamptz, decided_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select p.id, p.challenge_id,
    case when p.author_staff_id is not null then st.full_name when app.is_staff(p_studio) then m.full_name else app.public_name(m) end,
    p.author_staff_id is not null, case when app.is_staff(p_studio) then p.author_member_id end,
    coalesce(app.is_self(p.author_member_id), false), p.body, p.media_path, p.media_type, p.status,
    (select count(*) from public.post_claps c where c.post_id = p.id),
    exists (select 1 from public.post_claps c where c.post_id = p.id and c.user_id = (select auth.uid())),
    p.created_at, p.decided_at
  from public.community_posts p
  left join public.members m on m.id = p.author_member_id
  left join public.staff st on st.id = p.author_staff_id
  where p.studio_id = p_studio and p.deleted_at is null and app.in_studio(p_studio)
    and p.challenge_id is not distinct from p_challenge
    and case
      when app.is_staff(p_studio) then p_status = 'all' or p.status = p_status
      else p.status = 'active' or app.is_self(p.author_member_id) end
    and (coalesce(trim(p_search), '') = '' or m.full_name ilike '%' || trim(p_search) || '%' or st.full_name ilike '%' || trim(p_search) || '%')
    and (p_before is null or p.created_at < p_before)
  order by p.created_at desc
  limit least(greatest(coalesce(p_limit, 100), 1), 500);
$$;

-- Accept, decline or delete posts (YDL "Accept / Decline / Delete").
create or replace function public.decide_posts(p_studio uuid, p_ids uuid[], p_action text)
returns int language plpgsql security definer set search_path = '' as $$
declare v_n int;
begin
  perform app.require(p_studio, 'community', 'on', 'manage community posts');
  if p_action = 'delete' then
    update public.community_posts set deleted_at = now(), decided_by = app.my_staff_id(p_studio), decided_at = now()
    where studio_id = p_studio and id = any (p_ids) and deleted_at is null;
  elsif p_action in ('active', 'declined', 'pending') then
    update public.community_posts set status = p_action, decided_by = app.my_staff_id(p_studio), decided_at = now()
    where studio_id = p_studio and id = any (p_ids) and deleted_at is null;
  else
    raise exception 'Unknown action';
  end if;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- A member joins a challenge from the app (accepting its terms).
create or replace function public.join_challenge(p_challenge uuid, p_accept boolean)
returns uuid language plpgsql security definer set search_path = '' as $$
declare c public.challenges; v_member uuid; v_id uuid;
begin
  select * into c from public.challenges where id = p_challenge and active;
  if c.id is null then raise exception 'Challenge not found'; end if;
  select m.id into v_member from public.members m where m.studio_id = c.studio_id and m.user_id = (select auth.uid()) and m.deleted_at is null limit 1;
  if v_member is null then raise exception 'Only members of this gym can join'; end if;
  if not coalesce(p_accept, false) then raise exception 'Accept the terms and conditions to join'; end if;
  if app.today(c.studio_id) > c.end_date then raise exception 'This challenge has ended'; end if;
  insert into public.challenge_participants (studio_id, challenge_id, member_id) values (c.studio_id, c.id, v_member)
  on conflict (challenge_id, member_id) do update set joined_at = public.challenge_participants.joined_at
  returning id into v_id;
  return v_id;
end $$;

-- Staff add clients to a challenge (optionally into a team), or move them between teams.
create or replace function public.add_challenge_participants(p_challenge uuid, p_member_ids uuid[], p_team uuid default null)
returns int language plpgsql security definer set search_path = '' as $$
declare v_studio uuid; v_n int;
begin
  select studio_id into v_studio from public.challenges where id = p_challenge;
  if v_studio is null or not app.is_desk(v_studio) then raise exception 'Only the owner or front desk can add participants'; end if;
  insert into public.challenge_participants (studio_id, challenge_id, member_id, team_id, added_by)
  select v_studio, p_challenge, m.id, p_team, app.my_staff_id(v_studio)
  from public.members m where m.id = any (coalesce(p_member_ids, '{}')) and m.studio_id = v_studio and m.deleted_at is null
  on conflict (challenge_id, member_id) do update set team_id = coalesce(excluded.team_id, public.challenge_participants.team_id);
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- YDL "Copy": the challenge and its tasks, starting deactivated so the dates can be set first.
create or replace function public.copy_challenge(p_challenge uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare c public.challenges; v_new uuid;
begin
  select * into c from public.challenges where id = p_challenge;
  if c.id is null or not app.is_desk(c.studio_id) then raise exception 'Challenge not found'; end if;
  insert into public.challenges (studio_id, name, description, video_url, image_url, start_date, end_date, terms, has_tasks, client_level, active, created_by)
  values (c.studio_id, c.name || ' (copy)', c.description, c.video_url, c.image_url, c.start_date, c.end_date, c.terms, c.has_tasks, c.client_level, false, app.my_staff_id(c.studio_id))
  returning id into v_new;
  insert into public.challenge_tasks (studio_id, challenge_id, title, description, target, unit, points, day, seq)
  select studio_id, v_new, title, description, target, unit, points, day, seq from public.challenge_tasks where challenge_id = c.id;
  return v_new;
end $$;

-- Leaderboard: points from tasks, entries, claps on challenge posts; first names for members.
create or replace function public.challenge_leaderboard(p_challenge uuid)
returns table (member_id uuid, name text, team_id uuid, team_name text, points bigint, entries bigint, posts bigint, claps bigint, is_me boolean, rank bigint)
language sql stable security definer set search_path = '' as $$
  with c as (select * from public.challenges where id = p_challenge and (app.is_staff(studio_id) or (active and app.in_studio(studio_id)))),
  rows_ as (
    select p.member_id, case when app.is_staff(c.studio_id) then m.full_name else app.public_name(m) end as name, p.team_id, t.name as team_name,
      coalesce((select sum(e.points) from public.challenge_entries e where e.challenge_id = c.id and e.member_id = p.member_id), 0) as points,
      (select count(*) from public.challenge_entries e where e.challenge_id = c.id and e.member_id = p.member_id) as entries,
      (select count(*) from public.community_posts x where x.challenge_id = c.id and x.author_member_id = p.member_id and x.status = 'active' and x.deleted_at is null) as posts,
      (select count(*) from public.post_claps k join public.community_posts x on x.id = k.post_id
       where x.challenge_id = c.id and x.author_member_id = p.member_id and x.status = 'active' and x.deleted_at is null) as claps,
      coalesce(app.is_self(p.member_id), false) as is_me
    from c join public.challenge_participants p on p.challenge_id = c.id
    join public.members m on m.id = p.member_id and m.deleted_at is null
    left join public.challenge_teams t on t.id = p.team_id
  )
  select r.*, rank() over (order by r.points desc, r.claps desc) from rows_ r order by 10, r.name;
$$;

-- Teams' totals.
create or replace function public.challenge_team_board(p_challenge uuid)
returns table (team_id uuid, team_name text, members bigint, points bigint, rank bigint)
language sql stable security definer set search_path = '' as $$
  select l.team_id, l.team_name, count(*), sum(l.points)::bigint, rank() over (order by sum(l.points) desc)
  from public.challenge_leaderboard(p_challenge) l where l.team_id is not null group by l.team_id, l.team_name order by 5, 2;
$$;

-- The challenge list with counts (staff page).
create or replace function public.challenge_list(p_studio uuid)
returns table (id uuid, name text, start_date date, end_date date, active boolean, has_tasks boolean, image_url text,
  participants bigint, teams bigint, pending_posts bigint, created_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select c.id, c.name, c.start_date, c.end_date, c.active, c.has_tasks, c.image_url,
    (select count(*) from public.challenge_participants p where p.challenge_id = c.id),
    (select count(*) from public.challenge_teams t where t.challenge_id = c.id and t.active),
    (select count(*) from public.community_posts x where x.challenge_id = c.id and x.status = 'pending' and x.deleted_at is null),
    c.created_at
  from public.challenges c where c.studio_id = p_studio and app.is_staff(p_studio)
  order by c.start_date desc, c.created_at desc;
$$;

-- The member app: challenges I can see, with whether I joined and my points.
create or replace function public.my_challenges()
returns table (id uuid, name text, description text, image_url text, video_url text, start_date date, end_date date, terms text, has_tasks boolean,
  joined boolean, my_points bigint, participants bigint, team_name text)
language sql stable security definer set search_path = '' as $$
  with me as (select m.id, m.studio_id from public.members m where m.user_id = (select auth.uid()) and m.deleted_at is null)
  select c.id, c.name, c.description, c.image_url, c.video_url, c.start_date, c.end_date, c.terms, c.has_tasks,
    p.id is not null, coalesce((select sum(e.points) from public.challenge_entries e where e.challenge_id = c.id and e.member_id = me.id), 0),
    (select count(*) from public.challenge_participants x where x.challenge_id = c.id), t.name
  from me join public.challenges c on c.studio_id = me.studio_id and c.active
  left join public.challenge_participants p on p.challenge_id = c.id and p.member_id = me.id
  left join public.challenge_teams t on t.id = p.team_id
  where c.end_date >= app.today(c.studio_id) - 30
  order by (app.today(c.studio_id) between c.start_date and c.end_date) desc, c.start_date desc;
$$;

-- ---------------------------------------------------------------------------
-- Community pictures: private files, <studio_id>/<file>; anyone in the gym may open them
-- ---------------------------------------------------------------------------
do $$
begin
  if to_regclass('storage.buckets') is null then return; end if;
  insert into storage.buckets (id, name, public) values ('community-media', 'community-media', false) on conflict (id) do nothing;
  execute $p$ drop policy if exists community_media_read on storage.objects $p$;
  execute $p$ create policy community_media_read on storage.objects for select to authenticated
    using (bucket_id = 'community-media' and app.in_studio((split_part(name, '/', 1))::uuid)) $p$;
  execute $p$ drop policy if exists community_media_write on storage.objects $p$;
  execute $p$ create policy community_media_write on storage.objects for insert to authenticated
    with check (bucket_id = 'community-media' and app.in_studio((split_part(name, '/', 1))::uuid)) $p$;
  execute $p$ drop policy if exists community_media_delete on storage.objects $p$;
  execute $p$ create policy community_media_delete on storage.objects for delete to authenticated
    using (bucket_id = 'community-media' and app.is_desk((split_part(name, '/', 1))::uuid)) $p$;
end $$;

revoke all on function public.community_feed(uuid, text, uuid, text, int, timestamptz), public.decide_posts(uuid, uuid[], text),
  public.join_challenge(uuid, boolean), public.add_challenge_participants(uuid, uuid[], uuid), public.copy_challenge(uuid),
  public.challenge_leaderboard(uuid), public.challenge_team_board(uuid), public.challenge_list(uuid), public.my_challenges() from public, anon;
call app.apply_grants();

-- ===== 20261012000017_wallet_store.sql =====
-- Shaan Fitness app · 17. Wallet, store, appointments and help (YDL More Options › Wallet and › E-commerce,
-- Appointments, Tutorial & Help Videos)
-- Wallet: categories (e.g. Refer & Earn) and activity plans with a price, one time or by the hour; a client's
-- wallet is topped up or rewarded at the desk and pays for activities; nothing can take it below zero.
-- Store: the gym's own shop (supplements, shakers, merchandise) with categories and products; the desk places
-- orders for clients and members order from the app; stock goes down with each order and back on cancelling.
-- Appointments get a purpose and comments (YDL Schedule Appointments), more statuses, and members can ask for one.
-- Help: tutorial video links the owner adds for staff or for members.

create sequence if not exists app.code_seq;
create sequence if not exists app.order_no_seq;

-- A short code for a new row: the trigger's prefix and a running number (WC0001, AC0002, ST0003…).
create or replace function app.fill_code()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.code is null or trim(new.code) = '' then new.code := tg_argv[0] || lpad(nextval('app.code_seq')::text, 4, '0'); end if;
  return new;
end $$;

-- ---------------------------------------------------------------------------
-- Wallet
-- ---------------------------------------------------------------------------
create table public.wallet_categories (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  name text not null check (length(trim(name)) > 0),
  code text not null,
  description text,
  active boolean not null default true,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index wallet_categories_name_uq on public.wallet_categories (studio_id, lower(trim(name)));

create table public.wallet_activities (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  category_id uuid not null references public.wallet_categories(id) on delete restrict,
  name text not null check (length(trim(name)) > 0),
  code text not null,
  price numeric(10,2) not null check (price > 0),
  description text,
  one_time boolean not null default true,              -- YDL "Is One time"; otherwise priced per block of hours
  duration_hours numeric(5,2) check (duration_hours is null or duration_hours > 0),   -- YDL "Activity Duration (hourly basis)"
  active boolean not null default true,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (one_time or duration_hours is not null)
);
create unique index wallet_activities_name_uq on public.wallet_activities (studio_id, lower(trim(name)));

create table public.wallet_transactions (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  kind text not null check (kind in ('credit', 'debit')),
  source text not null check (source in ('top_up', 'reward', 'activity', 'refund', 'adjustment')),
  amount numeric(10,2) not null check (amount > 0),
  activity_id uuid references public.wallet_activities(id) on delete set null,
  activity_name text,
  category_name text,
  started_at timestamptz,
  ended_at timestamptz,
  minutes int,
  payment_method text,
  note text,
  txn_date date not null,
  client_rep uuid references public.staff(id) on delete set null,
  balance_after numeric(10,2) not null default 0,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  check (ended_at is null or started_at is null or ended_at > started_at)
);
create index wallet_transactions_member_idx on public.wallet_transactions (member_id, created_at desc);
create index wallet_transactions_studio_idx on public.wallet_transactions (studio_id, txn_date desc);

create trigger wallet_categories_code before insert on public.wallet_categories for each row execute function app.fill_code('WC');
create trigger wallet_categories_fill before insert on public.wallet_categories for each row execute function app.fill_created_by();
create trigger wallet_categories_touch before update on public.wallet_categories for each row execute function app.touch_updated_at();
create trigger wallet_activities_code before insert on public.wallet_activities for each row execute function app.fill_code('AC');
create trigger wallet_activities_fill before insert on public.wallet_activities for each row execute function app.fill_created_by();
create trigger wallet_activities_touch before update on public.wallet_activities for each row execute function app.touch_updated_at();
create trigger wallet_activities_log after insert or update or delete on public.wallet_activities for each row execute function app.log_activity();

-- An activity takes its category's gym.
create or replace function app.wallet_activity_check()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  select c.studio_id into new.studio_id from public.wallet_categories c where c.id = new.category_id;
  if new.studio_id is null then raise exception 'Choose the activity category'; end if;
  if new.one_time then new.duration_hours := null; end if;
  return new;
end $$;
create trigger wallet_activities_check before insert or update on public.wallet_activities for each row execute function app.wallet_activity_check();

-- A wallet entry: the client's gym and rep, the direction from its source, the amount of an activity from its
-- price (one time, or per started block of hours), and never more out than the wallet holds.
create or replace function app.wallet_txn_check()
returns trigger language plpgsql security definer set search_path = '' as $$
declare m public.members; a public.wallet_activities; v_cat text; v_balance numeric; v_blocks numeric;
begin
  select * into m from public.members where id = new.member_id and deleted_at is null for update;
  if m.id is null then raise exception 'Client not found'; end if;
  new.studio_id := m.studio_id;
  new.client_rep := coalesce(new.client_rep, m.added_by);
  new.txn_date := coalesce(new.txn_date, app.today(m.studio_id));
  new.created_by := coalesce(new.created_by, app.my_staff_id(m.studio_id));
  new.kind := case new.source when 'activity' then 'debit' when 'adjustment' then coalesce(new.kind, 'credit') else 'credit' end;
  if new.activity_id is not null then
    select * into a from public.wallet_activities where id = new.activity_id and studio_id = m.studio_id;
    if a.id is null then raise exception 'Activity not found'; end if;
    select c.name into v_cat from public.wallet_categories c where c.id = a.category_id;
    new.activity_name := a.name; new.category_name := v_cat;
  end if;
  if new.source = 'activity' then
    if a.id is null then raise exception 'Choose the activity'; end if;
    if not a.active then raise exception '% is not active', a.name; end if;
    if a.one_time then
      new.amount := a.price;
    else
      if new.started_at is null or new.ended_at is null then raise exception 'Enter the start and end time of %', a.name; end if;
      if new.ended_at <= new.started_at then raise exception 'The end time should be after the start time'; end if;
      new.minutes := ceil(extract(epoch from new.ended_at - new.started_at) / 60)::int;
      v_blocks := ceil(new.minutes / (a.duration_hours * 60));
      new.amount := v_blocks * a.price;
    end if;
  elsif new.source = 'reward' and new.amount is null and a.id is not null then
    new.amount := a.price;
  end if;
  if new.amount is null or new.amount <= 0 then raise exception 'Enter the amount'; end if;
  if new.source = 'top_up' then new.payment_method := coalesce(nullif(trim(new.payment_method), ''), 'CASH'); end if;
  select coalesce(sum(case when t.kind = 'credit' then t.amount else -t.amount end), 0) into v_balance
  from public.wallet_transactions t where t.member_id = m.id;
  if new.kind = 'debit' and v_balance < new.amount then
    raise exception 'Not enough in the wallet: the balance is %, this needs %', to_char(v_balance, 'FM9999999990.00'), to_char(new.amount, 'FM9999999990.00');
  end if;
  new.balance_after := v_balance + case when new.kind = 'credit' then new.amount else -new.amount end;
  return new;
end $$;
create trigger wallet_transactions_check before insert on public.wallet_transactions for each row execute function app.wallet_txn_check();
create trigger wallet_transactions_log after insert or delete on public.wallet_transactions for each row execute function app.log_activity();

-- Wallet entries are a ledger: corrections are new entries (refund, adjustment), and only the owner may remove one.
-- Removing one that the balance after it depends on would leave the wallet below zero, so that is refused.
create or replace function app.wallet_txn_delete()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_balance numeric;
begin
  select coalesce(sum(case when t.kind = 'credit' then t.amount else -t.amount end), 0) into v_balance
  from public.wallet_transactions t where t.member_id = old.member_id and t.id <> old.id;
  if v_balance < 0 then raise exception 'Removing this would leave the wallet below zero. Remove the later spending first.'; end if;
  return old;
end $$;
create trigger wallet_transactions_delete before delete on public.wallet_transactions for each row execute function app.wallet_txn_delete();

create view public.wallet_balances with (security_invoker = true) as
select t.studio_id, t.member_id,
  sum(case when t.kind = 'credit' then t.amount else -t.amount end) as balance,
  sum(case when t.kind = 'credit' then t.amount else 0 end) as credited,
  sum(case when t.kind = 'debit' then t.amount else 0 end) as spent,
  max(t.created_at) as last_at
from public.wallet_transactions t group by t.studio_id, t.member_id;

create view public.wallet_overview with (security_invoker = true) as
select t.*, m.full_name as member_name, coalesce(m.member_code, m.enquiry_code) as client_code, m.gender as member_gender,
  r.full_name as client_rep_name, cb.full_name as created_by_name, a.one_time as activity_one_time, a.duration_hours as activity_duration_hours
from public.wallet_transactions t
join public.members m on m.id = t.member_id
left join public.staff r on r.id = t.client_rep
left join public.staff cb on cb.id = t.created_by
left join public.wallet_activities a on a.id = t.activity_id;

-- Every gym starts with YDL's "Refer & Earn" category.
create or replace function app.seed_wallet()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.wallet_categories (studio_id, name, description)
  values (new.id, 'Refer & Earn', 'Rewards for bringing a friend to the gym.') on conflict do nothing;
  return new;
end $$;
create trigger studios_seed_wallet after insert on public.studios for each row execute function app.seed_wallet();
insert into public.wallet_categories (studio_id, name, description)
select s.id, 'Refer & Earn', 'Rewards for bringing a friend to the gym.' from public.studios s on conflict do nothing;

-- ---------------------------------------------------------------------------
-- Store
-- ---------------------------------------------------------------------------
create table public.stores (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  code text not null,
  name text not null check (length(trim(name)) > 0),
  company_name text not null check (length(trim(company_name)) > 0),
  tagline text,
  description text,
  logo_url text,
  cover_url text,
  address1 text, address2 text, city text, state text, country text,
  gst_no text check (gst_no is null or gst_no ~ '^[0-9]{2}[A-Z0-9]{13}$'),
  gst_type text not null default 'inclusive' check (gst_type in ('inclusive', 'exclusive')),
  packaging_charges numeric(10,2) not null default 0 check (packaging_charges >= 0),
  delivery_charge numeric(10,2) not null default 0 check (delivery_charge >= 0),
  min_amount_for_delivery numeric(10,2) check (min_amount_for_delivery is null or min_amount_for_delivery >= 0),   -- below this the delivery charge applies
  delivers boolean not null default false,             -- pickup at the gym unless the store also delivers
  contact_no text, landline_no text, whatsapp_no text,
  website text, facebook text, instagram text, twitter text, youtube text,
  active boolean not null default true,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index stores_studio_idx on public.stores (studio_id);

create table public.store_categories (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  store_id uuid not null references public.stores(id) on delete cascade,
  name text not null check (length(trim(name)) > 0),
  active boolean not null default true,
  seq int not null default 0,
  created_at timestamptz not null default now()
);
create unique index store_categories_name_uq on public.store_categories (store_id, lower(trim(name)));

create table public.products (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  store_id uuid not null references public.stores(id) on delete cascade,
  category_id uuid references public.store_categories(id) on delete set null,
  name text not null check (length(trim(name)) > 0),
  description text,
  image_url text,
  sku text,
  mrp numeric(10,2) check (mrp is null or mrp >= 0),
  price numeric(10,2) not null check (price >= 0),
  gst_percent numeric(5,2) not null default 0 check (gst_percent between 0 and 40),
  stock int check (stock is null or stock >= 0),        -- empty: not counted
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index products_store_idx on public.products (store_id, active);

create table public.store_orders (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  store_id uuid not null references public.stores(id) on delete restrict,
  member_id uuid not null references public.members(id) on delete restrict,
  order_no text not null unique,
  items_count int not null default 0,
  subtotal numeric(10,2) not null default 0,
  gst_amount numeric(10,2) not null default 0,
  packaging numeric(10,2) not null default 0,
  delivery_charge numeric(10,2) not null default 0,
  total numeric(10,2) not null default 0 check (total >= 0),
  received numeric(10,2) not null default 0 check (received >= 0),
  balance numeric(10,2) generated always as (total - received) stored,
  payment_type text check (payment_type in ('online', 'cash', 'card', 'upi')),
  order_type text not null default 'pickup' check (order_type in ('pickup', 'delivery')),
  status text not null default 'pending' check (status in ('pending', 'confirmed', 'collected', 'cancelled')),
  payment_status text not null default 'pending' check (payment_status in ('paid', 'pending', 'cancelled', 'failed')),
  delivery_address text,
  delivery_pincode text check (delivery_pincode is null or delivery_pincode ~ '^[0-9]{6}$'),
  notes text,
  placed_by_member boolean not null default false,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (received <= total)
);
create index store_orders_studio_idx on public.store_orders (studio_id, created_at desc);
create index store_orders_member_idx on public.store_orders (member_id, created_at desc);

create table public.store_order_items (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  order_id uuid not null references public.store_orders(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null,
  name text not null,
  qty int not null check (qty > 0),
  price numeric(10,2) not null,
  gst_percent numeric(5,2) not null default 0,
  gst_amount numeric(10,2) not null default 0,
  total numeric(10,2) not null
);
create index store_order_items_order_idx on public.store_order_items (order_id);

create trigger stores_code before insert on public.stores for each row execute function app.fill_code('ST');
create trigger stores_fill before insert on public.stores for each row execute function app.fill_created_by();
create trigger stores_touch before update on public.stores for each row execute function app.touch_updated_at();
create trigger stores_log after insert or update or delete on public.stores for each row execute function app.log_activity();
create trigger products_touch before update on public.products for each row execute function app.touch_updated_at();
create trigger products_log after update or delete on public.products for each row execute function app.log_activity();
create trigger store_orders_touch before update on public.store_orders for each row execute function app.touch_updated_at();
create trigger store_orders_log after update on public.store_orders for each row execute function app.log_activity();

-- Categories and products take their store's gym; a product's category is in the same store.
create or replace function app.store_child()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  select s.studio_id into new.studio_id from public.stores s where s.id = new.store_id;
  if new.studio_id is null then raise exception 'Store not found'; end if;
  if tg_table_name = 'products' then
    if new.category_id is not null and not exists (select 1 from public.store_categories c where c.id = new.category_id and c.store_id = new.store_id) then
      raise exception 'That category is in another store';
    end if;
  end if;
  return new;
end $$;
create trigger store_categories_child before insert or update on public.store_categories for each row execute function app.store_child();
create trigger products_child before insert or update on public.products for each row execute function app.store_child();

-- Orders change only through the functions below (totals, stock and status stay in step).
create view public.store_order_overview with (security_invoker = true) as
select o.*, m.full_name as member_name, coalesce(m.member_code, m.enquiry_code) as client_code, m.country_code as member_country_code,
  m.phone as member_phone, s.name as store_name, cb.full_name as created_by_name
from public.store_orders o
join public.members m on m.id = o.member_id
join public.stores s on s.id = o.store_id
left join public.staff cb on cb.id = o.created_by;

-- Place an order. The desk orders for a client (by member id or code) and may take the money there and then;
-- a member orders for themself and pays at the counter. Prices, tax and stock come from the products.
create or replace function public.place_store_order(p jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare st public.stores; m public.members; pr public.products; it jsonb; v_desk boolean; v_order uuid; v_qty int;
        v_line numeric; v_tax numeric; v_sub numeric := 0; v_gst numeric := 0; v_count int := 0; v_pack numeric; v_deliv numeric := 0;
        v_total numeric; v_recv numeric; v_type text; v_status text; v_pay text;
begin
  select * into st from public.stores where id = nullif(p->>'store_id', '')::uuid;
  if st.id is null or not st.active then raise exception 'Store not found'; end if;
  v_desk := app.is_desk(st.studio_id);
  if v_desk then
    m := app.client_by_ref(st.studio_id, p);
  else
    select * into m from public.members where user_id = (select auth.uid()) and studio_id = st.studio_id and deleted_at is null;
    if m.id is null then raise exception 'Only members of this gym can order here'; end if;
  end if;
  if jsonb_typeof(p->'items') is distinct from 'array' or jsonb_array_length(p->'items') = 0 then raise exception 'Add at least one product'; end if;
  v_type := coalesce(nullif(p->>'order_type', ''), 'pickup');
  if v_type not in ('pickup', 'delivery') then raise exception 'Choose pickup or delivery'; end if;
  if v_type = 'delivery' and not st.delivers then raise exception 'This store doesn''t deliver; collect the order at the gym'; end if;
  if v_type = 'delivery' and (nullif(trim(p->>'delivery_address'), '') is null or coalesce(p->>'delivery_pincode', '') !~ '^[0-9]{6}$') then
    raise exception 'Enter the delivery address and a 6-digit pincode';
  end if;
  insert into public.store_orders (studio_id, store_id, member_id, order_no, order_type, delivery_address, delivery_pincode, notes, placed_by_member, created_by)
  values (st.studio_id, st.id, m.id, 'ORD' || lpad(nextval('app.order_no_seq')::text, 5, '0'), v_type,
          case when v_type = 'delivery' then trim(p->>'delivery_address') end, case when v_type = 'delivery' then p->>'delivery_pincode' end,
          nullif(trim(p->>'notes'), ''), not v_desk, case when v_desk then app.my_staff_id(st.studio_id) end)
  returning id into v_order;
  for it in select * from jsonb_array_elements(p->'items') loop
    v_qty := nullif(it->>'qty', '')::int;
    if v_qty is null or v_qty < 1 or v_qty > 99 then raise exception 'Check the quantities (1 to 99)'; end if;
    select * into pr from public.products where id = nullif(it->>'product_id', '')::uuid and store_id = st.id for update;
    if pr.id is null or not pr.active then raise exception 'A product in the order is no longer available'; end if;
    if pr.stock is not null then
      if pr.stock < v_qty then raise exception 'Only % of % left', pr.stock, pr.name; end if;
      update public.products set stock = stock - v_qty where id = pr.id;
    end if;
    v_line := pr.price * v_qty;
    v_tax := case when st.gst_type = 'exclusive' then round(v_line * pr.gst_percent / 100, 2) else round(v_line * pr.gst_percent / (100 + pr.gst_percent), 2) end;
    insert into public.store_order_items (studio_id, order_id, product_id, name, qty, price, gst_percent, gst_amount, total)
    values (st.studio_id, v_order, pr.id, pr.name, v_qty, pr.price, pr.gst_percent, v_tax, v_line + case when st.gst_type = 'exclusive' then v_tax else 0 end);
    v_sub := v_sub + v_line; v_gst := v_gst + v_tax; v_count := v_count + v_qty;
  end loop;
  v_pack := st.packaging_charges;
  if v_type = 'delivery' and st.delivery_charge > 0 and (st.min_amount_for_delivery is null or v_sub < st.min_amount_for_delivery) then v_deliv := st.delivery_charge; end if;
  v_total := v_sub + case when st.gst_type = 'exclusive' then v_gst else 0 end + v_pack + v_deliv;
  v_recv := case when v_desk then coalesce(nullif(p->>'received', '')::numeric, 0) else 0 end;
  if v_recv < 0 or v_recv > v_total then raise exception 'The amount received should be between 0 and %', v_total; end if;
  v_status := case when v_desk then coalesce(nullif(p->>'status', ''), 'confirmed') else 'pending' end;
  if v_status not in ('pending', 'confirmed', 'collected') then raise exception 'Choose the order status'; end if;
  v_pay := case when v_desk then nullif(p->>'payment_type', '') end;
  if v_pay is not null and v_pay not in ('online', 'cash', 'card', 'upi') then raise exception 'Choose the payment type'; end if;
  if v_recv > 0 and v_pay is null then raise exception 'Choose how the client paid'; end if;
  update public.store_orders set items_count = v_count, subtotal = v_sub, gst_amount = v_gst, packaging = v_pack, delivery_charge = v_deliv,
    total = v_total, received = v_recv, payment_type = v_pay, status = v_status,
    payment_status = case when v_total = 0 or v_recv >= v_total then 'paid' else 'pending' end
  where id = v_order;
  return v_order;
end $$;

-- Change orders' status (desk). Cancelling puts the stock back; a cancelled order stays cancelled. The client hears
-- about it in the app.
create or replace function public.set_order_status(p_ids uuid[], p_status text)
returns int language plpgsql security definer set search_path = '' as $$
declare o public.store_orders; n int := 0;
begin
  if p_status not in ('pending', 'confirmed', 'collected', 'cancelled') then raise exception 'Choose the order status'; end if;
  for o in select * from public.store_orders where id = any(p_ids) for update loop
    if not app.is_desk(o.studio_id) then raise exception 'Only owner and front desk can change orders'; end if;
    if o.status = p_status then continue; end if;
    if o.status = 'cancelled' then raise exception 'Order % is cancelled; place a new order instead', o.order_no; end if;
    if p_status = 'cancelled' then
      update public.products pr set stock = pr.stock + i.qty
      from (select x.product_id, sum(x.qty)::int as qty from public.store_order_items x where x.order_id = o.id group by x.product_id) i
      where i.product_id = pr.id and pr.stock is not null;
    end if;
    update public.store_orders set status = p_status,
      payment_status = case when p_status = 'cancelled' and received = 0 then 'cancelled' else payment_status end
    where id = o.id;
    insert into public.notifications (studio_id, member_id, title, body, sent_by)
    values (o.studio_id, o.member_id, 'Order ' || o.order_no,
            case p_status when 'confirmed' then 'Your order is confirmed. We will tell you when it is ready.'
                          when 'collected' then 'Your order has been collected. Enjoy!'
                          when 'cancelled' then 'Your order was cancelled. Ask the front desk if you have questions.'
                          else 'Your order is waiting for the gym.' end,
            app.my_staff_id(o.studio_id));
    n := n + 1;
  end loop;
  return n;
end $$;

-- Update Payment Details (desk): the total (after a discount, say) and the amount received.
create or replace function public.update_order_payment(p_id uuid, p_total numeric, p_received numeric, p_payment_type text)
returns void language plpgsql security definer set search_path = '' as $$
declare o public.store_orders;
begin
  select * into o from public.store_orders where id = p_id for update;
  if o.id is null or not app.is_desk(o.studio_id) then raise exception 'Order not found'; end if;
  if o.status = 'cancelled' then raise exception 'This order is cancelled'; end if;
  if p_total is null or p_total < 0 then raise exception 'Enter the total price'; end if;
  if p_received is null or p_received < 0 or p_received > p_total then raise exception 'The amount received should be between 0 and the total'; end if;
  if p_received > 0 and coalesce(nullif(p_payment_type, ''), o.payment_type) is null then raise exception 'Choose how the client paid'; end if;
  if nullif(p_payment_type, '') is not null and p_payment_type not in ('online', 'cash', 'card', 'upi') then raise exception 'Choose the payment type'; end if;
  update public.store_orders set total = p_total, received = p_received, payment_type = coalesce(nullif(p_payment_type, ''), payment_type),
    payment_status = case when p_total = 0 or p_received >= p_total then 'paid' else 'pending' end
  where id = o.id;
end $$;

-- Money back for a cancelled order (desk): into the client's wallet, or paid back at the counter.
create or replace function public.refund_order(p_id uuid, p_to_wallet boolean)
returns numeric language plpgsql security definer set search_path = '' as $$
declare o public.store_orders; v_amount numeric;
begin
  select * into o from public.store_orders where id = p_id for update;
  if o.id is null or not app.is_desk(o.studio_id) then raise exception 'Order not found'; end if;
  if o.status <> 'cancelled' then raise exception 'Cancel the order first'; end if;
  if o.received <= 0 then raise exception 'Nothing was received for this order'; end if;
  v_amount := o.received;
  if p_to_wallet then
    insert into public.wallet_transactions (member_id, source, amount, note)
    values (o.member_id, 'refund', v_amount, 'Refund for order ' || o.order_no);
  end if;
  update public.store_orders set received = 0, payment_status = 'cancelled',
    notes = concat_ws(E'\n', notes, 'Refunded ' || to_char(v_amount, 'FM9999999990.00') || case when p_to_wallet then ' to the wallet' else ' at the counter' end)
  where id = o.id;
  return v_amount;
end $$;

-- A member cancels their own order while the gym hasn't confirmed it yet.
create or replace function public.cancel_my_order(p_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare o public.store_orders;
begin
  select * into o from public.store_orders where id = p_id and app.is_self(member_id) for update;
  if o.id is null then raise exception 'Order not found'; end if;
  if o.status <> 'pending' then raise exception 'The gym has already confirmed this order; ask the front desk to cancel it'; end if;
  update public.products pr set stock = pr.stock + i.qty
  from (select x.product_id, sum(x.qty)::int as qty from public.store_order_items x where x.order_id = o.id group by x.product_id) i
  where i.product_id = pr.id and pr.stock is not null;
  update public.store_orders set status = 'cancelled', payment_status = case when received = 0 then 'cancelled' else payment_status end where id = o.id;
end $$;

-- Store page numbers: orders by status (all time and today).
create or replace function public.store_order_counts(p_store uuid)
returns table (status text, total bigint, today bigint)
language sql stable security definer set search_path = '' as $$
  select s.status, count(o.id), count(o.id) filter (where (o.created_at at time zone coalesce(st.timezone, 'Asia/Kolkata'))::date = app.today(st.id))
  from (values ('cancelled'), ('pending'), ('confirmed'), ('collected')) s(status)
  cross join public.stores x join public.studios st on st.id = x.studio_id
  left join public.store_orders o on o.store_id = x.id and o.status = s.status
  where x.id = p_store and app.is_desk(x.studio_id)
  group by s.status, st.id;
$$;

-- ---------------------------------------------------------------------------
-- Appointments: purpose, comments, the statuses of YDL's Schedule Appointments, and members' requests
-- ---------------------------------------------------------------------------
alter table public.appointments add column purpose text, add column comments text, add column requested_by_member boolean not null default false;
alter table public.appointments drop constraint if exists appointments_status_check;
alter table public.appointments add constraint appointments_status_check
  check (status in ('open', 'no_action', 'attended', 'no_show', 'cancelled', 'rescheduled', 'confirmed', 'wait_list', 'other'));
drop view if exists public.appointment_overview;
create view public.appointment_overview with (security_invoker = true) as
select ap.*, m.full_name as member_name, coalesce(m.member_code, m.enquiry_code) as client_code, m.kind as member_kind,
  m.country_code as member_country_code, m.phone as member_phone,
  h.full_name as handled_by_name, h.photo_url as handled_by_photo, cb.full_name as created_by_name,
  b.name as batch_name
from public.appointments ap
join public.members m on m.id = ap.member_id
left join public.staff h on h.id = ap.handled_by
left join public.staff cb on cb.id = ap.created_by
left join public.batches b on b.id = ap.batch_id;

-- Book or change an appointment (desk; the staff member it is with may change theirs). The title is the
-- purpose when there is no title. The client hears about a new booking, a new time or a cancellation.
create or replace function public.save_appointment(p jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_studio uuid = (p->>'studio_id')::uuid; a public.appointments; m public.members; v_id uuid = nullif(p->>'id', '')::uuid;
        v_start time; v_end time; v_date date; v_staff uuid; v_title text; v_status text; v_purpose text; v_notify boolean;
begin
  if v_id is not null then
    select * into a from public.appointments where id = v_id;
    if a.id is null then raise exception 'Appointment not found'; end if;
    v_studio = a.studio_id;
  end if;
  if not (app.is_desk(v_studio) or (a.id is not null and a.handled_by in (select app.my_staff_ids()))) then
    raise exception 'Only owner and front desk can book appointments';
  end if;
  v_purpose = case when p ? 'purpose' then nullif(trim(p->>'purpose'), '') else a.purpose end;
  v_title = coalesce(nullif(trim(p->>'title'), ''), v_purpose, case when not (p ? 'title') then a.title end);
  if v_title is null then raise exception 'Enter the title (or choose the purpose)'; end if;
  v_start = coalesce(nullif(p->>'start_time', '')::time, case when not (p ? 'start_time') then a.start_time end);
  v_end = coalesce(nullif(p->>'end_time', '')::time, case when not (p ? 'end_time') then a.end_time end);
  if v_start is null or v_end is null then raise exception 'Enter the start and end time'; end if;
  if v_start >= v_end then raise exception 'Appointment start time should be less than end time'; end if;
  v_date = coalesce(nullif(p->>'appointment_date', '')::date, a.appointment_date);
  if v_date is null then raise exception 'Choose the appointment date'; end if;
  if a.id is null or p ? 'client_code' or p ? 'member_id' then m = app.client_by_ref(v_studio, p); else select * into m from public.members where id = a.member_id; end if;
  v_staff = case when p ? 'handled_by' then nullif(p->>'handled_by', '')::uuid else a.handled_by end;
  if v_staff is not null and not exists (select 1 from public.staff s where s.id = v_staff and s.studio_id = v_studio) then
    raise exception 'Choose who the appointment is with';
  end if;
  v_status = coalesce(nullif(p->>'status', ''), a.status, 'open');
  if v_status not in ('open', 'no_action', 'attended', 'no_show', 'cancelled', 'rescheduled', 'confirmed', 'wait_list', 'other') then
    raise exception 'Choose the status';
  end if;
  v_notify = coalesce((p->>'notify_client')::boolean, a.notify_client, true);
  if a.id is null then
    insert into public.appointments (studio_id, title, purpose, comments, batch_id, appointment_date, start_time, end_time, member_id, handled_by, room_no, status, notify_client)
    values (v_studio, v_title, v_purpose, nullif(trim(p->>'comments'), ''), nullif(p->>'batch_id', '')::uuid, v_date, v_start, v_end, m.id, v_staff,
            nullif(trim(p->>'room_no'), ''), v_status, v_notify)
    returning id into v_id;
    if v_notify then
      insert into public.notifications (studio_id, member_id, title, body, sent_by)
      values (v_studio, m.id, 'Appointment booked',
              v_title || ' on ' || to_char(v_date, 'DD Mon YYYY') || ' at ' || to_char(v_start, 'HH12:MI AM')
              || coalesce(' with ' || (select s.full_name from public.staff s where s.id = v_staff), '')
              || coalesce(', room ' || nullif(trim(p->>'room_no'), ''), '') || '.',
              app.my_staff_id(v_studio));
    end if;
  else
    update public.appointments set title = v_title, purpose = v_purpose, appointment_date = v_date, start_time = v_start, end_time = v_end,
      member_id = m.id, handled_by = v_staff,
      comments = case when p ? 'comments' then nullif(trim(p->>'comments'), '') else comments end,
      batch_id = case when p ? 'batch_id' then nullif(p->>'batch_id', '')::uuid else batch_id end,
      room_no = case when p ? 'room_no' then nullif(trim(p->>'room_no'), '') else room_no end,
      status = v_status, notify_client = v_notify
    where id = a.id;
    if a.notify_client and m.id = a.member_id and (v_date <> a.appointment_date or v_start <> a.start_time
       or (v_status in ('cancelled', 'confirmed') and v_status <> a.status)) then
      insert into public.notifications (studio_id, member_id, title, body, sent_by)
      values (v_studio, m.id, case when v_status = 'cancelled' then 'Appointment cancelled' when v_status = 'confirmed' and v_date = a.appointment_date and v_start = a.start_time then 'Appointment confirmed' else 'Appointment changed' end,
              v_title || case when v_status = 'cancelled' then ' on ' || to_char(a.appointment_date, 'DD Mon YYYY') || ' is cancelled.'
                              else ' on ' || to_char(v_date, 'DD Mon YYYY') || ' at ' || to_char(v_start, 'HH12:MI AM') || '.' end,
              app.my_staff_id(v_studio));
    end if;
  end if;
  return v_id;
end $$;

-- A member asks for an appointment from the app (when the gym allows it). It waits as "Wait List" for the desk.
create or replace function public.request_appointment(p jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare m public.members; v_id uuid; v_date date = nullif(p->>'appointment_date', '')::date; v_start time = nullif(p->>'start_time', '')::time;
        v_purpose text = nullif(trim(p->>'purpose'), '');
begin
  select * into m from public.members where user_id = (select auth.uid()) and deleted_at is null order by created_at limit 1;
  if m.id is null then raise exception 'Sign in as a member to ask for an appointment'; end if;
  if not coalesce((app.center_setting(m.studio_id, 'can_book_appointment') #>> '{}')::boolean, true) then
    raise exception 'The gym takes appointments at the front desk';
  end if;
  if v_purpose is null then raise exception 'Choose what the appointment is for'; end if;
  if v_date is null or v_start is null then raise exception 'Choose the day and time'; end if;
  if v_start < time '05:00' or v_start > time '22:00' then raise exception 'Choose a time between 5 AM and 10 PM'; end if;
  if v_date < app.today(m.studio_id) then raise exception 'Choose a day from today on'; end if;
  if v_date > app.today(m.studio_id) + 60 then raise exception 'Choose a day in the next two months'; end if;
  if (select count(*) from public.appointments a where a.member_id = m.id and a.requested_by_member and a.status = 'wait_list') >= 3 then
    raise exception 'You already have 3 requests waiting; the gym will get back to you';
  end if;
  insert into public.appointments (studio_id, title, purpose, comments, appointment_date, start_time, end_time, member_id, status, notify_client, requested_by_member)
  values (m.studio_id, v_purpose, v_purpose, left(nullif(trim(p->>'comments'), ''), 500), v_date, v_start, v_start + interval '30 minutes', m.id, 'wait_list', true, true)
  returning id into v_id;
  return v_id;
end $$;

-- A member cancels their own upcoming appointment.
create or replace function public.cancel_my_appointment(p_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments;
begin
  select * into a from public.appointments where id = p_id and app.is_self(member_id) for update;
  if a.id is null then raise exception 'Appointment not found'; end if;
  if a.appointment_date < app.today(a.studio_id) or a.status in ('attended', 'no_show', 'cancelled') then raise exception 'This appointment can''t be cancelled now'; end if;
  update public.appointments set status = 'cancelled' where id = a.id;
end $$;

-- ---------------------------------------------------------------------------
-- Help videos (YDL Tutorial & Help Videos): links the owner adds, for staff or for members
-- ---------------------------------------------------------------------------
create table public.help_videos (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  title text not null check (length(trim(title)) > 0),
  description text,
  url text not null check (url ~* '^https://'),
  audience text not null default 'members' check (audience in ('staff', 'members')),
  seq int not null default 0,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create index help_videos_studio_idx on public.help_videos (studio_id, audience, seq);

-- ---------------------------------------------------------------------------
-- Access rules
-- ---------------------------------------------------------------------------
alter table public.wallet_categories enable row level security;
alter table public.wallet_activities enable row level security;
alter table public.wallet_transactions enable row level security;
alter table public.stores enable row level security;
alter table public.store_categories enable row level security;
alter table public.products enable row level security;
alter table public.store_orders enable row level security;
alter table public.store_order_items enable row level security;
alter table public.help_videos enable row level security;

create policy wallet_categories_read on public.wallet_categories for select to authenticated using (app.is_staff(studio_id) or (active and app.in_studio(studio_id)));
create policy wallet_categories_owner on public.wallet_categories for all to authenticated using (app.is_owner(studio_id)) with check (app.is_owner(studio_id));
create policy wallet_activities_read on public.wallet_activities for select to authenticated using (app.is_staff(studio_id) or (active and app.in_studio(studio_id)));
create policy wallet_activities_owner on public.wallet_activities for all to authenticated using (app.is_owner(studio_id)) with check (app.is_owner(studio_id));
create policy wallet_transactions_read on public.wallet_transactions for select to authenticated using (app.is_desk(studio_id) or app.is_self(member_id));
create policy wallet_transactions_desk on public.wallet_transactions for insert to authenticated with check (app.is_desk(studio_id));
create policy wallet_transactions_owner_delete on public.wallet_transactions for delete to authenticated using (app.is_owner(studio_id));

create policy stores_read on public.stores for select to authenticated using (app.is_staff(studio_id) or (active and app.in_studio(studio_id)));
create policy stores_owner on public.stores for all to authenticated using (app.is_owner(studio_id)) with check (app.is_owner(studio_id));
create policy store_categories_read on public.store_categories for select to authenticated using (app.is_staff(studio_id) or (active and app.in_studio(studio_id)));
create policy store_categories_owner on public.store_categories for all to authenticated using (app.is_owner(studio_id)) with check (app.is_owner(studio_id));
create policy products_read on public.products for select to authenticated using (app.is_staff(studio_id) or (active and app.in_studio(studio_id)));
create policy products_owner on public.products for all to authenticated using (app.is_owner(studio_id)) with check (app.is_owner(studio_id));
create policy store_orders_read on public.store_orders for select to authenticated using (app.is_desk(studio_id) or app.is_self(member_id));
create policy store_order_items_read on public.store_order_items for select to authenticated
  using (app.is_desk(studio_id) or exists (select 1 from public.store_orders o where o.id = order_id and app.is_self(o.member_id)));

create policy help_videos_read on public.help_videos for select to authenticated
  using (app.in_studio(studio_id) and (app.is_staff(studio_id) or (audience = 'members' and active)));
create policy help_videos_owner on public.help_videos for all to authenticated using (app.is_owner(studio_id)) with check (app.is_owner(studio_id));


revoke all on function public.place_store_order(jsonb), public.set_order_status(uuid[], text), public.update_order_payment(uuid, numeric, numeric, text),
  public.cancel_my_order(uuid), public.refund_order(uuid, boolean), public.store_order_counts(uuid), public.request_appointment(jsonb), public.cancel_my_appointment(uuid) from public, anon;
call app.apply_grants();

-- ===== 20261016000018_member_app.sql =====
-- Shaan Fitness app · 18. The member app (YDL's customer app) and the gym's notifications
-- Members book and cancel classes, see their memberships, payments and invoices, ask for a freeze, see their
-- attendance and how busy the gym is, refer friends and see their trainers. The gym gets one list of everything
-- members ask for in the app (YDL Notifications Listing): sign-ups, trials, call backs, referrals, feedback,
-- appointment requests, app orders, posts to check, freeze and extension requests.

-- App settings (App Settings › On/Off Permission) are in studios.settings->'app'.
create or replace function app.app_setting(p_studio uuid, p_key text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(s.settings->'app'->p_key, app.default_app_settings()->p_key) from public.studios s where s.id = p_studio;
$$;

-- ---------------------------------------------------------------------------
-- The gym's notifications
-- ---------------------------------------------------------------------------
create table public.staff_alerts (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  kind text not null check (kind in ('signup', 'trial', 'callback', 'plan', 'referral', 'feedback', 'appointment', 'order', 'post', 'freeze', 'extension')),
  member_id uuid references public.members(id) on delete cascade,
  ref_id uuid,                                           -- the request it is about; handling that request closes it
  title text not null,
  body text,
  link text,
  created_at timestamptz not null default now(),
  done_at timestamptz,
  done_by uuid references public.staff(id) on delete set null
);
create index staff_alerts_studio_idx on public.staff_alerts (studio_id, created_at desc);
create index staff_alerts_open_idx on public.staff_alerts (studio_id) where done_at is null;
create index staff_alerts_ref_idx on public.staff_alerts (ref_id) where done_at is null;
alter table public.staff_alerts enable row level security;
create policy staff_alerts_read on public.staff_alerts for select to authenticated using (app.is_desk(studio_id));

create or replace function app.add_alert(p_studio uuid, p_kind text, p_member uuid, p_title text, p_body text, p_link text, p_ref uuid)
returns void language sql security definer set search_path = '' as $$
  insert into public.staff_alerts (studio_id, kind, member_id, ref_id, title, body, link)
  values (p_studio, p_kind, p_member, p_ref, left(p_title, 200), left(p_body, 1000), p_link);
$$;

-- When the request itself is handled (post decided, appointment confirmed, order confirmed, freeze decided,
-- follow-up answered) its notification closes by itself.
create or replace function app.close_alerts()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  update public.staff_alerts set done_at = now(), done_by = app.my_staff_id(studio_id) where ref_id = old.id and done_at is null;
  return null;
end $$;

-- What members start in the app reaches the gym's list.
create or replace function app.alert_follow_up()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_name text; v_kind text; v_title text;
begin
  select m.full_name into v_name from public.members m where m.id = new.member_id;
  if new.notes like 'Joined on the website%' then v_kind := 'signup'; v_title := v_name || ' signed up on the website';
  elsif new.notes like 'Asked for a free trial in the app%' then v_kind := 'trial'; v_title := v_name || ' asked for a free trial';
  elsif new.notes like 'Asked for a call back in the app%' then v_kind := 'callback'; v_title := v_name || ' asked for a call back';
  elsif new.notes like 'Wants to join%' then v_kind := 'plan'; v_title := v_name || ' wants to join';
  elsif new.notes like 'Referred by % in the app%' then v_kind := 'referral'; v_title := 'New referral: ' || v_name;
  else return null;
  end if;
  perform app.add_alert(new.studio_id, v_kind, new.member_id, v_title, new.notes, '/clients/' || new.member_id || '/follow-ups', new.id);
  return null;
end $$;
create trigger follow_ups_alert after insert on public.follow_ups for each row when (new.source = 'system') execute function app.alert_follow_up();

create or replace function app.alert_feedback()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform app.add_alert(new.studio_id, 'feedback', new.member_id,
    'Feedback from ' || (select m.full_name from public.members m where m.id = new.member_id), new.feedback, '/centers/feedback', new.id);
  return null;
end $$;
create trigger app_feedback_alert after insert on public.app_feedback for each row execute function app.alert_feedback();

create or replace function app.alert_appointment()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform app.add_alert(new.studio_id, 'appointment', new.member_id,
    (select m.full_name from public.members m where m.id = new.member_id) || ' asked for an appointment',
    coalesce(new.purpose, new.title) || ' on ' || to_char(new.appointment_date, 'DD Mon') || ' at ' || to_char(new.start_time, 'HH12:MI AM')
    || coalesce('. ' || new.comments, ''), '/appointments', new.id);
  return null;
end $$;
create trigger appointments_alert after insert on public.appointments for each row when (new.requested_by_member) execute function app.alert_appointment();

create or replace function app.alert_order()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform app.add_alert(new.studio_id, 'order', new.member_id,
    'App order ' || new.order_no || ' from ' || (select m.full_name from public.members m where m.id = new.member_id),
    'Confirm it and keep it ready at the front desk.', '/store/orders', new.id);
  return null;
end $$;
create trigger store_orders_alert after insert on public.store_orders for each row when (new.placed_by_member) execute function app.alert_order();

create or replace function app.alert_post()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform app.add_alert(new.studio_id, 'post', new.author_member_id,
    (select m.full_name from public.members m where m.id = new.author_member_id) || ' posted' || case when new.challenge_id is null then ' in the community' else ' in a challenge' end,
    left(coalesce(new.body, 'A photo'), 200), case when new.challenge_id is null then '/community' else '/challenges/' || new.challenge_id end, new.id);
  return null;
end $$;
create trigger community_posts_alert after insert on public.community_posts for each row when (new.status = 'pending') execute function app.alert_post();

create or replace function app.alert_freeze()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform app.add_alert(new.studio_id, 'freeze', new.member_id,
    (select m.full_name from public.members m where m.id = new.member_id) || ' asked to freeze',
    new.days || ' days from ' || to_char(new.start_date, 'DD Mon YYYY') || coalesce('. ' || new.note, ''), '/registers/freezes', new.id);
  return null;
end $$;
create or replace function app.alert_extension()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform app.add_alert(new.studio_id, 'extension', new.member_id,
    (select m.full_name from public.members m where m.id = new.member_id) || ': extension to approve',
    new.days || ' days' || coalesce('. ' || new.note, ''), '/registers/extensions', new.id);
  return null;
end $$;
create trigger freezes_alert after insert on public.freezes for each row when (new.status = 'requested') execute function app.alert_freeze();
create trigger extensions_alert after insert on public.extensions for each row when (new.status = 'requested') execute function app.alert_extension();

create trigger follow_ups_close_alert after update of status on public.follow_ups for each row when (old.status = 'open' and new.status <> 'open') execute function app.close_alerts();
create trigger appointments_close_alert after update of status on public.appointments for each row when (old.status = 'wait_list' and new.status <> 'wait_list') execute function app.close_alerts();
create trigger store_orders_close_alert after update of status on public.store_orders for each row when (old.status = 'pending' and new.status <> 'pending') execute function app.close_alerts();
create trigger community_posts_close_alert after update of status on public.community_posts for each row when (old.status = 'pending' and new.status <> 'pending') execute function app.close_alerts();
create trigger freezes_close_alert after update of status on public.freezes for each row when (old.status = 'requested' and new.status <> 'requested') execute function app.close_alerts();
create trigger extensions_close_alert after update of status on public.extensions for each row when (old.status = 'requested' and new.status <> 'requested') execute function app.close_alerts();

-- Mark notifications as handled (some, or all that are open).
create or replace function public.mark_alerts_done(p_studio uuid, p_ids uuid[] default null)
returns int language plpgsql security definer set search_path = '' as $$
declare v_n int;
begin
  if not app.is_desk(p_studio) then raise exception 'Only owner and front desk'; end if;
  update public.staff_alerts set done_at = now(), done_by = app.my_staff_id(p_studio)
  where studio_id = p_studio and done_at is null and (p_ids is null or id = any (p_ids));
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- ---------------------------------------------------------------------------
-- Classes in the app: the schedule with my booking and whether my membership covers each class
-- ---------------------------------------------------------------------------
create or replace function public.my_classes(p_from date, p_to date)
returns table (batch_id uuid, class_date date, title text, info text, room text, start_time time, end_time time, trainer_names text,
  service_names text, capacity int, booked int, waiting int, booking_id uuid, booking_status text, attended boolean, blocked text)
language sql stable security definer set search_path = '' as $$
  with me as (
    select m.* from public.members m where m.user_id = (select auth.uid()) and m.deleted_at is null order by m.created_at limit 1
  )
  select s.batch_id, s.class_date, s.title, s.info, s.room, s.start_time, s.end_time, s.trainer_names,
    (select string_agg(coalesce(v.custom_name, v.name), ', ' order by v.sort) from public.services v where v.id = any (s.service_ids)),
    s.capacity, s.booked, s.waiting, cb.id, cb.status, cb.attendance_id is not null,
    case
      when s.gender <> 'all' and me.gender is not null and me.gender <> s.gender then 'gender'
      when sub.id is null then 'no_membership'
      when exists (select 1 from public.freezes f where f.subscription_id = sub.id and f.status = 'approved' and s.class_date between f.start_date and f.end_date) then 'frozen'
    end
  from me
  cross join lateral public.class_schedule(me.studio_id, p_from, least(p_to, p_from + 31)) s
  left join public.class_bookings cb on cb.batch_id = s.batch_id and cb.member_id = me.id and cb.class_date = s.class_date
    and cb.cancelled_at is null and cb.deleted_at is null and cb.status <> 'rejected'
  left join lateral (
    select x.id from public.subscriptions x join public.plans pl on pl.id = x.plan_id
    where x.member_id = me.id and x.deleted_at is null and x.cancelled_at is null and x.status = 'live' and not x.mark_used
      and s.class_date between x.start_date and x.end_date and (cardinality(s.service_ids) = 0 or pl.service_ids && s.service_ids)
    order by (x.kind = 'trial'), x.end_date desc limit 1
  ) sub on true
  order by s.class_date, s.start_time, s.title;
$$;

-- ---------------------------------------------------------------------------
-- Freeze request from the app (the owner approves it in the Freeze Register)
-- ---------------------------------------------------------------------------
create or replace function public.request_freeze(p_subscription uuid, p_start date, p_days int, p_note text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare s public.subscriptions; v_plan_days int; v_max int; v_used int; v_id uuid; v_today date;
begin
  select * into s from public.subscriptions where id = p_subscription and app.is_self(member_id);
  if s.id is null then raise exception 'Membership not found'; end if;
  if not coalesce((app.app_setting(s.studio_id, 'fc_allow_freeze_memberships') #>> '{}')::boolean, true)
     or not coalesce((app.center_setting(s.studio_id, 'freeze_membership') #>> '{}')::boolean, true) then
    raise exception 'The gym takes freeze requests at the front desk';
  end if;
  v_today := app.today(s.studio_id);
  if s.deleted_at is not null or s.cancelled_at is not null or s.status <> 'live' or s.end_date < v_today then raise exception 'This membership can''t be frozen'; end if;
  if p_days is null or p_days < 1 or p_days > 90 then raise exception 'Choose between 1 and 90 days'; end if;
  if p_start is null or p_start < v_today then raise exception 'The freeze can start from today'; end if;
  if p_start > s.end_date then raise exception 'The freeze must start before the membership ends (%)', to_char(s.end_date, 'DD Mon YYYY'); end if;
  if exists (select 1 from public.freezes f where f.subscription_id = s.id and f.status = 'requested') then
    raise exception 'You already have a freeze request waiting';
  end if;
  if exists (select 1 from public.freezes f where f.subscription_id = s.id and f.status = 'approved'
             and daterange(f.start_date, f.end_date, '[]') && daterange(p_start, p_start + p_days - 1, '[]')) then
    raise exception 'Those days are already frozen';
  end if;
  select coalesce(p.freeze_days, 0) into v_plan_days from public.plans p where p.id = s.plan_id;
  select coalesce((st.settings->'freeze'->>'max_days')::int, 0) into v_max from public.studios st where st.id = s.studio_id;
  v_max := case when v_plan_days > 0 then v_plan_days else v_max end;
  select coalesce(sum(f.days), 0) into v_used from public.freezes f where f.subscription_id = s.id and f.status = 'approved';
  if v_max > 0 and v_used + p_days > v_max then
    raise exception 'Your membership allows % freeze days; % left', v_max, greatest(v_max - v_used, 0);
  end if;
  insert into public.freezes (studio_id, subscription_id, member_id, start_date, days, note, status, requested_by)
  values (s.studio_id, s.id, s.member_id, p_start, p_days, left(nullif(trim(p_note), ''), 300), 'requested', (select auth.uid()))
  returning id into v_id;
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- How busy the gym is (numbers only, never who): in now, and the usual check-ins by hour for this weekday
-- ---------------------------------------------------------------------------
create or replace function public.gym_traffic(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  with tz as (select coalesce(s.timezone, 'Asia/Kolkata') as z, app.today(s.id) as today from public.studios s where s.id = p_studio and app.in_studio(p_studio))
  select jsonb_build_object(
    'now', (select count(distinct a.member_id) from public.attendance a, tz
            where a.studio_id = p_studio and a.date = tz.today and a.status = 'present' and a.check_out is null and a.check_in > now() - interval '2 hours'),
    'today', (select count(distinct a.member_id) from public.attendance a, tz where a.studio_id = p_studio and a.date = tz.today and a.status = 'present'),
    'hours', (select coalesce(jsonb_agg(jsonb_build_object('h', h, 'avg', round(n / 4.0, 1)) order by h), '[]'::jsonb) from (
      select extract(hour from a.check_in at time zone tz.z)::int as h, count(*) as n
      from public.attendance a, tz
      where a.studio_id = p_studio and a.status = 'present' and a.date >= tz.today - 28 and a.date < tz.today
        and extract(isodow from a.date) = extract(isodow from tz.today)
      group by 1) x)
  ) from tz;
$$;

-- ---------------------------------------------------------------------------
-- Refer a friend (App Settings › Show Refer Friends Card)
-- ---------------------------------------------------------------------------
create table public.referrals (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  referrer_id uuid not null references public.members(id) on delete cascade,
  member_id uuid references public.members(id) on delete set null,      -- the friend's record (new enquiry or existing)
  name text not null,
  phone text not null,
  note text,
  created_at timestamptz not null default now()
);
create index referrals_referrer_idx on public.referrals (referrer_id, created_at desc);
alter table public.referrals enable row level security;
create policy referrals_read on public.referrals for select to authenticated using (app.is_desk(studio_id));

create or replace function public.refer_friend(p_name text, p_phone text, p_note text default null)
returns text language plpgsql security definer set search_path = '' as $$
declare me public.members; v_phone text = right(app.digits(p_phone), 10); v_name text = left(trim(coalesce(p_name, '')), 80);
        v_friend uuid; v_first text; v_last text;
begin
  select * into me from public.members where user_id = (select auth.uid()) and deleted_at is null order by created_at limit 1;
  if me.id is null then raise exception 'Sign in as a member to refer a friend'; end if;
  if not coalesce((app.app_setting(me.studio_id, 'can_refer_friend') #>> '{}')::boolean, true) then raise exception 'Referrals are not open right now'; end if;
  if v_name = '' then raise exception 'Enter your friend''s name'; end if;
  if v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number'; end if;
  if app.same_phone(me.phone, v_phone) then raise exception 'That''s your own number'; end if;
  if (select count(*) from public.referrals r where r.referrer_id = me.id and r.created_at > now() - interval '1 day') >= 10 then
    raise exception 'You''ve referred 10 friends today. Thank you! Please add more tomorrow.';
  end if;
  if exists (select 1 from public.referrals r where r.referrer_id = me.id and right(app.digits(r.phone), 10) = v_phone) then
    raise exception 'You have already referred this number';
  end if;
  select m.id into v_friend from public.members m where m.studio_id = me.studio_id and m.deleted_at is null and app.same_phone(m.phone, v_phone)
  order by (m.kind = 'member') desc, m.created_at limit 1;
  if v_friend is null then
    v_first := split_part(v_name, ' ', 1);
    v_last := nullif(trim(substr(v_name, length(v_first) + 1)), '');
    insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date, referred_by_member_id, added_by)
    values (me.studio_id, 'enquiry', v_first, v_last, v_phone, 'Member Referral', app.today(me.studio_id), me.id, me.added_by)
    returning id into v_friend;
  end if;
  insert into public.referrals (studio_id, referrer_id, member_id, name, phone, note) values (me.studio_id, me.id, v_friend, v_name, v_phone, left(nullif(trim(p_note), ''), 300));
  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, source)
  values (me.studio_id, v_friend, 'Referral', now(), 'open', 'Phone',
          'Referred by ' || me.full_name || ' in the app' || coalesce('. ' || left(nullif(trim(p_note), ''), 300), '') || '. Call to invite them for a trial.', 'system');
  return 'sent';
end $$;

-- The friends I referred and whether they joined (names as I typed them).
create or replace function public.my_referrals()
returns table (id uuid, name text, created_at timestamptz, joined boolean)
language sql stable security definer set search_path = '' as $$
  select r.id, r.name, r.created_at,
    exists (select 1 from public.subscriptions s where s.member_id = r.member_id and s.created_at >= r.created_at and s.deleted_at is null and s.kind <> 'trial')
  from public.referrals r
  where r.referrer_id = (select m.id from public.members m where m.user_id = (select auth.uid()) and m.deleted_at is null order by m.created_at limit 1)
  order by r.created_at desc;
$$;

-- ---------------------------------------------------------------------------
-- The coaches in the app, with the buttons the gym allows (App Settings: call, WhatsApp, book an appointment)
-- ---------------------------------------------------------------------------
create or replace function public.my_coaches()
returns table (id uuid, name text, designation text, photo_url text, services text, years_experience int, phone text, can_call boolean, can_whatsapp boolean, can_book boolean)
language sql stable security definer set search_path = '' as $$
  with me as (select m.studio_id from public.members m where m.user_id = (select auth.uid()) and m.deleted_at is null order by m.created_at limit 1),
  st as (select me.studio_id,
           coalesce((app.app_setting(me.studio_id, 'can_trainer_call') #>> '{}')::boolean, false) as c,
           coalesce((app.app_setting(me.studio_id, 'can_whatsapp_trainer') #>> '{}')::boolean, false) as w,
           coalesce((app.app_setting(me.studio_id, 'can_book_appointment') #>> '{}')::boolean, true) as b
         from me)
  select t.id, t.full_name, coalesce(nullif(t.employee_type, ''), 'Trainer'), case when t.photo_url ~ '^https?://' then t.photo_url end,
    (select string_agg(coalesce(v.custom_name, v.name), ', ' order by v.sort) from public.services v where v.id = any (t.service_ids)),
    t.years_experience,
    case when st.c or st.w then nullif(t.country_code || app.digits(t.phone), '') end, st.c and t.phone is not null, st.w and t.phone is not null, st.b
  from st join public.staff t on t.studio_id = st.studio_id and t.active and t.role = 'coach'
  order by t.star_trainer desc, t.years_experience desc nulls last, t.full_name;
$$;

-- Appointment requests follow the App Settings switch, and may name the coach (the desk still confirms).
create or replace function public.request_appointment(p jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare m public.members; v_id uuid; v_date date = nullif(p->>'appointment_date', '')::date; v_start time = nullif(p->>'start_time', '')::time;
        v_purpose text = nullif(trim(p->>'purpose'), ''); v_coach uuid = nullif(p->>'trainer_id', '')::uuid;
begin
  select * into m from public.members where user_id = (select auth.uid()) and deleted_at is null order by created_at limit 1;
  if m.id is null then raise exception 'Sign in as a member to ask for an appointment'; end if;
  if not coalesce((app.app_setting(m.studio_id, 'can_book_appointment') #>> '{}')::boolean, true) then
    raise exception 'The gym takes appointments at the front desk';
  end if;
  if v_purpose is null then raise exception 'Choose what the appointment is for'; end if;
  if v_date is null or v_start is null then raise exception 'Choose the day and time'; end if;
  if v_start < time '05:00' or v_start > time '22:00' then raise exception 'Choose a time between 5 AM and 10 PM'; end if;
  if v_date < app.today(m.studio_id) then raise exception 'Choose a day from today on'; end if;
  if v_date > app.today(m.studio_id) + 60 then raise exception 'Choose a day in the next two months'; end if;
  if v_coach is not null and not exists (select 1 from public.staff s where s.id = v_coach and s.studio_id = m.studio_id and s.active and s.role = 'coach') then
    raise exception 'Coach not found';
  end if;
  if (select count(*) from public.appointments a where a.member_id = m.id and a.requested_by_member and a.status = 'wait_list') >= 3 then
    raise exception 'You already have 3 requests waiting; the gym will get back to you';
  end if;
  insert into public.appointments (studio_id, title, purpose, comments, appointment_date, start_time, end_time, member_id, handled_by, status, notify_client, requested_by_member)
  values (m.studio_id, v_purpose, v_purpose, left(nullif(trim(p->>'comments'), ''), 500), v_date, v_start, v_start + interval '30 minutes', m.id, v_coach, 'wait_list', true, true)
  returning id into v_id;
  return v_id;
end $$;

revoke all on function public.mark_alerts_done(uuid, uuid[]), public.my_classes(date, date), public.request_freeze(uuid, date, int, text),
  public.gym_traffic(uuid), public.refer_friend(text, text, text), public.my_referrals(), public.my_coaches() from public, anon;
call app.apply_grants();

-- ===== 20261016000019_health.sql =====
-- Shaan Fitness app · 19. Health tracking in the member app (YDL customer app: Track Your Diet, Diet Analysis,
-- Workout Analysis, Hydration, Sleep and Steps trackers, Diary, PAR-Q form, Free Workout and Diet Plans).
-- Everything here is the member's own record. Their coach and the front desk can read it to guide them;
-- other members never see it.

-- An App Settings › On/Off Permission switch (the gym's choice, else the default, else p_default).
create or replace function app.app_flag(p_studio uuid, p_key text, p_default boolean)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((app.app_setting(p_studio, p_key) #>> '{}')::boolean, p_default);
$$;

-- ---------------------------------------------------------------------------
-- What I ate (Track Your Diet)
-- ---------------------------------------------------------------------------
create table public.food_logs (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  date date not null,
  meal text not null check (length(trim(meal)) > 0),
  plan_item_id uuid references public.diet_plan_items(id) on delete set null,   -- ticked from my diet plan
  food_id uuid references public.foods(id) on delete set null,
  recipe_id uuid references public.recipes(id) on delete set null,
  name text not null check (length(trim(name)) > 0),
  quantity numeric(8,2) check (quantity is null or quantity > 0),
  unit text,
  calories numeric(8,2) not null default 0 check (calories >= 0),
  protein numeric(8,2) not null default 0 check (protein >= 0),
  carbs numeric(8,2) not null default 0 check (carbs >= 0),
  fats numeric(8,2) not null default 0 check (fats >= 0),
  fibre numeric(8,2) not null default 0 check (fibre >= 0),
  created_at timestamptz not null default now()
);
create index food_logs_member_idx on public.food_logs (member_id, date desc);
create unique index food_logs_plan_item_once on public.food_logs (member_id, date, plan_item_id) where plan_item_id is not null;

-- A logged food takes the member's gym; its numbers come from the plan item, food or recipe (scaled by quantity)
-- unless typed in; no future days. Food outside the plan only when the gym allows it
-- (App Settings › "Allow clients to add their food in diet plan?").
create or replace function app.check_food_log()
returns trigger language plpgsql security definer set search_path = '' as $$
declare f public.foods; r public.recipes; pi public.diet_plan_items; v_scale numeric;
begin
  select m.studio_id into new.studio_id from public.members m where m.id = new.member_id;
  if new.studio_id is null then raise exception 'Client not found'; end if;
  if new.date > app.today(new.studio_id) then raise exception 'You can''t log a future day'; end if;
  if new.date < app.today(new.studio_id) - 60 then raise exception 'You can log up to 60 days back'; end if;
  if new.plan_item_id is null and tg_op = 'INSERT' and not app.app_flag(new.studio_id, 'can_add_food', true) then
    raise exception 'Your gym has turned off adding your own food; tick the items in your diet plan';
  end if;
  if new.plan_item_id is not null then
    select i.* into pi from public.diet_plan_items i join public.diet_plans p on p.id = i.plan_id
    where i.id = new.plan_item_id and p.studio_id = new.studio_id;
    if pi.id is null then raise exception 'Diet plan item not found'; end if;
    new.name := pi.item_name; new.meal := pi.meal; new.quantity := pi.quantity; new.unit := pi.unit;
    new.calories := pi.calories; new.protein := pi.protein; new.carbs := pi.carbs; new.fats := pi.fats; new.fibre := pi.fibre;
    new.food_id := pi.food_id; new.recipe_id := pi.recipe_id;
  elsif new.food_id is not null then
    select * into f from public.foods where id = new.food_id and (studio_id is null or studio_id = new.studio_id);
    if f.id is null then raise exception 'Food not found'; end if;
    v_scale := coalesce(new.quantity, f.quantity) / f.quantity;
    new.name := f.name; new.unit := coalesce(new.unit, f.unit); new.quantity := coalesce(new.quantity, f.quantity);
    new.calories := round(f.calories * v_scale, 1); new.protein := round(f.protein * v_scale, 1); new.carbs := round(f.carbs * v_scale, 1);
    new.fats := round(f.fats * v_scale, 1); new.fibre := round(f.fibre * v_scale, 1);
  elsif new.recipe_id is not null then
    select * into r from public.recipes where id = new.recipe_id and studio_id = new.studio_id and (is_verified or member_id = new.member_id);
    if r.id is null then raise exception 'Recipe not found'; end if;
    v_scale := coalesce(new.quantity, r.quantity) / r.quantity;
    new.name := r.name; new.unit := coalesce(new.unit, r.unit); new.quantity := coalesce(new.quantity, r.quantity);
    new.calories := round(r.calories * v_scale, 1); new.protein := round(r.protein * v_scale, 1); new.carbs := round(r.carbs * v_scale, 1);
    new.fats := round(r.fats * v_scale, 1); new.fibre := round(r.fibre * v_scale, 1);
  end if;
  return new;
end $$;
create trigger food_logs_check before insert or update on public.food_logs for each row execute function app.check_food_log();

-- ---------------------------------------------------------------------------
-- Daily trackers (water, steps, sleep, mood) with my goals, and my diary
-- ---------------------------------------------------------------------------
create table public.daily_logs (
  member_id uuid not null references public.members(id) on delete cascade,
  date date not null,
  studio_id uuid not null references public.studios(id) on delete cascade,
  water_ml int check (water_ml is null or water_ml between 0 and 10000),
  steps int check (steps is null or steps between 0 and 100000),
  sleep_hours numeric(4,2) check (sleep_hours is null or sleep_hours between 0 and 24),
  mood smallint check (mood is null or mood between 1 and 5),
  updated_at timestamptz not null default now(),
  primary key (member_id, date)
);

create table public.member_goals (
  member_id uuid primary key references public.members(id) on delete cascade,
  studio_id uuid not null references public.studios(id) on delete cascade,
  water_ml int not null default 3000 check (water_ml between 500 and 10000),
  steps int not null default 8000 check (steps between 500 and 50000),
  sleep_hours numeric(4,2) not null default 7.5 check (sleep_hours between 3 and 12),
  calories int check (calories is null or calories between 800 and 6000),
  updated_at timestamptz not null default now()
);

create table public.diary_entries (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  date date not null,
  body text not null check (length(trim(body)) between 1 and 4000),
  video_url text check (video_url is null or video_url ~* '^https://'),
  created_at timestamptz not null default now()
);
create index diary_entries_member_idx on public.diary_entries (member_id, date desc, created_at desc);

-- Rows take the member's gym; no future days; App Settings decide whether members set goals ("Can Set Goal?")
-- and keep a diary ("Show Diary", "Show Diary Video").
create or replace function app.member_row()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  select m.studio_id into new.studio_id from public.members m where m.id = new.member_id and m.deleted_at is null;
  if new.studio_id is null then raise exception 'Client not found'; end if;
  if tg_table_name in ('daily_logs', 'diary_entries') then
    if new.date > app.today(new.studio_id) then raise exception 'You can''t log a future day'; end if;
  end if;
  if tg_table_name = 'member_goals' and not app.app_flag(new.studio_id, 'can_set_goal', true) then
    raise exception 'Your gym sets your goals';
  end if;
  if tg_table_name = 'diary_entries' then
    if not app.app_flag(new.studio_id, 'show_diary', true) then raise exception 'The diary is turned off'; end if;
    if new.video_url is not null and not app.app_flag(new.studio_id, 'show_diary_video', true) then raise exception 'Videos in the diary are turned off'; end if;
  end if;
  if tg_table_name in ('daily_logs', 'member_goals') then new.updated_at := now(); end if;
  return new;
end $$;
create trigger daily_logs_row before insert or update on public.daily_logs for each row execute function app.member_row();
create trigger member_goals_row before insert or update on public.member_goals for each row execute function app.member_row();
create trigger diary_entries_row before insert or update on public.diary_entries for each row execute function app.member_row();

-- A member's own recipe belongs to their gym, and only when the gym has recipes on (App Settings › Enable Recipe).
create or replace function app.check_member_recipe()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.member_id is null then return new; end if;
  select m.studio_id into new.studio_id from public.members m where m.id = new.member_id and m.deleted_at is null;
  if new.studio_id is null then raise exception 'Client not found'; end if;
  if tg_op = 'INSERT' and not app.is_staff(new.studio_id) and not app.app_flag(new.studio_id, 'allow_recipes', true) then
    raise exception 'Recipes are turned off';
  end if;
  return new;
end $$;
create trigger recipes_member before insert or update on public.recipes for each row execute function app.check_member_recipe();

-- ---------------------------------------------------------------------------
-- PAR-Q from the app (App Settings › Enable PAR-Q Form): the member answers for themself
-- ---------------------------------------------------------------------------
alter table public.member_medical add column filled_by_member_at timestamptz;

create or replace function public.save_my_medical(p_answers jsonb, p_note text)
returns void language plpgsql security definer set search_path = '' as $$
declare m public.members; v_keys text[] = array['heart_problem', 'diabetes', 'chest_pain_while_exercise', 'feel_faint', 'back_pain_or_joints_pain',
  'asthma', 'medication', 'any_surgery', 'any_reason_to_modify_exercise', 'pregnant', 'allergies', 'medical_problem'];
  v_clean jsonb = '{}'::jsonb; k text;
begin
  select * into m from public.members where user_id = (select auth.uid()) and deleted_at is null order by created_at limit 1;
  if m.id is null then raise exception 'Sign in as a member to fill the form'; end if;
  if not coalesce((app.app_setting(m.studio_id, 'can_view_parq_form') #>> '{}')::boolean, true) then raise exception 'The gym fills this form with you at the front desk'; end if;
  if jsonb_typeof(p_answers) is distinct from 'object' then raise exception 'Answer the questions'; end if;
  foreach k in array v_keys loop
    if jsonb_typeof(p_answers->k) = 'boolean' then v_clean := v_clean || jsonb_build_object(k, p_answers->k); end if;
  end loop;
  insert into public.member_medical (member_id, studio_id, answers, note, updated_at, filled_by_member_at)
  values (m.id, m.studio_id, v_clean, left(nullif(trim(p_note), ''), 1000), now(), now())
  on conflict (member_id) do update set answers = excluded.answers, note = excluded.note, updated_at = now(), updated_by = null, filled_by_member_at = now();
end $$;

-- ---------------------------------------------------------------------------
-- Free plans (YDL Free Workout Plans List / Free Diet Plans List): a member starts a public plan for themself,
-- unless their coach has given them one. Switching from one free plan to another needs App Settings
-- › "Can Change Workout Plan?" / "Can Change Diet Plan?".
-- ---------------------------------------------------------------------------
create or replace function public.start_free_plan(p_kind text, p_plan uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare m public.members; v_id uuid; v_n smallint; v_current record;
begin
  select * into m from public.members where user_id = (select auth.uid()) and deleted_at is null order by created_at limit 1;
  if m.id is null then raise exception 'Sign in as a member to start a plan'; end if;
  if p_kind = 'workout' then
    if not app.app_flag(m.studio_id, 'is_woplan_allowed', true) then raise exception 'Workout plans are turned off in the app'; end if;
    select p.days_per_week into v_n from public.workout_plans p where p.id = p_plan and p.studio_id = m.studio_id and p.is_public and p.active;
    if not found then raise exception 'Plan not found'; end if;
    select * into v_current from public.member_workouts w where w.member_id = m.id and w.active;
    if v_current.id is not null and v_current.assigned_by is not null then raise exception 'Your coach has given you a workout plan; ask them to change it'; end if;
    if v_current.id is not null and not app.app_flag(m.studio_id, 'can_change_workout_plan', false) then
      raise exception 'You already follow a workout plan; ask the gym to change it';
    end if;
    update public.member_workouts set active = false, end_date = app.today(m.studio_id) where member_id = m.id and active;
    insert into public.member_workouts (studio_id, member_id, plan_id, weekdays, start_date, assigned_by)
    values (m.studio_id, m.id, p_plan,
            -- training days spread over the week: 3 → Mon, Wed, Fri; 4 → Mon, Tue, Thu, Fri …
            (case v_n when 1 then '{1}' when 2 then '{1,4}' when 3 then '{1,3,5}' when 4 then '{1,2,4,5}' when 5 then '{1,2,3,4,5}'
                      when 6 then '{1,2,3,4,5,6}' else '{1,2,3,4,5,6,7}' end)::smallint[], app.today(m.studio_id), null)
    returning id into v_id;
  elsif p_kind = 'diet' then
    if not app.app_flag(m.studio_id, 'is_Diet_PlanAllowed', true) then raise exception 'Diet plans are turned off in the app'; end if;
    perform 1 from public.diet_plans p where p.id = p_plan and p.studio_id = m.studio_id and p.is_public and p.active;
    if not found then raise exception 'Plan not found'; end if;
    select * into v_current from public.member_diets d where d.member_id = m.id and d.active;
    if v_current.id is not null and v_current.assigned_by is not null then raise exception 'Your coach has given you a diet plan; ask them to change it'; end if;
    if v_current.id is not null and not app.app_flag(m.studio_id, 'can_change_diet_plan', false) then
      raise exception 'You already follow a diet plan; ask the gym to change it';
    end if;
    update public.member_diets set active = false, end_date = app.today(m.studio_id) where member_id = m.id and active;
    insert into public.member_diets (studio_id, member_id, plan_id, start_date, assigned_by) values (m.studio_id, m.id, p_plan, app.today(m.studio_id), null)
    returning id into v_id;
  else
    raise exception 'Choose a workout or diet plan';
  end if;
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Workout Analysis / Exercise Analysis (volume): week by week, for me, or for a client a staff member looks after
-- ---------------------------------------------------------------------------
create or replace function public.workout_analysis(p_member uuid default null, p_weeks int default 8)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_member uuid; v_studio uuid; v_today date; v_from date;
begin
  if p_member is null then
    select m.id, m.studio_id into v_member, v_studio from public.members m where m.user_id = (select auth.uid()) and m.deleted_at is null order by m.created_at limit 1;
  elsif app.is_self(p_member) or app.sees_member(p_member) then
    select m.id, m.studio_id into v_member, v_studio from public.members m where m.id = p_member;
  end if;
  if v_member is null then raise exception 'Client not found'; end if;
  v_today := app.today(v_studio);
  v_from := date_trunc('week', v_today)::date - 7 * (least(greatest(coalesce(p_weeks, 8), 1), 26) - 1);
  return jsonb_build_object(
    'from', v_from, 'to', v_today,
    'weeks', (
      select coalesce(jsonb_agg(jsonb_build_object('week', w.wk, 'days', coalesce(s.days, 0), 'exercises', coalesce(s.n, 0), 'volume', coalesce(s.vol, 0)) order by w.wk), '[]'::jsonb)
      from (select g::date as wk from generate_series(v_from, v_today, interval '7 days') g) w
      left join (
        select date_trunc('week', l.date)::date as wk, count(distinct l.date)::int as days, count(*)::int as n,
               round(sum(coalesce(l.sets_done, i.sets, 1) * coalesce(l.reps_done, i.reps, 0) * coalesce(l.weight_kg, i.weight_kg, 0)), 1) as vol
        from public.workout_logs l left join public.workout_plan_items i on i.id = l.item_id
        where l.member_id = v_member and l.date between v_from and v_today group by 1
      ) s on s.wk = w.wk),
    'parts', (
      select coalesce(jsonb_agg(jsonb_build_object('part', p.part, 'n', p.n) order by p.n desc, p.part), '[]'::jsonb)
      from (
        select coalesce(nullif(trim(i.body_part), ''), nullif(trim(e.body_part), ''), 'Other') as part, count(*)::int as n
        from public.workout_logs l
        left join public.workout_plan_items i on i.id = l.item_id
        left join public.exercises e on e.id = i.exercise_id
        where l.member_id = v_member and l.date between v_from and v_today group by 1
      ) p));
end $$;

-- ---------------------------------------------------------------------------
-- Access rules: the member writes their own; staff who look after them can read
-- ---------------------------------------------------------------------------
alter table public.food_logs enable row level security;
alter table public.daily_logs enable row level security;
alter table public.member_goals enable row level security;
alter table public.diary_entries enable row level security;

create policy food_logs_read on public.food_logs for select to authenticated using (app.is_self(member_id) or app.sees_member(member_id));
create policy food_logs_own on public.food_logs for all to authenticated using (app.is_self(member_id)) with check (app.is_self(member_id));
create policy daily_logs_read on public.daily_logs for select to authenticated using (app.is_self(member_id) or app.sees_member(member_id));
create policy daily_logs_own on public.daily_logs for all to authenticated using (app.is_self(member_id)) with check (app.is_self(member_id));
create policy member_goals_read on public.member_goals for select to authenticated using (app.is_self(member_id) or app.sees_member(member_id));
create policy member_goals_own on public.member_goals for all to authenticated using (app.is_self(member_id)) with check (app.is_self(member_id));
create policy diary_entries_read on public.diary_entries for select to authenticated using (app.is_self(member_id) or app.in_care_team(member_id));
create policy diary_entries_own on public.diary_entries for all to authenticated using (app.is_self(member_id)) with check (app.is_self(member_id));

revoke all on function public.save_my_medical(jsonb, text), public.start_free_plan(text, uuid), public.workout_analysis(uuid, int) from public, anon;
revoke all on function app.app_flag(uuid, text, boolean) from public, anon;
grant execute on function app.app_flag(uuid, text, boolean) to authenticated, service_role;
call app.apply_grants();

-- ===== 20261016000020_coach_app.sql =====
-- Shaan Fitness app · 20. The coach app (YDL trainer app): the coach's day in one call (own check-in, today's
-- classes, PT clients, appointments, leave), a class roster to mark attendance from the phone, and substitute
-- coaches (a class's trainer changed for one day) marking that class too.

-- A coach of the class on that day: the batch's coaches, or the coach put on that one day's class.
create or replace function app.coaches_class(p_batch uuid, p_date date)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.coaches_batch(p_batch) or exists (
    select 1 from public.class_sessions cs
    where cs.batch_id = p_batch and cs.class_date = p_date and cs.trainer_ids && array(select app.my_staff_ids())
  );
$$;

-- Check clients in to a class (YDL "Mark Customer Attendance" › Check In), now also by the day's substitute coach.
create or replace function public.class_check_in(p_batch uuid, p_date date, p_member_ids uuid[])
returns int language plpgsql security definer set search_path = '' as $$
declare b public.batches; v_member uuid; v_att uuid; v_n int = 0; v_when timestamptz; v_start time; v_trainers uuid[];
begin
  select * into b from public.batches where id = p_batch;
  if b.id is null then raise exception 'Class not found'; end if;
  if not (app.is_desk(b.studio_id) or app.coaches_class(b.id, p_date)) then raise exception 'Only staff can mark attendance'; end if;
  if p_date > app.today(b.studio_id) then raise exception 'Attendance can''t be marked for a future class'; end if;
  select coalesce(cs.start_time, b.start_time), coalesce(cs.trainer_ids, b.trainer_ids) into v_start, v_trainers
  from (select 1) x left join public.class_sessions cs on cs.batch_id = b.id and cs.class_date = p_date;
  v_when = case when p_date = app.today(b.studio_id) then now() else (p_date + v_start) at time zone 'Asia/Kolkata' end;
  foreach v_member in array p_member_ids loop
    if not exists (select 1 from public.members m where m.id = v_member and m.studio_id = b.studio_id and m.deleted_at is null) then
      raise exception 'Client not found';
    end if;
    select a.id into v_att from public.attendance a where a.member_id = v_member and a.date = p_date and a.batch_id = b.id;
    if v_att is null then
      insert into public.attendance (studio_id, member_id, batch_id, date, check_in, source, status, trainer_id, marked_by)
      values (b.studio_id, v_member, b.id, p_date, v_when, 'class', 'present', v_trainers[1], app.my_staff_id(b.studio_id))
      returning id into v_att;
      v_n = v_n + 1;
    end if;
    update public.class_bookings set attendance_id = v_att
    where batch_id = b.id and member_id = v_member and class_date = p_date and cancelled_at is null and deleted_at is null and status = 'booked';
  end loop;
  return v_n;
end $$;

-- Who is expected in a class on a day: the batch's fixed members and the clients who booked it, with who is in.
create or replace function public.coach_roster(p_batch uuid, p_date date)
returns table (member_id uuid, name text, code text, booked boolean, in_batch boolean, present boolean, check_in timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare b public.batches;
begin
  select * into b from public.batches where id = p_batch;
  if b.id is null or not (app.is_desk(b.studio_id) or app.coaches_class(b.id, p_date)) then raise exception 'Class not found'; end if;
  return query
  with e as (
    select bm.member_id, false as booked, true as in_batch from public.batch_members bm where bm.batch_id = b.id
    union all
    select cb.member_id, true, false from public.class_bookings cb
    where cb.batch_id = b.id and cb.class_date = p_date and cb.cancelled_at is null and cb.deleted_at is null and cb.status = 'booked'
  ), g as (select e.member_id, bool_or(e.booked) as booked, bool_or(e.in_batch) as in_batch from e group by e.member_id)
  select m.id, m.full_name, coalesce(m.member_code, m.enquiry_code), g.booked, g.in_batch, a.id is not null, a.check_in
  from g join public.members m on m.id = g.member_id and m.deleted_at is null
  left join lateral (
    select at.id, at.check_in from public.attendance at
    where at.member_id = m.id and at.batch_id = b.id and at.date = p_date and at.status = 'present' order by at.check_in limit 1
  ) a on true
  order by m.full_name;
end $$;

-- The coach's day (YDL trainer app home).
create or replace function public.coach_day(p_date date default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.staff; v_date date; v_dow int;
begin
  select * into s from public.staff st where st.user_id = (select auth.uid()) and st.role = 'coach' and st.active order by st.created_at limit 1;
  if s.id is null then raise exception 'Sign in as a coach'; end if;
  v_date := coalesce(p_date, app.today(s.studio_id));
  v_dow := extract(isodow from v_date)::int;
  return jsonb_build_object(
    'date', v_date,
    'staff', jsonb_build_object('id', s.id, 'name', s.full_name),
    'shift', (select jsonb_build_object('check_in', a.check_in, 'check_out', a.check_out) from public.staff_attendance a
              where a.staff_id = s.id and a.date = v_date order by a.check_in desc limit 1),
    'classes', (
      select coalesce(jsonb_agg(x.j order by x.st, x.nm), '[]'::jsonb) from (
        select coalesce(cs.start_time, b.start_time) as st, coalesce(cs.title, b.name) as nm,
          jsonb_build_object('id', b.id, 'name', coalesce(cs.title, b.name), 'start_time', coalesce(cs.start_time, b.start_time),
            'end_time', coalesce(cs.end_time, b.end_time), 'capacity', b.capacity,
            'expected', (select count(*) from (
                select bm.member_id from public.batch_members bm join public.members m on m.id = bm.member_id and m.deleted_at is null where bm.batch_id = b.id
                union
                select cb.member_id from public.class_bookings cb
                where cb.batch_id = b.id and cb.class_date = v_date and cb.cancelled_at is null and cb.deleted_at is null and cb.status = 'booked') e),
            'present', (select count(distinct at.member_id) from public.attendance at where at.batch_id = b.id and at.date = v_date and at.status = 'present')) as j
        from public.batches b
        left join public.class_sessions cs on cs.batch_id = b.id and cs.class_date = v_date
        where b.studio_id = s.studio_id and b.active and v_dow = any (b.days) and s.id = any (coalesce(cs.trainer_ids, b.trainer_ids))
      ) x),
    'pt', (
      select coalesce(jsonb_agg(jsonb_build_object('subscription_id', sub.id, 'member_id', m.id, 'name', m.full_name, 'plan_name', p.name,
          'sessions_total', sub.sessions_total, 'sessions_used', sub.sessions_used, 'end_date', sub.end_date,
          'done_today', exists (select 1 from public.attendance at where at.subscription_id = sub.id and at.date = v_date and at.source = 'pt' and at.status <> 'absent'),
          'last_session', (select max(at.date) from public.attendance at where at.subscription_id = sub.id and at.source = 'pt'))
        order by m.full_name), '[]'::jsonb)
      from public.subscriptions sub
      join public.members m on m.id = sub.member_id and m.deleted_at is null
      join public.plans p on p.id = sub.plan_id
      where sub.studio_id = s.studio_id and sub.kind = 'pt' and sub.status = 'live' and sub.deleted_at is null and sub.cancelled_at is null
        and v_date between sub.start_date and sub.end_date and (sub.trainer_id = s.id or s.id = any (sub.second_trainer_ids))
        and app.subscription_state(sub) = 'active'),
    'appointments', (
      select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'title', a.title, 'start_time', a.start_time, 'end_time', a.end_time,
          'status', a.status, 'member_id', a.member_id, 'member_name', m.full_name, 'room_no', a.room_no) order by a.start_time), '[]'::jsonb)
      from public.appointments a left join public.members m on m.id = a.member_id
      where a.handled_by = s.id and a.appointment_date = v_date and a.status <> 'cancelled'),
    'leave', (
      select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'start_date', l.start_date, 'end_date', l.end_date, 'mode', l.mode, 'days', l.days,
          'status', l.status, 'reason', l.reason) order by l.start_date), '[]'::jsonb)
      from public.leave_requests l where l.staff_id = s.id and not l.cancelled and l.end_date >= v_date));
end $$;

revoke all on function public.coach_roster(uuid, date), public.coach_day(date) from public, anon;
revoke all on function app.coaches_class(uuid, date) from public, anon;
grant execute on function app.coaches_class(uuid, date) to authenticated, service_role;
call app.apply_grants();

-- ===== 20261016000021_ydl_import.sql =====
-- Shaan Fitness app · 21. Moving the data from YDL (owner only): members and enquiries, subscriptions with their
-- invoice numbers, receipts, open follow-ups, freezes, extensions, PT sessions used and past check-ins.
-- The page reads YDL's own CSV exports and sends rows here in a plain shape (see app.import_* below).
-- While importing nothing is sent to members (WhatsApp, SMS, email, app) and no staff notifications are raised;
-- YDL's numbers, dates and amounts are kept as they are, and our numbering carries on after YDL's.

-- PT sessions already used in YDL, counted on top of the sessions recorded here.
alter table public.subscriptions add column if not exists sessions_carried int not null default 0 check (sessions_carried >= 0);

create or replace function app.importing()
returns boolean language sql stable set search_path = '' as $$
  select coalesce(current_setting('app.importing', true), '') = 'on';
$$;

-- Nothing goes out to members while importing.
create or replace function app.queue_message(m public.members, p_channel text, p_source text, p_body text,
  p_subject text default null, p_dedupe text default null, p_campaign uuid default null, p_template text default null, p_by uuid default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_to text := app.member_address(m, p_channel); v_id uuid;
begin
  if app.importing() then return null; end if;
  if v_to is null or nullif(trim(p_body), '') is null then return null; end if;
  insert into public.messages (studio_id, channel, member_id, to_name, to_address, subject, body, source, campaign_id, template_id, dedupe_key, created_by)
  values (m.studio_id, p_channel, m.id, m.full_name, v_to, p_subject, p_body, p_source, p_campaign, p_template, p_dedupe, p_by)
  on conflict (studio_id, channel, dedupe_key) where dedupe_key is not null do nothing
  returning id into v_id;
  return v_id;
end $$;

-- No staff notifications for imported history.
create or replace function app.add_alert(p_studio uuid, p_kind text, p_member uuid, p_title text, p_body text, p_link text, p_ref uuid)
returns void language sql security definer set search_path = '' as $$
  insert into public.staff_alerts (studio_id, kind, member_id, ref_id, title, body, link)
  select p_studio, p_kind, p_member, p_ref, left(p_title, 200), left(p_body, 1000), p_link
  where not app.importing();
$$;

-- Sessions used = sessions recorded here + sessions carried over from YDL.
create or replace function app.recount_sessions()
returns trigger language plpgsql security definer set search_path = '' as $$
declare ids uuid[];
begin
  ids = array_remove(array[
    case when tg_op in ('INSERT', 'UPDATE') then new.subscription_id end,
    case when tg_op in ('UPDATE', 'DELETE') then old.subscription_id end
  ], null);
  update public.subscriptions s set sessions_used = s.sessions_carried + (
    select count(*) from public.attendance a where a.subscription_id = s.id and a.status in ('present', 'late_cancel')
  ) where s.id = any (ids);
  return null;
end $$;

-- Past check-ins brought over from YDL don't count against a plan's sessions (YDL's count comes over as sessions_carried).
create or replace function app.attendance_link_subscription()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_tz text; v_local time;
begin
  if app.importing() then
    if new.marked_by is null then new.marked_by = app.my_staff_id(new.studio_id); end if;
    return new;
  end if;
  if new.subscription_id is null then
    select s.id into new.subscription_id from public.subscriptions s
    where s.member_id = new.member_id and new.date between s.start_date and s.end_date
      and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
    order by (s.kind = 'trial'), s.start_date desc
    limit 1;
  end if;
  if new.marked_by is null then new.marked_by = app.my_staff_id(new.studio_id); end if;
  if tg_op = 'INSERT' and new.batch_id is null and new.source in ('manual', 'biometric', 'qr', 'app', 'live') then
    select s.timezone into v_tz from public.studios s where s.id = new.studio_id;
    v_local = (new.check_in at time zone coalesce(v_tz, 'Asia/Kolkata'))::time;
    select b.id into new.batch_id
    from public.batch_members bm join public.batches b on b.id = bm.batch_id
    where bm.member_id = new.member_id and b.active
      and extract(isodow from new.date)::smallint = any (b.days)
      and (b.start_date is null or b.start_date <= new.date) and (b.end_date is null or b.end_date >= new.date)
      and v_local >= b.start_time - interval '30 minutes' and v_local <= b.end_time
      and not exists (select 1 from public.attendance a where a.member_id = new.member_id and a.date = new.date and a.batch_id = b.id)
    order by abs(extract(epoch from (v_local - b.start_time)))
    limit 1;
  end if;
  return new;
end $$;

-- Receipts: YDL's history is taken as it is (a receipt over the bill is kept, not refused).
create or replace function app.set_receipt()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_mode text; v_total numeric; v_paid numeric;
begin
  if new.receipt_no is null then
    select coalesce(s.settings->'receipt'->>'mode', 'automatic') into v_mode from public.studios s where s.id = new.studio_id;
    if v_mode = 'automatic' then new.receipt_no = app.next_code(new.studio_id, 'receipt', new.receipt_date); end if;
  end if;
  if new.added_by is null then new.added_by = app.my_staff_id(new.studio_id); end if;
  if new.bill_rep_id is null then new.bill_rep_id = new.added_by; end if;
  -- A receipt can't take more than what is still owed on the subscription.
  if new.subscription_id is not null and new.purpose = 'subscription' and new.kind in ('payment', 'write_off') and new.status = 'paid' and not app.importing() then
    select s.total_amount into v_total from public.subscriptions s where s.id = new.subscription_id;
    select coalesce(sum(case when p.kind = 'refund' then -p.amount else p.amount end), 0) into v_paid
    from public.payments p
    where p.subscription_id = new.subscription_id and p.purpose = 'subscription' and p.status = 'paid' and p.id <> new.id;
    if v_paid + new.amount > v_total + 0.009 then
      raise exception 'This is more than the balance due (% left)', greatest(v_total - v_paid, 0);
    end if;
  end if;
  return new;
end $$;

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------
-- Our numbering carries on after the highest YDL number in the same series (same prefix and suffix, same period).
create or replace function app.bump_counter(p_studio uuid, p_kind text, p_code text, p_date date)
returns void language plpgsql security definer set search_path = '' as $$
declare v_cfg jsonb; v_pre text; v_suf text; v_mid text; v_key text; v_d date := coalesce(p_date, app.today(p_studio));
begin
  if nullif(trim(p_code), '') is null then return; end if;
  select coalesce(s.settings->p_kind, '{}'::jsonb) into v_cfg from public.studios s where s.id = p_studio;
  v_pre := coalesce(v_cfg->>'prefix', ''); v_suf := coalesce(v_cfg->>'suffix', '');
  if left(p_code, length(v_pre)) <> v_pre or right(p_code, length(v_suf)) <> v_suf or length(p_code) <= length(v_pre) + length(v_suf) then return; end if;
  v_mid := substr(p_code, length(v_pre) + 1, length(p_code) - length(v_pre) - length(v_suf));
  if v_mid !~ '^[0-9]{1,15}$' then return; end if;
  v_key := p_kind || case v_cfg->>'restart'
    when 'year' then ':' || to_char(v_d, 'YYYY')
    when 'financial_year' then ':FY' || to_char(v_d - interval '3 months', 'YYYY')
    when 'month' then ':' || to_char(v_d, 'YYYY-MM')
    else '' end;
  insert into app.counters (studio_id, key, value) values (p_studio, v_key, v_mid::bigint)
  on conflict (studio_id, key) do update set value = greatest(app.counters.value, excluded.value);
end $$;

create or replace function app.import_phone(p text)
returns text language sql immutable set search_path = '' as $$
  select case when length(d) >= 10 then right(d, 10) when length(d) >= 6 then d end
  from (select regexp_replace(coalesce(p, ''), '\D', '', 'g') as d) x;
$$;

create or replace function app.import_text(r jsonb, k text)
returns text language sql immutable set search_path = '' as $$
  select nullif(trim(r->>k), '');
$$;

create or replace function app.import_num(r jsonb, k text)
returns numeric language plpgsql immutable set search_path = '' as $$
declare v text := regexp_replace(coalesce(r->>k, ''), '[^0-9.\-]', '', 'g');
begin
  if v = '' or v = '-' or v = '.' then return null; end if;
  return v::numeric;
exception when others then
  raise exception '% is not a number: %', k, r->>k;
end $$;

create or replace function app.import_date(r jsonb, k text)
returns date language plpgsql immutable set search_path = '' as $$
declare v text := nullif(trim(r->>k), '');
begin
  if v is null then return null; end if;
  if v !~ '^\d{4}-\d{2}-\d{2}' then raise exception '% should be a date: %', k, v; end if;
  return left(v, 10)::date;
end $$;

-- A staff member by name or staff code (null when there is no such person).
create or replace function app.import_staff(p_studio uuid, p_name text)
returns uuid language sql stable security definer set search_path = '' as $$
  select s.id from public.staff s
  where s.studio_id = p_studio and nullif(trim(p_name), '') is not null
    and (lower(s.full_name) = lower(trim(p_name)) or lower(coalesce(s.staff_code, '')) = lower(trim(p_name))
         or lower(s.first_name) = lower(trim(p_name)))
  order by s.active desc, (lower(s.full_name) = lower(trim(p_name))) desc, s.created_at
  limit 1;
$$;

-- The client a row is about: member code, enquiry code, then the mobile number (when several share it, or the row
-- carries a code another client already has, the first name must match too), or a unique name.
create or replace function app.import_find_member(p_studio uuid, r jsonb)
returns uuid language plpgsql stable security definer set search_path = '' as $$
declare v uuid; v_code text := app.import_text(r, 'member_code'); v_enq text := app.import_text(r, 'enquiry_code');
  v_phone text := app.import_phone(r->>'phone'); v_name text := lower(regexp_replace(coalesce(app.import_text(r, 'name'),
    trim(coalesce(r->>'first_name', '') || ' ' || coalesce(r->>'last_name', ''))), '\s+', ' ', 'g')); v_n int;
begin
  if v_code is not null then
    select m.id into v from public.members m where m.studio_id = p_studio and m.deleted_at is null
      and (lower(m.member_code) = lower(v_code) or lower(m.enquiry_code) = lower(v_code)) limit 1;
    if v is not null then return v; end if;
  end if;
  if v_enq is not null then
    select m.id into v from public.members m where m.studio_id = p_studio and m.deleted_at is null and lower(m.enquiry_code) = lower(v_enq) limit 1;
    if v is not null then return v; end if;
  end if;
  if v_phone is not null then
    -- Same mobile: the same person unless the codes or first names say otherwise (families often share a number).
    select m.id into v from public.members m
    where m.studio_id = p_studio and m.deleted_at is null and app.import_phone(m.phone) = v_phone
      and (v_code is null or m.member_code is null) and (v_enq is null or m.enquiry_code is null)
      and (v_name = '' or lower(m.full_name) = v_name or split_part(lower(m.first_name), ' ', 1) = split_part(v_name, ' ', 1))
    order by (lower(m.full_name) = v_name) desc, (m.kind = 'member') desc, m.created_at
    limit 1;
    if v is not null then return v; end if;
  end if;
  if v_name <> '' and v_code is null and v_enq is null and v_phone is null then
    select count(*) into v_n from public.members m where m.studio_id = p_studio and m.deleted_at is null and lower(m.full_name) = v_name;
    if v_n = 1 then
      select m.id into v from public.members m where m.studio_id = p_studio and m.deleted_at is null and lower(m.full_name) = v_name;
      return v;
    elsif v_n > 1 then
      raise exception 'More than one client is called %; add the member code or mobile number', initcap(v_name);
    end if;
  end if;
  return null;
end $$;

create or replace function app.import_need_member(p_studio uuid, r jsonb)
returns uuid language plpgsql stable security definer set search_path = '' as $$
declare v uuid := app.import_find_member(p_studio, r);
begin
  if v is null then
    raise exception 'Client not found (%): import Members first', coalesce(app.import_text(r, 'member_code'), app.import_text(r, 'name'), app.import_text(r, 'phone'), '?');
  end if;
  return v;
end $$;

-- ---------------------------------------------------------------------------
-- One row of each kind. Each returns 'added', 'updated' or 'same'.
-- ---------------------------------------------------------------------------
-- members: member_code, enquiry_code, kind, name | first_name + last_name, phone, alt_phone, email, gender, date_of_birth,
--   enquiry_date, joined_on, source_promotion, source_enquiry, client_rep, trainer, biometric_code, rfid, occupation,
--   street1, city, state, pincode, emergency_name, emergency_phone, notes, active, not_interested
create or replace function app.import_member_row(p_studio uuid, r jsonb)
returns text language plpgsql security definer set search_path = '' as $$
declare v_id uuid := app.import_find_member(p_studio, r); m public.members; v_name text := app.import_text(r, 'name');
  v_first text := app.import_text(r, 'first_name'); v_last text := app.import_text(r, 'last_name');
  v_code text := app.import_text(r, 'member_code'); v_enq text := app.import_text(r, 'enquiry_code');
  v_kind text; v_gender text := lower(coalesce(app.import_text(r, 'gender'), '')); v_phone text := app.import_phone(r->>'phone');
  v_bio text := regexp_replace(coalesce(r->>'biometric_code', ''), '\D', '', 'g'); v_active boolean;
  v_since date := coalesce(app.import_date(r, 'enquiry_date'), app.import_date(r, 'joined_on'));
begin
  if v_first is null and v_name is not null then
    v_name := regexp_replace(v_name, '\s+', ' ', 'g');
    v_first := split_part(v_name, ' ', 1);
    v_last := nullif(trim(substr(v_name, length(v_first) + 1)), '');
  end if;
  if v_first is null then raise exception 'The name is missing'; end if;
  v_kind := case when v_code is not null or lower(coalesce(r->>'kind', '')) in ('member', 'client') then 'member' else 'enquiry' end;
  v_gender := case when v_gender in ('male', 'm', 'man') then 'male' when v_gender in ('female', 'f', 'woman') then 'female' when v_gender in ('other', 'others') then 'other' end;
  v_active := case when lower(coalesce(r->>'active', '')) in ('false', 'no', 'inactive', 'deactivated', '0') then false else true end;
  if length(v_bio) > 9 then v_bio := ''; end if;      -- a phone number in the biometric column isn't a device code
  if v_id is null then
    if v_phone is null and app.import_phone(r->>'alt_phone') is null then raise exception 'The mobile number is missing'; end if;
    insert into public.members (studio_id, kind, member_code, enquiry_code, first_name, last_name, phone, alt_phone, email, gender, date_of_birth,
      enquiry_date, joined_on, source_promotion, source_enquiry, added_by, trainer_id, biometric_code, rfid, occupation, street1, city, state, pincode,
      emergency_first_name, emergency_phone, notes, active, lead_status, created_at)
    values (p_studio, v_kind, v_code, v_enq, v_first, v_last, coalesce(v_phone, app.import_phone(r->>'alt_phone')), app.import_phone(r->>'alt_phone'),
      lower(app.import_text(r, 'email')), v_gender, app.import_date(r, 'date_of_birth'), coalesce(v_since, app.today(p_studio)),
      case when v_kind = 'member' then coalesce(app.import_date(r, 'joined_on'), app.import_date(r, 'enquiry_date')) end,
      app.import_text(r, 'source_promotion'), app.import_text(r, 'source_enquiry'), app.import_staff(p_studio, r->>'client_rep'),
      app.import_staff(p_studio, r->>'trainer'), nullif(v_bio, '')::int, app.import_text(r, 'rfid'), app.import_text(r, 'occupation'),
      app.import_text(r, 'street1'), app.import_text(r, 'city'), app.import_text(r, 'state'), app.import_text(r, 'pincode'),
      app.import_text(r, 'emergency_name'), app.import_phone(r->>'emergency_phone'), app.import_text(r, 'notes'), v_active,
      case when lower(coalesce(r->>'not_interested', '')) in ('true', 'yes', '1') then 'not_interested' else 'open' end,
      coalesce((v_since + time '12:00') at time zone 'Asia/Kolkata', now()));
    perform app.bump_counter(p_studio, 'member_code', v_code, null);
    perform app.bump_counter(p_studio, 'enquiry_code', v_enq, null);
    return 'added';
  end if;
  select * into m from public.members where id = v_id;
  update public.members set
    kind = case when v_kind = 'member' then 'member' else kind end,
    member_code = coalesce(member_code, v_code), enquiry_code = coalesce(enquiry_code, v_enq),
    last_name = coalesce(last_name, v_last), email = coalesce(email, lower(app.import_text(r, 'email'))), gender = coalesce(gender, v_gender),
    alt_phone = coalesce(alt_phone, app.import_phone(r->>'alt_phone')), date_of_birth = coalesce(date_of_birth, app.import_date(r, 'date_of_birth')),
    enquiry_date = coalesce(enquiry_date, app.import_date(r, 'enquiry_date')),
    joined_on = case when v_kind = 'member' and app.import_date(r, 'joined_on') is not null then least(coalesce(joined_on, app.import_date(r, 'joined_on')), app.import_date(r, 'joined_on')) else joined_on end,
    source_promotion = coalesce(source_promotion, app.import_text(r, 'source_promotion')), source_enquiry = coalesce(source_enquiry, app.import_text(r, 'source_enquiry')),
    trainer_id = coalesce(trainer_id, app.import_staff(p_studio, r->>'trainer')), biometric_code = coalesce(biometric_code, nullif(v_bio, '')::int),
    rfid = coalesce(rfid, app.import_text(r, 'rfid')), occupation = coalesce(occupation, app.import_text(r, 'occupation')),
    street1 = coalesce(street1, app.import_text(r, 'street1')), city = coalesce(city, app.import_text(r, 'city')), state = coalesce(state, app.import_text(r, 'state')),
    pincode = coalesce(pincode, app.import_text(r, 'pincode')), emergency_first_name = coalesce(emergency_first_name, app.import_text(r, 'emergency_name')),
    emergency_phone = coalesce(emergency_phone, app.import_phone(r->>'emergency_phone')), notes = coalesce(notes, app.import_text(r, 'notes')),
    active = case when r ? 'active' then v_active else active end
  where id = v_id;
  perform app.bump_counter(p_studio, 'member_code', v_code, null);
  perform app.bump_counter(p_studio, 'enquiry_code', v_enq, null);
  return 'updated';
end $$;

-- subscriptions: invoice_no, invoice_date, (client keys), plan, start_date, end_date, net_amount, gst_amount, total_amount, discount,
--   sessions_total, sessions_used, trainer, client_rep, bill_rep, status (active | cancelled | deleted | …), cancel_reason, note
create or replace function app.import_subscription_row(p_studio uuid, r jsonb)
returns text language plpgsql security definer set search_path = '' as $$
declare v_member uuid := app.import_need_member(p_studio, r); p public.plans; v_inv text := app.import_text(r, 'invoice_no');
  v_start date := app.import_date(r, 'start_date'); v_end date := app.import_date(r, 'end_date'); v_idate date := app.import_date(r, 'invoice_date');
  v_net numeric := app.import_num(r, 'net_amount'); v_gst numeric := coalesce(app.import_num(r, 'gst_amount'), 0); v_total numeric := app.import_num(r, 'total_amount');
  v_disc numeric := coalesce(app.import_num(r, 'discount'), 0); v_status text := lower(coalesce(app.import_text(r, 'status'), '')); v_id uuid;
  v_used int := coalesce(app.import_num(r, 'sessions_used'), 0)::int; v_total_s int := app.import_num(r, 'sessions_total')::int;
  v_rate numeric; v_price numeric; v_by uuid := app.import_staff(p_studio, r->>'bill_rep');
begin
  select * into p from public.plans pl where pl.studio_id = p_studio and lower(pl.name) = lower(app.import_text(r, 'plan')) order by pl.active desc, pl.created_at limit 1;
  if p.id is null then raise exception 'Plan "%" not found: add it (it can be inactive) under Memberships, then import again', coalesce(app.import_text(r, 'plan'), '?'); end if;
  if v_start is null then raise exception 'The start date is missing'; end if;
  if v_end is null then v_end := app.plan_end_date(v_start, p.tenure_value, p.tenure_unit); end if;
  if v_end < v_start then raise exception 'The end date is before the start date'; end if;
  if v_inv is not null then
    select s.id into v_id from public.subscriptions s where s.studio_id = p_studio and s.invoice_no = v_inv;
  else
    select s.id into v_id from public.subscriptions s where s.member_id = v_member and s.plan_id = p.id and s.start_date = v_start limit 1;
  end if;
  if v_id is not null then
    update public.subscriptions set sessions_carried = greatest(sessions_carried, v_used) where id = v_id and v_used > 0;
    if found then update public.subscriptions set sessions_used = sessions_carried + (select count(*) from public.attendance a where a.subscription_id = v_id and a.status in ('present', 'late_cancel')) where id = v_id; end if;
    return 'same';
  end if;
  -- YDL shows the sale before tax and the tax; ours keeps the price and the tax rate.
  v_price := coalesce(v_net, case when v_total is not null then v_total - v_gst end, p.price);
  v_rate := case when v_gst > 0 and v_price > 0 then round(v_gst * 100 / v_price, 2) else 0 end;
  insert into public.subscriptions (studio_id, member_id, plan_id, kind, invoice_no, invoice_date, start_date, base_end_date, base_price, selling_price,
    gst_rate, coupon_discount, sessions_total, sessions_used, sessions_carried, trainer_id, created_by, bill_rep_id, client_rep_id, note,
    cancelled_at, cancel_reason, deleted_at, delete_reason, created_at)
  values (p_studio, v_member, p.id, case when p.is_free_trial then 'trial' else p.kind end, v_inv, coalesce(v_idate, v_start), v_start, v_end,
    greatest(coalesce(p.price, 0), v_price + v_disc), v_price + v_disc, v_rate, v_disc,
    coalesce(v_total_s, case when p.unlimited_sessions then null else p.session_count end), v_used, v_used,
    app.import_staff(p_studio, r->>'trainer'), v_by, v_by, app.import_staff(p_studio, r->>'client_rep'), app.import_text(r, 'note'),
    case when v_status like 'cancel%' then (coalesce(v_idate, v_start) + time '12:00') at time zone 'Asia/Kolkata' end,
    case when v_status like 'cancel%' then coalesce(app.import_text(r, 'cancel_reason'), 'Cancelled in YDL') end,
    case when v_status like 'delete%' then (coalesce(v_idate, v_start) + time '12:00') at time zone 'Asia/Kolkata' end,
    case when v_status like 'delete%' then coalesce(app.import_text(r, 'cancel_reason'), 'Deleted in YDL') end,
    (coalesce(v_idate, v_start) + time '12:00') at time zone 'Asia/Kolkata')
  returning id into v_id;
  perform app.bump_counter(p_studio, 'invoice', v_inv, coalesce(v_idate, v_start));
  update public.members set kind = 'member', joined_on = least(coalesce(joined_on, v_start), v_start)
  where id = v_member and p.kind <> 'trial' and not p.is_free_trial and v_status not like 'delete%';
  return 'added';
end $$;

-- receipts: receipt_no, receipt_date, invoice_no, amount, mode, added_by, kind (payment | refund | write_off), status, note
create or replace function app.import_receipt_row(p_studio uuid, r jsonb)
returns text language plpgsql security definer set search_path = '' as $$
declare s public.subscriptions; v_no text := app.import_text(r, 'receipt_no'); v_date date := app.import_date(r, 'receipt_date');
  v_amount numeric := app.import_num(r, 'amount'); v_kind text := lower(coalesce(app.import_text(r, 'kind'), 'payment')); v_by uuid := app.import_staff(p_studio, r->>'added_by');
begin
  if v_amount is null or v_amount <= 0 then raise exception 'The amount should be more than 0'; end if;
  if v_date is null then raise exception 'The receipt date is missing'; end if;
  if v_no is not null and exists (select 1 from public.payments x where x.studio_id = p_studio and x.receipt_no = v_no) then return 'same'; end if;
  select * into s from public.subscriptions x where x.studio_id = p_studio and x.invoice_no = app.import_text(r, 'invoice_no');
  if s.id is null then raise exception 'Invoice % not found: import Subscriptions first', coalesce(app.import_text(r, 'invoice_no'), '(none)'); end if;
  if v_no is null and exists (select 1 from public.payments x where x.subscription_id = s.id and x.receipt_date = v_date and x.amount = v_amount) then return 'same'; end if;
  insert into public.payments (studio_id, member_id, subscription_id, kind, purpose, receipt_no, receipt_date, amount, mode, status, note, added_by, bill_rep_id, created_at)
  values (p_studio, s.member_id, s.id, case when v_kind like 'refund%' then 'refund' when v_kind like 'write%' then 'write_off' else 'payment' end, 'subscription',
    v_no, v_date, v_amount, upper(app.import_text(r, 'mode')), case when lower(coalesce(r->>'status', '')) like 'cancel%' then 'cancelled' else 'paid' end,
    app.import_text(r, 'note'), v_by, v_by, (v_date + time '12:00') at time zone 'Asia/Kolkata');
  perform app.bump_counter(p_studio, 'receipt', v_no, v_date);
  return 'added';
end $$;

-- follow_ups (open ones): type, due_at (date or date-time), assigned_to, notes, convertibility, expected_date, expected_amount, contact_type
create or replace function app.import_follow_up_row(p_studio uuid, r jsonb)
returns text language plpgsql security definer set search_path = '' as $$
declare v_member uuid := app.import_need_member(p_studio, r); v_due timestamptz; v_type text := coalesce(app.import_text(r, 'type'), 'Enquiry');
begin
  begin
    v_due := case when app.import_text(r, 'due_at') ~ '^\d{4}-\d{2}-\d{2}[ T]\d' then (left(replace(r->>'due_at', 'T', ' '), 16))::timestamp at time zone 'Asia/Kolkata'
                  else (app.import_date(r, 'due_at') + time '10:00') at time zone 'Asia/Kolkata' end;
  exception when others then raise exception 'due_at should be a date: %', r->>'due_at';
  end;
  if v_due is null then raise exception 'The follow-up date is missing'; end if;
  if exists (select 1 from public.follow_ups f where f.member_id = v_member and f.type = v_type and f.due_at = v_due) then return 'same'; end if;
  insert into public.follow_ups (studio_id, member_id, type, due_at, assigned_to, status, convertibility, expected_date, expected_amount, contact_type, notes, source, created_by)
  values (p_studio, v_member, v_type, v_due, app.import_staff(p_studio, r->>'assigned_to'), 'open', app.import_text(r, 'convertibility'),
    app.import_date(r, 'expected_date'), app.import_num(r, 'expected_amount'), app.import_text(r, 'contact_type'), app.import_text(r, 'notes'), 'manual',
    app.my_staff_id(p_studio));
  return 'added';
end $$;

-- The subscription a freeze or extension belongs to: by invoice number, else the client's plan running on that date.
create or replace function app.import_find_subscription(p_studio uuid, r jsonb, p_on date)
returns public.subscriptions language plpgsql stable security definer set search_path = '' as $$
declare s public.subscriptions; v_member uuid;
begin
  if app.import_text(r, 'invoice_no') is not null then
    select * into s from public.subscriptions x where x.studio_id = p_studio and x.invoice_no = app.import_text(r, 'invoice_no');
    if s.id is not null then return s; end if;
  end if;
  v_member := app.import_need_member(p_studio, r);
  select x.* into s from public.subscriptions x join public.plans p on p.id = x.plan_id
  where x.member_id = v_member and x.deleted_at is null
    and (app.import_text(r, 'plan') is null or lower(p.name) = lower(app.import_text(r, 'plan')))
  order by (p_on is not null and p_on between x.start_date and x.end_date) desc, abs(coalesce(p_on, x.start_date) - x.start_date), x.start_date desc
  limit 1;
  if s.id is null then raise exception 'No subscription found for this client%', coalesce(' on plan ' || app.import_text(r, 'plan'), ''); end if;
  return s;
end $$;

-- freezes: (client keys), plan, invoice_no, start_date, days (or end_date), fee, note.  YDL's end date already counts the freeze,
-- so the subscription's end date stays where YDL had it.
create or replace function app.import_freeze_row(p_studio uuid, r jsonb)
returns text language plpgsql security definer set search_path = '' as $$
declare v_start date := app.import_date(r, 'start_date'); v_days int := app.import_num(r, 'days')::int; s public.subscriptions;
begin
  if v_start is null then raise exception 'The freeze start date is missing'; end if;
  if v_days is null and app.import_date(r, 'end_date') is not null then v_days := app.import_date(r, 'end_date') - v_start + 1; end if;
  if v_days is null or v_days <= 0 then raise exception 'The freeze days are missing'; end if;
  s := app.import_find_subscription(p_studio, r, v_start);
  if exists (select 1 from public.freezes f where f.subscription_id = s.id and f.start_date = v_start) then return 'same'; end if;
  if s.base_end_date - v_days < s.start_date then raise exception 'The freeze is longer than the plan'; end if;
  insert into public.freezes (studio_id, subscription_id, member_id, start_date, days, fee, note, status, created_by)
  values (p_studio, s.id, s.member_id, v_start, v_days, coalesce(app.import_num(r, 'fee'), 0), app.import_text(r, 'note'), 'approved', app.my_staff_id(p_studio));
  update public.subscriptions set base_end_date = base_end_date - v_days where id = s.id;
  return 'added';
end $$;

-- extensions: (client keys), plan, invoice_no, days, date, fee, note
create or replace function app.import_extension_row(p_studio uuid, r jsonb)
returns text language plpgsql security definer set search_path = '' as $$
declare v_days int := app.import_num(r, 'days')::int; v_date date := app.import_date(r, 'date'); s public.subscriptions;
begin
  if v_days is null or v_days <= 0 then raise exception 'The extension days are missing'; end if;
  s := app.import_find_subscription(p_studio, r, v_date);
  if exists (select 1 from public.extensions e where e.subscription_id = s.id and e.days = v_days
             and e.created_at::date = coalesce(v_date, e.created_at::date)) then return 'same'; end if;
  if s.base_end_date - v_days < s.start_date then raise exception 'The extension is longer than the plan'; end if;
  insert into public.extensions (studio_id, subscription_id, member_id, days, fee, note, status, created_by, created_at)
  values (p_studio, s.id, s.member_id, v_days, coalesce(app.import_num(r, 'fee'), 0), app.import_text(r, 'note'), 'approved', app.my_staff_id(p_studio),
    coalesce((v_date + time '12:00') at time zone 'Asia/Kolkata', now()));
  update public.subscriptions set base_end_date = base_end_date - v_days where id = s.id;
  return 'added';
end $$;

-- attendance (past check-ins): (client keys), date, check_in (HH:MM), check_out (HH:MM), source
create or replace function app.import_attendance_row(p_studio uuid, r jsonb)
returns text language plpgsql security definer set search_path = '' as $$
declare v_member uuid := app.import_need_member(p_studio, r); v_date date := app.import_date(r, 'date'); v_in timestamptz; v_out timestamptz;
begin
  if v_date is null then raise exception 'The date is missing'; end if;
  if v_date > app.today(p_studio) then raise exception 'The date is in the future'; end if;
  v_in := (v_date + coalesce(nullif(trim(r->>'check_in'), '')::time, time '06:00')) at time zone 'Asia/Kolkata';
  v_out := (v_date + nullif(trim(r->>'check_out'), '')::time) at time zone 'Asia/Kolkata';
  if v_out is not null and v_out < v_in then v_out := null; end if;
  if exists (select 1 from public.attendance a where a.member_id = v_member and a.date = v_date and a.check_in = v_in) then return 'same'; end if;
  insert into public.attendance (studio_id, member_id, date, check_in, check_out, source, status)
  values (p_studio, v_member, v_date, v_in, v_out, case when lower(coalesce(r->>'source', '')) like 'bio%' then 'biometric' else 'manual' end, 'present');
  return 'added';
end $$;

-- ---------------------------------------------------------------------------
-- The page sends up to 1000 rows at a time; each row is added on its own, so one bad row doesn't stop the rest.
-- ---------------------------------------------------------------------------
create or replace function public.ydl_import(p_studio uuid, p_kind text, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r jsonb; i int := 0; v_res text; v_added int := 0; v_updated int := 0; v_same int := 0; v_problems jsonb := '[]'::jsonb;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can move data from YDL'; end if;
  if p_kind not in ('members', 'subscriptions', 'receipts', 'follow_ups', 'freezes', 'extensions', 'attendance') then raise exception 'Unknown import: %', p_kind; end if;
  if jsonb_typeof(p_rows) is distinct from 'array' or jsonb_array_length(p_rows) > 1000 then raise exception 'Send up to 1000 rows at a time'; end if;
  perform set_config('app.importing', 'on', true);       -- until the end of this transaction, so deferred triggers see it too
  for r in select value from jsonb_array_elements(p_rows) loop
    i := i + 1;
    begin
      v_res := case p_kind
        when 'members' then app.import_member_row(p_studio, r)
        when 'subscriptions' then app.import_subscription_row(p_studio, r)
        when 'receipts' then app.import_receipt_row(p_studio, r)
        when 'follow_ups' then app.import_follow_up_row(p_studio, r)
        when 'freezes' then app.import_freeze_row(p_studio, r)
        when 'extensions' then app.import_extension_row(p_studio, r)
        when 'attendance' then app.import_attendance_row(p_studio, r) end;
      if v_res = 'added' then v_added := v_added + 1; elsif v_res = 'updated' then v_updated := v_updated + 1; else v_same := v_same + 1; end if;
    exception when others then
      v_problems := v_problems || jsonb_build_object('line', coalesce((r->>'_line')::int, i), 'message', sqlerrm);
    end;
  end loop;
  return jsonb_build_object('added', v_added, 'updated', v_updated, 'same', v_same, 'problems', v_problems);
end $$;

-- Counts on this side, to compare with YDL after a move.
create or replace function public.ydl_import_counts(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when app.is_owner(p_studio) then jsonb_build_object(
    'members', (select count(*) from public.members m where m.studio_id = p_studio and m.kind = 'member' and m.deleted_at is null),
    'enquiries', (select count(*) from public.members m where m.studio_id = p_studio and m.kind = 'enquiry' and m.deleted_at is null),
    'subscriptions', (select count(*) from public.subscriptions s where s.studio_id = p_studio and s.deleted_at is null),
    'receipts', (select count(*) from public.payments p where p.studio_id = p_studio and p.status = 'paid'),
    'collected', (select coalesce(sum(case when p.kind = 'refund' then -p.amount else p.amount end), 0) from public.payments p
                  where p.studio_id = p_studio and p.status = 'paid' and p.kind <> 'write_off'),
    'balance', (select coalesce(sum(greatest(s.total_amount - coalesce((select sum(case when p.kind = 'refund' then -p.amount else p.amount end)
                  from public.payments p where p.subscription_id = s.id and p.status = 'paid' and p.purpose = 'subscription'), 0), 0)), 0)
                from public.subscriptions s where s.studio_id = p_studio and s.deleted_at is null and s.cancelled_at is null),
    'follow_ups', (select count(*) from public.follow_ups f where f.studio_id = p_studio and f.status = 'open'),
    'freezes', (select count(*) from public.freezes f where f.studio_id = p_studio),
    'extensions', (select count(*) from public.extensions e where e.studio_id = p_studio),
    'attendance', (select count(*) from public.attendance a where a.studio_id = p_studio)) end;
$$;

revoke all on function public.ydl_import(uuid, text, jsonb), public.ydl_import_counts(uuid) from public, anon;
call app.apply_grants();

-- ===== 20261024000022_site_leads.sql =====
-- Part 10: the new public website.
-- "Book a free trial" works without an account: a visitor leaves a name and mobile number, and the front desk gets an
-- enquiry, a follow-up to call and a notification, just like a sign-up. Abuse is limited (a hidden field catches robots,
-- one request per number per day, at most 20 a studio in ten minutes) and the request log keeps 90 days only.

create table if not exists public.site_leads (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid references public.members(id) on delete set null,
  name text not null,
  phone text not null,
  interest text,
  best_time text,
  message text,
  page text,
  created_at timestamptz not null default now()
);
create index if not exists site_leads_recent_idx on public.site_leads (studio_id, created_at desc);
create index if not exists site_leads_phone_idx on public.site_leads (studio_id, phone, created_at desc);
-- Read and written only by site_enquiry; the requests themselves show up as enquiries and follow-ups.
alter table public.site_leads enable row level security;
revoke all on public.site_leads from anon, authenticated;

create or replace function public.site_enquiry(p jsonb)
returns text language plpgsql security definer set search_path = '' as $$
declare
  v_studio uuid; v_name text; v_digits text; v_phone text; v_interest text; v_time text; v_msg text; v_page text;
  v_member uuid; v_known text; v_first text; v_last text; v_label text; v_like text; v_services uuid[];
begin
  -- Robots fill the hidden "website" field; they get a polite answer and nothing is saved.
  if coalesce(p->>'website', '') <> '' then return 'sent'; end if;

  select id into v_studio from public.studios where slug = p->>'studio' and active;
  if v_studio is null then select id into v_studio from public.studios where active order by created_at limit 1; end if;
  if v_studio is null then raise exception 'The gym is not taking requests right now. Please call us.'; end if;

  v_name := regexp_replace(trim(coalesce(p->>'name', '')), '\s+', ' ', 'g');
  if length(v_name) < 2 or length(v_name) > 80 then raise exception 'Enter your name.'; end if;
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits
                  when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number.'; end if;
  v_interest := case when p->>'interest' in ('trial', 'personal', 'group', 'weight_loss', 'strength') then p->>'interest' else 'trial' end;
  v_time := case when p->>'time' in ('morning', 'evening', 'any') then p->>'time' else 'any' end;
  v_msg := left(nullif(regexp_replace(trim(coalesce(p->>'message', '')), '\s+', ' ', 'g'), ''), 500);
  v_page := left(nullif(trim(coalesce(p->>'page', '')), ''), 80);

  -- One at a time per studio, so the limits below count correctly.
  perform pg_advisory_xact_lock(hashtext('site_enquiry:' || v_studio::text));
  delete from public.site_leads where created_at < now() - interval '90 days';
  if exists (select 1 from public.site_leads l where l.studio_id = v_studio and l.phone = v_phone and l.created_at > now() - interval '1 day') then
    return 'already';
  end if;
  if (select count(*) from public.site_leads l where l.studio_id = v_studio and l.created_at > now() - interval '10 minutes') >= 20 then
    raise exception 'Too many requests right now. Please call or WhatsApp us.';
  end if;

  v_label := case v_interest when 'personal' then 'Personal training' when 'group' then 'Group training'
                             when 'weight_loss' then 'Weight loss' when 'strength' then 'Strength and muscle' end;
  v_like := case v_interest when 'personal' then '%personal%' when 'group' then '%group%'
                            when 'weight_loss' then '%weight loss%' when 'strength' then '%strength%' end;

  -- Someone the gym already knows (a member or an earlier enquiry with this number) gets the follow-up on their record.
  select m.id, coalesce(m.member_code, m.enquiry_code, '') || ' ' || m.full_name into v_member, v_known
  from public.members m
  where m.studio_id = v_studio and m.deleted_at is null and app.same_phone(m.phone, v_phone)
  order by (m.kind = 'member') desc, m.created_at desc limit 1;

  if v_member is null then
    v_first := left(split_part(v_name, ' ', 1), 60);
    v_last := left(nullif(trim(substr(v_name, length(split_part(v_name, ' ', 1)) + 1)), ''), 60);
    select coalesce(array_agg(v.id), '{}') into v_services from public.services v
    where v.studio_id = v_studio and v_like is not null and lower(coalesce(nullif(v.custom_name, ''), v.name)) like v_like;
    insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date, interested_service_ids)
    values (v_studio, 'enquiry', v_first, v_last, v_phone, 'Website', (now() at time zone 'Asia/Kolkata')::date, v_services)
    returning id into v_member;
    v_known := null;
  end if;

  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, source)
  values (v_studio, v_member, 'Assign Trial', now(), 'open', 'Phone',
          'Asked for a free trial on the website'
          || coalesce('. Interested in ' || v_label, '')
          || case v_time when 'morning' then '. Prefers mornings' when 'evening' then '. Prefers evenings' else '' end
          || coalesce('. Message: "' || v_msg || '"', '')
          || case when v_known is not null then '. Gave the name ' || v_name || ' (already with you as ' || trim(v_known) || ')' else '' end
          || '. Call to fix the trial.',
          'system');

  insert into public.site_leads (studio_id, member_id, name, phone, interest, best_time, message, page)
  values (v_studio, v_member, v_name, v_phone, v_interest, v_time, v_msg, v_page);
  return 'sent';
end $$;
revoke all on function public.site_enquiry(jsonb) from public;
grant execute on function public.site_enquiry(jsonb) to anon, authenticated;

-- The front desk's notification for it (the rest as in part 8).
create or replace function app.alert_follow_up()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_name text; v_kind text; v_title text;
begin
  select m.full_name into v_name from public.members m where m.id = new.member_id;
  if new.notes like 'Joined on the website%' then v_kind := 'signup'; v_title := v_name || ' signed up on the website';
  elsif new.notes like 'Asked for a free trial on the website%' then v_kind := 'trial'; v_title := v_name || ' asked for a free trial on the website';
  elsif new.notes like 'Asked for a free trial in the app%' then v_kind := 'trial'; v_title := v_name || ' asked for a free trial';
  elsif new.notes like 'Asked for a call back in the app%' then v_kind := 'callback'; v_title := v_name || ' asked for a call back';
  elsif new.notes like 'Wants to join%' then v_kind := 'plan'; v_title := v_name || ' wants to join';
  elsif new.notes like 'Referred by % in the app%' then v_kind := 'referral'; v_title := 'New referral: ' || v_name;
  else return null;
  end if;
  perform app.add_alert(new.studio_id, v_kind, new.member_id, v_title, new.notes, '/clients/' || new.member_id || '/follow-ups', new.id);
  return null;
end $$;

-- ===== 20261115000023_site_offers.sql =====
-- Part 11: the website's subscriptions come from the dashboard.
-- Settings › Website holds the ways to train the studio sells (name, a one-line note, people per coach, price, weeks),
-- one switch for showing prices and one for showing group sizes, and the number the website's call buttons use.
-- The website draws one figure per person from the group size, so changing 8 to 6 in the dashboard changes the picture.

create or replace function app.default_offers()
returns jsonb language sql immutable as $$
  select '[
    {"name": "Advanced Training", "note": "Group of 8 approx", "size": 8, "price": 4999, "weeks": 4, "show": true},
    {"name": "Elite Coaching", "note": "Side-by-side personal training", "size": 2, "price": 7999, "weeks": 4, "show": true},
    {"name": "VIP Coaching", "note": "One-on-one", "size": 1, "price": 13999, "weeks": 4, "show": true}
  ]'::jsonb;
$$;

create or replace function app.default_website()
returns jsonb language sql immutable as $$
  select '{
    "hero_title": null, "hero_text": null, "about": null, "hero_image_url": null,
    "opening_hours": null, "whatsapp": null, "phone": null, "instagram": null, "facebook": null, "youtube": null, "map_url": null,
    "twitter": null, "linkedin": null, "video": null,
    "show_prices": true, "show_sizes": true, "show_timings": true, "show_trainers": true, "show_results": true
  }'::jsonb || jsonb_build_object('offers', app.default_offers());
$$;

-- What the owner typed, made safe to keep: at most six subscriptions, each with a name.
create or replace function app.clean_offers(p jsonb)
returns jsonb language plpgsql immutable as $$
declare o jsonb; v_out jsonb := '[]'::jsonb; v_name text; v_size int; v_weeks int; v_price numeric;
begin
  if p is null or jsonb_typeof(p) <> 'array' then raise exception 'The subscriptions list is not valid'; end if;
  if jsonb_array_length(p) > 6 then raise exception 'The website shows at most 6 subscriptions'; end if;
  for o in select * from jsonb_array_elements(p) loop
    v_name := left(regexp_replace(trim(coalesce(o->>'name', '')), '\s+', ' ', 'g'), 60);
    if v_name = '' then raise exception 'Every subscription needs a name'; end if;
    begin
      v_size := round(nullif(trim(o->>'size'), '')::numeric)::int;
      v_weeks := round(nullif(trim(o->>'weeks'), '')::numeric)::int;
      v_price := round(nullif(trim(o->>'price'), '')::numeric);
    exception when others then
      raise exception 'Group size, price and weeks must be numbers (%)', v_name;
    end;
    if v_size is null or v_size < 1 or v_size > 30 then raise exception 'People per coach must be between 1 and 30 (%)', v_name; end if;
    if v_weeks is null or v_weeks < 1 or v_weeks > 52 then raise exception 'Weeks must be between 1 and 52 (%)', v_name; end if;
    if v_price is not null and (v_price < 0 or v_price > 9999999) then raise exception 'That price is out of range (%)', v_name; end if;
    v_out := v_out || jsonb_build_array(jsonb_build_object(
      'name', v_name,
      'note', left(nullif(regexp_replace(trim(coalesce(o->>'note', '')), '\s+', ' ', 'g'), ''), 120),
      'size', v_size, 'price', v_price, 'weeks', v_weeks,
      'show', coalesce((o->>'show')::boolean, true)));
  end loop;
  return v_out;
end $$;

-- What visitors get: only the subscriptions switched on, without prices or sizes the owner has hidden.
create or replace function app.public_offers(w jsonb)
returns jsonb language sql immutable as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'name', o->>'name', 'note', o->>'note', 'weeks', o->'weeks',
      'size', case when coalesce((w->>'show_sizes')::boolean, true) then o->'size' end,
      'price', case when coalesce((w->>'show_prices')::boolean, true) then o->'price' end) order by ord), '[]'::jsonb)
  from jsonb_array_elements(case when jsonb_typeof(w->'offers') = 'array' then w->'offers' else app.default_offers() end)
       with ordinality as t(o, ord)
  where coalesce((o->>'show')::boolean, true);
$$;

create or replace function public.save_website(p_studio uuid, p jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare v_web jsonb; v_s jsonb := coalesce(p->'studio', '{}'::jsonb); k text;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change the website'; end if;
  select coalesce(settings->'website', '{}'::jsonb) into v_web from public.studios where id = p_studio;
  for k in select jsonb_object_keys(app.default_website()) loop
    if (p->'website') ? k then
      v_web := v_web || jsonb_build_object(k, case
        when k = 'offers' then app.clean_offers(p->'website'->'offers')
        when k like 'show_%' then to_jsonb(coalesce((p->'website'->>k)::boolean, true))
        else to_jsonb(nullif(left(trim(p->'website'->>k), 2000), '')) end);
    end if;
  end loop;
  if coalesce(v_web->>'map_url', '') <> '' and v_web->>'map_url' !~ '^https://' then raise exception 'The map link must start with https://'; end if;
  if coalesce(v_web->>'hero_image_url', '') <> '' and v_web->>'hero_image_url' !~ '^https://|^http://127\.0\.0\.1' then raise exception 'The picture link must start with https://'; end if;
  if coalesce(v_web->>'phone', '') <> '' and (v_web->>'phone' !~ '^[0-9+ ()-]{10,20}$' or length(app.digits(v_web->>'phone')) < 10) then
    raise exception 'Enter the call number with all 10 digits';
  end if;
  update public.studios set
    settings = jsonb_set(settings, '{website}', v_web),
    tag_line = case when v_s ? 'tag_line' then nullif(trim(v_s->>'tag_line'), '') else tag_line end,
    description = case when v_s ? 'description' then nullif(trim(v_s->>'description'), '') else description end,
    mobile = case when v_s ? 'mobile' then nullif(trim(v_s->>'mobile'), '') else mobile end,
    landline = case when v_s ? 'landline' then nullif(trim(v_s->>'landline'), '') else landline end,
    email = case when v_s ? 'email' then nullif(trim(v_s->>'email'), '') else email end,
    street1 = case when v_s ? 'street1' then nullif(trim(v_s->>'street1'), '') else street1 end,
    street2 = case when v_s ? 'street2' then nullif(trim(v_s->>'street2'), '') else street2 end,
    city = case when v_s ? 'city' then nullif(trim(v_s->>'city'), '') else city end,
    state = case when v_s ? 'state' then nullif(trim(v_s->>'state'), '') else state end,
    pincode = case when v_s ? 'pincode' then nullif(trim(v_s->>'pincode'), '') else pincode end
  where id = p_studio;
end $$;
revoke all on function public.save_website(uuid, jsonb) from public, anon;
grant execute on function public.save_website(uuid, jsonb) to authenticated;

-- The public summary, as before, with the subscriptions visitors may see. The studio's own mobile (kept for invoices)
-- no longer goes to visitors: the website calls the number set for it.
create or replace function public.site_info(p_slug text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.studios; w jsonb; v_today date;
begin
  select * into s from public.studios st
  where st.active and (p_slug is null or st.slug = p_slug)
  order by st.created_at limit 1;
  if s.id is null then return null; end if;
  w := app.default_website() || coalesce(s.settings->'website', '{}'::jsonb);
  w := w || jsonb_build_object('offers', app.public_offers(w));
  v_today := (now() at time zone coalesce(s.timezone, 'Asia/Kolkata'))::date;
  return jsonb_build_object(
    'studio', jsonb_build_object(
      'name', s.name, 'branch', s.branch_name, 'slug', s.slug, 'tag_line', s.tag_line, 'description', s.description,
      'mobile', coalesce(nullif(w->>'phone', ''), s.landline), 'landline', s.landline, 'email', s.email, 'street1', s.street1, 'street2', s.street2,
      'locality', s.locality, 'landmark', s.landmark,
      'city', s.city, 'state', s.state, 'pincode', s.pincode, 'facilities', to_jsonb(s.facilities),
      'logo_url', s.logo_url, 'currency', s.currency,
      'theme', coalesce(s.settings->'themes'->>'member', 'club'),
      'timings', s.settings->'timings',
      'can_sign_up', coalesce((s.settings->'app'->>'can_sign_up')::boolean, true)),
    'website', w,
    'services', (
      select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'name', coalesce(nullif(v.custom_name, ''), v.name), 'banner_url', v.banner_url)
                                order by v.sort, v.name), '[]'::jsonb)
      from public.services v where v.studio_id = s.id and v.active and v.show_in_app),
    'plans', case when coalesce((w->>'show_prices')::boolean, true) then (
      select coalesce(jsonb_agg(jsonb_build_object(
          'id', p.id, 'name', p.name, 'kind', p.kind, 'tenure_value', p.tenure_value, 'tenure_unit', p.tenure_unit,
          'session_count', p.session_count, 'unlimited_sessions', p.unlimited_sessions, 'is_free_trial', p.is_free_trial,
          'price', p.price, 'discount_price', p.discount_price, 'total_price', p.total_price, 'image_url', p.image_url,
          'description', p.description,
          'services', (select coalesce(jsonb_agg(coalesce(nullif(v.custom_name, ''), v.name) order by v.sort), '[]'::jsonb)
                       from public.services v where v.id = any (p.service_ids)))
        order by p.app_sequence, p.kind, p.total_price), '[]'::jsonb)
      from public.plans p where p.studio_id = s.id and p.active and p.show_in_app) else '[]'::jsonb end,
    'batches', case when coalesce((w->>'show_timings')::boolean, true) then (
      select coalesce(jsonb_agg(jsonb_build_object(
          'id', b.id, 'name', b.name, 'start_time', b.start_time, 'end_time', b.end_time, 'days', to_jsonb(b.days), 'gender', b.gender,
          'services', (select coalesce(jsonb_agg(coalesce(nullif(v.custom_name, ''), v.name) order by v.sort), '[]'::jsonb)
                       from public.services v where v.id = any (b.service_ids)))
        order by b.start_time, b.name), '[]'::jsonb)
      from public.batches b
      where b.studio_id = s.id and b.active
        and (b.end_date is null or b.end_date >= v_today)) else '[]'::jsonb end,
    'trainers', case when coalesce((w->>'show_trainers')::boolean, true) then (
      select coalesce(jsonb_agg(jsonb_build_object(
          'id', t.id, 'name', t.full_name, 'title', t.title, 'designation', t.designation, 'years_experience', t.years_experience,
          'star', t.star_trainer, 'photo_url', case when t.photo_url ~ '^https?://' then t.photo_url end,
          'services', (select coalesce(jsonb_agg(coalesce(nullif(v.custom_name, ''), v.name) order by v.sort), '[]'::jsonb)
                       from public.services v where v.id = any (t.service_ids)))
        order by t.star_trainer desc, t.years_experience desc nulls last, t.full_name), '[]'::jsonb)
      from public.staff t
      where t.studio_id = s.id and t.role = 'coach' and t.active and t.deleted_at is null and t.show_in_member_app) else '[]'::jsonb end,
    'results', case when coalesce((w->>'show_results')::boolean, true) then (
      select coalesce(jsonb_agg(jsonb_build_object(
          'id', r.id, 'client_name', r.client_name, 'image_url', r.image_url, 'period_value', r.period_value, 'period_unit', r.period_unit,
          'title', r.title, 'description', r.description,
          'trainer', (select t.full_name from public.staff t where t.id = r.trainer_id))
        order by r.created_at desc), '[]'::jsonb)
      from public.transformations r where r.studio_id = s.id and r.consent and r.show_in_app) else '[]'::jsonb end
  );
end $$;
revoke all on function public.site_info(text) from public;
grant execute on function public.site_info(text) to anon, authenticated;

-- The studio's public numbers, set once (the owner changes them in Settings › Website from here on).
update public.studios st set settings = jsonb_set(coalesce(st.settings, '{}'::jsonb), '{website}',
    coalesce(st.settings->'website', '{}'::jsonb) || '{"phone": "+919642467896", "whatsapp": "+919963547869"}'::jsonb)
where st.id = (select id from public.studios where active order by created_at limit 1)
  and st.name ilike 'Shaan%'
  and coalesce(st.settings->'website'->>'phone', '') = '';

-- ===== 20261121000024_ydl_parity.sql =====
-- Shaan Fitness app · 24. Matching YDL's own behaviour (live walk-through, 21 Nov 2026)
-- 1. Renewal follow-ups YDL creates by itself: 7 and 3 days before a plan ends, and on the day it ends.
-- 2. Check-out 90 minutes after check-in when nobody checks out (YDL does this; biometric devices only record entry),
--    so "present now" and the traffic numbers are right.
-- 3. Dashboard numbers YDL shows that we didn't: clients in today's traffic with an expired plan, a plan about to end
--    or a balance; yesterday's equivalents; today's check-ins by gender; how full the studio is; app installs share.
-- All of it runs from the hourly schedule (pg_cron) and is safe to run more than once.

-- ---------------------------------------------------------------------------
-- 1. Renewal follow-ups (YDL "System Generated")
-- ---------------------------------------------------------------------------
-- YDL's wording, exactly:
--   7 / 3 days before, at about 6 AM: "GYM Renewal Reminder - About to expire in 7 Days :<plan>, renewal due on dd-mm-yyyy"
--                                    (PT plans: "PT Renewal Reminder - …")
--   on the last day, just after midnight: "<plan>, renewal due on dd-mm-yyyy"
-- Expected date is the follow-up's day and the expected amount the client's last bill for that plan. Assigned to the
-- client rep. A plan the client has already renewed (a later plan of the same kind) gets none.
create or replace function app.renewal_follow_ups(p_studio uuid)
returns int language plpgsql security definer set search_path = '' as $$
declare
  v_tz text;
  v_today date;
  v_days int;
  v_type text;
  v_note text;
  v_at timestamptz;
  v_n int := 0;
  s record;
begin
  select coalesce(timezone, 'Asia/Kolkata') into v_tz from public.studios where id = p_studio;
  if v_tz is null then return 0; end if;
  v_today := (now() at time zone v_tz)::date;
  for s in
    select x.id, x.member_id, x.kind, x.end_date, x.total_amount, coalesce(x.client_rep_id, m.added_by, x.bill_rep_id) as rep, p.name as plan_name
    from public.subscriptions x
    join public.members m on m.id = x.member_id and m.deleted_at is null
    join public.plans p on p.id = x.plan_id
    where x.studio_id = p_studio and x.kind in ('gym', 'pt') and x.status = 'live' and x.deleted_at is null and x.cancelled_at is null
      and not x.mark_used and x.start_date <= v_today and (x.end_date - v_today) in (7, 3, 0)
      and not exists (select 1 from public.subscriptions n where n.member_id = x.member_id and n.kind = x.kind and n.id <> x.id
                        and n.status = 'live' and n.deleted_at is null and n.cancelled_at is null and n.end_date > x.end_date)
  loop
    if app.subscription_state((select y from public.subscriptions y where y.id = s.id)) not in ('active', 'frozen') then continue; end if;
    v_days := s.end_date - v_today;
    v_type := case s.kind when 'pt' then 'PT Renewal' else 'Membership Renewal' end;
    v_note := case when v_days = 0 then s.plan_name
                   else (case s.kind when 'pt' then 'PT' else 'GYM' end) || ' Renewal Reminder - About to expire in ' || v_days || ' Days :' || s.plan_name end
              || ', renewal due on ' || to_char(s.end_date, 'DD-MM-YYYY');
    -- Once per plan and day, whatever happened to it since (answered ones aren't made again).
    if exists (select 1 from public.follow_ups f where f.subscription_id = s.id and f.source = 'system' and f.type = v_type
                 and (f.due_at at time zone v_tz)::date = v_today) then continue; end if;
    v_at := (v_today + case when v_days = 0 then time '00:15' else time '06:00' end) at time zone v_tz;
    begin
      insert into public.follow_ups (studio_id, member_id, type, due_at, assigned_to, status, expected_date, expected_amount,
                                     contact_type, notes, subscription_id, source)
      values (p_studio, s.member_id, v_type, v_at, s.rep, 'open', v_today, s.total_amount, 'Phone', v_note, s.id, 'system');
      v_n := v_n + 1;
    exception when unique_violation then null;   -- the client already has an open follow-up of this type today
    end;
  end loop;
  return v_n;
end $$;

-- Renewing closes the reminders of the plan it renews (YDL stops reminding once the client has renewed).
create or replace function app.close_renewal_follow_ups()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.kind in ('gym', 'pt') and new.status = 'live' and new.deleted_at is null and new.cancelled_at is null then
    update public.follow_ups f set status = 'successful', response = 'Renewed', response_kind = 'successful', responded_at = now()
    where f.member_id = new.member_id and f.source = 'system' and f.status = 'open'
      and f.type = case new.kind when 'pt' then 'PT Renewal' else 'Membership Renewal' end
      and f.subscription_id is distinct from new.id
      and exists (select 1 from public.subscriptions o where o.id = f.subscription_id and o.kind = new.kind and o.end_date < new.end_date);
  end if;
  return null;
end $$;
drop trigger if exists subscriptions_close_renewal_follow_ups on public.subscriptions;
create trigger subscriptions_close_renewal_follow_ups after insert on public.subscriptions
  for each row execute function app.close_renewal_follow_ups();

-- ---------------------------------------------------------------------------
-- 2. Automatic check-out (YDL: 90 minutes after check-in)
-- ---------------------------------------------------------------------------
-- Fitness Center Settings › auto_checkout_minutes changes it; 0 turns it off.
create or replace function app.auto_checkout_minutes(p_studio uuid)
returns int language sql stable security definer set search_path = '' as $$
  select coalesce((select nullif(s.settings->>'auto_checkout_minutes', '')::int from public.studios s where s.id = p_studio), 90);
$$;

create or replace function app.auto_checkout(p_studio uuid)
returns int language plpgsql security definer set search_path = '' as $$
declare v_min int := app.auto_checkout_minutes(p_studio); v_n int;
begin
  if v_min <= 0 then return 0; end if;
  update public.attendance a set check_out = a.check_in + make_interval(mins => v_min)
  where a.studio_id = p_studio and a.status = 'present' and a.check_out is null
    and a.check_in < now() - make_interval(mins => v_min);
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- In the studio now: checked in, not checked out, and within the automatic check-out time.
create or replace function app.is_inside(a public.attendance)
returns boolean language sql stable security definer set search_path = '' as $$
  select a.status = 'present' and a.check_out is null and a.date = app.today(a.studio_id)
    and (app.auto_checkout_minutes(a.studio_id) <= 0 or a.check_in > now() - make_interval(mins => app.auto_checkout_minutes(a.studio_id)));
$$;

-- ---------------------------------------------------------------------------
-- 3. The hourly schedule runs these too
-- ---------------------------------------------------------------------------
create or replace function app.run_message_schedule(p_hour int default null)
returns int language plpgsql security definer set search_path = '' as $$
declare s record; v_hour int; v_n int := 0; k text;
begin
  for s in select id, coalesce(timezone, 'Asia/Kolkata') as tz from public.studios where active loop
    v_hour := coalesce(p_hour, extract(hour from now() at time zone s.tz)::int);
    perform app.auto_checkout(s.id);
    perform app.renewal_follow_ups(s.id);
    for k in select unnest(case v_hour when 4 then array['birthday'] when 5 then array['balance_due'] when 6 then array['before_expiry']
                                       when 7 then array['after_expiry'] when 8 then array['on_expiry', 'irregular'] else array[]::text[] end) loop
      v_n := v_n + app.queue_scheduled(s.id, k);
    end loop;
    -- Auto Resend: failed messages are retried a few hours later, up to three times.
    if coalesce((app.whatsapp_setting(s.id, 'auto_resend') #>> '{}')::boolean, false) then
      update public.messages set status = 'queued', send_after = now(), error = null
      where studio_id = s.id and channel = 'whatsapp' and status = 'failed' and attempts < 3 and created_at > now() - interval '2 days'
        and coalesce(sent_at, created_at) < now() - interval '2 hours';
    end if;
  end loop;
  return v_n;
end $$;

-- ---------------------------------------------------------------------------
-- 4. Dashboard numbers, as YDL counts them
-- ---------------------------------------------------------------------------
create or replace function public.dashboard_summary(p_studio uuid)
returns jsonb language sql stable security invoker set search_path = '' as $$
  with d as (select app.today(p_studio) as today,
                    coalesce((select (s.settings->>'about_to_expire_days')::int from public.studios s where s.id = p_studio), 7) as soon,
                    (select s.capacity from public.studios s where s.id = p_studio) as capacity),
  pay as (
    select x.receipt_date, x.amount from public.payments x
    where x.studio_id = p_studio and x.kind = 'payment' and x.status = 'paid'
  ),
  subs as (
    select s.*, app.subscription_state(s) as st from public.subscriptions s
    where s.studio_id = p_studio and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
  ),
  bal as (
    select o.member_id, o.balance_amount, o.state from public.subscription_overview o
    where o.studio_id = p_studio and o.state not in ('deleted', 'cancelled', 'transferred', 'upgraded', 'downgraded')
  ),
  latest as (   -- each member's latest gym / PT subscription
    select distinct on (s.member_id, s.kind) s.member_id, s.kind, s.st, s.end_date
    from subs s where s.kind in ('gym', 'pt')
    order by s.member_id, s.kind, s.end_date desc
  ),
  live as (     -- members with a running gym / PT plan
    select distinct member_id from subs where kind in ('gym', 'pt') and st in ('active', 'frozen')
  ),
  soon as (     -- … ending within the "about to expire" days
    select distinct s.member_id from subs s, d where s.kind in ('gym', 'pt') and s.st in ('active', 'frozen') and s.end_date between d.today and d.today + d.soon
  ),
  owing as (select distinct member_id from bal where balance_amount > 0),
  had as (select distinct member_id from latest),
  -- YDL "current traffic": clients who checked in today; and yesterday's, for the quick links
  t_today as (select distinct a.member_id from public.attendance a, d where a.studio_id = p_studio and a.date = d.today and a.status = 'present'),
  t_yday as (select distinct a.member_id from public.attendance a, d where a.studio_id = p_studio and a.date = d.today - 1 and a.status = 'present'),
  inside as (select count(*) as n from public.attendance a where a.studio_id = p_studio and app.is_inside(a))
  select jsonb_build_object(
    'today', (select today from d),
    'today_collection', (select coalesce(sum(amount), 0) from pay, d where receipt_date = d.today),
    'month_collection', (select coalesce(sum(amount), 0) from pay, d where receipt_date >= date_trunc('month', d.today)::date and receipt_date <= d.today),
    'year_collection', (select coalesce(sum(amount), 0) from pay, d where receipt_date >= date_trunc('year', d.today)::date and receipt_date <= d.today),
    'balance_amount', (select coalesce(sum(balance_amount), 0) from bal),
    'balance_clients', (select count(*) from owing),
    'active_gym', (select count(*) from subs where kind = 'gym' and st in ('active', 'frozen')),
    -- YDL counts every subscription in status "Expired": ended and not renewed (a renewed one is "Used")
    'expired_gym', (select count(*) from subs s where s.kind = 'gym' and s.st = 'expired' and not exists (
                      select 1 from public.subscriptions r where r.member_id = s.member_id and r.kind = s.kind and r.id <> s.id
                        and r.start_date > s.start_date and r.deleted_at is null and r.cancelled_at is null)),
    'active_pt', (select count(*) from subs where kind = 'pt' and st in ('active', 'frozen')),
    'expired_pt', (select count(*) from subs s where s.kind = 'pt' and s.st = 'expired' and not exists (
                      select 1 from public.subscriptions r where r.member_id = s.member_id and r.kind = s.kind and r.id <> s.id
                        and r.start_date > s.start_date and r.deleted_at is null and r.cancelled_at is null)),
    'open_enquiries', (select count(*) from public.members m where m.studio_id = p_studio and m.kind = 'enquiry'
                         and m.lead_status = 'open' and m.active and m.deleted_at is null),
    'active_members', (select count(*) from live),
    'members_total', (select count(*) from public.members m where m.studio_id = p_studio and m.kind = 'member' and m.deleted_at is null),
    'present_checkins', (select n from inside),
    'checkins_today', (select count(*) from t_today),
    'capacity', (select capacity from d),
    'checkins_men', (select count(*) from t_today t join public.members m on m.id = t.member_id where m.gender = 'male'),
    'checkins_women', (select count(*) from t_today t join public.members m on m.id = t.member_id where m.gender = 'female'),
    'checkins_other', (select count(*) from t_today t join public.members m on m.id = t.member_id where m.gender = 'other'),
    'checkins_unknown', (select count(*) from t_today t join public.members m on m.id = t.member_id where m.gender is null),
    'app_installs', (select count(*) from public.members m where m.studio_id = p_studio and m.deleted_at is null
                       and (m.user_id is not null or m.app_installed_at is not null)),
    -- the three alerts at the top: clients in today's traffic
    'present_expired', (select count(*) from t_today t where t.member_id in (select member_id from had) and t.member_id not in (select member_id from live)),
    'present_about', (select count(*) from t_today t where t.member_id in (select member_id from soon)),
    'present_balance', (select count(*) from t_today t where t.member_id in (select member_id from owing)),
    -- quick links: yesterday's traffic
    'yesterday_expired', (select count(*) from t_yday t where t.member_id in (select member_id from had) and t.member_id not in (select member_id from live)),
    'yesterday_balance', (select count(*) from t_yday t where t.member_id in (select member_id from owing)),
    -- kept for the registers' links
    'expired_recent', (select count(distinct l.member_id) from latest l, d where l.st = 'expired' and l.end_date >= d.today - 30
                         and l.member_id not in (select member_id from live)),
    'about_to_expire', (select count(*) from soon)
  );
$$;

revoke all on function app.renewal_follow_ups(uuid), app.auto_checkout(uuid) from public, anon, authenticated;
grant execute on function app.renewal_follow_ups(uuid), app.auto_checkout(uuid) to service_role;
grant execute on function app.auto_checkout_minutes(uuid), app.is_inside(public.attendance) to authenticated, service_role;
-- No app.apply_grants() here: it would take away the website's public (anon) functions added since.

-- ===== 20261121000025_device_push.sql =====
-- Shaan Fitness app · 25. The biometric device talks to the app directly
-- The studio's eSSL device (ZKTeco "push" / ADMS protocol) sends its punches to www.shaanfitness.com/iclock/…
-- instead of YDL's eTime server. The website's edge worker (public/_worker.js) passes each request to the four
-- functions here, which:
--   • turn punches into check-ins (and check-outs), exactly like a check-in at the desk;
--   • keep a copy of the users and fingerprint templates the device holds;
--   • hand the device its queued commands (add, block, unblock, delete, restart, clear logs) and record the results;
--   • every morning, block members whose membership ended and let renewed members back in (YDL ran this at 5:36 AM).
-- Blocking removes the member from the device, so it is only done when the app holds their fingerprint templates:
-- unblocking puts the member and their fingerprints back, and nobody has to enrol again.
-- Only devices added in Fitness Center › Biometric Manager (by serial number) are listened to.

-- ---------------------------------------------------------------------------
-- 1. Biometric codes are text (YDL uses the mobile number, which doesn't fit an integer)
-- ---------------------------------------------------------------------------
do $$ declare v_def text; begin
  if (select format_type(atttypid, atttypmod) from pg_attribute where attrelid = 'public.members'::regclass and attname = 'biometric_code') = 'integer' then
    v_def := pg_get_viewdef('public.member_overview'::regclass, true);
    drop view public.member_overview;
    alter table public.members alter column biometric_code type text using biometric_code::text;
    execute 'create view public.member_overview with (security_invoker = true) as ' || v_def;
    grant select, insert, update, delete on public.member_overview to authenticated;
    grant all on public.member_overview to service_role;
  end if;
end $$;
-- The YDL import keeps the code as it is (it cast it to an integer).
do $$ declare v text := pg_get_functiondef('app.import_member_row(uuid, jsonb)'::regprocedure); begin
  if position('nullif(v_bio, '''')::int' in v) > 0 then execute replace(v, 'nullif(v_bio, '''')::int', 'nullif(v_bio, '''')'); end if;
end $$;
alter table public.staff add column if not exists biometric_code text;

-- ---------------------------------------------------------------------------
-- 2. What the app knows about each device
-- ---------------------------------------------------------------------------
alter table public.biometric_devices
  add column if not exists last_seen_at timestamptz,
  add column if not exists connected_at timestamptz,   -- its first call here: the switch from YDL
  add column if not exists push_version text,
  add column if not exists info jsonb not null default '{}',
  add column if not exists att_stamp text,
  add column if not exists op_stamp text,
  add column if not exists command_style text not null default 'modern' check (command_style in ('modern', 'legacy'));

-- Users the device holds (from its uploads), with their fingerprint templates, so a blocked member can be put back.
create table if not exists public.device_users (
  device_id uuid not null references public.biometric_devices(id) on delete cascade,
  studio_id uuid not null references public.studios(id) on delete cascade,
  pin text not null,
  name text,
  card text,
  privilege int,
  fingers jsonb not null default '{}',          -- {"<FID>": {"size": n, "valid": 1, "tmp": "…"}}
  on_device boolean not null default true,       -- false after the app removed (blocked) them
  blocked boolean not null default false,
  updated_at timestamptz not null default now(),
  primary key (device_id, pin)
);

-- Every punch as the device sent it, and what the app made of it.
create table if not exists public.device_punches (
  id bigint generated always as identity primary key,
  studio_id uuid not null references public.studios(id) on delete cascade,
  device_id uuid not null references public.biometric_devices(id) on delete cascade,
  pin text not null,
  punched_at timestamptz not null,
  status int,
  verify int,
  member_id uuid references public.members(id) on delete set null,
  staff_id uuid references public.staff(id) on delete set null,
  result text not null check (result in ('check_in', 'check_out', 'repeat', 'unknown', 'before_switch', 'staff_in', 'staff_out')),
  created_at timestamptz not null default now(),
  unique (device_id, pin, punched_at)
);
create index if not exists device_punches_studio_idx on public.device_punches (studio_id, punched_at desc);

-- Devices that called in without being added in the Biometric Manager (shown there, so the owner can add them).
create table if not exists public.device_unknown (
  serial text primary key,
  first_seen_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  hits int not null default 1
);

-- Commands carry a number for the device ("C:<no>:…"), the line sent, and when it went and came back.
create sequence if not exists app.device_command_no;
alter table public.device_commands
  add column if not exists cmd_no bigint not null default nextval('app.device_command_no'),
  add column if not exists line text,
  add column if not exists sent_at timestamptz,
  add column if not exists done_at timestamptz,
  add column if not exists return_code int;
alter table public.device_operations
  add column if not exists cmd_no bigint not null default nextval('app.device_command_no'),
  add column if not exists sent_at timestamptz,
  add column if not exists done_at timestamptz,
  add column if not exists return_code int;
do $$ begin
  alter table public.device_commands drop constraint if exists device_commands_command_check;
  alter table public.device_commands add constraint device_commands_command_check
    check (command in ('add', 're_add', 'block', 'unblock', 'delete', 'sync', 'update_expiry', 'fingers'));
end $$;
create index if not exists device_commands_no_idx on public.device_commands (cmd_no);
create index if not exists device_operations_no_idx on public.device_operations (cmd_no);

-- Fills who added a command or a document. Each table is checked on its own: a check like
-- "tg_table_name = 'member_documents' and new.uploaded_by is null" fails on a table without that column, which
-- stopped every device command from being saved.
create or replace function app.fill_by_staff()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_table_name = 'member_documents' then
    if new.uploaded_by is null then new.uploaded_by = app.my_staff_id(new.studio_id); end if;
  elsif tg_table_name = 'device_commands' then
    if new.created_by is null then new.created_by = app.my_staff_id(new.studio_id); end if;
  end if;
  return new;
end $$;

-- A command without a device goes to the studio's (first active) device.
create or replace function app.device_command_fill()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.device_id is null then
    select id into new.device_id from public.biometric_devices where studio_id = new.studio_id and active order by created_at limit 1;
  end if;
  -- The code is always the person's code on the device (the profile shows the mobile number with +91 and spaces).
  if new.member_id is not null then
    select app.device_pin(m) into new.biometric_code from public.members m where m.id = new.member_id;
  elsif new.staff_id is not null then
    select coalesce(nullif(trim(s.biometric_code), ''), nullif(right(regexp_replace(coalesce(s.phone, ''), '\D', '', 'g'), 10), ''))
      into new.biometric_code from public.staff s where s.id = new.staff_id;
  end if;
  return new;
end $$;

alter table public.device_users enable row level security;
alter table public.device_punches enable row level security;
alter table public.device_unknown enable row level security;
drop policy if exists device_users_read on public.device_users;
create policy device_users_read on public.device_users for select to authenticated using (app.can(studio_id, 'biometric'));
drop policy if exists device_punches_read on public.device_punches;
create policy device_punches_read on public.device_punches for select to authenticated using (app.is_desk(studio_id));
drop policy if exists device_unknown_read on public.device_unknown;
create policy device_unknown_read on public.device_unknown for select to authenticated
  using (exists (select 1 from public.staff s where s.user_id = auth.uid() and s.role = 'owner'));
grant select on public.device_users, public.device_punches, public.device_unknown to authenticated;
grant all on public.device_users, public.device_punches, public.device_unknown to service_role;

-- ---------------------------------------------------------------------------
-- 3. Codes: a member's code on the device is their biometric code, or their 10-digit mobile number (as in YDL)
-- ---------------------------------------------------------------------------
create or replace function app.device_pin(m public.members)
returns text language sql immutable set search_path = '' as $$
  select coalesce(nullif(trim(m.biometric_code), ''), nullif(right(regexp_replace(coalesce(m.phone, ''), '\D', '', 'g'), 10), ''));
$$;

drop trigger if exists device_commands_target on public.device_commands;
create trigger device_commands_target before insert on public.device_commands for each row execute function app.device_command_fill();

-- Names on the device: plain letters, at most 24 characters (the device's limit).
create or replace function app.device_name(p text)
returns text language sql immutable set search_path = '' as $$
  select left(trim(regexp_replace(translate(coalesce(p, ''), E'\t\r\n', '   '), '[^A-Za-z0-9 .\-]', '', 'g')), 24);
$$;

create or replace function app.device_by_serial(p_serial text)
returns public.biometric_devices language sql stable security definer set search_path = '' as $$
  select d from public.biometric_devices d where upper(trim(d.serial)) = upper(trim(p_serial)) and d.active order by d.created_at limit 1;
$$;

-- key=value pairs separated by tabs (the device's format)
create or replace function app.device_kv(p_line text)
returns jsonb language sql immutable set search_path = '' as $$
  select coalesce(jsonb_object_agg(split_part(kv, '=', 1), substr(kv, length(split_part(kv, '=', 1)) + 2)), '{}')
  from unnest(string_to_array(p_line, E'\t')) kv where position('=' in kv) > 0;
$$;

-- ---------------------------------------------------------------------------
-- 4. The device says hello (GET /iclock/cdata?options=all): its settings for talking to the app
-- ---------------------------------------------------------------------------
create or replace function public.device_hello(p_serial text, p_query jsonb default '{}')
returns text language plpgsql security definer set search_path = '' as $$
declare d public.biometric_devices := app.device_by_serial(p_serial);
begin
  if d.id is null then
    -- Only what looks like a device serial is listed, and only the 30 latest (anyone can call this address).
    if trim(coalesce(p_serial, '')) ~ '^[A-Za-z0-9_-]{4,40}$' then
      insert into public.device_unknown (serial) values (trim(p_serial))
      on conflict (serial) do update set last_seen_at = now(), hits = public.device_unknown.hits + 1;
      delete from public.device_unknown where serial not in (select serial from public.device_unknown order by last_seen_at desc limit 30);
    end if;
    return null;
  end if;
  update public.biometric_devices set last_seen_at = now(), connected_at = coalesce(connected_at, now()),
    push_version = coalesce(nullif(p_query->>'pushver', ''), push_version),
    info = info || jsonb_strip_nulls(jsonb_build_object('language', p_query->>'language', 'options', p_query->>'options'))
  where id = d.id;
  return concat_ws(E'\n',
    'GET OPTION FROM: ' || trim(p_serial),
    'ATTLOGStamp=' || coalesce(d.att_stamp, '0'),
    'OPERLOGStamp=' || coalesce(d.op_stamp, '0'),
    'ATTPHOTOStamp=None',
    'ErrorDelay=30',
    'Delay=10',
    'TransTimes=00:00;14:05',
    'TransInterval=1',
    'TransFlag=TransData AttLog OpLog EnrollUser ChgUser EnrollFP ChgFP',
    'Realtime=1',
    'Encrypt=None') || E'\n';
end $$;

-- ---------------------------------------------------------------------------
-- 5. A punch becomes a check-in, a check-out, or nothing (a repeat), following the biometric settings
-- ---------------------------------------------------------------------------
create or replace function app.device_punch(d public.biometric_devices, p_pin text, p_at timestamptz, p_status int, p_verify int)
returns text language plpgsql security definer set search_path = '' as $$
declare
  v_tz text; v_date date; v_member uuid; v_staff uuid; v_open public.attendance; v_sopen public.staff_attendance;
  v_set jsonb; v_min int; v_out boolean; v_result text;
begin
  select coalesce(timezone, 'Asia/Kolkata'), coalesce(settings->'biometric', '{}') into v_tz, v_set from public.studios where id = d.studio_id;
  v_date := (p_at at time zone v_tz)::date;
  v_min := coalesce(nullif(v_set->>'checkout_minutes', '')::int, 90);
  v_out := coalesce((v_set->>'record_customer_checkout')::boolean, false);
  select m.id into v_member from public.members m
  where m.studio_id = d.studio_id and m.deleted_at is null and app.device_pin(m) = p_pin
  order by (m.kind = 'member') desc, m.created_at limit 1;
  if v_member is null then
    select s.id into v_staff from public.staff s
    where s.studio_id = d.studio_id and coalesce(nullif(trim(s.biometric_code), ''), right(regexp_replace(coalesce(s.phone, ''), '\D', '', 'g'), 10)) = p_pin
    limit 1;
  end if;

  -- The device sends everything it stored. Punches from before the day it was switched here (YDL already had them) are
  -- kept for reference; from that day on they check clients in, so the switch day's morning is counted too.
  if p_at < (date_trunc('day', coalesce(d.connected_at, now()) at time zone v_tz) at time zone v_tz) then
    v_result := 'before_switch';
  elsif v_member is not null then
    select * into v_open from public.attendance a
    where a.member_id = v_member and a.date = v_date and a.status = 'present' and a.check_in <= p_at
    order by a.check_in desc limit 1;
    if v_open.id is not null and v_open.check_out is null and p_at < v_open.check_in + make_interval(mins => v_min) then
      -- inside the session: a check-out when the studio records them, otherwise a repeat (a second try at the reader)
      if v_out and p_at > v_open.check_in + interval '2 minutes' then
        update public.attendance set check_out = p_at where id = v_open.id;
        v_result := 'check_out';
      else
        v_result := 'repeat';
      end if;
    elsif v_open.id is not null and p_at < v_open.check_in + interval '2 minutes' then
      v_result := 'repeat';
    else
      begin
        insert into public.attendance (studio_id, member_id, date, check_in, source, status)
        values (d.studio_id, v_member, v_date, p_at, 'biometric', 'present');
        v_result := 'check_in';
      exception when unique_violation then v_result := 'repeat';   -- already in that batch today
      end;
    end if;
  elsif v_staff is not null then
    select * into v_sopen from public.staff_attendance a where a.staff_id = v_staff and a.date = v_date and a.check_out is null
    order by a.check_in desc limit 1;
    if v_sopen.id is not null and p_at > v_sopen.check_in + interval '2 minutes' then
      update public.staff_attendance set check_out = p_at where id = v_sopen.id;
      v_result := 'staff_out';
    elsif v_sopen.id is not null then
      v_result := 'repeat';
    else
      insert into public.staff_attendance (studio_id, staff_id, date, check_in, source) values (d.studio_id, v_staff, v_date, p_at, 'biometric');
      v_result := 'staff_in';
    end if;
  else
    v_result := 'unknown';
  end if;

  insert into public.device_punches (studio_id, device_id, pin, punched_at, status, verify, member_id, staff_id, result)
  values (d.studio_id, d.id, p_pin, p_at, p_status, p_verify, v_member, v_staff, v_result)
  on conflict (device_id, pin, punched_at) do nothing;
  return v_result;
end $$;

-- ---------------------------------------------------------------------------
-- 6. The device uploads (POST /iclock/cdata?table=ATTLOG|OPERLOG|…)
-- ---------------------------------------------------------------------------
create or replace function public.device_upload(p_serial text, p_table text, p_body text, p_stamp text default null)
returns text language plpgsql security definer set search_path = '' as $$
declare
  d public.biometric_devices := app.device_by_serial(p_serial);
  v_tz text; v_line text; v_f text[]; v_at timestamptz; v_n int := 0; v_kv jsonb; v_pin text;
begin
  if d.id is null then perform public.device_hello(p_serial); return 'OK'; end if;
  if length(coalesce(p_body, '')) > 4000000 then raise exception 'Upload too large'; end if;
  select coalesce(timezone, 'Asia/Kolkata') into v_tz from public.studios where id = d.studio_id;
  update public.biometric_devices set last_seen_at = now(), connected_at = coalesce(connected_at, now()) where id = d.id
  returning connected_at into d.connected_at;

  if upper(p_table) = 'ATTLOG' then
    foreach v_line in array string_to_array(replace(coalesce(p_body, ''), E'\r', ''), E'\n') loop
      continue when trim(v_line) = '';
      v_f := string_to_array(v_line, E'\t');
      continue when coalesce(array_length(v_f, 1), 0) < 2 or trim(v_f[1]) = '';
      begin
        v_at := (trim(v_f[2]))::timestamp at time zone v_tz;     -- the device's clock is studio time
      exception when others then continue;
      end;
      continue when v_at > now() + interval '1 day';
      continue when exists (select 1 from public.device_punches p where p.device_id = d.id and p.pin = trim(v_f[1]) and p.punched_at = v_at);
      perform app.device_punch(d, trim(v_f[1]), v_at, nullif(trim(coalesce(v_f[3], '')), '')::int, nullif(trim(coalesce(v_f[4], '')), '')::int);
      v_n := v_n + 1;
    end loop;
    if p_stamp is not null then update public.biometric_devices set att_stamp = left(p_stamp, 40) where id = d.id; end if;

  elsif upper(p_table) = 'OPERLOG' then
    foreach v_line in array string_to_array(replace(coalesce(p_body, ''), E'\r', ''), E'\n') loop
      continue when trim(v_line) = '';
      v_n := v_n + 1;
      if v_line like 'USER %' or (v_line like 'PIN=%' and v_line like '%Name=%') then
        v_kv := app.device_kv(regexp_replace(v_line, '^USER ', ''));
        v_pin := trim(v_kv->>'PIN');
        continue when coalesce(v_pin, '') = '';
        insert into public.device_users (device_id, studio_id, pin, name, card, privilege, on_device, updated_at)
        values (d.id, d.studio_id, v_pin, nullif(v_kv->>'Name', ''), nullif(v_kv->>'Card', ''), nullif(v_kv->>'Pri', '')::int, true, now())
        on conflict (device_id, pin) do update set name = excluded.name, card = excluded.card, privilege = excluded.privilege, on_device = true, updated_at = now();
      elsif v_line like 'FP %' then
        v_kv := app.device_kv(regexp_replace(v_line, '^FP ', ''));
        v_pin := trim(v_kv->>'PIN');
        continue when coalesce(v_pin, '') = '' or coalesce(v_kv->>'TMP', '') = '';
        insert into public.device_users (device_id, studio_id, pin, fingers, updated_at)
        values (d.id, d.studio_id, v_pin, jsonb_build_object(coalesce(v_kv->>'FID', '0'),
          jsonb_build_object('size', v_kv->>'Size', 'valid', coalesce(v_kv->>'Valid', '1'), 'tmp', v_kv->>'TMP')), now())
        on conflict (device_id, pin) do update set fingers = public.device_users.fingers || excluded.fingers, updated_at = now();
      end if;   -- OPLOG lines (menu use, enrolments) need nothing
    end loop;
    if p_stamp is not null then update public.biometric_devices set op_stamp = left(p_stamp, 40) where id = d.id; end if;
  end if;      -- photos and other tables: accepted, not kept
  return 'OK: ' || v_n;
end $$;

-- ---------------------------------------------------------------------------
-- 7. Commands for the device (GET /iclock/getrequest), and what it did with them (POST /iclock/devicecmd)
-- ---------------------------------------------------------------------------
create or replace function app.device_command_lines(d public.biometric_devices, c public.device_commands)
returns text[] language plpgsql stable security definer set search_path = '' as $$
declare
  v_pin text := nullif(trim(c.biometric_code), '');
  v_name text; v_card text; u public.device_users; v_lines text[] := '{}'; f record; v_legacy boolean := d.command_style = 'legacy';
  v_user text;
begin
  if v_pin is null then return '{}'; end if;
  select app.device_name(coalesce(m.full_name, m.first_name)) into v_name from public.members m where m.id = c.member_id;
  if v_name is null then select app.device_name(s.first_name || ' ' || coalesce(s.last_name, '')) into v_name from public.staff s where s.id = c.staff_id; end if;
  v_card := coalesce(nullif(regexp_replace(coalesce(c.rfid, ''), '\D', '', 'g'), ''), '');
  select * into u from public.device_users where device_id = d.id and pin = v_pin;
  v_user := case when v_legacy
    then format(E'DATA USER PIN=%s\tName=%s\tPri=0\tPasswd=\tCard=%s\tGrp=1\tTZ=0000000000000000', v_pin, coalesce(v_name, ''), coalesce(nullif(v_card, ''), u.card, ''))
    else format(E'DATA UPDATE USERINFO PIN=%s\tName=%s\tPri=0\tPasswd=\tCard=%s\tGrp=1\tTZ=0000000000000000\tVerify=0\tViceCard=', v_pin, coalesce(v_name, ''), coalesce(nullif(v_card, ''), u.card, '')) end;
  if c.command in ('add', 'sync', 'update_expiry') then
    v_lines := array[v_user];
  elsif c.command in ('re_add', 'unblock', 'fingers') then
    if c.command <> 'fingers' then v_lines := array[v_user]; end if;
    for f in select key as fid, value as fp from jsonb_each(coalesce(u.fingers, '{}')) loop
      v_lines := v_lines || case when v_legacy
        then format(E'DATA FP PIN=%s\tFID=%s\tSize=%s\tValid=%s\tTMP=%s', v_pin, f.fid, f.fp->>'size', coalesce(f.fp->>'valid', '1'), f.fp->>'tmp')
        else format(E'DATA UPDATE FINGERTMP PIN=%s\tFID=%s\tSize=%s\tValid=%s\tTMP=%s', v_pin, f.fid, f.fp->>'size', coalesce(f.fp->>'valid', '1'), f.fp->>'tmp') end;
    end loop;
  elsif c.command in ('block', 'delete') then
    v_lines := array[case when v_legacy then 'DATA DEL_USER PIN=' || v_pin else 'DATA DELETE USERINFO PIN=' || v_pin end];
  end if;
  return v_lines;
end $$;

create or replace function public.device_poll(p_serial text, p_query jsonb default '{}')
returns text language plpgsql security definer set search_path = '' as $$
declare
  d public.biometric_devices := app.device_by_serial(p_serial);
  v_out text[] := '{}'; c public.device_commands; o public.device_operations; v_lines text[]; v_i int; v_count int := 0;
begin
  if d.id is null then perform public.device_hello(p_serial); return 'OK'; end if;
  update public.biometric_devices set last_seen_at = now(), connected_at = coalesce(connected_at, now()),
    info = info || jsonb_strip_nulls(jsonb_build_object('info', nullif(p_query->>'INFO', '')))
  where id = d.id;
  -- Device-wide operations first (restart, clear logs, …)
  for o in select * from public.device_operations where device_id = d.id and status = 'queued' order by created_at limit 5 loop
    if o.operation = 'unblock_active' then
      -- every member with a running membership who the app had blocked gets an unblock command
      insert into public.device_commands (studio_id, device_id, member_id, command, biometric_code)
      select d.studio_id, d.id, m.id, 'unblock', app.device_pin(m)
      from public.device_users u join public.members m on m.studio_id = d.studio_id and m.deleted_at is null and app.device_pin(m) = u.pin
      where u.device_id = d.id and u.blocked and app.member_has_access(m.id);
      update public.device_operations set status = 'done', sent_at = now(), done_at = now(), result = 'Unblock commands queued' where id = o.id;
    elsif o.operation = 'reset_op_stamp' then
      update public.biometric_devices set op_stamp = '0', att_stamp = coalesce(att_stamp, '0') where id = d.id;
      v_out := v_out || ('C:' || o.cmd_no || ':CHECK');
      update public.device_operations set status = 'sent', sent_at = now() where id = o.id;
    else
      v_out := v_out || ('C:' || o.cmd_no || ':' || case o.operation when 'restart' then 'REBOOT' when 'clear_logs' then 'CLEAR LOG' end);
      update public.device_operations set status = 'sent', sent_at = now() where id = o.id;
    end if;
  end loop;
  -- Then member and staff commands, a few at a time (each may be several lines: the user, then each finger)
  for c in select * from public.device_commands where device_id = d.id and status = 'queued' order by created_at limit 10 loop
    v_lines := app.device_command_lines(d, c);
    if coalesce(array_length(v_lines, 1), 0) = 0 then
      update public.device_commands set status = 'failed', done_at = now(),
        result = case when c.biometric_code is null then 'No biometric code or mobile number for this person' else 'Nothing to send' end
      where id = c.id;
      continue;
    end if;
    -- Blocking removes the person from the device: only when their fingerprints are kept here, so they can come back.
    if c.command = 'block' and not exists (select 1 from public.device_users u where u.device_id = d.id and u.pin = c.biometric_code and u.fingers <> '{}') then
      update public.device_commands set status = 'failed', done_at = now(),
        result = 'Not blocked: the device hasn''t sent this person''s fingerprints yet, so they couldn''t be put back later'
      where id = c.id;
      continue;
    end if;
    for v_i in 1 .. array_length(v_lines, 1) loop
      -- each line gets its own number: the command's number, then .1, .2 … for the fingers
      v_out := v_out || ('C:' || c.cmd_no || case when v_i > 1 then '.' || (v_i - 1) else '' end || ':' || v_lines[v_i]);
    end loop;
    update public.device_commands set status = 'sent', sent_at = now(), line = left(array_to_string(v_lines, E'\n'), 2000) where id = c.id;
    v_count := v_count + 1;
    exit when array_length(v_out, 1) >= 12;
  end loop;
  if coalesce(array_length(v_out, 1), 0) = 0 then return 'OK'; end if;
  return array_to_string(v_out, E'\n') || E'\n';
end $$;

-- "ID=<no>&Return=<code>&CMD=<name>" lines. 0 is success; a negative code is an error.
create or replace function public.device_report(p_serial text, p_body text)
returns text language plpgsql security definer set search_path = '' as $$
declare
  d public.biometric_devices := app.device_by_serial(p_serial);
  v_line text; v_kv jsonb; v_id text; v_no bigint; v_part int; v_ret int; c public.device_commands;
begin
  if d.id is null then return 'OK'; end if;
  update public.biometric_devices set last_seen_at = now(), connected_at = coalesce(connected_at, now()) where id = d.id;
  foreach v_line in array string_to_array(replace(coalesce(p_body, ''), E'\r', ''), E'\n') loop
    continue when trim(v_line) = '';
    select coalesce(jsonb_object_agg(split_part(kv, '=', 1), substr(kv, length(split_part(kv, '=', 1)) + 2)), '{}') into v_kv
    from unnest(string_to_array(v_line, '&')) kv;
    v_id := v_kv->>'ID';
    continue when v_id is null or v_id !~ '^\d+(\.\d+)?$';
    v_no := split_part(v_id, '.', 1)::bigint;
    v_part := coalesce(nullif(split_part(v_id, '.', 2), '')::int, 0);
    v_ret := coalesce(nullif(v_kv->>'Return', '')::int, 0);
    update public.device_operations set status = case when v_ret >= 0 then 'done' else 'failed' end, done_at = now(), return_code = v_ret,
      result = case when v_ret >= 0 then 'Done on the device' else 'The device answered ' || v_ret end
    where device_id = d.id and cmd_no = v_no and status = 'sent';
    select * into c from public.device_commands where device_id = d.id and cmd_no = v_no;
    continue when c.id is null;
    if v_ret < 0 and v_part = 0 and d.command_style = 'modern' and c.command <> 'fingers' and v_ret in (-1, -1002, -1004) then
      -- The device doesn't know the newer command words: switch it to the older ones and send this again.
      update public.biometric_devices set command_style = 'legacy' where id = d.id;
      d.command_style := 'legacy';
      update public.device_commands set status = 'queued', sent_at = null, result = 'Sending again in the older command format' where id = c.id;
      continue;
    end if;
    if v_part = 0 then
      update public.device_commands set status = case when v_ret >= 0 then 'done' else 'failed' end, done_at = now(), return_code = v_ret,
        result = case when v_ret >= 0 then 'Done on the device' else 'The device answered ' || v_ret end
      where id = c.id;
      if v_ret >= 0 then
        update public.device_users set
          blocked = case c.command when 'block' then true when 'unblock' then false else blocked end,
          on_device = case when c.command in ('block', 'delete') then false when c.command in ('add', 're_add', 'unblock', 'sync') then true else on_device end,
          updated_at = now()
        where device_id = d.id and pin = c.biometric_code;
        if not found and c.command in ('add', 're_add', 'unblock', 'sync') then
          insert into public.device_users (device_id, studio_id, pin, on_device) values (d.id, d.studio_id, c.biometric_code, true)
          on conflict do nothing;
        end if;
      end if;
    elsif v_ret < 0 then
      update public.device_commands set result = coalesce(result, '') || ' Finger ' || v_part || ' not restored (' || v_ret || ').' where id = c.id;
    end if;
  end loop;
  return 'OK';
end $$;

-- ---------------------------------------------------------------------------
-- 8. Who may come in (YDL's rules in Fitness Center › Biometric settings)
-- ---------------------------------------------------------------------------
create or replace function app.member_has_access(p_member uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare m public.members; v_set jsonb; v_today date;
begin
  select * into m from public.members where id = p_member;
  if m.id is null or m.deleted_at is not null then return false; end if;
  select coalesce(settings->'biometric', '{}') into v_set from public.studios where id = m.studio_id;
  v_today := app.today(m.studio_id);
  -- a running membership (PT plans count when "Personal training filter" allows them)
  if not exists (select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
                   and (s.kind = 'gym' or (s.kind = 'pt' and coalesce((v_set->>'allow_pt_access')::boolean, true)))
                   and app.subscription_state(s) in ('active', 'frozen')) then
    return not coalesce((v_set->>'block_users_expired')::boolean, true);
  end if;
  if coalesce((v_set->>'block_users_freeze')::boolean, false) and not exists (
       select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
         and app.subscription_state(s) = 'active') then
    return false;
  end if;
  if coalesce((v_set->>'block_users_balance')::boolean, false) and exists (
       select 1 from public.subscription_overview o where o.member_id = m.id and o.balance_amount > 0
         and o.state not in ('deleted', 'cancelled', 'transferred', 'upgraded', 'downgraded')) then
    return false;
  end if;
  return true;
end $$;

-- Every morning: block those who lost access, let back those who have it again. Only for devices with the expiry rule.
-- Like YDL, a member who hasn't been in this month isn't touched (they're blocked the day after they next come).
create or replace function app.device_access_check(p_studio uuid)
returns int language plpgsql security definer set search_path = '' as $$
declare d public.biometric_devices; v_n int := 0; v_k int; v_month date := date_trunc('month', app.today(p_studio))::date;
begin
  for d in select * from public.biometric_devices where studio_id = p_studio and active and expiry_rule and last_seen_at is not null loop
    insert into public.device_commands (studio_id, device_id, member_id, command, biometric_code)
    select p_studio, d.id, m.id, 'block', u.pin
    from public.device_users u join public.members m on m.studio_id = p_studio and m.deleted_at is null and app.device_pin(m) = u.pin
    where u.device_id = d.id and u.on_device and not u.blocked and u.fingers <> '{}'
      and exists (select 1 from public.attendance a where a.member_id = m.id and a.date >= v_month)
      and not app.member_has_access(m.id)
      and not exists (select 1 from public.device_commands q where q.device_id = d.id and q.member_id = m.id and q.status in ('queued', 'sent'));
    get diagnostics v_k = row_count; v_n := v_n + v_k;
    insert into public.device_commands (studio_id, device_id, member_id, command, biometric_code)
    select p_studio, d.id, m.id, 'unblock', u.pin
    from public.device_users u join public.members m on m.studio_id = p_studio and m.deleted_at is null and app.device_pin(m) = u.pin
    where u.device_id = d.id and u.blocked and app.member_has_access(m.id)
      and not exists (select 1 from public.device_commands q where q.device_id = d.id and q.member_id = m.id and q.status in ('queued', 'sent'));
    get diagnostics v_k = row_count; v_n := v_n + v_k;
  end loop;
  return v_n;
end $$;

-- Renewing at the desk lets a blocked member in straight away (no waiting for the morning check).
create or replace function app.device_unblock_on_renewal()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'live' and new.deleted_at is null and new.cancelled_at is null then
    insert into public.device_commands (studio_id, device_id, member_id, command, biometric_code)
    select new.studio_id, u.device_id, m.id, 'unblock', u.pin
    from public.members m join public.device_users u on u.studio_id = m.studio_id and u.pin = app.device_pin(m) and u.blocked
    where m.id = new.member_id and app.member_has_access(m.id)
      and not exists (select 1 from public.device_commands q where q.device_id = u.device_id and q.member_id = m.id and q.status in ('queued', 'sent'));
  end if;
  return null;
end $$;
drop trigger if exists subscriptions_device_unblock on public.subscriptions;
create trigger subscriptions_device_unblock after insert or update of status, base_end_date on public.subscriptions
  for each row execute function app.device_unblock_on_renewal();

-- ---------------------------------------------------------------------------
-- 9. Check-out time comes from the biometric settings (YDL "Default Customer Checkout Time"), and the morning check
--    runs from the hourly schedule at 5 AM.
-- ---------------------------------------------------------------------------
create or replace function app.auto_checkout_minutes(p_studio uuid)
returns int language sql stable security definer set search_path = '' as $$
  select coalesce((select coalesce(nullif(s.settings->'biometric'->>'checkout_minutes', ''), nullif(s.settings->>'auto_checkout_minutes', ''))::int
                   from public.studios s where s.id = p_studio), 90);
$$;

create or replace function app.run_message_schedule(p_hour int default null)
returns int language plpgsql security definer set search_path = '' as $$
declare s record; v_hour int; v_n int := 0; k text;
begin
  for s in select id, coalesce(timezone, 'Asia/Kolkata') as tz from public.studios where active loop
    v_hour := coalesce(p_hour, extract(hour from now() at time zone s.tz)::int);
    perform app.auto_checkout(s.id);
    perform app.renewal_follow_ups(s.id);
    if v_hour = 5 then perform app.device_access_check(s.id); end if;
    for k in select unnest(case v_hour when 4 then array['birthday'] when 5 then array['balance_due'] when 6 then array['before_expiry']
                                       when 7 then array['after_expiry'] when 8 then array['on_expiry', 'irregular'] else array[]::text[] end) loop
      v_n := v_n + app.queue_scheduled(s.id, k);
    end loop;
    if coalesce((app.whatsapp_setting(s.id, 'auto_resend') #>> '{}')::boolean, false) then
      update public.messages set status = 'queued', send_after = now(), error = null
      where studio_id = s.id and channel = 'whatsapp' and status = 'failed' and attempts < 3 and created_at > now() - interval '2 days'
        and coalesce(sent_at, created_at) < now() - interval '2 hours';
    end if;
  end loop;
  return v_n;
end $$;

-- ---------------------------------------------------------------------------
-- 10. Who may call what. The device has no login: the edge worker calls these four with the public key, and they only
--     act for devices added in the Biometric Manager.
-- ---------------------------------------------------------------------------
revoke all on function public.device_hello(text, jsonb), public.device_upload(text, text, text, text), public.device_poll(text, jsonb),
  public.device_report(text, text) from public;
grant execute on function public.device_hello(text, jsonb), public.device_upload(text, text, text, text), public.device_poll(text, jsonb),
  public.device_report(text, text) to anon, authenticated, service_role;
revoke all on function app.device_punch(public.biometric_devices, text, timestamptz, int, int), app.device_access_check(uuid),
  app.device_command_lines(public.biometric_devices, public.device_commands) from public, anon, authenticated;
grant execute on function app.device_pin(public.members), app.member_has_access(uuid) to authenticated, service_role;
-- For the Biometric Manager: punches and commands with the person's name.
create or replace view public.device_punch_list with (security_invoker = true) as
select p.id, p.studio_id, p.device_id, p.pin, p.punched_at, p.result, p.member_id, p.staff_id,
       m.full_name as member_name, coalesce(m.member_code, m.enquiry_code) as client_code, nullif(trim(st.first_name || ' ' || coalesce(st.last_name, '')), '') as staff_name
from public.device_punches p
left join public.members m on m.id = p.member_id
left join public.staff st on st.id = p.staff_id;
create or replace view public.device_command_list with (security_invoker = true) as
select c.id, c.studio_id, c.device_id, c.member_id, c.staff_id, c.command, c.biometric_code, c.status, c.result, c.cmd_no,
       c.created_at, c.sent_at, c.done_at, m.full_name as member_name, nullif(trim(st.first_name || ' ' || coalesce(st.last_name, '')), '') as staff_name
from public.device_commands c
left join public.members m on m.id = c.member_id
left join public.staff st on st.id = c.staff_id;
grant select on public.device_punch_list, public.device_command_list to authenticated, service_role;

-- Importing YDL's check-ins after the device is connected: the device's punch (with seconds) and YDL's row (to the minute)
-- are the same visit, so a check-in within two minutes of one already here is the same.
create or replace function app.import_attendance_row(p_studio uuid, r jsonb)
returns text language plpgsql security definer set search_path = '' as $$
declare v_member uuid := app.import_need_member(p_studio, r); v_date date := app.import_date(r, 'date'); v_in timestamptz; v_out timestamptz;
begin
  if v_date is null then raise exception 'The date is missing'; end if;
  if v_date > app.today(p_studio) then raise exception 'The date is in the future'; end if;
  v_in := (v_date + coalesce(nullif(trim(r->>'check_in'), '')::time, time '06:00')) at time zone 'Asia/Kolkata';
  v_out := (v_date + nullif(trim(r->>'check_out'), '')::time) at time zone 'Asia/Kolkata';
  if v_out is not null and v_out < v_in then v_out := null; end if;
  if exists (select 1 from public.attendance a where a.member_id = v_member and a.date = v_date and a.check_in between v_in - interval '2 minutes' and v_in + interval '2 minutes') then return 'same'; end if;
  insert into public.attendance (studio_id, member_id, date, check_in, check_out, source, status)
  values (p_studio, v_member, v_date, v_in, v_out, case when lower(coalesce(r->>'source', '')) like 'bio%' then 'biometric' else 'manual' end, 'present');
  return 'added';
end $$;

-- Per device: who it holds, whose fingerprints are kept here, who is blocked, punches today.
create or replace function public.device_summary(p_studio uuid)
returns jsonb language sql stable security invoker set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'device_id', d.id,
    'users', (select count(*) from public.device_users u where u.device_id = d.id and u.on_device),
    'with_fingers', (select count(*) from public.device_users u where u.device_id = d.id and u.fingers <> '{}'),
    'blocked', (select count(*) from public.device_users u where u.device_id = d.id and u.blocked),
    'punches_today', (select count(*) from public.device_punches p where p.device_id = d.id
                        and (p.punched_at at time zone coalesce((select st.timezone from public.studios st where st.id = d.studio_id), 'Asia/Kolkata'))::date = app.today(d.studio_id)),
    'waiting', (select count(*) from public.device_commands c where c.device_id = d.id and c.status in ('queued', 'sent'))
  )), '[]') from public.biometric_devices d where d.studio_id = p_studio;
$$;
grant execute on function public.device_summary(uuid) to authenticated, service_role;

-- Commands and operations added at the desk take their number from this sequence.
grant usage on sequence app.device_command_no to authenticated, service_role;

-- ===== 20261130000026_online_booking.sql =====
-- Part 13: booking and paying online.
-- A visitor answers a few questions on the website, is shown the program that fits and why, picks a start time with
-- live seats and pays with Razorpay. Paying makes them a member with a subscription and a paid receipt, queues the
-- receipt on WhatsApp and email (they go out once a sender is connected) and tells the front desk.
--
-- What the studio sells online (programs, plan lengths, prices) is in Settings › Online booking (studios.settings->'booking').
-- The start times, their seats and their prices are rows in online_slots. Seats are counted live: members on the slot's
-- batch, paid online bookings and seats held for someone paying right now. A seat is held for 15 minutes while they pay.
--
-- Razorpay: the Key Id is kept in the settings (it is public); the Key Secret and the webhook secret are write-only
-- (studio_secrets). Orders are made and payments looked up through Razorpay's API with the http extension. A payment
-- is accepted when its checkout signature matches, when Razorpay's signed webhook says so, or when the 5-minute check
-- finds it at Razorpay; whichever comes first makes the member, and the others change nothing.

-- ---------------------------------------------------------------------------
-- Extensions: pgcrypto (signatures) and http (Razorpay's API). Supabase has both. The local test database has no http,
-- so every call to Razorpay goes through app.razorpay(), which the tests replace.
-- ---------------------------------------------------------------------------
do $$ begin
  create schema if not exists extensions;
  create extension if not exists pgcrypto with schema extensions;
exception when others then raise notice 'pgcrypto: %', sqlerrm;
end $$;
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'http') then
    create extension if not exists http with schema extensions;
  end if;
exception when others then raise notice 'http: %', sqlerrm;
end $$;

create or replace function app.ext_schema(p_ext text)
returns text language sql stable set search_path = '' as $$
  select n.nspname::text from pg_catalog.pg_extension e join pg_catalog.pg_namespace n on n.oid = e.extnamespace where e.extname = p_ext;
$$;

create or replace function app.http_ready()
returns boolean language sql stable set search_path = '' as $$ select app.ext_schema('http') is not null $$;

-- HMAC-SHA256 of a text, in hex (Razorpay's signatures).
create or replace function app.hmac_hex(p_data text, p_key text)
returns text language plpgsql stable security definer set search_path = '' as $$
declare s text := app.ext_schema('pgcrypto'); v text;
begin
  if s is null then raise exception 'pgcrypto is not installed'; end if;
  execute format('select encode(%I.hmac(convert_to($1, ''UTF8''), convert_to($2, ''UTF8''), ''sha256''), ''hex'')', s) into v using p_data, p_key;
  return v;
end $$;

-- ---------------------------------------------------------------------------
-- Secrets and notifications this part adds
-- ---------------------------------------------------------------------------
alter table public.studio_secrets drop constraint if exists studio_secrets_key_check;
alter table public.studio_secrets add constraint studio_secrets_key_check
  check (key in ('smtp_password', 'otp_vendor_api_key', 'whatsapp_token', 'sms_api_key', 'email_api_key', 'razorpay_key_secret', 'razorpay_webhook_secret'));

create or replace function public.set_studio_secret(p_studio uuid, p_key text, p_value text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change this'; end if;
  if p_key not in ('smtp_password', 'otp_vendor_api_key', 'whatsapp_token', 'sms_api_key', 'email_api_key', 'razorpay_key_secret', 'razorpay_webhook_secret') then
    raise exception 'Unknown setting';
  end if;
  if p_key = 'razorpay_key_secret' and coalesce(p_value, '') <> '' and (length(trim(p_value)) < 16 or trim(p_value) ~ '\s') then
    raise exception 'That doesn''t look like a Razorpay Key Secret. Copy it again from Razorpay › Account & Settings › API Keys.';
  end if;
  if coalesce(trim(p_value), '') = '' then
    delete from public.studio_secrets where studio_id = p_studio and key = p_key;
  else
    insert into public.studio_secrets (studio_id, key, value) values (p_studio, p_key, trim(p_value))
    on conflict (studio_id, key) do update set value = excluded.value, updated_at = now();
  end if;
end $$;
revoke all on function public.set_studio_secret(uuid, text, text) from public, anon;
grant execute on function public.set_studio_secret(uuid, text, text) to authenticated;

alter table public.staff_alerts drop constraint if exists staff_alerts_kind_check;
alter table public.staff_alerts add constraint staff_alerts_kind_check
  check (kind in ('signup', 'trial', 'callback', 'plan', 'referral', 'feedback', 'appointment', 'order', 'post', 'freeze', 'extension', 'booking'));

-- ---------------------------------------------------------------------------
-- What is sold online (Final Plan 2027). A month is 28 days. Coaching prices are for the program; general prices are
-- set by the start time (online_slots.prices), with the general price shown struck through.
-- ---------------------------------------------------------------------------
create or replace function app.default_booking()
returns jsonb language sql immutable as $$
  select '{
    "enabled": true, "key_id": null, "hold_minutes": 15, "days_ahead": 60, "site_url": "https://www.shaanfitness.com",
    "founding": {"program": "dayclub", "from": "2026-12-08", "to": "2026-12-31", "limit": 50},
    "programs": [
      {"code": "advanced", "name": "Advanced Training", "family": "coaching", "kind": "gym", "active": true,
       "format": "Group of about 8, one coach", "sale_from": null, "start_from": null,
       "summary": "Coached group training at a fixed time, six days a week.",
       "includes": ["Six coached sessions a week at your start time", "Strength, conditioning and mobility in planned blocks", "Your coach corrects every rep", "Monthly body-composition check", "The Shaan app"],
       "terms": [
         {"code": "4w", "label": "4 weeks", "days": 28, "sessions": null, "extension_days": 7, "price": 4999, "general_price": null, "steam": "2 shared steam sessions"},
         {"code": "12w", "label": "12 weeks", "days": 84, "sessions": null, "extension_days": 21, "price": 13999, "general_price": null, "steam": "6 shared steam sessions"}]},
      {"code": "elite", "name": "Elite Coaching", "family": "coaching", "kind": "pt", "active": true,
       "format": "One coach, two of you, side by side", "sale_from": null, "start_from": null,
       "summary": "Side-by-side personal training: your coach and a training partner.",
       "includes": ["12 sessions with your coach beside you", "Your own written plan", "A diet plan around the food you eat", "Weekly progress check", "The Shaan app"],
       "terms": [
         {"code": "4w", "label": "4 weeks", "days": 28, "sessions": 12, "extension_days": 14, "price": 7999, "general_price": null, "steam": "4 shared steam sessions with your training partner"},
         {"code": "12w", "label": "12 weeks", "days": 84, "sessions": 36, "extension_days": 42, "price": 21999, "general_price": null, "steam": "12 shared steam sessions with your training partner"}]},
      {"code": "vip", "name": "VIP Coaching", "family": "coaching", "kind": "pt", "active": true,
       "format": "One coach, only you", "sale_from": null, "start_from": null,
       "summary": "One-on-one personal training: the coach is yours for every session.",
       "includes": ["12 one-on-one sessions", "Fully personal programming and form correction", "A diet plan and weekly progress reviews", "Private steam sessions", "The Shaan app"],
       "terms": [
         {"code": "4w", "label": "4 weeks", "days": 28, "sessions": 12, "extension_days": 14, "price": 14999, "general_price": null, "steam": "8 private steam sessions"},
         {"code": "12w", "label": "12 weeks", "days": 84, "sessions": 36, "extension_days": 42, "price": 41999, "general_price": null, "steam": "24 private steam sessions"}]},
      {"code": "club5am", "name": "5AM Club", "family": "general", "kind": "gym", "active": true,
       "format": "45-minute session at 5:00 AM", "sale_from": null, "start_from": "2027-01-01",
       "summary": "Train before the day starts, with a trainer on the floor.",
       "includes": ["Full equipment, cardio, AC and showers", "A trainer on the floor", "Biometric entry at your start time", "Monthly body-composition check"],
       "terms": [
         {"code": "1m", "label": "1 month", "days": 28, "sessions": null, "extension_days": 0, "price": null, "general_price": 2999, "steam": null},
         {"code": "3m", "label": "3 months", "days": 84, "sessions": null, "extension_days": 0, "price": null, "general_price": 7999, "steam": null},
         {"code": "6m", "label": "6 months", "days": 168, "sessions": null, "extension_days": 0, "price": null, "general_price": 12999, "steam": "3 shared steam sessions"},
         {"code": "12m", "label": "12 months", "days": 336, "sessions": null, "extension_days": 0, "price": null, "general_price": 20999, "steam": "12 shared steam sessions, one a month"}]},
      {"code": "dayclub", "name": "SF Day Club", "family": "general", "kind": "gym", "active": true,
       "format": "90-minute sessions, a start every 30 minutes, 10 AM to 5 PM", "sale_from": "2026-12-08", "start_from": "2027-01-01",
       "summary": "Not a crowded gym. A coached studio, at a daytime price.",
       "includes": ["Full equipment, cardio, AC and showers", "A trainer on the floor", "Biometric entry at your start time", "Monthly progress check-in"],
       "terms": [
         {"code": "1m", "label": "1 month", "days": 28, "sessions": null, "extension_days": 0, "price": null, "general_price": 2999, "steam": null},
         {"code": "3m", "label": "3 months", "days": 84, "sessions": null, "extension_days": 0, "price": null, "general_price": 7999, "steam": null},
         {"code": "6m", "label": "6 months", "days": 168, "sessions": null, "extension_days": 0, "price": null, "general_price": 12999, "steam": "3 shared steam sessions"},
         {"code": "12m", "label": "12 months", "days": 336, "sessions": null, "extension_days": 0, "price": null, "general_price": 20999, "steam": "12 shared steam sessions, one a month"}]},
      {"code": "evening", "name": "Evening", "family": "general", "kind": "gym", "active": true,
       "format": "90-minute sessions starting 5:00, 5:30 or 6:00 PM", "sale_from": null, "start_from": "2027-01-01",
       "summary": "After work, at a fixed start time, never crowded.",
       "includes": ["Full equipment, cardio, AC and showers", "A trainer on the floor", "Biometric entry at your start time", "Monthly body-composition check"],
       "terms": [
         {"code": "1m", "label": "1 month", "days": 28, "sessions": null, "extension_days": 0, "price": null, "general_price": 2999, "steam": null},
         {"code": "3m", "label": "3 months", "days": 84, "sessions": null, "extension_days": 0, "price": null, "general_price": 7999, "steam": null},
         {"code": "6m", "label": "6 months", "days": 168, "sessions": null, "extension_days": 0, "price": null, "general_price": 12999, "steam": "3 shared steam sessions"},
         {"code": "12m", "label": "12 months", "days": 336, "sessions": null, "extension_days": 0, "price": null, "general_price": 20999, "steam": "12 shared steam sessions, one a month"}]}
    ]
  }'::jsonb;
$$;

create or replace function app.booking_settings(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select app.default_booking() || coalesce(s.settings->'booking', '{}'::jsonb) from public.studios s where s.id = p_studio;
$$;

create or replace function app.booking_studio(p_slug text)
returns uuid language sql stable security definer set search_path = '' as $$
  select id from public.studios where active order by (slug = p_slug) desc nulls last, created_at limit 1;
$$;

create or replace function app.booking_program(cfg jsonb, p_code text)
returns jsonb language sql immutable as $$
  select p from jsonb_array_elements(case when jsonb_typeof(cfg->'programs') = 'array' then cfg->'programs' else '[]'::jsonb end) p
  where p->>'code' = p_code and coalesce((p->>'active')::boolean, true) limit 1;
$$;

create or replace function app.booking_term(prog jsonb, p_code text)
returns jsonb language sql immutable as $$
  select t from jsonb_array_elements(case when jsonb_typeof(prog->'terms') = 'array' then prog->'terms' else '[]'::jsonb end) t
  where t->>'code' = p_code limit 1;
$$;

-- "5:00 AM", "10:30 AM"
create or replace function app.clock_text(t time)
returns text language sql immutable as $$ select to_char(t, 'FMHH12:MI AM') $$;

-- ---------------------------------------------------------------------------
-- Start times
-- ---------------------------------------------------------------------------
create table if not exists public.online_slots (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  program text not null check (program ~ '^[a-z0-9_]{2,20}$'),
  label text not null check (length(trim(label)) between 1 and 40),
  start_time time not null,
  end_time time not null,
  capacity int not null check (capacity between 1 and 200),
  prices jsonb,                          -- {"1m": 1499, …} for general programs; null = the program's price
  note text check (note is null or length(note) <= 160),
  batch_id uuid references public.batches(id) on delete set null,   -- members sold on this batch at the desk take seats too
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (end_time > start_time),
  check (prices is null or jsonb_typeof(prices) = 'object'),
  unique (studio_id, program, start_time)
);
create index if not exists online_slots_studio_idx on public.online_slots (studio_id, program, active);
alter table public.online_slots enable row level security;
drop policy if exists online_slots_read on public.online_slots;
create policy online_slots_read on public.online_slots for select to authenticated using (app.is_staff(studio_id));
revoke all on public.online_slots from anon, authenticated;
grant select on public.online_slots to authenticated;

-- The Final Plan 2027 timetable, for a studio that has no start times yet.
create or replace function app.seed_online_slots(p_studio uuid)
returns int language plpgsql security definer set search_path = '' as $$
declare v_n int;
begin
  if exists (select 1 from public.online_slots where studio_id = p_studio) then return 0; end if;
  insert into public.online_slots (studio_id, program, label, start_time, end_time, capacity, prices, note)
  select p_studio, x.program, x.label, x.s::time, x.e::time, x.cap, x.prices::jsonb, x.note
  from (values
    ('club5am', '5AM Club', '05:00', '05:45', 14, '{"1m": 1999, "3m": 4999, "6m": 8999, "12m": 14999}', null),
    ('dayclub', 'Day Club', '10:00', '11:30', 6, '{"1m": 1499, "3m": 3999, "6m": 7499, "12m": 12999}', null),
    ('dayclub', 'Day Club', '10:30', '12:00', 6, '{"1m": 1299, "3m": 3499, "6m": 6499, "12m": 11499}', null),
    ('dayclub', 'Day Club', '11:00', '12:30', 6, '{"1m": 1199, "3m": 3199, "6m": 5999, "12m": 10499}', null),
    ('dayclub', 'Day Club', '11:30', '13:00', 6, '{"1m": 999, "3m": 2699, "6m": 4999, "12m": 8999}', null),
    ('dayclub', 'Day Club', '14:00', '15:30', 6, '{"1m": 999, "3m": 2699, "6m": 4999, "12m": 8999}', null),
    ('dayclub', 'Day Club', '14:30', '16:00', 6, '{"1m": 1199, "3m": 3199, "6m": 5999, "12m": 10499}', null),
    ('dayclub', 'Day Club', '15:00', '16:30', 6, '{"1m": 1299, "3m": 3499, "6m": 6499, "12m": 11499}', null),
    ('dayclub', 'Day Club', '15:30', '17:00', 6, '{"1m": 1499, "3m": 3999, "6m": 7499, "12m": 12999}', null),
    ('evening', 'Evening', '17:00', '18:30', 6, '{"1m": 1999, "3m": 4999, "6m": 8999, "12m": 14999}', null),
    ('evening', 'Evening', '17:30', '19:00', 6, '{"1m": 2499, "3m": 6499, "6m": 10999, "12m": 17999}', null),
    ('evening', 'Evening', '18:00', '19:30', 6, '{"1m": 2999, "3m": 7999, "6m": 12999, "12m": 20999}', 'One shared steam session a month included'),
    ('advanced', 'Morning group', '06:15', '07:15', 8, null, null),
    ('advanced', 'Morning group', '07:30', '08:30', 8, null, null),
    ('advanced', 'Morning group', '08:45', '09:45', 8, null, null),
    ('advanced', 'Night group', '19:30', '20:30', 8, null, null),
    ('elite', 'Early morning', '05:00', '07:00', 4, null, 'Your coach fixes the exact time with you'),
    ('elite', 'Morning', '07:00', '10:00', 4, null, 'Your coach fixes the exact time with you'),
    ('elite', 'Late morning', '10:00', '13:00', 4, null, 'Your coach fixes the exact time with you'),
    ('elite', 'Afternoon', '14:00', '17:00', 4, null, 'Your coach fixes the exact time with you'),
    ('elite', 'Evening', '17:00', '19:30', 4, null, 'Your coach fixes the exact time with you'),
    ('elite', 'Night', '19:30', '21:00', 4, null, 'Your coach fixes the exact time with you'),
    ('vip', 'Early morning', '05:00', '07:00', 2, null, 'Your coach fixes the exact time with you'),
    ('vip', 'Morning', '07:00', '10:00', 2, null, 'Your coach fixes the exact time with you'),
    ('vip', 'Late morning', '10:00', '13:00', 2, null, 'Your coach fixes the exact time with you'),
    ('vip', 'Afternoon', '14:00', '17:00', 2, null, 'Your coach fixes the exact time with you'),
    ('vip', 'Evening', '17:00', '19:30', 2, null, 'Your coach fixes the exact time with you'),
    ('vip', 'Night', '19:30', '21:00', 2, null, 'Your coach fixes the exact time with you')
  ) as x(program, label, s, e, cap, prices, note);
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- ---------------------------------------------------------------------------
-- Bookings: one row from "Pay" until it is paid (or the hold runs out). The plan, slot and price are copied in,
-- so a later price change never changes what someone was shown.
-- ---------------------------------------------------------------------------
create table if not exists public.online_bookings (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  token text not null unique default replace(gen_random_uuid()::text, '-', ''),   -- the receipt link
  slot_id uuid references public.online_slots(id) on delete set null,
  program text not null,
  term text not null,
  program_name text not null,
  term_label text not null,
  slot_text text not null,
  plan jsonb not null default '{}'::jsonb,       -- what they were shown: format, sessions, extension, steam, includes
  start_date date not null,
  end_date date not null,
  amount numeric(12,2) not null check (amount > 0),
  general_price numeric(12,2),
  founding boolean not null default false,
  name text not null,
  phone text not null,
  email text,
  consult jsonb not null default '{}'::jsonb,    -- their answers and the summary
  recommended text,
  page text,
  status text not null default 'held' check (status in ('requested', 'held', 'paid', 'expired', 'replaced', 'failed')),
  hold_until timestamptz,
  rzp_order_id text unique,
  rzp_payment_id text unique,
  rzp_signature text,
  rzp_method text,
  paid_via text check (paid_via in ('checkout', 'webhook', 'check', 'sweep')),
  paid_at timestamptz,
  captured_at timestamptz,
  over_capacity boolean not null default false,
  member_id uuid references public.members(id) on delete set null,
  subscription_id uuid references public.subscriptions(id) on delete set null,
  payment_id uuid references public.payments(id) on delete set null,
  batch_id uuid references public.batches(id) on delete set null,
  invoice_no text,
  receipt_no text,
  lead_at timestamptz,                           -- when the front desk was asked to call (unpaid)
  last_checked_at timestamptz,
  last_error text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (end_date >= start_date)
);
create index if not exists online_bookings_studio_idx on public.online_bookings (studio_id, created_at desc);
create index if not exists online_bookings_slot_idx on public.online_bookings (slot_id, status, start_date);
create index if not exists online_bookings_phone_idx on public.online_bookings (phone, created_at desc);
create index if not exists online_bookings_open_idx on public.online_bookings (status, hold_until) where status = 'held';
alter table public.online_bookings enable row level security;
drop policy if exists online_bookings_read on public.online_bookings;
create policy online_bookings_read on public.online_bookings for select to authenticated using (app.is_desk(studio_id));
revoke all on public.online_bookings from anon, authenticated;
grant select on public.online_bookings to authenticated;
drop trigger if exists online_bookings_touch on public.online_bookings;
create trigger online_bookings_touch before update on public.online_bookings for each row execute function app.touch_updated_at();
drop trigger if exists online_slots_touch on public.online_slots;
create trigger online_slots_touch before update on public.online_slots for each row execute function app.touch_updated_at();

-- ---------------------------------------------------------------------------
-- Prices, dates and seats
-- ---------------------------------------------------------------------------
create or replace function app.slot_price(p_prices jsonb, term jsonb)
returns numeric language sql immutable as $$
  select coalesce(nullif(p_prices->>(term->>'code'), '')::numeric, nullif(term->>'price', '')::numeric);
$$;

-- The first and last start dates, and whether the program is on sale yet. Sundays are closed.
create or replace function app.booking_window(p_studio uuid, prog jsonb, cfg jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_today date := app.today(p_studio); v_min date; v_max date;
begin
  v_min := greatest(v_today + 1, coalesce(nullif(prog->>'start_from', '')::date, v_today + 1));
  if extract(isodow from v_min) = 7 then v_min := v_min + 1; end if;
  v_max := v_min + least(greatest(coalesce((cfg->>'days_ahead')::int, 60), 7), 180);
  return jsonb_build_object('min', v_min, 'max', v_max,
    'open', nullif(prog->>'sale_from', '') is null or v_today >= (prog->>'sale_from')::date,
    'opens', nullif(prog->>'sale_from', ''));
end $$;

-- Seats taken in a slot on its busiest day between p_from and p_to: members on its batch (sold at the desk or online),
-- paid online bookings that aren't on that batch, and seats held right now for someone paying.
create or replace function app.slot_taken(p_slot uuid, p_from date, p_to date, p_except uuid default null)
returns int language sql stable security definer set search_path = '' as $$
  with sl as (select * from public.online_slots where id = p_slot),
  occ as (
    select s.start_date as a, s.end_date as b
    from public.subscriptions s, sl
    where sl.batch_id is not null and s.batch_id = sl.batch_id and s.deleted_at is null and s.cancelled_at is null
      and s.status = 'live' and s.kind <> 'trial' and s.start_date <= p_to and s.end_date >= p_from
    union all
    select b.start_date, b.end_date
    from public.online_bookings b, sl
    where b.slot_id = sl.id and b.id is distinct from p_except and b.start_date <= p_to and b.end_date >= p_from
      and ((b.status = 'paid' and (sl.batch_id is null or b.batch_id is distinct from sl.batch_id)
            and not exists (select 1 from public.subscriptions x where x.id = b.subscription_id and (x.deleted_at is not null or x.cancelled_at is not null)))
        or (b.status = 'held' and b.hold_until > now()))
  )
  select coalesce(max((select count(*) from occ o where o.a <= d.d and o.b >= d.d)), 0)::int
  from (select p_from as d union select a from occ where a > p_from) d;
$$;

-- The founding-member offer (Day Club pre-sale): open between its dates while places are left.
create or replace function app.booking_founding(p_studio uuid, cfg jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare f jsonb := cfg->'founding'; v_today date := app.today(p_studio); v_taken int; v_limit int;
begin
  if f is null or jsonb_typeof(f) <> 'object' or nullif(f->>'program', '') is null then return jsonb_build_object('active', false); end if;
  v_limit := coalesce((f->>'limit')::int, 0);
  select count(*) into v_taken from public.online_bookings b
  where b.studio_id = p_studio and b.founding and (b.status = 'paid' or (b.status = 'held' and b.hold_until > now()));
  return jsonb_build_object('program', f->>'program', 'limit', v_limit, 'left', greatest(v_limit - v_taken, 0),
    'from', f->>'from', 'to', f->>'to',
    'active', v_today between coalesce(nullif(f->>'from', '')::date, v_today) and coalesce(nullif(f->>'to', '')::date, v_today) and v_taken < v_limit);
end $$;

create or replace function app.pay_ready(p_studio uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.http_ready()
     and coalesce(app.booking_settings(p_studio)->>'key_id', '') ~ '^rzp_(test|live)_[A-Za-z0-9]+$'
     and exists (select 1 from public.studio_secrets where studio_id = p_studio and key = 'razorpay_key_secret');
$$;

-- One call to Razorpay's API (https://api.razorpay.com/v1). Returns {status, body}.
create or replace function app.razorpay(p_studio uuid, p_method text, p_path text, p_body jsonb default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare s text := app.ext_schema('http'); v_key text; v_secret text; v_status int; v_content text;
begin
  if s is null then raise exception 'Online payments need the http extension (Supabase › Database › Extensions › http)'; end if;
  v_key := nullif(trim(app.booking_settings(p_studio)->>'key_id'), '');
  select value into v_secret from public.studio_secrets where studio_id = p_studio and key = 'razorpay_key_secret';
  if v_key is null or v_secret is null then raise exception 'Online payments are not set up yet'; end if;
  perform set_config('http.timeout_msec', '2500', true);
  begin execute format('select %I.http_set_curlopt(''CURLOPT_TIMEOUT_MS'', ''2500'')', s); exception when others then null; end;
  execute format('select r.status, r.content from %1$I.http(($1::%1$I.http_method, $2, array[%1$I.http_header(''Authorization'', $3)], ''application/json'', $4)::%1$I.http_request) r', s)
    into v_status, v_content
    using upper(p_method), 'https://api.razorpay.com/v1' || p_path,
          'Basic ' || replace(encode(convert_to(v_key || ':' || v_secret, 'UTF8'), 'base64'), E'\n', ''),
          case when p_body is null then null else p_body::text end;
  return jsonb_build_object('status', v_status, 'body', case when v_content ~ '^\s*[\[{]' then v_content::jsonb else to_jsonb(left(v_content, 300)) end);
end $$;

-- ---------------------------------------------------------------------------
-- For the website (no account needed)
-- ---------------------------------------------------------------------------
-- Everything the booking screens need before any date is picked: programs, lengths, start times, the offer.
create or replace function public.booking_catalog(p_slug text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_studio uuid := app.booking_studio(p_slug); cfg jsonb;
begin
  if v_studio is null then return null; end if;
  cfg := app.booking_settings(v_studio);
  return jsonb_build_object(
    'enabled', coalesce((cfg->>'enabled')::boolean, true),
    'pay', app.pay_ready(v_studio),
    'mode', case when cfg->>'key_id' like 'rzp_live_%' then 'live' when cfg->>'key_id' like 'rzp_test_%' then 'test' end,
    'today', app.today(v_studio),
    'hold_minutes', coalesce((cfg->>'hold_minutes')::int, 15),
    'founding', app.booking_founding(v_studio, cfg),
    'programs', (select coalesce(jsonb_agg(p || jsonb_build_object('window', app.booking_window(v_studio, p, cfg)) order by ord), '[]'::jsonb)
                 from jsonb_array_elements(case when jsonb_typeof(cfg->'programs') = 'array' then cfg->'programs' else '[]'::jsonb end) with ordinality t(p, ord)
                 where coalesce((p->>'active')::boolean, true)),
    'slots', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'program', s.program, 'label', s.label,
                       'start', to_char(s.start_time, 'HH24:MI'), 'end', to_char(s.end_time, 'HH24:MI'),
                       'note', s.note, 'capacity', s.capacity, 'prices', s.prices) order by s.program, s.start_time), '[]'::jsonb)
              from public.online_slots s where s.studio_id = v_studio and s.active));
end $$;

-- The start date asked for, checked; or the first one there is.
create or replace function app.booking_start_date(p_studio uuid, prog jsonb, cfg jsonb, p_start text)
returns date language plpgsql stable security definer set search_path = '' as $$
declare w jsonb := app.booking_window(p_studio, prog, cfg); v date;
begin
  if nullif(trim(coalesce(p_start, '')), '') is null then return (w->>'min')::date; end if;
  begin v := p_start::date; exception when others then raise exception 'Pick a start date.'; end;
  if v < (w->>'min')::date or v > (w->>'max')::date then
    raise exception 'Pick a start date between % and %.', to_char((w->>'min')::date, 'FMDD Mon'), to_char((w->>'max')::date, 'FMDD Mon YYYY');
  end if;
  if extract(isodow from v) = 7 then raise exception 'We are closed on Sundays. Pick another start date.'; end if;
  return v;
end $$;

-- Live seats and prices for one program, plan length and start date.
create or replace function public.booking_availability(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_term jsonb; v_start date; v_end date;
begin
  if v_studio is null then raise exception 'Online booking is closed right now.'; end if;
  cfg := app.booking_settings(v_studio);
  v_prog := app.booking_program(cfg, p->>'program');
  if v_prog is null then raise exception 'Choose a program.'; end if;
  v_term := app.booking_term(v_prog, p->>'term');
  if v_term is null then raise exception 'Choose a plan length.'; end if;
  v_start := app.booking_start_date(v_studio, v_prog, cfg, p->>'start');
  v_end := v_start + (v_term->>'days')::int - 1;
  return jsonb_build_object(
    'start', v_start, 'end', v_end, 'window', app.booking_window(v_studio, v_prog, cfg),
    'founding', app.booking_founding(v_studio, cfg),
    'slots', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', s.id, 'label', s.label, 'start', to_char(s.start_time, 'HH24:MI'), 'end', to_char(s.end_time, 'HH24:MI'), 'note', s.note,
        'capacity', s.capacity, 'left', greatest(s.capacity - app.slot_taken(s.id, v_start, v_end), 0),
        'price', app.slot_price(s.prices, v_term), 'general_price', nullif(v_term->>'general_price', '')::numeric)
        order by s.start_time), '[]'::jsonb)
      from public.online_slots s
      where s.studio_id = v_studio and s.program = v_prog->>'code' and s.active and app.slot_price(s.prices, v_term) is not null));
end $$;

-- What the browser needs to open Razorpay's checkout for a booking.
create or replace function app.booking_pay_payload(b public.online_bookings)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('mode', 'pay', 'token', b.token, 'key', app.booking_settings(b.studio_id)->>'key_id', 'order_id', b.rzp_order_id,
    'amount', round(b.amount * 100)::bigint, 'currency', 'INR', 'name', st.name,
    'description', left(b.program_name || ' · ' || b.term_label || ' · ' || b.slot_text, 250),
    'prefill', jsonb_build_object('name', b.name, 'email', coalesce(b.email, ''), 'contact', '+91' || b.phone),
    'hold_until', b.hold_until)
  from public.studios st where st.id = b.studio_id;
$$;

-- "Pay": checks everything again (live seats included), holds the seat and makes a Razorpay order. Without Razorpay set
-- up, the booking goes to the front desk as a request to call.
--   p: studio?, slot_id, term, start, name, phone, email?, consult {answers, summary}, recommended?, page?, agree, website (robots)
create or replace function public.booking_start(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_term jsonb; sl public.online_slots; b public.online_bookings;
  v_start date; v_end date; v_price numeric; v_name text; v_digits text; v_phone text; v_email text; v_consult jsonb; v_hold int;
  v_found jsonb; v_order jsonb; v_slot_text text;
begin
  if coalesce(p->>'website', '') <> '' then return jsonb_build_object('mode', 'request', 'token', null); end if;   -- robots
  if v_studio is null then raise exception 'Online booking is closed right now. Please call or WhatsApp us.'; end if;
  cfg := app.booking_settings(v_studio);
  if not coalesce((cfg->>'enabled')::boolean, true) then raise exception 'Online booking is closed right now. Please call or WhatsApp us.'; end if;
  begin
    select * into sl from public.online_slots where id = nullif(p->>'slot_id', '')::uuid and studio_id = v_studio and active;
  exception when others then sl := null;
  end;
  if sl.id is null then raise exception 'That time is no longer offered. Please pick another.'; end if;
  v_prog := app.booking_program(cfg, sl.program);
  if v_prog is null then raise exception 'That program is not sold online right now.'; end if;
  v_term := app.booking_term(v_prog, p->>'term');
  if v_term is null then raise exception 'Choose a plan length.'; end if;
  if not (app.booking_window(v_studio, v_prog, cfg)->>'open')::boolean then
    raise exception '% opens for booking on %.', v_prog->>'name', to_char((v_prog->>'sale_from')::date, 'FMDD Month YYYY');
  end if;
  v_start := app.booking_start_date(v_studio, v_prog, cfg, p->>'start');
  v_end := v_start + (v_term->>'days')::int - 1;
  v_price := app.slot_price(sl.prices, v_term);
  if v_price is null or v_price <= 0 then raise exception 'That plan length is not sold for this time.'; end if;

  v_name := regexp_replace(trim(coalesce(p->>'name', '')), '\s+', ' ', 'g');
  if length(v_name) < 2 or length(v_name) > 80 then raise exception 'Enter your name.'; end if;
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits
                  when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number.'; end if;
  v_email := nullif(lower(trim(coalesce(p->>'email', ''))), '');
  if v_email is not null and (length(v_email) > 120 or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') then raise exception 'Check your email address.'; end if;
  if not coalesce((p->>'agree')::boolean, false) then raise exception 'Please read and accept the membership rules.'; end if;
  v_consult := case when jsonb_typeof(p->'consult') = 'object' then p->'consult' else '{}'::jsonb end;
  if length(v_consult::text) > 4000 then v_consult := jsonb_build_object('summary', left(v_consult->>'summary', 600)); end if;
  v_hold := least(greatest(coalesce((cfg->>'hold_minutes')::int, 15), 5), 60);
  v_slot_text := sl.label || ' · ' || app.clock_text(sl.start_time) || '–' || app.clock_text(sl.end_time);

  -- One at a time per start time, so two people can't take the last seat together.
  perform pg_advisory_xact_lock(hashtext('booking:' || sl.id::text));
  if (select count(*) from public.online_bookings where studio_id = v_studio and created_at > now() - interval '10 minutes') >= 30 then
    raise exception 'Too many bookings right now. Please try again in a few minutes, or call or WhatsApp us.';
  end if;
  if (select count(*) from public.online_bookings where studio_id = v_studio and phone = v_phone and created_at > now() - interval '1 hour') >= 6 then
    raise exception 'You have started several bookings in the last hour. Please call or WhatsApp us and we will help.';
  end if;

  -- Pressing Pay again for the same thing gets the same order.
  select * into b from public.online_bookings
  where studio_id = v_studio and phone = v_phone and slot_id = sl.id and term = v_term->>'code' and start_date = v_start
    and status = 'held' and hold_until > now() + interval '2 minutes' and rzp_order_id is not null
  order by created_at desc limit 1;
  if b.id is not null then
    update public.online_bookings set name = v_name, email = coalesce(v_email, email),
      consult = case when v_consult = '{}'::jsonb then consult else v_consult end where id = b.id returning * into b;
    return app.booking_pay_payload(b);
  end if;
  -- Their other unpaid holds give their seats back.
  update public.online_bookings set status = 'replaced', hold_until = now()
  where studio_id = v_studio and phone = v_phone and status = 'held';

  if app.slot_taken(sl.id, v_start, v_end) >= sl.capacity then
    raise exception 'Sorry, % at % just filled up. Please pick another time.', sl.label, app.clock_text(sl.start_time);
  end if;
  v_found := app.booking_founding(v_studio, cfg);

  insert into public.online_bookings (studio_id, slot_id, program, term, program_name, term_label, slot_text, plan, start_date, end_date,
    amount, general_price, founding, name, phone, email, consult, recommended, page, status, hold_until)
  values (v_studio, sl.id, v_prog->>'code', v_term->>'code', v_prog->>'name', v_term->>'label', v_slot_text,
    jsonb_build_object('family', v_prog->>'family', 'kind', v_prog->>'kind', 'format', v_prog->>'format', 'includes', v_prog->'includes',
      'days', (v_term->>'days')::int, 'sessions', nullif(v_term->>'sessions', '')::int, 'extension_days', coalesce((v_term->>'extension_days')::int, 0),
      'steam', v_term->>'steam', 'note', sl.note, 'start', to_char(sl.start_time, 'HH24:MI'), 'end', to_char(sl.end_time, 'HH24:MI'), 'label', sl.label),
    v_start, v_end, v_price, nullif(v_term->>'general_price', '')::numeric,
    (v_found->>'active')::boolean and v_found->>'program' = v_prog->>'code',
    v_name, v_phone, v_email, v_consult, left(nullif(trim(coalesce(p->>'recommended', '')), ''), 20), left(nullif(trim(coalesce(p->>'page', '')), ''), 80),
    case when app.pay_ready(v_studio) then 'held' else 'requested' end, now() + make_interval(mins => v_hold))
  returning * into b;

  if b.status = 'requested' then
    perform app.booking_lead(b.id, 'request');
    return jsonb_build_object('mode', 'request', 'token', b.token);
  end if;

  v_order := app.razorpay(v_studio, 'POST', '/orders', jsonb_build_object(
    'amount', round(v_price * 100)::bigint, 'currency', 'INR', 'receipt', 'SF-' || upper(left(replace(b.id::text, '-', ''), 12)),
    'notes', jsonb_build_object('booking', b.id, 'plan', b.program_name || ' ' || b.term_label, 'slot', v_slot_text, 'start', v_start::text)));
  if coalesce((v_order->>'status')::int, 0) not between 200 and 299 or nullif(v_order->'body'->>'id', '') is null then
    raise exception 'Payment could not be started (%). Please try again in a minute, or call us.',
      coalesce(v_order->'body'->'error'->>'description', 'Razorpay ' || coalesce(v_order->>'status', 'error'));
  end if;
  update public.online_bookings set rzp_order_id = v_order->'body'->>'id' where id = b.id returning * into b;
  return app.booking_pay_payload(b);
end $$;

-- The plan an online booking is billed on (one per program and length, made the first time it sells).
create or replace function app.online_plan(p_studio uuid, prog jsonb, term jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_code text := upper('WEB-' || (prog->>'code') || '-' || (term->>'code')); v_id uuid;
begin
  select id into v_id from public.plans where studio_id = p_studio and plan_code = v_code;
  if v_id is not null then return v_id; end if;
  insert into public.plans (studio_id, name, plan_code, kind, show_in_app, session_count, unlimited_sessions, tenure_value, tenure_unit,
    price, tier, includes_personal_coach, terms, active)
  values (p_studio, (prog->>'name') || ' · ' || (term->>'label') || ' (' || (term->>'days') || ' days)', v_code,
    case when prog->>'kind' = 'pt' then 'pt' else 'gym' end, false,
    nullif(term->>'sessions', '')::int, nullif(term->>'sessions', '') is null, (term->>'days')::int, 'days',
    coalesce(nullif(term->>'general_price', '')::numeric, nullif(term->>'price', '')::numeric, 0),
    case prog->>'code' when 'advanced' then 'group' when 'elite' then 'semi_private' when 'vip' then 'elite' end,
    prog->>'code' in ('elite', 'vip'),
    'Sold online. ' || coalesce(nullif(term->>'extension_days', '')::int, 0) || ' days of extension allowed for absence. Non-refundable.',
    true)
  on conflict (studio_id, plan_code) do nothing
  returning id into v_id;
  if v_id is null then select id into v_id from public.plans where studio_id = p_studio and plan_code = v_code; end if;
  return v_id;
end $$;

-- Paid: the client (found by mobile number, or new), the subscription, the paid receipt, the receipt on WhatsApp and
-- email, and the front desk's call. Running it again for a paid booking changes nothing.
create or replace function app.booking_finalize(p_id uuid, p_payment text, p_signature text, p_via text, p_method text default null)
returns public.online_bookings language plpgsql security definer set search_path = '' as $$
declare
  b public.online_bookings; sl public.online_slots; st public.studios; m public.members; cfg jsonb; v_prog jsonb; v_term jsonb;
  v_plan uuid; v_sub public.subscriptions; v_pay public.payments; v_rate numeric := 0; v_net numeric; v_total numeric; v_taken int;
  v_url text; v_text text; v_first text; v_last text; v_summary text;
begin
  select * into b from public.online_bookings where id = p_id for update;
  if b.id is null then raise exception 'Booking not found'; end if;
  if b.status = 'paid' then return b; end if;
  if b.status not in ('held', 'expired', 'replaced', 'failed') then raise exception 'This booking can''t take a payment'; end if;
  select * into st from public.studios where id = b.studio_id;
  select * into sl from public.online_slots where id = b.slot_id;
  cfg := app.booking_settings(b.studio_id);
  v_prog := coalesce(app.booking_program(cfg, b.program), jsonb_build_object('code', b.program, 'name', b.program_name, 'kind', b.plan->>'kind'));
  v_term := coalesce(app.booking_term(v_prog, b.term), jsonb_build_object('code', b.term, 'label', b.term_label, 'days', b.plan->'days',
            'sessions', b.plan->'sessions', 'extension_days', b.plan->'extension_days', 'general_price', b.general_price));
  v_taken := case when sl.id is null then 0 else app.slot_taken(sl.id, b.start_date, b.end_date, b.id) end;
  v_summary := nullif(left(trim(coalesce(b.consult->>'summary', '')), 600), '');

  -- The client: same mobile number = same person.
  select x.* into m from public.members x
  where x.studio_id = b.studio_id and x.deleted_at is null and app.same_phone(x.phone, b.phone)
  order by (x.kind = 'member') desc, x.created_at desc limit 1;
  if m.id is null then
    v_first := left(split_part(b.name, ' ', 1), 60);
    v_last := left(nullif(trim(substr(b.name, length(split_part(b.name, ' ', 1)) + 1)), ''), 60);
    insert into public.members (studio_id, kind, first_name, last_name, phone, email, source_promotion, enquiry_date, notes)
    values (b.studio_id, 'member', v_first, v_last, b.phone, b.email, 'Website', app.today(b.studio_id),
            case when v_summary is not null then 'Website consultation: ' || v_summary end)
    returning * into m;
  else
    update public.members set email = coalesce(email, b.email),
      notes = coalesce(notes, case when v_summary is not null then 'Website consultation: ' || v_summary end)
    where id = m.id returning * into m;
  end if;

  -- Prices online include tax: with GST on, the bill is split so its total is what was paid.
  if coalesce((st.settings->'gst'->>'enabled')::boolean, false) then v_rate := coalesce((st.settings->'gst'->>'rate')::numeric, 0); end if;
  v_net := b.amount;
  if v_rate > 0 then
    v_net := floor(b.amount / (1 + v_rate / 100) * 100) / 100;
    if v_net + round(v_net * v_rate / 100, 2) > b.amount then v_net := v_net - 0.01; end if;
  end if;

  v_plan := app.online_plan(b.studio_id, v_prog, v_term);
  insert into public.subscriptions (studio_id, member_id, plan_id, kind, invoice_date, start_date, base_end_date, sessions_total,
    base_price, selling_price, gst_rate, note, batch_id, balance_due_date)
  values (b.studio_id, m.id, v_plan, case when v_prog->>'kind' = 'pt' then 'pt' else 'gym' end, app.today(b.studio_id), b.start_date, b.end_date,
    nullif(b.plan->>'sessions', '')::int, coalesce(b.general_price, b.amount), v_net, v_rate,
    left('Booked online: ' || b.slot_text || '. Razorpay ' || coalesce(p_payment, '') || case when b.founding then '. Founding member.' else '' end, 500),
    sl.batch_id, b.start_date)
  returning * into v_sub;
  select total_amount into v_total from public.subscriptions where id = v_sub.id;
  insert into public.payments (studio_id, member_id, subscription_id, kind, purpose, receipt_date, amount, mode, status, reference, note)
  values (b.studio_id, m.id, v_sub.id, 'payment', 'subscription', app.today(b.studio_id), least(b.amount, v_total), 'RazorPay', 'paid',
    p_payment, 'Paid online' || coalesce(' (' || p_method || ')', ''))
  returning * into v_pay;
  if sl.batch_id is not null then
    insert into public.batch_members (batch_id, member_id, studio_id) values (sl.batch_id, m.id, b.studio_id) on conflict do nothing;
  end if;

  update public.online_bookings set status = 'paid', paid_at = now(), paid_via = p_via, rzp_payment_id = p_payment,
    rzp_signature = coalesce(p_signature, rzp_signature), rzp_method = coalesce(p_method, rzp_method),
    member_id = m.id, subscription_id = v_sub.id, payment_id = v_pay.id, batch_id = sl.batch_id,
    invoice_no = (select invoice_no from public.subscriptions where id = v_sub.id), receipt_no = v_pay.receipt_no,
    over_capacity = sl.id is not null and v_taken >= sl.capacity, last_error = null
  where id = b.id returning * into b;

  -- The receipt on WhatsApp (in place of the usual new-bill message) and by email.
  select * into m from public.members where id = m.id;
  v_url := rtrim(coalesce(nullif(cfg->>'site_url', ''), 'https://www.shaanfitness.com'), '/') || '/booking/receipt/' || b.token;
  v_text := 'Hi ' || m.first_name || ', welcome to ' || st.name || '.' || E'\n\n'
    || 'Payment received: Rs. ' || app.money_text(b.amount) || ' for ' || b.program_name || ' (' || b.term_label || ').' || E'\n'
    || 'Starts ' || to_char(b.start_date, 'FMDy FMDD Mon YYYY') || ', ' || b.slot_text || '.' || E'\n'
    || 'Receipt ' || coalesce(b.receipt_no, '') || ': ' || v_url || E'\n\n'
    || 'We will call you to confirm your first session. Please arrive 10 minutes early.';
  perform app.queue_message(m, 'whatsapp', 'bill', v_text, null, 'bill:' || v_sub.id);
  if b.email is not null then
    insert into public.messages (studio_id, channel, member_id, to_name, to_address, subject, body, source, dedupe_key)
    values (b.studio_id, 'email', m.id, m.full_name, b.email, 'Your ' || st.name || ' receipt ' || coalesce(b.receipt_no, ''), v_text, 'bill', 'online:' || b.id)
    on conflict (studio_id, channel, dedupe_key) where dedupe_key is not null do nothing;
  end if;

  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, subscription_id, source)
  values (b.studio_id, m.id, 'Confirmation Calls', now(), 'open', 'Phone',
    'Booked and paid online: ' || b.program_name || ' (' || b.term_label || '), ' || b.slot_text || ', from ' || to_char(b.start_date, 'FMDD Mon YYYY')
    || '. Rs. ' || app.money_text(b.amount) || ' paid by Razorpay.'
    || case when b.founding then ' Founding member: keeps this price on on-time renewals, free body-composition assessment.' else '' end
    || case when b.over_capacity then ' This start time was already full when the payment came in: offer another time.' else '' end
    || coalesce(' ' || v_summary, '') || ' Call to welcome them and fix their first session.',
    v_sub.id, 'system')
  on conflict do nothing;
  perform app.add_alert(b.studio_id, 'booking', m.id, b.name || ' booked ' || b.program_name || ' online',
    b.term_label || ' from ' || to_char(b.start_date, 'FMDD Mon') || ' · ' || b.slot_text || ' · Rs. ' || app.money_text(b.amount) || ' paid',
    '/online-bookings', b.id);
  return b;
end $$;

-- Someone the front desk should call: a request (online payments not set up) or a booking they didn't finish paying.
create or replace function app.booking_lead(p_id uuid, p_why text)
returns void language plpgsql security definer set search_path = '' as $$
declare b public.online_bookings; m public.members; v_first text; v_last text; v_note text;
begin
  select * into b from public.online_bookings where id = p_id;
  if b.id is null or b.lead_at is not null then return; end if;
  select x.* into m from public.members x
  where x.studio_id = b.studio_id and x.deleted_at is null and app.same_phone(x.phone, b.phone)
  order by (x.kind = 'member') desc, x.created_at desc limit 1;
  if m.id is null then
    v_first := left(split_part(b.name, ' ', 1), 60);
    v_last := left(nullif(trim(substr(b.name, length(split_part(b.name, ' ', 1)) + 1)), ''), 60);
    insert into public.members (studio_id, kind, first_name, last_name, phone, email, source_promotion, enquiry_date)
    values (b.studio_id, 'enquiry', v_first, v_last, b.phone, b.email, 'Website', app.today(b.studio_id))
    returning * into m;
  end if;
  v_note := case when p_why = 'request' then 'Asked to book on the website: ' else 'Started booking on the website but didn''t finish paying: ' end
    || b.program_name || ' (' || b.term_label || '), ' || b.slot_text || ', from ' || to_char(b.start_date, 'FMDD Mon YYYY')
    || ', Rs. ' || app.money_text(b.amount) || '.'
    || coalesce(' ' || nullif(left(trim(coalesce(b.consult->>'summary', '')), 600), ''), '')
    || case when p_why = 'request' then ' Online payments are not set up yet: call to confirm the seat and take the payment.'
            else ' Call to help them finish.' end;
  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, expected_amount, source)
  values (b.studio_id, m.id, 'Ready To Sign Up', now(), 'open', 'Phone', v_note, b.amount, 'system')
  on conflict do nothing;
  perform app.add_alert(b.studio_id, 'booking', m.id,
    case when p_why = 'request' then b.name || ' wants to book ' || b.program_name else b.name || ' didn''t finish booking ' || b.program_name end,
    v_note, '/online-bookings', b.id);
  update public.online_bookings set lead_at = now(), member_id = coalesce(member_id, m.id) where id = b.id;
end $$;

-- Pay with Razorpay's checkout: the signature proves the payment is for this booking's order.
--   p: token, order_id, payment_id, signature
create or replace function public.booking_confirm(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare b public.online_bookings; v_secret text;
begin
  select * into b from public.online_bookings where token = p->>'token';
  if b.id is null then raise exception 'We could not find that booking.'; end if;
  if b.status = 'paid' then return jsonb_build_object('status', 'paid', 'token', b.token); end if;
  if b.rzp_order_id is null or b.rzp_order_id is distinct from p->>'order_id' or nullif(p->>'payment_id', '') is null then
    raise exception 'This payment does not match the booking. If money was taken, call us with the payment ID.';
  end if;
  select value into v_secret from public.studio_secrets where studio_id = b.studio_id and key = 'razorpay_key_secret';
  if v_secret is null or app.hmac_hex(b.rzp_order_id || '|' || (p->>'payment_id'), v_secret) <> lower(coalesce(p->>'signature', '')) then
    raise exception 'We could not verify this payment yet. If money was taken it is safe: we check with Razorpay and confirm within minutes. Payment ID: %', p->>'payment_id';
  end if;
  b := app.booking_finalize(b.id, p->>'payment_id', p->>'signature', 'checkout');
  return jsonb_build_object('status', 'paid', 'token', b.token);
end $$;

-- Looks up an order at Razorpay; a payment that went through makes the booking paid. Returns the booking's status.
create or replace function app.booking_poll(p_id uuid, p_via text)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare b public.online_bookings; r jsonb; it jsonb;
begin
  select * into b from public.online_bookings where id = p_id;
  if b.id is null or b.rzp_order_id is null or b.status not in ('held', 'expired', 'replaced', 'failed') then return b.status; end if;
  update public.online_bookings set last_checked_at = now() where id = b.id;
  r := app.razorpay(b.studio_id, 'GET', '/orders/' || b.rzp_order_id || '/payments');
  if coalesce((r->>'status')::int, 0) not between 200 and 299 then
    update public.online_bookings set last_error = left('Razorpay: ' || coalesce(r->'body'->'error'->>'description', r->>'status'), 300) where id = b.id;
    return b.status;
  end if;
  for it in select * from jsonb_array_elements(coalesce(r->'body'->'items', '[]'::jsonb)) loop
    if it->>'status' in ('captured', 'authorized') and (it->>'amount')::bigint = round(b.amount * 100)::bigint then
      b := app.booking_finalize(b.id, it->>'id', null, p_via, it->>'method');
      if it->>'status' = 'captured' then update public.online_bookings set captured_at = coalesce(captured_at, now()) where id = b.id; end if;
      return 'paid';
    end if;
  end loop;
  return b.status;
end $$;

-- Makes sure the money of a paid booking is captured (Razorpay refunds payments left authorized).
create or replace function app.booking_capture(p_id uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare b public.online_bookings; r jsonb;
begin
  select * into b from public.online_bookings where id = p_id;
  if b.id is null or b.status <> 'paid' or b.captured_at is not null or b.rzp_payment_id is null then return; end if;
  update public.online_bookings set last_checked_at = now() where id = b.id;
  r := app.razorpay(b.studio_id, 'GET', '/payments/' || b.rzp_payment_id);
  if r->'body'->>'status' = 'authorized' then
    r := app.razorpay(b.studio_id, 'POST', '/payments/' || b.rzp_payment_id || '/capture',
                      jsonb_build_object('amount', round(b.amount * 100)::bigint, 'currency', 'INR'));
  end if;
  if r->'body'->>'status' = 'captured' then
    update public.online_bookings set captured_at = now(), rzp_method = coalesce(rzp_method, r->'body'->>'method'), last_error = null where id = b.id;
  elsif r->'body'->>'status' in ('refunded', 'failed') then
    update public.online_bookings set last_error = 'Razorpay shows this payment as ' || (r->'body'->>'status') || '.' where id = b.id;
    perform app.add_alert(b.studio_id, 'booking', b.member_id, 'Check ' || b.name || '’s online payment',
      'Razorpay shows payment ' || b.rzp_payment_id || ' as ' || (r->'body'->>'status') || '. The subscription was made when it was paid.', '/online-bookings', b.id);
  else
    update public.online_bookings set last_error = left('Razorpay: ' || coalesce(r->'body'->'error'->>'description', r->>'status', 'no answer'), 300) where id = b.id;
  end if;
end $$;

-- The receipt page (by its link).
create or replace function public.booking_receipt(p_token text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'status', b.status, 'token', b.token, 'name', b.name,
    'phone', left(b.phone, 2) || repeat('•', 6) || right(b.phone, 2), 'email', b.email,
    'program', b.program, 'program_name', b.program_name, 'term', b.term, 'term_label', b.term_label, 'slot_text', b.slot_text, 'plan', b.plan,
    'start_date', b.start_date, 'end_date', b.end_date, 'amount', b.amount, 'general_price', b.general_price, 'founding', b.founding,
    'hold_until', b.hold_until, 'paid_at', b.paid_at, 'receipt_no', b.receipt_no, 'invoice_no', b.invoice_no,
    'member_code', (select m.member_code from public.members m where m.id = b.member_id),
    'payment_ref', b.rzp_payment_id, 'method', b.rzp_method, 'created_at', b.created_at,
    'studio', jsonb_build_object('name', st.name, 'branch', st.branch_name,
      'address', concat_ws(', ', nullif(st.street1, ''), nullif(st.street2, ''), nullif(st.locality, ''), nullif(st.city, ''), nullif(st.state, ''), nullif(st.pincode, '')),
      'phone', coalesce(nullif(st.settings->'website'->>'phone', ''), st.mobile), 'email', st.email, 'gstin', st.settings->'gst'->>'number'))
  from public.online_bookings b join public.studios st on st.id = b.studio_id
  where b.token = p_token and length(p_token) >= 24;
$$;

-- The receipt page asks this while a payment is still being confirmed.
create or replace function public.booking_check(p_token text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare b public.online_bookings;
begin
  select * into b from public.online_bookings where token = p_token and length(p_token) >= 24;
  if b.id is null then return null; end if;
  if b.status in ('held', 'expired', 'replaced') and b.rzp_order_id is not null and b.created_at > now() - interval '2 days'
     and (b.last_checked_at is null or b.last_checked_at < now() - interval '10 seconds') then
    begin
      perform app.booking_poll(b.id, 'check');
    exception when others then
      update public.online_bookings set last_error = left(sqlerrm, 300), last_checked_at = now() where id = b.id;
    end;
  end if;
  return public.booking_receipt(p_token);
end $$;

-- Razorpay's webhook (relayed as it came by the website's worker, so the signature can be checked on the raw body).
create or replace function public.razorpay_webhook(p_body text, p_signature text)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare j jsonb; v_order text; v_pay jsonb; b public.online_bookings; v_secret text;
begin
  begin j := p_body::jsonb; exception when others then return 'ignored'; end;
  v_pay := j#>'{payload,payment,entity}';
  v_order := coalesce(v_pay->>'order_id', j#>>'{payload,order,entity,id}');
  if v_order is null then return 'ignored'; end if;
  select * into b from public.online_bookings where rzp_order_id = v_order;
  if b.id is null then return 'ignored'; end if;
  select value into v_secret from public.studio_secrets where studio_id = b.studio_id and key = 'razorpay_webhook_secret';
  if v_secret is null or app.hmac_hex(p_body, v_secret) <> lower(coalesce(p_signature, '')) then return 'bad signature'; end if;
  if j->>'event' in ('payment.captured', 'payment.authorized', 'order.paid') and v_pay->>'id' is not null then
    if (v_pay->>'amount')::bigint <> round(b.amount * 100)::bigint then
      update public.online_bookings set last_error = 'Razorpay sent a payment of a different amount: ' || (v_pay->>'id') where id = b.id;
      return 'amount differs';
    end if;
    b := app.booking_finalize(b.id, v_pay->>'id', null, 'webhook', v_pay->>'method');
    if j->>'event' in ('payment.captured', 'order.paid') or v_pay->>'status' = 'captured' then
      update public.online_bookings set captured_at = coalesce(captured_at, now()), rzp_method = coalesce(rzp_method, v_pay->>'method') where id = b.id;
    end if;
  elsif j->>'event' = 'payment.failed' and b.status = 'held' then
    update public.online_bookings set last_error = left('Payment failed: ' || coalesce(v_pay->>'error_description', 'no reason given'), 300) where id = b.id;
  end if;
  return 'ok';
end $$;

-- Every 5 minutes: holds that ran out are checked at Razorpay (paid → member; not paid → the front desk calls them),
-- and paid bookings are checked until their money is captured.
create or replace function app.run_booking_sweep()
returns int language plpgsql security definer set search_path = '' as $$
declare r record; v_n int := 0; v_status text;
begin
  for r in select id from public.online_bookings
           where status = 'held' and hold_until < now() - interval '1 minute' order by hold_until limit 25 loop
    begin
      v_status := app.booking_poll(r.id, 'sweep');
      if v_status <> 'paid' then
        update public.online_bookings set status = 'expired' where id = r.id and status = 'held';
        perform app.booking_lead(r.id, 'abandoned');
      end if;
      v_n := v_n + 1;
    exception when others then
      update public.online_bookings set last_error = left(sqlerrm, 300), last_checked_at = now() where id = r.id;
    end;
  end loop;
  for r in select id from public.online_bookings
           where status = 'paid' and captured_at is null and rzp_payment_id is not null and paid_at > now() - interval '5 days'
             and (last_checked_at is null or last_checked_at < now() - interval '4 minutes') order by paid_at limit 25 loop
    begin
      perform app.booking_capture(r.id);
      v_n := v_n + 1;
    exception when others then
      update public.online_bookings set last_error = left(sqlerrm, 300), last_checked_at = now() where id = r.id;
    end;
  end loop;
  -- Replaced holds whose order was never paid: checked once, then left.
  for r in select id from public.online_bookings
           where status = 'replaced' and rzp_order_id is not null and last_checked_at is null and created_at < now() - interval '20 minutes' limit 25 loop
    begin perform app.booking_poll(r.id, 'sweep'); exception when others then null; end;
  end loop;
  return v_n;
end $$;

-- ---------------------------------------------------------------------------
-- For the dashboard
-- ---------------------------------------------------------------------------
-- Settings › Online booking: the settings, Razorpay's state (never the secrets), the start times with seats today.
create or replace function public.booking_admin(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare cfg jsonb; v_today date;
begin
  if not app.is_desk(p_studio) then raise exception 'Only the owner and front desk can see this'; end if;
  cfg := app.booking_settings(p_studio);
  v_today := app.today(p_studio);
  return jsonb_build_object(
    'settings', cfg, 'saved', (select s.settings ? 'booking' from public.studios s where s.id = p_studio),
    'http', app.http_ready(), 'pay', app.pay_ready(p_studio),
    'secrets', (select coalesce(jsonb_object_agg(key, updated_at), '{}'::jsonb) from public.studio_secrets
                where studio_id = p_studio and key in ('razorpay_key_secret', 'razorpay_webhook_secret')),
    'founding', app.booking_founding(p_studio, cfg),
    'slots', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'program', s.program, 'label', s.label,
        'start', to_char(s.start_time, 'HH24:MI'), 'end', to_char(s.end_time, 'HH24:MI'), 'capacity', s.capacity, 'prices', s.prices,
        'note', s.note, 'batch_id', s.batch_id, 'batch_name', bt.name, 'active', s.active,
        'taken', app.slot_taken(s.id, greatest(v_today, coalesce(nullif(app.booking_program(cfg, s.program)->>'start_from', '')::date, v_today)),
                                      greatest(v_today, coalesce(nullif(app.booking_program(cfg, s.program)->>'start_from', '')::date, v_today))))
        order by s.program, s.start_time), '[]'::jsonb)
      from public.online_slots s left join public.batches bt on bt.id = s.batch_id where s.studio_id = p_studio),
    'batches', (select coalesce(jsonb_agg(jsonb_build_object('id', bt.id, 'name', bt.name, 'start', to_char(bt.start_time, 'HH24:MI'),
        'end', to_char(bt.end_time, 'HH24:MI')) order by bt.start_time, bt.name), '[]'::jsonb)
      from public.batches bt where bt.studio_id = p_studio and bt.active));
end $$;

-- The programs and plan lengths, made safe to keep.
create or replace function app.clean_booking_programs(p jsonb)
returns jsonb language plpgsql immutable as $$
declare o jsonb; t jsonb; v_out jsonb := '[]'::jsonb; v_terms jsonb; v_codes text[] := '{}'; v_tcodes text[]; v_name text; v_code text; v_tcode text;
  v_days int; v_sessions int; v_ext int; v_price numeric; v_gp numeric; v_inc jsonb;
begin
  if p is null or jsonb_typeof(p) <> 'array' or jsonb_array_length(p) = 0 then raise exception 'Add at least one program'; end if;
  if jsonb_array_length(p) > 10 then raise exception 'At most 10 programs'; end if;
  for o in select * from jsonb_array_elements(p) loop
    v_code := lower(trim(coalesce(o->>'code', '')));
    v_name := left(regexp_replace(trim(coalesce(o->>'name', '')), '\s+', ' ', 'g'), 60);
    if v_code !~ '^[a-z0-9_]{2,20}$' then raise exception 'A program code must be 2 to 20 letters or numbers (%)', coalesce(nullif(v_name, ''), v_code); end if;
    if v_code = any (v_codes) then raise exception 'Two programs have the code %', v_code; end if;
    v_codes := v_codes || v_code;
    if v_name = '' then raise exception 'Every program needs a name'; end if;
    if coalesce(o->>'family', '') not in ('coaching', 'general') then raise exception 'Choose coaching or general for %', v_name; end if;
    if coalesce(o->>'kind', '') not in ('gym', 'pt') then raise exception 'Choose gym or personal training for %', v_name; end if;
    if jsonb_typeof(o->'terms') <> 'array' or jsonb_array_length(o->'terms') = 0 then raise exception 'Add a plan length to %', v_name; end if;
    if jsonb_array_length(o->'terms') > 6 then raise exception '% has more than 6 plan lengths', v_name; end if;
    begin
      perform nullif(o->>'sale_from', '')::date, nullif(o->>'start_from', '')::date;
    exception when others then raise exception 'Check the dates of %', v_name;
    end;
    v_terms := '[]'::jsonb; v_tcodes := '{}';
    for t in select * from jsonb_array_elements(o->'terms') loop
      v_tcode := lower(trim(coalesce(t->>'code', '')));
      if v_tcode !~ '^[a-z0-9]{1,8}$' then raise exception 'A plan length code must be 1 to 8 letters or numbers (%)', v_name; end if;
      if v_tcode = any (v_tcodes) then raise exception '% has two plan lengths with the code %', v_name, v_tcode; end if;
      v_tcodes := v_tcodes || v_tcode;
      begin
        v_days := round(nullif(trim(t->>'days'), '')::numeric)::int;
        v_sessions := round(nullif(trim(t->>'sessions'), '')::numeric)::int;
        v_ext := coalesce(round(nullif(trim(t->>'extension_days'), '')::numeric)::int, 0);
        v_price := round(nullif(trim(t->>'price'), '')::numeric);
        v_gp := round(nullif(trim(t->>'general_price'), '')::numeric);
      exception when others then raise exception 'Days, sessions and prices must be numbers (%)', v_name;
      end;
      if v_days is null or v_days < 1 or v_days > 400 then raise exception 'Days must be between 1 and 400 (%)', v_name; end if;
      if v_sessions is not null and (v_sessions < 1 or v_sessions > 400) then raise exception 'Sessions must be between 1 and 400 (%)', v_name; end if;
      if v_ext < 0 or v_ext > 120 then raise exception 'Extension must be 0 to 120 days (%)', v_name; end if;
      if v_price is not null and (v_price < 1 or v_price > 9999999) then raise exception 'That price is out of range (%)', v_name; end if;
      if v_gp is not null and (v_gp < 1 or v_gp > 9999999) then raise exception 'That price is out of range (%)', v_name; end if;
      if o->>'family' = 'coaching' and v_price is null then raise exception 'Give % a price for %', v_name, coalesce(nullif(trim(t->>'label'), ''), v_tcode); end if;
      v_terms := v_terms || jsonb_build_array(jsonb_build_object('code', v_tcode,
        'label', coalesce(left(nullif(trim(t->>'label'), ''), 30), v_tcode), 'days', v_days, 'sessions', v_sessions, 'extension_days', v_ext,
        'price', v_price, 'general_price', v_gp, 'steam', left(nullif(trim(coalesce(t->>'steam', '')), ''), 120)));
    end loop;
    v_inc := coalesce((select jsonb_agg(left(trim(x), 120)) from jsonb_array_elements_text(case when jsonb_typeof(o->'includes') = 'array' then o->'includes' else '[]'::jsonb end) x
                       where trim(x) <> ''), '[]'::jsonb);
    v_out := v_out || jsonb_build_array(jsonb_build_object('code', v_code, 'name', v_name, 'family', o->>'family', 'kind', o->>'kind',
      'active', coalesce((o->>'active')::boolean, true),
      'format', left(nullif(trim(coalesce(o->>'format', '')), ''), 120), 'summary', left(nullif(trim(coalesce(o->>'summary', '')), ''), 200),
      'sale_from', nullif(o->>'sale_from', ''), 'start_from', nullif(o->>'start_from', ''), 'includes', v_inc, 'terms', v_terms));
  end loop;
  return v_out;
end $$;

--   p: enabled, key_id, hold_minutes, days_ahead, founding {program, from, to, limit}, programs [...]
create or replace function public.save_booking_settings(p_studio uuid, p jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare cfg jsonb; v_key text; f jsonb;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change online booking'; end if;
  cfg := app.booking_settings(p_studio);
  if p ? 'enabled' then cfg := cfg || jsonb_build_object('enabled', coalesce((p->>'enabled')::boolean, true)); end if;
  if p ? 'key_id' then
    v_key := nullif(trim(coalesce(p->>'key_id', '')), '');
    if v_key is not null and v_key !~ '^rzp_(test|live)_[A-Za-z0-9]{6,40}$' then
      raise exception 'The Key Id starts with rzp_test_ or rzp_live_ (Razorpay › Account & Settings › API Keys)';
    end if;
    cfg := cfg || jsonb_build_object('key_id', v_key);
  end if;
  if p ? 'hold_minutes' then cfg := cfg || jsonb_build_object('hold_minutes', least(greatest(coalesce((p->>'hold_minutes')::int, 15), 5), 60)); end if;
  if p ? 'days_ahead' then cfg := cfg || jsonb_build_object('days_ahead', least(greatest(coalesce((p->>'days_ahead')::int, 60), 7), 180)); end if;
  if p ? 'founding' then
    f := p->'founding';
    if f is null or jsonb_typeof(f) <> 'object' or nullif(f->>'program', '') is null then
      cfg := cfg || jsonb_build_object('founding', null);
    else
      begin perform (f->>'from')::date, (f->>'to')::date; exception when others then raise exception 'Check the founding offer dates'; end;
      cfg := cfg || jsonb_build_object('founding', jsonb_build_object('program', f->>'program', 'from', f->>'from', 'to', f->>'to',
        'limit', least(greatest(coalesce((f->>'limit')::int, 0), 0), 1000)));
    end if;
  end if;
  if p ? 'programs' then cfg := cfg || jsonb_build_object('programs', app.clean_booking_programs(p->'programs')); end if;
  update public.studios set settings = settings || jsonb_build_object('booking', cfg) where id = p_studio;
end $$;

-- The start times, all at once: rows with an id are changed, rows without one are added, and start times left out are
-- switched off (kept, so earlier bookings still show where they were).
--   p: [{id?, program, label, start, end, capacity, prices {term: price}?, note?, batch_id?, active}]
create or replace function public.save_online_slots(p_studio uuid, p jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare o jsonb; v_ids uuid[] := '{}'; v_id uuid; v_start time; v_end time; v_cap int; v_prices jsonb; k text;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change online booking'; end if;
  if p is null or jsonb_typeof(p) <> 'array' then raise exception 'The start times are not valid'; end if;
  if jsonb_array_length(p) > 120 then raise exception 'At most 120 start times'; end if;
  for o in select * from jsonb_array_elements(p) loop
    begin
      v_start := (o->>'start')::time; v_end := (o->>'end')::time; v_cap := (o->>'capacity')::int;
    exception when others then raise exception 'Check the times and seats of % %', coalesce(o->>'label', ''), coalesce(o->>'start', '');
    end;
    if v_start is null or v_end is null or v_end <= v_start then raise exception 'A start time ends before it starts (% %)', coalesce(o->>'label', ''), coalesce(o->>'start', ''); end if;
    if v_cap is null or v_cap < 1 or v_cap > 200 then raise exception 'Seats must be between 1 and 200 (% %)', coalesce(o->>'label', ''), o->>'start'; end if;
    v_prices := null;
    if jsonb_typeof(o->'prices') = 'object' then
      v_prices := '{}'::jsonb;
      for k in select jsonb_object_keys(o->'prices') loop
        if nullif(trim(o->'prices'->>k), '') is not null then
          begin
            v_prices := v_prices || jsonb_build_object(k, round((o->'prices'->>k)::numeric));
          exception when others then raise exception 'Prices must be numbers (% %)', coalesce(o->>'label', ''), o->>'start';
          end;
          if (v_prices->>k)::numeric < 1 then raise exception 'Prices must be more than 0 (% %)', coalesce(o->>'label', ''), o->>'start'; end if;
        end if;
      end loop;
      if v_prices = '{}'::jsonb then v_prices := null; end if;
    end if;
    v_id := null;
    begin v_id := nullif(o->>'id', '')::uuid; exception when others then v_id := null; end;
    if v_id is not null and exists (select 1 from public.online_slots where id = v_id and studio_id = p_studio) then
      update public.online_slots set program = lower(trim(o->>'program')), label = left(trim(coalesce(o->>'label', '')), 40),
        start_time = v_start, end_time = v_end, capacity = v_cap, prices = v_prices, note = left(nullif(trim(coalesce(o->>'note', '')), ''), 160),
        batch_id = (select bt.id from public.batches bt where bt.id = nullif(o->>'batch_id', '')::uuid and bt.studio_id = p_studio),
        active = coalesce((o->>'active')::boolean, true)
      where id = v_id;
    else
      insert into public.online_slots (studio_id, program, label, start_time, end_time, capacity, prices, note, batch_id, active)
      values (p_studio, lower(trim(o->>'program')), left(trim(coalesce(o->>'label', '')), 40), v_start, v_end, v_cap, v_prices,
        left(nullif(trim(coalesce(o->>'note', '')), ''), 160),
        (select bt.id from public.batches bt where bt.id = nullif(o->>'batch_id', '')::uuid and bt.studio_id = p_studio),
        coalesce((o->>'active')::boolean, true))
      on conflict (studio_id, program, start_time) do update set label = excluded.label, end_time = excluded.end_time, capacity = excluded.capacity,
        prices = excluded.prices, note = excluded.note, batch_id = excluded.batch_id, active = excluded.active
      returning id into v_id;
    end if;
    v_ids := v_ids || v_id;
  end loop;
  update public.online_slots set active = false where studio_id = p_studio and not (id = any (v_ids));
end $$;

-- The bookings list (newest first).
create or replace function public.online_booking_list(p_studio uuid, p_status text default null, p_limit int default 200)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_desk(p_studio) then raise exception 'Only the owner and front desk can see this'; end if;
  return (select coalesce(jsonb_agg(x order by x.created_at desc), '[]'::jsonb) from (
    select b.id, b.created_at, b.status, b.name, b.phone, b.email, b.program, b.program_name, b.term_label, b.slot_text, b.start_date, b.end_date,
      b.amount, b.general_price, b.founding, b.consult->>'summary' as summary, b.recommended, b.hold_until, b.paid_at, b.paid_via, b.captured_at,
      b.rzp_order_id, b.rzp_payment_id, b.rzp_method, b.member_id, b.subscription_id, b.invoice_no, b.receipt_no, b.over_capacity,
      b.lead_at, b.last_error, b.token, m.member_code, m.enquiry_code
    from public.online_bookings b left join public.members m on m.id = b.member_id
    where b.studio_id = p_studio and (p_status is null or b.status = p_status)
    order by b.created_at desc limit least(greatest(coalesce(p_limit, 200), 1), 500)) x);
end $$;

-- "Check with Razorpay" from the bookings list.
create or replace function public.booking_recheck(p_id uuid)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare b public.online_bookings;
begin
  select * into b from public.online_bookings where id = p_id;
  if b.id is null or not app.is_desk(b.studio_id) then raise exception 'Booking not found'; end if;
  if b.status = 'paid' then perform app.booking_capture(b.id); return 'paid'; end if;
  return app.booking_poll(b.id, 'check');
end $$;

-- ---------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------
revoke all on function public.booking_catalog(text), public.booking_availability(jsonb), public.booking_start(jsonb), public.booking_confirm(jsonb),
  public.booking_receipt(text), public.booking_check(text), public.razorpay_webhook(text, text) from public;
grant execute on function public.booking_catalog(text), public.booking_availability(jsonb), public.booking_start(jsonb), public.booking_confirm(jsonb),
  public.booking_receipt(text), public.booking_check(text), public.razorpay_webhook(text, text) to anon, authenticated;
revoke all on function public.booking_admin(uuid), public.save_booking_settings(uuid, jsonb), public.save_online_slots(uuid, jsonb),
  public.online_booking_list(uuid, text, int), public.booking_recheck(uuid) from public, anon;
grant execute on function public.booking_admin(uuid), public.save_booking_settings(uuid, jsonb), public.save_online_slots(uuid, jsonb),
  public.online_booking_list(uuid, text, int), public.booking_recheck(uuid) to authenticated;

-- Every studio starts with the Final Plan 2027 timetable (and a new branch gets it when it is added).
select app.seed_online_slots(id) from public.studios;
create or replace function app.seed_slots_on_studio()
returns trigger language plpgsql security definer set search_path = '' as $$
begin perform app.seed_online_slots(new.id); return null; end $$;
drop trigger if exists studios_seed_online_slots on public.studios;
create trigger studios_seed_online_slots after insert on public.studios for each row execute function app.seed_slots_on_studio();

-- The 5-minute check (Supabase has pg_cron; plain Postgres for tests doesn't).
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-bookings';
      perform cron.schedule('shaan-bookings', '*/5 * * * *', 'select app.run_booking_sweep()');
    exception when others then
      raise notice 'Booking checks not scheduled (%). Turn on pg_cron in Supabase › Database › Extensions, then run this file again.', sqlerrm;
    end;
  end if;
end $$;

-- ===== 20261201000027_booking_funnel.sql =====
-- Part 14: Day Club all day; the booking funnel, where visitors came from, and "send me my plan".
-- Day Club now runs 13 start times, 10:00 AM to 6:00 PM, 10 seats each. The 5:00, 5:30 and 6:00 PM evening times are
-- Day Club times (the Evening program is switched off; its bookings are kept). 4:00 and 4:30 PM are new and priced like
-- 3:30 PM until the owner sets their own.
-- The website records each booking step per browser session (no names), and where the visitor came from (campaign
-- tags, the site that sent them), so the dashboard shows where people drop off and which campaigns bring paying
-- members. A visitor can have the plan the consultation recommended sent to their WhatsApp, which also asks the
-- front desk to call them.

-- ---------------------------------------------------------------------------
-- Day Club, 10 AM to 7:30 PM
-- ---------------------------------------------------------------------------
create or replace function app.default_booking()
returns jsonb language sql immutable as $$
  select '{
    "enabled": true, "key_id": null, "hold_minutes": 15, "days_ahead": 60, "site_url": "https://www.shaanfitness.com", "founding": {"program": "dayclub", "from": "2026-12-08", "to": "2026-12-31", "limit": 50},
    "programs": [
      {"code": "advanced", "name": "Advanced Training", "family": "coaching", "kind": "gym", "active": true, "format": "Group of about 8, one coach", "sale_from": null, "start_from": null, "summary": "Coached group training at a fixed time, six days a week.", "includes": ["Six coached sessions a week at your start time", "Strength, conditioning and mobility in planned blocks", "Your coach corrects every rep", "Monthly body-composition check", "The Shaan app"],
       "terms": [
         {"code": "4w", "label": "4 weeks", "days": 28, "sessions": null, "extension_days": 7, "price": 4999, "general_price": null, "steam": "2 shared steam sessions"},
         {"code": "12w", "label": "12 weeks", "days": 84, "sessions": null, "extension_days": 21, "price": 13999, "general_price": null, "steam": "6 shared steam sessions"}
       ]},
      {"code": "elite", "name": "Elite Coaching", "family": "coaching", "kind": "pt", "active": true, "format": "One coach, two of you, side by side", "sale_from": null, "start_from": null, "summary": "Side-by-side personal training: your coach and a training partner.", "includes": ["12 sessions with your coach beside you", "Your own written plan", "A diet plan around the food you eat", "Weekly progress check", "The Shaan app"],
       "terms": [
         {"code": "4w", "label": "4 weeks", "days": 28, "sessions": 12, "extension_days": 14, "price": 7999, "general_price": null, "steam": "4 shared steam sessions with your training partner"},
         {"code": "12w", "label": "12 weeks", "days": 84, "sessions": 36, "extension_days": 42, "price": 21999, "general_price": null, "steam": "12 shared steam sessions with your training partner"}
       ]},
      {"code": "vip", "name": "VIP Coaching", "family": "coaching", "kind": "pt", "active": true, "format": "One coach, only you", "sale_from": null, "start_from": null, "summary": "One-on-one personal training: the coach is yours for every session.", "includes": ["12 one-on-one sessions", "Fully personal programming and form correction", "A diet plan and weekly progress reviews", "Private steam sessions", "The Shaan app"],
       "terms": [
         {"code": "4w", "label": "4 weeks", "days": 28, "sessions": 12, "extension_days": 14, "price": 14999, "general_price": null, "steam": "8 private steam sessions"},
         {"code": "12w", "label": "12 weeks", "days": 84, "sessions": 36, "extension_days": 42, "price": 41999, "general_price": null, "steam": "24 private steam sessions"}
       ]},
      {"code": "club5am", "name": "5AM Club", "family": "general", "kind": "gym", "active": true, "format": "45-minute session at 5:00 AM", "sale_from": null, "start_from": "2027-01-01", "summary": "Train before the day starts, with a trainer on the floor.", "includes": ["Full equipment, cardio, AC and showers", "A trainer on the floor", "Biometric entry at your start time", "Monthly body-composition check"],
       "terms": [
         {"code": "1m", "label": "1 month", "days": 28, "sessions": null, "extension_days": 0, "price": null, "general_price": 2999, "steam": null},
         {"code": "3m", "label": "3 months", "days": 84, "sessions": null, "extension_days": 0, "price": null, "general_price": 7999, "steam": null},
         {"code": "6m", "label": "6 months", "days": 168, "sessions": null, "extension_days": 0, "price": null, "general_price": 12999, "steam": "3 shared steam sessions"},
         {"code": "12m", "label": "12 months", "days": 336, "sessions": null, "extension_days": 0, "price": null, "general_price": 20999, "steam": "12 shared steam sessions, one a month"}
       ]},
      {"code": "dayclub", "name": "SF Day Club", "family": "general", "kind": "gym", "active": true, "format": "90-minute sessions, a start every 30 minutes, 10 AM to 7:30 PM", "sale_from": "2026-12-08", "start_from": "2027-01-01", "summary": "Not a crowded gym. A coached studio, at a daytime price.", "includes": ["Full equipment, cardio, AC and showers", "A trainer on the floor", "Biometric entry at your start time", "Monthly progress check-in"],
       "terms": [
         {"code": "1m", "label": "1 month", "days": 28, "sessions": null, "extension_days": 0, "price": null, "general_price": 2999, "steam": null},
         {"code": "3m", "label": "3 months", "days": 84, "sessions": null, "extension_days": 0, "price": null, "general_price": 7999, "steam": null},
         {"code": "6m", "label": "6 months", "days": 168, "sessions": null, "extension_days": 0, "price": null, "general_price": 12999, "steam": "3 shared steam sessions"},
         {"code": "12m", "label": "12 months", "days": 336, "sessions": null, "extension_days": 0, "price": null, "general_price": 20999, "steam": "12 shared steam sessions, one a month"}
       ]},
      {"code": "evening", "name": "Evening", "family": "general", "kind": "gym", "active": false, "format": "90-minute sessions starting 5:00, 5:30 or 6:00 PM", "sale_from": null, "start_from": "2027-01-01", "summary": "After work, at a fixed start time, never crowded.", "includes": ["Full equipment, cardio, AC and showers", "A trainer on the floor", "Biometric entry at your start time", "Monthly body-composition check"],
       "terms": [
         {"code": "1m", "label": "1 month", "days": 28, "sessions": null, "extension_days": 0, "price": null, "general_price": 2999, "steam": null},
         {"code": "3m", "label": "3 months", "days": 84, "sessions": null, "extension_days": 0, "price": null, "general_price": 7999, "steam": null},
         {"code": "6m", "label": "6 months", "days": 168, "sessions": null, "extension_days": 0, "price": null, "general_price": 12999, "steam": "3 shared steam sessions"},
         {"code": "12m", "label": "12 months", "days": 336, "sessions": null, "extension_days": 0, "price": null, "general_price": 20999, "steam": "12 shared steam sessions, one a month"}
       ]}
    ]
  }'::jsonb;
$$;

create or replace function app.seed_online_slots(p_studio uuid)
returns int language plpgsql security definer set search_path = '' as $$
declare v_n int;
begin
  if exists (select 1 from public.online_slots where studio_id = p_studio) then return 0; end if;
  insert into public.online_slots (studio_id, program, label, start_time, end_time, capacity, prices, note)
  select p_studio, x.program, x.label, x.s::time, x.e::time, x.cap, x.prices::jsonb, x.note
  from (values
    ('club5am', '5AM Club', '05:00', '05:45', 14, '{"1m": 1999, "3m": 4999, "6m": 8999, "12m": 14999}', null),
    ('dayclub', 'Day Club', '10:00', '11:30', 10, '{"1m": 1499, "3m": 3999, "6m": 7499, "12m": 12999}', null),
    ('dayclub', 'Day Club', '10:30', '12:00', 10, '{"1m": 1299, "3m": 3499, "6m": 6499, "12m": 11499}', null),
    ('dayclub', 'Day Club', '11:00', '12:30', 10, '{"1m": 1199, "3m": 3199, "6m": 5999, "12m": 10499}', null),
    ('dayclub', 'Day Club', '11:30', '13:00', 10, '{"1m": 999, "3m": 2699, "6m": 4999, "12m": 8999}', null),
    ('dayclub', 'Day Club', '14:00', '15:30', 10, '{"1m": 999, "3m": 2699, "6m": 4999, "12m": 8999}', null),
    ('dayclub', 'Day Club', '14:30', '16:00', 10, '{"1m": 1199, "3m": 3199, "6m": 5999, "12m": 10499}', null),
    ('dayclub', 'Day Club', '15:00', '16:30', 10, '{"1m": 1299, "3m": 3499, "6m": 6499, "12m": 11499}', null),
    ('dayclub', 'Day Club', '15:30', '17:00', 10, '{"1m": 1499, "3m": 3999, "6m": 7499, "12m": 12999}', null),
    ('dayclub', 'Day Club', '16:00', '17:30', 10, '{"1m": 1499, "3m": 3999, "6m": 7499, "12m": 12999}', null),
    ('dayclub', 'Day Club', '16:30', '18:00', 10, '{"1m": 1499, "3m": 3999, "6m": 7499, "12m": 12999}', null),
    ('dayclub', 'Day Club', '17:00', '18:30', 10, '{"1m": 1999, "3m": 4999, "6m": 8999, "12m": 14999}', null),
    ('dayclub', 'Day Club', '17:30', '19:00', 10, '{"1m": 2499, "3m": 6499, "6m": 10999, "12m": 17999}', null),
    ('dayclub', 'Day Club', '18:00', '19:30', 10, '{"1m": 2999, "3m": 7999, "6m": 12999, "12m": 20999}', 'One shared steam session a month included'),
    ('advanced', 'Morning group', '06:15', '07:15', 8, null, null),
    ('advanced', 'Morning group', '07:30', '08:30', 8, null, null),
    ('advanced', 'Morning group', '08:45', '09:45', 8, null, null),
    ('advanced', 'Night group', '19:30', '20:30', 8, null, null),
    ('elite', 'Early morning', '05:00', '07:00', 4, null, 'Your coach fixes the exact time with you'),
    ('elite', 'Morning', '07:00', '10:00', 4, null, 'Your coach fixes the exact time with you'),
    ('elite', 'Late morning', '10:00', '13:00', 4, null, 'Your coach fixes the exact time with you'),
    ('elite', 'Afternoon', '14:00', '17:00', 4, null, 'Your coach fixes the exact time with you'),
    ('elite', 'Evening', '17:00', '19:30', 4, null, 'Your coach fixes the exact time with you'),
    ('elite', 'Night', '19:30', '21:00', 4, null, 'Your coach fixes the exact time with you'),
    ('vip', 'Early morning', '05:00', '07:00', 2, null, 'Your coach fixes the exact time with you'),
    ('vip', 'Morning', '07:00', '10:00', 2, null, 'Your coach fixes the exact time with you'),
    ('vip', 'Late morning', '10:00', '13:00', 2, null, 'Your coach fixes the exact time with you'),
    ('vip', 'Afternoon', '14:00', '17:00', 2, null, 'Your coach fixes the exact time with you'),
    ('vip', 'Evening', '17:00', '19:30', 2, null, 'Your coach fixes the exact time with you'),
    ('vip', 'Night', '19:30', '21:00', 2, null, 'Your coach fixes the exact time with you')
  ) as x(program, label, s, e, cap, prices, note);
  get diagnostics v_n = row_count;
  return v_n;
end $$;

do $$
declare s record; v_prices jsonb;
begin
  for s in select id from public.studios loop
    -- The evening start times become Day Club start times (same rows, so their bookings and seats carry over).
    update public.online_slots o set program = 'dayclub', label = 'Day Club'
    where o.studio_id = s.id and o.program = 'evening'
      and not exists (select 1 from public.online_slots d where d.studio_id = s.id and d.program = 'dayclub' and d.start_time = o.start_time);
    update public.online_slots set active = false where studio_id = s.id and program = 'evening';
    -- 4:00 and 4:30 PM, priced like 3:30 PM.
    if exists (select 1 from public.online_slots where studio_id = s.id and program = 'dayclub') then
      select prices into v_prices from public.online_slots where studio_id = s.id and program = 'dayclub' and start_time = '15:30';
      insert into public.online_slots (studio_id, program, label, start_time, end_time, capacity, prices)
      values (s.id, 'dayclub', 'Day Club', '16:00', '17:30', 10, coalesce(v_prices, '{"1m": 1499, "3m": 3999, "6m": 7499, "12m": 12999}')),
             (s.id, 'dayclub', 'Day Club', '16:30', '18:00', 10, coalesce(v_prices, '{"1m": 1499, "3m": 3999, "6m": 7499, "12m": 12999}'))
      on conflict (studio_id, program, start_time) do nothing;
      -- 10 members per start time.
      update public.online_slots set capacity = 10 where studio_id = s.id and program = 'dayclub';
    end if;
  end loop;
  -- Settings saved from the dashboard: Evening off, Day Club's new hours.
  update public.studios st set settings = jsonb_set(st.settings, '{booking,programs}', (
      select jsonb_agg(case when p->>'code' = 'evening' then p || '{"active": false}'::jsonb
                            when p->>'code' = 'dayclub' then p || '{"format": "90-minute sessions, a start every 30 minutes, 10 AM to 7:30 PM"}'::jsonb
                            else p end order by ord)
      from jsonb_array_elements(st.settings->'booking'->'programs') with ordinality t(p, ord)))
  where jsonb_typeof(st.settings->'booking'->'programs') = 'array';
end $$;

-- ---------------------------------------------------------------------------
-- Where visitors came from, and the steps they took
-- ---------------------------------------------------------------------------
alter table public.online_bookings add column if not exists source jsonb;
alter table public.online_bookings add column if not exists session text;

-- Campaign tags and the referring site, kept short and to known keys.
create or replace function app.clean_source(p jsonb)
returns jsonb language sql immutable as $$
  select case when jsonb_typeof(p) = 'object' then nullif(jsonb_strip_nulls(jsonb_build_object(
    'utm_source', left(nullif(regexp_replace(lower(trim(p->>'utm_source')), '[^a-z0-9 ._/-]', '', 'g'), ''), 60),
    'utm_medium', left(nullif(regexp_replace(lower(trim(p->>'utm_medium')), '[^a-z0-9 ._/-]', '', 'g'), ''), 60),
    'utm_campaign', left(nullif(regexp_replace(trim(p->>'utm_campaign'), '[^A-Za-z0-9 ._/+-]', '', 'g'), ''), 100),
    'utm_content', left(nullif(regexp_replace(trim(p->>'utm_content'), '[^A-Za-z0-9 ._/+-]', '', 'g'), ''), 100),
    'utm_term', left(nullif(regexp_replace(trim(p->>'utm_term'), '[^A-Za-z0-9 ._/+-]', '', 'g'), ''), 100),
    'gclid', case when nullif(p->>'gclid', '') is not null then true end,
    'fbclid', case when nullif(p->>'fbclid', '') is not null then true end,
    'ref', left(nullif(regexp_replace(lower(trim(p->>'ref')), '[^a-z0-9.-]', '', 'g'), ''), 80),
    'landing', left(nullif(regexp_replace(trim(p->>'landing'), '[^A-Za-z0-9/._-]', '', 'g'), ''), 80))), '{}'::jsonb) end;
$$;

-- One name per source for the dashboard: the campaign's source, else the ad click, else the referring site, else direct.
create or replace function app.source_name(p jsonb)
returns text language sql immutable as $$
  select coalesce(
    nullif(p->>'utm_source', ''),
    case when (p->>'gclid')::boolean then 'google ads' when (p->>'fbclid')::boolean then 'facebook / instagram' end,
    case when p->>'ref' ~ '(^|\.)(instagram|facebook|fb|whatsapp|wa)\.(com|me)$' then regexp_replace(p->>'ref', '^(l\.|lm\.|m\.|www\.)', '')
         when p->>'ref' ~ '(^|\.)google\.' then 'google'
         when nullif(p->>'ref', '') is not null then regexp_replace(p->>'ref', '^www\.', '') end,
    'direct');
$$;

create or replace function app.clean_session(p text)
returns text language sql immutable as $$ select case when p ~ '^[A-Za-z0-9_-]{16,64}$' then p end $$;

create table if not exists public.booking_events (
  id bigserial primary key,
  studio_id uuid not null references public.studios(id) on delete cascade,
  session text not null,
  event text not null check (event in ('open', 'consult', 'plan', 'times', 'slot', 'details', 'pay', 'paid', 'lead')),
  program text,
  amount numeric(12,2),
  source jsonb,
  created_at timestamptz not null default now()
);
create index if not exists booking_events_studio_idx on public.booking_events (studio_id, created_at desc);
create index if not exists booking_events_session_idx on public.booking_events (session, event);
alter table public.booking_events enable row level security;
drop policy if exists booking_events_read on public.booking_events;
create policy booking_events_read on public.booking_events for select to authenticated using (app.is_desk(studio_id));
revoke all on public.booking_events from anon, authenticated;
grant select on public.booking_events to authenticated;

-- One step, once per session (a step repeated within 30 minutes is the same step).
create or replace function app.track_event(p_studio uuid, p_session text, p_event text, p_program text, p_amount numeric, p_source jsonb)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_studio is null or app.clean_session(p_session) is null then return; end if;
  if exists (select 1 from public.booking_events where session = p_session and event = p_event and program is not distinct from p_program
             and created_at > now() - interval '30 minutes') then return; end if;
  if (select count(*) from public.booking_events where session = p_session) >= 80 then return; end if;
  insert into public.booking_events (studio_id, session, event, program, amount, source)
  values (p_studio, p_session, p_event, left(p_program, 20), p_amount, app.clean_source(p_source));
end $$;

-- From the website: a step of the booking (no names or numbers, only the step, the program and the campaign).
--   p: studio?, session, event, program?, source?
create or replace function public.booking_track(p jsonb)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare v_studio uuid := app.booking_studio(p->>'studio');
begin
  if coalesce(p->>'event', '') not in ('open', 'consult', 'plan', 'times', 'slot', 'details') then return; end if;
  if nullif(p->>'program', '') is not null and p->>'program' !~ '^[a-z0-9_]{2,20}$' then return; end if;
  if (select count(*) from public.booking_events where created_at > now() - interval '1 hour') >= 20000 then return; end if;
  perform app.track_event(v_studio, p->>'session', p->>'event', nullif(p->>'program', ''), null, p->'source');
end $$;

-- ---------------------------------------------------------------------------
-- "Send me my plan": the recommended program on WhatsApp, and a call from the front desk
--   p: studio?, name, phone, recommended, consult {summary}, session?, source?, website (robots)
-- ---------------------------------------------------------------------------
create or replace function public.booking_plan_lead(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_name text; v_digits text; v_phone text; m public.members;
  v_first text; v_last text; v_summary text; v_url text; v_text text; v_source jsonb := app.clean_source(p->'source');
begin
  if coalesce(p->>'website', '') <> '' then return jsonb_build_object('ok', true); end if;   -- robots
  if v_studio is null then raise exception 'Please call or WhatsApp us.'; end if;
  cfg := app.booking_settings(v_studio);
  v_prog := app.booking_program(cfg, p->>'recommended');
  if v_prog is null then raise exception 'Choose a program first.'; end if;
  -- Only letters and spaces: this goes into a message sent from the studio's number.
  v_name := left(regexp_replace(regexp_replace(trim(coalesce(p->>'name', '')), '[^[:alpha:] .]', '', 'g'), '\s+', ' ', 'g'), 40);
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits
                  when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number.'; end if;
  if (select count(*) from public.booking_events where event = 'lead' and created_at > now() - interval '10 minutes') >= 30
     or (select count(*) from public.follow_ups f join public.members x on x.id = f.member_id
         where x.studio_id = v_studio and app.same_phone(x.phone, v_phone) and f.notes like 'Asked for their plan on WhatsApp%' and f.created_at > now() - interval '1 day') >= 2 then
    return jsonb_build_object('ok', true);   -- already sent today: no second message
  end if;
  v_summary := nullif(left(trim(coalesce(p->'consult'->>'summary', '')), 600), '');

  select x.* into m from public.members x
  where x.studio_id = v_studio and x.deleted_at is null and app.same_phone(x.phone, v_phone)
  order by (x.kind = 'member') desc, x.created_at desc limit 1;
  if m.id is null then
    v_first := coalesce(nullif(split_part(v_name, ' ', 1), ''), 'Website');
    v_last := left(nullif(trim(substr(v_name, length(split_part(v_name, ' ', 1)) + 1)), ''), 60);
    insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date, notes)
    values (v_studio, 'enquiry', v_first, v_last, v_phone, 'Website', app.today(v_studio),
            case when v_summary is not null then 'Website consultation: ' || v_summary end)
    returning * into m;
  end if;

  v_url := rtrim(coalesce(nullif(cfg->>'site_url', ''), 'https://www.shaanfitness.com'), '/') || '/book?plan=' || (v_prog->>'code');
  v_text := 'Hi ' || coalesce(nullif(split_part(v_name, ' ', 1), ''), m.first_name) || ', here is the plan our consultation picked for you at Shaan Fitness:' || E'\n\n'
    || (v_prog->>'name') || coalesce(': ' || (v_prog->>'format'), '') || '.' || E'\n\n'
    || 'See the live times and prices and book your seat: ' || v_url || E'\n'
    || 'Questions? Reply here and a coach will help.';
  perform app.queue_message(m, 'whatsapp', 'enquiry', v_text, null, 'plan:' || m.id || ':' || to_char(now(), 'YYYYMMDD'));
  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, source)
  values (v_studio, m.id, 'Ready To Sign Up', now(), 'open', 'Phone',
    'Asked for their plan on WhatsApp: ' || (v_prog->>'name') || ' recommended.' || coalesce(' ' || v_summary, '')
    || coalesce(' Came from: ' || app.source_name(v_source) || '.', '') || ' Call to help them pick a time and book.', 'system')
  on conflict do nothing;
  perform app.add_alert(v_studio, 'booking', m.id, coalesce(nullif(v_name, ''), m.first_name) || ' asked for their plan: ' || (v_prog->>'name'),
    coalesce(v_summary, 'From the website consultation.'), '/online-bookings', null);
  perform app.track_event(v_studio, p->>'session', 'lead', v_prog->>'code', null, v_source);
  return jsonb_build_object('ok', true);
end $$;

-- ---------------------------------------------------------------------------
-- The changed website calls (from part 13, with the source and session kept)
-- ---------------------------------------------------------------------------
create or replace function public.booking_catalog(p_slug text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_studio uuid := app.booking_studio(p_slug); cfg jsonb;
begin
  if v_studio is null then return null; end if;
  cfg := app.booking_settings(v_studio);
  return jsonb_build_object(
    'enabled', coalesce((cfg->>'enabled')::boolean, true),
    'pay', app.pay_ready(v_studio),
    'mode', case when cfg->>'key_id' like 'rzp_live_%' then 'live' when cfg->>'key_id' like 'rzp_test_%' then 'test' end,
    'today', app.today(v_studio),
    'hold_minutes', coalesce((cfg->>'hold_minutes')::int, 15),
    'founding', app.booking_founding(v_studio, cfg),
    'booked_week', (select count(*) from public.online_bookings b where b.studio_id = v_studio and b.status = 'paid' and b.paid_at > now() - interval '7 days'),
    'programs', (select coalesce(jsonb_agg(p || jsonb_build_object('window', app.booking_window(v_studio, p, cfg)) order by ord), '[]'::jsonb)
                 from jsonb_array_elements(case when jsonb_typeof(cfg->'programs') = 'array' then cfg->'programs' else '[]'::jsonb end) with ordinality t(p, ord)
                 where coalesce((p->>'active')::boolean, true)),
    'slots', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'program', s.program, 'label', s.label,
                       'start', to_char(s.start_time, 'HH24:MI'), 'end', to_char(s.end_time, 'HH24:MI'),
                       'note', s.note, 'capacity', s.capacity, 'prices', s.prices) order by s.program, s.start_time), '[]'::jsonb)
              from public.online_slots s where s.studio_id = v_studio and s.active));
end $$;

create or replace function public.booking_start(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_term jsonb; sl public.online_slots; b public.online_bookings;
  v_start date; v_end date; v_price numeric; v_name text; v_digits text; v_phone text; v_email text; v_consult jsonb; v_hold int;
  v_found jsonb; v_order jsonb; v_slot_text text;
begin
  if coalesce(p->>'website', '') <> '' then return jsonb_build_object('mode', 'request', 'token', null); end if;   -- robots
  if v_studio is null then raise exception 'Online booking is closed right now. Please call or WhatsApp us.'; end if;
  cfg := app.booking_settings(v_studio);
  if not coalesce((cfg->>'enabled')::boolean, true) then raise exception 'Online booking is closed right now. Please call or WhatsApp us.'; end if;
  begin
    select * into sl from public.online_slots where id = nullif(p->>'slot_id', '')::uuid and studio_id = v_studio and active;
  exception when others then sl := null;
  end;
  if sl.id is null then raise exception 'That time is no longer offered. Please pick another.'; end if;
  v_prog := app.booking_program(cfg, sl.program);
  if v_prog is null then raise exception 'That program is not sold online right now.'; end if;
  v_term := app.booking_term(v_prog, p->>'term');
  if v_term is null then raise exception 'Choose a plan length.'; end if;
  if not (app.booking_window(v_studio, v_prog, cfg)->>'open')::boolean then
    raise exception '% opens for booking on %.', v_prog->>'name', to_char((v_prog->>'sale_from')::date, 'FMDD Month YYYY');
  end if;
  v_start := app.booking_start_date(v_studio, v_prog, cfg, p->>'start');
  v_end := v_start + (v_term->>'days')::int - 1;
  v_price := app.slot_price(sl.prices, v_term);
  if v_price is null or v_price <= 0 then raise exception 'That plan length is not sold for this time.'; end if;

  v_name := regexp_replace(trim(coalesce(p->>'name', '')), '\s+', ' ', 'g');
  if length(v_name) < 2 or length(v_name) > 80 then raise exception 'Enter your name.'; end if;
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits
                  when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number.'; end if;
  v_email := nullif(lower(trim(coalesce(p->>'email', ''))), '');
  if v_email is not null and (length(v_email) > 120 or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') then raise exception 'Check your email address.'; end if;
  if not coalesce((p->>'agree')::boolean, false) then raise exception 'Please read and accept the membership rules.'; end if;
  v_consult := case when jsonb_typeof(p->'consult') = 'object' then p->'consult' else '{}'::jsonb end;
  if length(v_consult::text) > 4000 then v_consult := jsonb_build_object('summary', left(v_consult->>'summary', 600)); end if;
  v_hold := least(greatest(coalesce((cfg->>'hold_minutes')::int, 15), 5), 60);
  v_slot_text := sl.label || ' · ' || app.clock_text(sl.start_time) || '–' || app.clock_text(sl.end_time);

  -- One at a time per start time, so two people can't take the last seat together.
  perform pg_advisory_xact_lock(hashtext('booking:' || sl.id::text));
  if (select count(*) from public.online_bookings where studio_id = v_studio and created_at > now() - interval '10 minutes') >= 30 then
    raise exception 'Too many bookings right now. Please try again in a few minutes, or call or WhatsApp us.';
  end if;
  if (select count(*) from public.online_bookings where studio_id = v_studio and phone = v_phone and created_at > now() - interval '1 hour') >= 6 then
    raise exception 'You have started several bookings in the last hour. Please call or WhatsApp us and we will help.';
  end if;

  -- Pressing Pay again for the same thing gets the same order.
  select * into b from public.online_bookings
  where studio_id = v_studio and phone = v_phone and slot_id = sl.id and term = v_term->>'code' and start_date = v_start
    and status = 'held' and hold_until > now() + interval '2 minutes' and rzp_order_id is not null
  order by created_at desc limit 1;
  if b.id is not null then
    update public.online_bookings set name = v_name, email = coalesce(v_email, email),
      consult = case when v_consult = '{}'::jsonb then consult else v_consult end where id = b.id returning * into b;
    return app.booking_pay_payload(b);
  end if;
  -- Their other unpaid holds give their seats back.
  update public.online_bookings set status = 'replaced', hold_until = now()
  where studio_id = v_studio and phone = v_phone and status = 'held';

  if app.slot_taken(sl.id, v_start, v_end) >= sl.capacity then
    raise exception 'Sorry, % at % just filled up. Please pick another time.', sl.label, app.clock_text(sl.start_time);
  end if;
  v_found := app.booking_founding(v_studio, cfg);

  insert into public.online_bookings (studio_id, slot_id, program, term, program_name, term_label, slot_text, plan, start_date, end_date,
    amount, general_price, founding, name, phone, email, consult, recommended, page, status, hold_until, source, session)
  values (v_studio, sl.id, v_prog->>'code', v_term->>'code', v_prog->>'name', v_term->>'label', v_slot_text,
    jsonb_build_object('family', v_prog->>'family', 'kind', v_prog->>'kind', 'format', v_prog->>'format', 'includes', v_prog->'includes',
      'days', (v_term->>'days')::int, 'sessions', nullif(v_term->>'sessions', '')::int, 'extension_days', coalesce((v_term->>'extension_days')::int, 0),
      'steam', v_term->>'steam', 'note', sl.note, 'start', to_char(sl.start_time, 'HH24:MI'), 'end', to_char(sl.end_time, 'HH24:MI'), 'label', sl.label),
    v_start, v_end, v_price, nullif(v_term->>'general_price', '')::numeric,
    (v_found->>'active')::boolean and v_found->>'program' = v_prog->>'code',
    v_name, v_phone, v_email, v_consult, left(nullif(trim(coalesce(p->>'recommended', '')), ''), 20), left(nullif(trim(coalesce(p->>'page', '')), ''), 80),
    case when app.pay_ready(v_studio) then 'held' else 'requested' end, now() + make_interval(mins => v_hold),
    app.clean_source(p->'source'), app.clean_session(p->>'session'))
  returning * into b;

  perform app.track_event(v_studio, b.session, 'pay', b.program, b.amount, b.source);
  if b.status = 'requested' then
    perform app.booking_lead(b.id, 'request');
    return jsonb_build_object('mode', 'request', 'token', b.token);
  end if;

  v_order := app.razorpay(v_studio, 'POST', '/orders', jsonb_build_object(
    'amount', round(v_price * 100)::bigint, 'currency', 'INR', 'receipt', 'SF-' || upper(left(replace(b.id::text, '-', ''), 12)),
    'notes', jsonb_build_object('booking', b.id, 'plan', b.program_name || ' ' || b.term_label, 'slot', v_slot_text, 'start', v_start::text)));
  if coalesce((v_order->>'status')::int, 0) not between 200 and 299 or nullif(v_order->'body'->>'id', '') is null then
    raise exception 'Payment could not be started (%). Please try again in a minute, or call us.',
      coalesce(v_order->'body'->'error'->>'description', 'Razorpay ' || coalesce(v_order->>'status', 'error'));
  end if;
  update public.online_bookings set rzp_order_id = v_order->'body'->>'id' where id = b.id returning * into b;
  return app.booking_pay_payload(b);
end $$;

create or replace function app.booking_finalize(p_id uuid, p_payment text, p_signature text, p_via text, p_method text default null)
returns public.online_bookings language plpgsql security definer set search_path = '' as $$
declare
  b public.online_bookings; sl public.online_slots; st public.studios; m public.members; cfg jsonb; v_prog jsonb; v_term jsonb;
  v_plan uuid; v_sub public.subscriptions; v_pay public.payments; v_rate numeric := 0; v_net numeric; v_total numeric; v_taken int;
  v_url text; v_text text; v_first text; v_last text; v_summary text;
begin
  select * into b from public.online_bookings where id = p_id for update;
  if b.id is null then raise exception 'Booking not found'; end if;
  if b.status = 'paid' then return b; end if;
  if b.status not in ('held', 'expired', 'replaced', 'failed') then raise exception 'This booking can''t take a payment'; end if;
  select * into st from public.studios where id = b.studio_id;
  select * into sl from public.online_slots where id = b.slot_id;
  cfg := app.booking_settings(b.studio_id);
  v_prog := coalesce(app.booking_program(cfg, b.program), jsonb_build_object('code', b.program, 'name', b.program_name, 'kind', b.plan->>'kind'));
  v_term := coalesce(app.booking_term(v_prog, b.term), jsonb_build_object('code', b.term, 'label', b.term_label, 'days', b.plan->'days',
            'sessions', b.plan->'sessions', 'extension_days', b.plan->'extension_days', 'general_price', b.general_price));
  v_taken := case when sl.id is null then 0 else app.slot_taken(sl.id, b.start_date, b.end_date, b.id) end;
  v_summary := nullif(left(trim(coalesce(b.consult->>'summary', '')), 600), '');

  -- The client: same mobile number = same person.
  select x.* into m from public.members x
  where x.studio_id = b.studio_id and x.deleted_at is null and app.same_phone(x.phone, b.phone)
  order by (x.kind = 'member') desc, x.created_at desc limit 1;
  if m.id is null then
    v_first := left(split_part(b.name, ' ', 1), 60);
    v_last := left(nullif(trim(substr(b.name, length(split_part(b.name, ' ', 1)) + 1)), ''), 60);
    insert into public.members (studio_id, kind, first_name, last_name, phone, email, source_promotion, enquiry_date, notes)
    values (b.studio_id, 'member', v_first, v_last, b.phone, b.email, 'Website', app.today(b.studio_id),
            case when v_summary is not null then 'Website consultation: ' || v_summary end)
    returning * into m;
  else
    update public.members set email = coalesce(email, b.email),
      notes = coalesce(notes, case when v_summary is not null then 'Website consultation: ' || v_summary end)
    where id = m.id returning * into m;
  end if;

  -- Prices online include tax: with GST on, the bill is split so its total is what was paid.
  if coalesce((st.settings->'gst'->>'enabled')::boolean, false) then v_rate := coalesce((st.settings->'gst'->>'rate')::numeric, 0); end if;
  v_net := b.amount;
  if v_rate > 0 then
    v_net := floor(b.amount / (1 + v_rate / 100) * 100) / 100;
    if v_net + round(v_net * v_rate / 100, 2) > b.amount then v_net := v_net - 0.01; end if;
  end if;

  v_plan := app.online_plan(b.studio_id, v_prog, v_term);
  insert into public.subscriptions (studio_id, member_id, plan_id, kind, invoice_date, start_date, base_end_date, sessions_total,
    base_price, selling_price, gst_rate, note, batch_id, balance_due_date)
  values (b.studio_id, m.id, v_plan, case when v_prog->>'kind' = 'pt' then 'pt' else 'gym' end, app.today(b.studio_id), b.start_date, b.end_date,
    nullif(b.plan->>'sessions', '')::int, coalesce(b.general_price, b.amount), v_net, v_rate,
    left('Booked online: ' || b.slot_text || '. Razorpay ' || coalesce(p_payment, '') || case when b.founding then '. Founding member.' else '' end, 500),
    sl.batch_id, b.start_date)
  returning * into v_sub;
  select total_amount into v_total from public.subscriptions where id = v_sub.id;
  insert into public.payments (studio_id, member_id, subscription_id, kind, purpose, receipt_date, amount, mode, status, reference, note)
  values (b.studio_id, m.id, v_sub.id, 'payment', 'subscription', app.today(b.studio_id), least(b.amount, v_total), 'RazorPay', 'paid',
    p_payment, 'Paid online' || coalesce(' (' || p_method || ')', ''))
  returning * into v_pay;
  if sl.batch_id is not null then
    insert into public.batch_members (batch_id, member_id, studio_id) values (sl.batch_id, m.id, b.studio_id) on conflict do nothing;
  end if;

  update public.online_bookings set status = 'paid', paid_at = now(), paid_via = p_via, rzp_payment_id = p_payment,
    rzp_signature = coalesce(p_signature, rzp_signature), rzp_method = coalesce(p_method, rzp_method),
    member_id = m.id, subscription_id = v_sub.id, payment_id = v_pay.id, batch_id = sl.batch_id,
    invoice_no = (select invoice_no from public.subscriptions where id = v_sub.id), receipt_no = v_pay.receipt_no,
    over_capacity = sl.id is not null and v_taken >= sl.capacity, last_error = null
  where id = b.id returning * into b;

  -- The receipt on WhatsApp (in place of the usual new-bill message) and by email.
  select * into m from public.members where id = m.id;
  v_url := rtrim(coalesce(nullif(cfg->>'site_url', ''), 'https://www.shaanfitness.com'), '/') || '/booking/receipt/' || b.token;
  v_text := 'Hi ' || m.first_name || ', welcome to ' || st.name || '.' || E'\n\n'
    || 'Payment received: Rs. ' || app.money_text(b.amount) || ' for ' || b.program_name || ' (' || b.term_label || ').' || E'\n'
    || 'Starts ' || to_char(b.start_date, 'FMDy FMDD Mon YYYY') || ', ' || b.slot_text || '.' || E'\n'
    || 'Receipt ' || coalesce(b.receipt_no, '') || ': ' || v_url || E'\n\n'
    || 'We will call you to confirm your first session. Please arrive 10 minutes early.';
  perform app.queue_message(m, 'whatsapp', 'bill', v_text, null, 'bill:' || v_sub.id);
  if b.email is not null then
    insert into public.messages (studio_id, channel, member_id, to_name, to_address, subject, body, source, dedupe_key)
    values (b.studio_id, 'email', m.id, m.full_name, b.email, 'Your ' || st.name || ' receipt ' || coalesce(b.receipt_no, ''), v_text, 'bill', 'online:' || b.id)
    on conflict (studio_id, channel, dedupe_key) where dedupe_key is not null do nothing;
  end if;

  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, subscription_id, source)
  values (b.studio_id, m.id, 'Confirmation Calls', now(), 'open', 'Phone',
    'Booked and paid online: ' || b.program_name || ' (' || b.term_label || '), ' || b.slot_text || ', from ' || to_char(b.start_date, 'FMDD Mon YYYY')
    || '. Rs. ' || app.money_text(b.amount) || ' paid by Razorpay.'
    || case when b.founding then ' Founding member: keeps this price on on-time renewals, free body-composition assessment.' else '' end
    || case when b.over_capacity then ' This start time was already full when the payment came in: offer another time.' else '' end
    || coalesce(' ' || v_summary, '') || coalesce(' Came from: ' || app.source_name(b.source) || '.', '') || ' Call to welcome them and fix their first session.',
    v_sub.id, 'system')
  on conflict do nothing;
  perform app.track_event(b.studio_id, b.session, 'paid', b.program, b.amount, b.source);
  perform app.add_alert(b.studio_id, 'booking', m.id, b.name || ' booked ' || b.program_name || ' online',
    b.term_label || ' from ' || to_char(b.start_date, 'FMDD Mon') || ' · ' || b.slot_text || ' · Rs. ' || app.money_text(b.amount) || ' paid',
    '/online-bookings', b.id);
  return b;
end $$;

create or replace function public.online_booking_list(p_studio uuid, p_status text default null, p_limit int default 200)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_desk(p_studio) then raise exception 'Only the owner and front desk can see this'; end if;
  return (select coalesce(jsonb_agg(x order by x.created_at desc), '[]'::jsonb) from (
    select b.id, b.created_at, b.status, b.name, b.phone, b.email, b.program, b.program_name, b.term_label, b.slot_text, b.start_date, b.end_date,
      b.amount, b.general_price, b.founding, b.consult->>'summary' as summary, b.recommended, b.hold_until, b.paid_at, b.paid_via, b.captured_at,
      b.rzp_order_id, b.rzp_payment_id, b.rzp_method, b.member_id, b.subscription_id, b.invoice_no, b.receipt_no, b.over_capacity,
      b.lead_at, b.last_error, b.token, m.member_code, m.enquiry_code, app.source_name(b.source) as source, b.source as source_detail
    from public.online_bookings b left join public.members m on m.id = b.member_id
    where b.studio_id = p_studio and (p_status is null or b.status = p_status)
    order by b.created_at desc limit least(greatest(coalesce(p_limit, 200), 1), 500)) x);
end $$;

-- ---------------------------------------------------------------------------
-- The dashboard's funnel: for the last N days, how many browser sessions reached each step, the money that came in,
-- and the same by where they came from.
-- ---------------------------------------------------------------------------
create or replace function public.booking_funnel(p_studio uuid, p_days int default 30)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_from timestamptz := now() - make_interval(days => least(greatest(coalesce(p_days, 30), 1), 365));
begin
  if not app.is_desk(p_studio) then raise exception 'Only the owner and front desk can see this'; end if;
  return jsonb_build_object(
    'days', least(greatest(coalesce(p_days, 30), 1), 365),
    'steps', (select coalesce(jsonb_object_agg(event, n), '{}'::jsonb) from (
        select event, count(distinct session) as n from public.booking_events
        where studio_id = p_studio and created_at >= v_from group by event) x),
    'paid', (select jsonb_build_object('count', count(*), 'revenue', coalesce(sum(amount), 0)) from public.online_bookings
             where studio_id = p_studio and status = 'paid' and paid_at >= v_from),
    'requests', (select count(*) from public.online_bookings where studio_id = p_studio and status = 'requested' and created_at >= v_from),
    'abandoned', (select count(*) from public.online_bookings where studio_id = p_studio and status = 'expired' and created_at >= v_from),
    'by_program', (select coalesce(jsonb_agg(x order by x.revenue desc), '[]'::jsonb) from (
        select program_name as name, count(*) as bookings, sum(amount) as revenue from public.online_bookings
        where studio_id = p_studio and status = 'paid' and paid_at >= v_from group by program_name) x),
    'sources', (select coalesce(jsonb_agg(x order by x.revenue desc, x.visits desc), '[]'::jsonb) from (
        select src as source, max(visits) as visits, max(bookings) as bookings, max(revenue) as revenue from (
          select app.source_name(e.source) as src, count(distinct e.session) as visits, 0 as bookings, 0::numeric as revenue
          from public.booking_events e where e.studio_id = p_studio and e.created_at >= v_from and e.event = 'open' group by 1
          union all
          select app.source_name(b.source), 0, count(*), sum(b.amount)
          from public.online_bookings b where b.studio_id = p_studio and b.status = 'paid' and b.paid_at >= v_from group by 1) u
        group by src limit 30) x));
end $$;

-- ---------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------
revoke all on function public.booking_track(jsonb), public.booking_plan_lead(jsonb) from public;
grant execute on function public.booking_track(jsonb), public.booking_plan_lead(jsonb) to anon, authenticated;
revoke all on function public.booking_funnel(uuid, int) from public, anon;
grant execute on function public.booking_funnel(uuid, int) to authenticated;
revoke all on function public.booking_catalog(text), public.booking_start(jsonb) from public;
grant execute on function public.booking_catalog(text), public.booking_start(jsonb) to anon, authenticated;
revoke all on function public.online_booking_list(uuid, text, int) from public, anon;
grant execute on function public.online_booking_list(uuid, text, int) to authenticated;

-- ===== 20261202000028_day_club_name.sql =====
-- Part 15: "Day Club", not "SF Day Club".
-- The program's name everywhere it is kept: what the website sells, the owner's saved settings, the plans bookings are
-- billed on, and bookings already made (so their receipts read the same).

create or replace function app.default_booking()
returns jsonb language sql immutable as $$
  select '{
    "enabled": true, "key_id": null, "hold_minutes": 15, "days_ahead": 60, "site_url": "https://www.shaanfitness.com", "founding": {"program": "dayclub", "from": "2026-12-08", "to": "2026-12-31", "limit": 50},
    "programs": [
      {"code": "advanced", "name": "Advanced Training", "family": "coaching", "kind": "gym", "active": true, "format": "Group of about 8, one coach", "sale_from": null, "start_from": null, "summary": "Coached group training at a fixed time, six days a week.", "includes": ["Six coached sessions a week at your start time", "Strength, conditioning and mobility in planned blocks", "Your coach corrects every rep", "Monthly body-composition check", "The Shaan app"],
       "terms": [
         {"code": "4w", "label": "4 weeks", "days": 28, "sessions": null, "extension_days": 7, "price": 4999, "general_price": null, "steam": "2 shared steam sessions"},
         {"code": "12w", "label": "12 weeks", "days": 84, "sessions": null, "extension_days": 21, "price": 13999, "general_price": null, "steam": "6 shared steam sessions"}
       ]},
      {"code": "elite", "name": "Elite Coaching", "family": "coaching", "kind": "pt", "active": true, "format": "One coach, two of you, side by side", "sale_from": null, "start_from": null, "summary": "Side-by-side personal training: your coach and a training partner.", "includes": ["12 sessions with your coach beside you", "Your own written plan", "A diet plan around the food you eat", "Weekly progress check", "The Shaan app"],
       "terms": [
         {"code": "4w", "label": "4 weeks", "days": 28, "sessions": 12, "extension_days": 14, "price": 7999, "general_price": null, "steam": "4 shared steam sessions with your training partner"},
         {"code": "12w", "label": "12 weeks", "days": 84, "sessions": 36, "extension_days": 42, "price": 21999, "general_price": null, "steam": "12 shared steam sessions with your training partner"}
       ]},
      {"code": "vip", "name": "VIP Coaching", "family": "coaching", "kind": "pt", "active": true, "format": "One coach, only you", "sale_from": null, "start_from": null, "summary": "One-on-one personal training: the coach is yours for every session.", "includes": ["12 one-on-one sessions", "Fully personal programming and form correction", "A diet plan and weekly progress reviews", "Private steam sessions", "The Shaan app"],
       "terms": [
         {"code": "4w", "label": "4 weeks", "days": 28, "sessions": 12, "extension_days": 14, "price": 14999, "general_price": null, "steam": "8 private steam sessions"},
         {"code": "12w", "label": "12 weeks", "days": 84, "sessions": 36, "extension_days": 42, "price": 41999, "general_price": null, "steam": "24 private steam sessions"}
       ]},
      {"code": "club5am", "name": "5AM Club", "family": "general", "kind": "gym", "active": true, "format": "45-minute session at 5:00 AM", "sale_from": null, "start_from": "2027-01-01", "summary": "Train before the day starts, with a trainer on the floor.", "includes": ["Full equipment, cardio, AC and showers", "A trainer on the floor", "Biometric entry at your start time", "Monthly body-composition check"],
       "terms": [
         {"code": "1m", "label": "1 month", "days": 28, "sessions": null, "extension_days": 0, "price": null, "general_price": 2999, "steam": null},
         {"code": "3m", "label": "3 months", "days": 84, "sessions": null, "extension_days": 0, "price": null, "general_price": 7999, "steam": null},
         {"code": "6m", "label": "6 months", "days": 168, "sessions": null, "extension_days": 0, "price": null, "general_price": 12999, "steam": "3 shared steam sessions"},
         {"code": "12m", "label": "12 months", "days": 336, "sessions": null, "extension_days": 0, "price": null, "general_price": 20999, "steam": "12 shared steam sessions, one a month"}
       ]},
      {"code": "dayclub", "name": "Day Club", "family": "general", "kind": "gym", "active": true, "format": "90-minute sessions, a start every 30 minutes, 10 AM to 7:30 PM", "sale_from": "2026-12-08", "start_from": "2027-01-01", "summary": "Not a crowded gym. A coached studio, at a daytime price.", "includes": ["Full equipment, cardio, AC and showers", "A trainer on the floor", "Biometric entry at your start time", "Monthly progress check-in"],
       "terms": [
         {"code": "1m", "label": "1 month", "days": 28, "sessions": null, "extension_days": 0, "price": null, "general_price": 2999, "steam": null},
         {"code": "3m", "label": "3 months", "days": 84, "sessions": null, "extension_days": 0, "price": null, "general_price": 7999, "steam": null},
         {"code": "6m", "label": "6 months", "days": 168, "sessions": null, "extension_days": 0, "price": null, "general_price": 12999, "steam": "3 shared steam sessions"},
         {"code": "12m", "label": "12 months", "days": 336, "sessions": null, "extension_days": 0, "price": null, "general_price": 20999, "steam": "12 shared steam sessions, one a month"}
       ]},
      {"code": "evening", "name": "Evening", "family": "general", "kind": "gym", "active": false, "format": "90-minute sessions starting 5:00, 5:30 or 6:00 PM", "sale_from": null, "start_from": "2027-01-01", "summary": "After work, at a fixed start time, never crowded.", "includes": ["Full equipment, cardio, AC and showers", "A trainer on the floor", "Biometric entry at your start time", "Monthly body-composition check"],
       "terms": [
         {"code": "1m", "label": "1 month", "days": 28, "sessions": null, "extension_days": 0, "price": null, "general_price": 2999, "steam": null},
         {"code": "3m", "label": "3 months", "days": 84, "sessions": null, "extension_days": 0, "price": null, "general_price": 7999, "steam": null},
         {"code": "6m", "label": "6 months", "days": 168, "sessions": null, "extension_days": 0, "price": null, "general_price": 12999, "steam": "3 shared steam sessions"},
         {"code": "12m", "label": "12 months", "days": 336, "sessions": null, "extension_days": 0, "price": null, "general_price": 20999, "steam": "12 shared steam sessions, one a month"}
       ]}
    ]
  }'::jsonb;
$$;

update public.studios st set settings = jsonb_set(st.settings, '{booking,programs}', (
    select jsonb_agg(case when p->>'code' = 'dayclub' and p->>'name' = 'SF Day Club' then p || '{"name": "Day Club"}'::jsonb else p end order by ord)
    from jsonb_array_elements(st.settings->'booking'->'programs') with ordinality t(p, ord)))
where jsonb_typeof(st.settings->'booking'->'programs') = 'array';

update public.plans set name = regexp_replace(name, '^SF Day Club', 'Day Club')
where plan_code like 'WEB-DAYCLUB-%' and name like 'SF Day Club%';

update public.online_bookings set program_name = 'Day Club' where program_name = 'SF Day Club';

-- ===== seed.sql =====
-- Shaan Fitness starting setup: the studio and Sabir's owner and coach records.
-- The studio insert also creates YDL's dropdown lists and service categories.
-- Plans and batches come from seed-ydl.sql (copied from YDL). Everything can be changed in the app.

insert into public.studios (id, name, branch_name, slug, email, mobile, city, state, country, capacity, facilities)
values ('00000000-0000-4000-8000-000000000001', 'Shaan Fitness', 'Godari Gunta', 'shaan-fitness',
        'shaanfitnessgym@gmail.com', '+919642467896', 'Kakinada', 'Andhra Pradesh', 'India', 30,
        array['Locker','Shower','Training','Steam','Sauna','Wifi','Toilet','Biometric','Changing Room','Separate weight loss',
              'Cardio Training area','Fat Loss','Weight Loss','Weight Gain','Cardio','Strength Training','Natural Bodybuilding',
              'Injury Rehab','Weight Training','Crossfit Workout','Calisthenics','Special Population Training',
              'Nutrition Counselling','Transformation Plans'])
on conflict (id) do nothing;

-- Sabir is the owner and also coaches, so he has both records.
insert into public.staff (id, studio_id, role, first_name, last_name, phone, email, title, employee_type, star_trainer, access_type)
values
  ('00000000-0000-4000-8000-0000000000a1', '00000000-0000-4000-8000-000000000001', 'owner', 'Sabir', 'Rasool',
   '9642467896', 'shaanfitnessgym@gmail.com', 'Head Coach', 'Gym Owner', false, 'owner'),
  ('00000000-0000-4000-8000-0000000000a2', '00000000-0000-4000-8000-000000000001', 'coach', 'Sabir', 'Rasool',
   '9642467896', 'shaanfitnessgym@gmail.com', 'Head Coach', 'Head Trainer/Nutritionist', true, null)
on conflict (id) do nothing;

-- Logins made before this setup (the owner's) get linked again.
select app.relink_existing_users();

-- ===== seed-ydl.sql =====
-- Shaan Fitness membership plans and batches, as set up in YDL (generated by scripts/build-seed-ydl.py).
-- Runs once on a new database; edit plans and batches in the app afterwards.

insert into public.plans (studio_id, plan_code, name, description, kind, service_ids, show_in_app, terms, session_count,
  unlimited_sessions, disable_messages_followups, tenure_value, tenure_unit, is_one_time, freeze_days, weekly_class_limit,
  is_free_trial, price, discount_price, app_sequence, appointment_type, faqs, guidelines, dos_donts, shopping_list, snack_list,
  activities, other_text, active)
select v.* from (values
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-49725', 'One Day', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['HIIT','Strength Training','Locker']::text[]) order by s.sort), false, null, null::int, false, false, 1, 'days', false, 0, 0, false, 100.00, null::numeric, 0, null, null, null, null, null, null, null, null, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43951', 'Cardio & Strengthening (1 Month)', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 1, 'months', false, 0, 0, false, 2499.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43952', 'Strengthening (1 Month)', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 1, 'months', false, 0, 0, false, 1499.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43953', 'Student Strengthening (1 Month)', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 1, 'months', false, 0, 0, false, 1199.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43957', 'Personal Training (1 Month)', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Personal Training / Nutrition']::text[]) order by s.sort), true, null, null::int, false, false, 1, 'months', false, 0, 0, false, 11999.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43958', 'Group Training (1 Month)', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 1, 'months', false, 0, 0, false, 7999.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-42167', 'Demo Plan', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 1, 'months', false, 0, 0, false, 1000.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43960', 'Student Cardio & Strengthening (1 Month)', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 1, 'months', false, 0, 0, false, 1999.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43961', 'Annual Maintenance & Facility Enhancement Fee', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 1, 'days', false, 0, 0, false, 999.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-75964', 'demo 1 Do Not use', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 1, 'months', false, 0, 0, false, 100.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43966', 'Steam Bath', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 1, 'days', false, 0, 0, false, 499.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43967', '1 Month G.N.T', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 1, 'months', false, 0, 0, false, 1500.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43969', '1 Month S&C', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 1, 'months', false, 0, 0, false, 2500.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43970', 'Group Training', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 1, 'months', false, 0, 0, false, 6000.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43971', '1 Month S.P', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 1, 'months', false, 0, 0, false, 1200.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43975', '1 Month P.T', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Personal Training / Nutrition']::text[]) order by s.sort), true, null, null::int, false, false, 1, 'months', false, 0, 0, false, 12000.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43977', 'Daily (Incl. Cardio)', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 1, 'days', false, 0, 0, false, 149.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43978', '[ALT] 1 Month P.T', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Personal Training / Nutrition']::text[]) order by s.sort), true, null, null::int, false, false, 1, 'months', false, 0, 0, false, 8000.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43986', '1 Month', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 1, 'months', false, 0, 0, false, 2500.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43954', 'Cardio & Strengthening (3 Months)', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 3, 'months', false, 0, 0, false, 6499.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43955', 'Strengthening (3 Months)', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 3, 'months', false, 0, 0, false, 3999.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43964', 'Student Strengthening (3 Months)', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 3, 'months', false, 0, 0, false, 3499.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43968', '3 Months S&C', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 3, 'months', false, 0, 0, false, 6499.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43972', '3 Months G.N.T', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 3, 'months', false, 0, 0, false, 4000.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43973', '1 Month S.P (Cardio)', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 3, 'months', false, 0, 0, false, 2000.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43974', '3 Months S.P (Cardio)', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 3, 'months', false, 0, 0, false, 5500.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43979', '3 Months S.P', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 3, 'months', false, 0, 0, false, 3500.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43982', 'Group Training (3 Months)', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 3, 'months', false, 0, 0, false, 20999.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43983', '3 Months P.T', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Personal Training / Nutrition']::text[]) order by s.sort), true, null, null::int, false, false, 3, 'months', false, 0, 0, false, 30000.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43959', 'Cardio & Strengthening (6 Months)', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 6, 'months', false, 0, 0, false, 10999.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43962', 'Strengthening (1 Week)', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 6, 'days', false, 0, 0, false, 599.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43963', 'Strengthening (6 Months)', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 6, 'months', false, 0, 0, false, 7499.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43980', '6 Months S&C', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 6, 'months', false, 0, 0, false, 9000.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43985', '1 Week G.N.T', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 6, 'days', false, 0, 0, false, 699.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-53266', 'One Week', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), false, null, null::int, false, false, 7, 'days', false, 0, 0, false, 500.00, null::numeric, 0, null, null, null, null, null, null, null, null, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-56389', 'One Week', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), false, null, null::int, false, false, 7, 'days', false, 0, 0, false, 500.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-56293', 'One Week', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), false, null, null::int, false, false, 7, 'days', false, 0, 0, false, 700.00, 200.00, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-56294', 'One Week (Incl. Cardio)', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio']::text[]) order by s.sort), false, null, null::int, false, false, 7, 'days', false, 0, 0, false, 700.00, null::numeric, 0, null, null, null, null, null, null, null, null, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-56295', 'One Week', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), false, null, null::int, false, false, 7, 'days', false, 0, 0, false, 700.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43956', 'Cardio & Strengthening (1 Year)', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 12, 'months', false, 0, 0, false, 17999.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43965', 'Strengthening (1 Year)', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 12, 'months', false, 0, 0, false, 11999.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43976', '1 Year (12 Months) S&C', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 12, 'months', false, 0, 0, false, 14000.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43981', '1 Year (12 Months) G.N.T', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 12, 'months', false, 0, 0, false, 9999.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-43984', 'Diamond Pack', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training']::text[]) order by s.sort), true, null, null::int, false, false, 12, 'months', false, 0, 0, false, 17999.00, null::numeric, 0, null, null, null, null, null, null, null, null, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-42716', 'VIP Coaching [4 Weeks]', null, 'pt', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), true, null, 24, false, false, 28, 'days', false, 0, 0, false, 11999.00, null::numeric, 14, null, null, null, null, null, null, null, null, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-42749', 'Elite Training [4 Weeks]', null, 'pt', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), true, null, 12, false, false, 28, 'days', false, 0, 0, false, 7999.00, null::numeric, 15, null, null, null, null, null, null, null, null, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-76898', 'Advanced Training [1 Month]', null, 'pt', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), true, null, 26, false, false, 30, 'days', false, 0, 0, false, 5999.00, null::numeric, 0, null, null, null, null, null, null, null, null, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-42698', '1 Month Strengthening', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Strength Training','Nutrition','Steam']::text[]) order by s.sort), true, null, null::int, false, false, 30, 'days', false, 3, 0, false, 1499.00, null::numeric, 17, null, null, null, null, null, null, null, null, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-42699', '1 Month Signature', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Nutrition','Steam']::text[]) order by s.sort), true, null, null::int, false, false, 30, 'days', false, 3, 0, false, 2999.00, null::numeric, 16, null, null, null, null, null, null, null, null, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-42702', '3 Months Signature', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Nutrition','Steam']::text[]) order by s.sort), true, null, null::int, false, false, 84, 'days', false, 11, 0, false, 7999.00, null::numeric, 12, null, null, null, null, null, null, null, null, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-42750', 'Elite Training [3 Months]', null, 'pt', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), true, null, 78, false, false, 84, 'days', false, 0, 0, false, 20999.00, null::numeric, 11, null, null, null, null, null, null, null, null, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-42700', '3 Months Strengthening', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Strength Training','Nutrition','Steam']::text[]) order by s.sort), true, null, null::int, false, false, 90, 'days', false, 11, 0, false, 4499.00, 3999.00, 13, null, null, null, null, null, null, null, null, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-42741', 'VIP Coaching [3 Months]', null, 'pt', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), true, null, 78, false, false, 90, 'days', false, 0, 0, false, 31999.00, null::numeric, 10, null, null, null, null, null, null, null, null, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-102025', '4 Months Semester', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio']::text[]) order by s.sort), false, null, null::int, false, false, 112, 'days', false, 0, 0, false, 5999.00, null::numeric, 0, null, null, null, null, null, null, null, null, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-42707', '6 Months Strengthening', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Strength Training','Nutrition','Steam']::text[]) order by s.sort), true, null, null::int, false, false, 180, 'days', false, 25, 0, false, 8999.00, 7499.00, 9, null, null, null, null, null, null, null, null, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-42710', '6 Months Strengthening (Incl. Cardio)', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','HIIT','Nutrition','Steam']::text[]) order by s.sort), true, null, null::int, false, false, 180, 'days', false, 25, 0, false, 14999.00, 10999.00, 8, null, null, null, null, null, null, null, null, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-42742', 'VIP Coaching [6 Months]', null, 'pt', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), true, null, 156, false, false, 180, 'days', false, 0, 0, false, 49999.00, null::numeric, 6, null, null, null, null, null, null, null, null, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-42751', 'Elite Training [6 Months]', null, 'pt', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), true, null, 156, false, false, 180, 'days', false, 0, 0, false, 37999.00, null::numeric, 7, null, null, null, null, null, null, null, null, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-42752', 'Elite Training [1 Year]', null, 'pt', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), true, null, 312, false, false, 365, 'days', false, 0, 0, false, 71999.00, null::numeric, 3, null, null, null, null, null, null, null, null, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-45957', 'Access Plus', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), false, null, null::int, false, false, 365, 'days', false, 0, 0, false, 999.00, null::numeric, 0, null, null, null, null, null, null, null, null, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-42712', '1 Year Strengthening', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Strength Training','Nutrition','Steam']::text[]) order by s.sort), true, null, null::int, false, false, 365, 'days', false, 55, 0, false, 17999.00, 11999.00, 5, null, null, null, null, null, null, null, null, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-42715', '1 Year Strengthening (Incl. Cardio)', null, 'gym', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','HIIT','Nutrition','Steam']::text[]) order by s.sort), true, null, null::int, false, false, 365, 'days', false, 55, 0, false, 29999.00, 17999.00, 4, null, null, null, null, null, null, null, null, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-42743', 'VIP Coaching [1 Year]', null, 'pt', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), true, null, 312, false, false, 365, 'days', false, 0, 0, false, 89999.00, null::numeric, 2, null, null, null, null, null, null, null, null, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'YD-45758', 'Free Trail', null, 'pt', array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','HIIT','Strength Training','Group Activity','Nutrition']::text[]) order by s.sort), false, null, 3, false, false, 3, 'days', false, 0, 0, true, 0.00, null::numeric, 17, null, null, null, null, null, null, null, null, true)
) as v(studio_id, plan_code, name, description, kind, service_ids, show_in_app, terms, session_count, unlimited_sessions,
  disable_messages_followups, tenure_value, tenure_unit, is_one_time, freeze_days, weekly_class_limit, is_free_trial, price,
  discount_price, app_sequence, appointment_type, faqs, guidelines, dos_donts, shopping_list, snack_list, activities, other_text, active)
where not exists (select 1 from public.plans x where x.studio_id = v.studio_id and x.plan_code = v.plan_code);

insert into public.batches (studio_id, batch_code, name, info, capacity, room, service_ids, start_date, end_date, days, start_time, end_time, gender)
select v.* from (values
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5755', '5:00 AM - 6:30 AM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '05:00'::time, '06:30'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5756', '5:30 AM - 7:00 AM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '05:30'::time, '07:00'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5757', '6:00 AM - 7:30 AM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '06:00'::time, '07:30'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5758', '6:30 AM - 8:00 AM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '06:30'::time, '08:00'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5759', '7:00 AM - 8:30 AM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '07:00'::time, '08:30'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5760', '7:30 AM - 9:00 AM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '07:30'::time, '09:00'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5761', '8:00 AM - 9:30 AM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '08:00'::time, '09:30'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5762', '8:30 AM - 10:00 AM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '08:30'::time, '10:00'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5763', '9:00 AM - 10:30 AM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '09:00'::time, '10:30'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5764', '9:30 AM - 11:00 AM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '09:30'::time, '11:00'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5765', '10:00 AM - 11:30 AM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '10:00'::time, '11:30'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5767', '10:30 AM - 12:00 PM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '10:30'::time, '12:00'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5776', '2:00 PM - 3:30 PM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '14:00'::time, '15:30'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5777', '2:30 PM - 4:00 PM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '14:30'::time, '16:00'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5778', '3:00 PM - 4:30 PM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '15:00'::time, '16:30'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5779', '3:30 PM - 5:00 PM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '15:30'::time, '17:00'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5780', '4:00 PM - 5:30 PM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '16:00'::time, '17:30'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5775', '4:30 PM - 6:00 PM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '16:30'::time, '18:00'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5768', '5:00 PM - 6:30 PM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '17:00'::time, '18:30'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5769', '5:30 PM - 7:00 PM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '17:30'::time, '19:00'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5770', '6:00 PM - 7:30 PM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '18:00'::time, '19:30'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5771', '6:30 PM - 8:00 PM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '18:30'::time, '20:00'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5772', '7:00 PM - 8:30 PM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '19:00'::time, '20:30'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5773', '7:30 PM - 9:00 PM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '19:30'::time, '21:00'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5766', '8:00 PM - 9:30 PM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '20:00'::time, '21:30'::time, 'all'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Batch-5774', '8:30 PM - 10:00 PM', null, 15, null, array(select s.id from public.services s where s.studio_id = '00000000-0000-4000-8000-000000000001' and s.name = any (array['Weight Training','Cardio','Cross-fit','Personal Training / Nutrition','Calisthenics','HIIT','Strength Training','Group Activity','Nutrition','Steam','Locker']::text[]) order by s.sort), null::date, null::date, '{1,2,3,4,5,6}'::smallint[], '20:30'::time, '22:00'::time, 'all')
) as v(studio_id, batch_code, name, info, capacity, room, service_ids, start_date, end_date, days, start_time, end_time, gender)
where not exists (select 1 from public.batches x where x.studio_id = v.studio_id and x.batch_code = v.batch_code);

-- ===== seed-ydl-offers.sql =====
-- Shaan Fitness coupons and combo offers, as set up in YDL (generated by scripts/build-seed-ydl.py).
-- Only the ones missing are added; edit them in the app afterwards.

insert into public.coupons (studio_id, name, code, type, discount, service_id, plan_id, who_can_use, min_order, max_order, max_discount, installments, installment_interval, installment_unit, interest_rate, active)
select v.studio_id, v.name, v.code, v.type, v.discount,
  (select s.id from public.services s where s.studio_id = v.studio_id and s.name = v.service limit 1),
  (select p.id from public.plans p where p.studio_id = v.studio_id and p.plan_code = v.plan_code limit 1),
  v.who, v.min_order, v.max_order, v.max_discount, 1, 1, 'month', 0, v.active
from (values
  ('00000000-0000-4000-8000-000000000001'::uuid, '333 Offer', 'March333', 'percentage', 33.00, 'Strength Training', 'YD-42702', 'both', 3999.00, 6499.00, null::numeric, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'April', 'SHAAN50', 'percentage', 50.00, 'Weight Training', 'YD-42715', 'both', 7499.00, 17999.00, null::numeric, false),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Student Offer', 'STUDENT20', 'percentage', 20.00, 'Strength Training', null::text, 'both', 1500.00, 18000.00, null::numeric, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Female ONE PLUS ONE', 'FEM11', 'percentage', 50.00, 'Strength Training', null::text, 'both', 1500.00, 18000.00, null::numeric, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Membership ONE PLUS ONE', 'MEM50', 'percentage', 50.00, 'Strength Training', null::text, 'existing', null::numeric, 18000.00, 1500.00, true),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'Welcome Offer', 'WELCOME10', 'percentage', 10.00, 'Strength Training', null::text, 'new', 1500.00, 18000.00, null::numeric, true)
) as v(studio_id, name, code, type, discount, service, plan_code, who, min_order, max_order, max_discount, active)
where not exists (select 1 from public.coupons x where x.studio_id = v.studio_id and upper(x.code) = upper(v.code));

insert into public.combo_offers (studio_id, name, plan_ids, active)
select '00000000-0000-4000-8000-000000000001'::uuid, 'Diamond Combo', array(select p.id from public.plans p where p.studio_id = '00000000-0000-4000-8000-000000000001'::uuid and p.plan_code = any (array['YD-42715','YD-42716']::text[])), true
where not exists (select 1 from public.combo_offers x where x.studio_id = '00000000-0000-4000-8000-000000000001'::uuid and x.name = 'Diamond Combo');

-- ===== seed-ydl-center.sql =====
-- Shaan Fitness's fitness center details, app items and notices as set up in YDL (read 9 Oct 2026).
-- Fills in only what is still empty, so it is safe to run again and never overwrites the CRM's own
-- entries. Business details and public links only: owner, bank and staff personal details stay out.

update public.studios set
  street1 = coalesce(street1, 'Dr No. 3-17-32/9/FF, PNR Enclave, 5th Floor'),
  street2 = coalesce(street2, 'RTO Office Road'),
  locality = coalesce(locality, 'Godari Gunta'),
  landmark = coalesce(landmark, 'Near D-Mart'),
  pincode = coalesce(pincode, '533003'),
  tag_line = coalesce(tag_line, 'Your Trusted Health Partner'),
  capacity = case when capacity = 30 then 20 else capacity end,
  settings = jsonb_set(settings, '{website}', coalesce(settings->'website', '{}'::jsonb) || jsonb_strip_nulls(jsonb_build_object(
    'facebook', case when coalesce(settings->'website'->>'facebook', '') = '' then 'https://www.facebook.com/ShaanFitnessGym' end,
    'instagram', case when coalesce(settings->'website'->>'instagram', '') = '' then 'https://www.instagram.com/shaanfitness.in' end,
    'twitter', case when coalesce(settings->'website'->>'twitter', '') = '' then 'https://x.com/ShaanFitnessGym' end,
    'youtube', case when coalesce(settings->'website'->>'youtube', '') = '' then 'https://www.youtube.com/@ShaanFitnessGym' end,
    'whatsapp', case when coalesce(settings->'website'->>'whatsapp', '') = '' then '+919963547869' end,
    'phone', case when coalesce(settings->'website'->>'phone', '') = '' then '+919642467896' end)))
where slug = 'shaan-fitness';

-- Fitness Center Timings: Monday to Saturday, 5 AM – 1 PM and 2 PM – 10 PM, everyone.
update public.studios set settings = jsonb_set(settings, '{timings}',
  '{"days": [1, 2, 3, 4, 5, 6], "sessions": [{"from": "05:00", "to": "13:00", "gender": "unisex"}, {"from": "14:00", "to": "22:00", "gender": "unisex"}]}'::jsonb)
where slug = 'shaan-fitness' and settings->'timings' is null;

-- YDL Email Manager (the password is never copied: the owner types it in Email Manager).
update public.studios set settings = jsonb_set(settings, '{email}', coalesce(settings->'email', '{}'::jsonb)
  || '{"host": "smtp.gmail.com", "port": 587, "security": "TLS", "username": "shaanfitnessgym@gmail.com", "sender_name": "Shaan Fitness Gym"}'::jsonb)
where slug = 'shaan-fitness' and coalesce(settings->'email'->>'host', '') = '';

-- YDL invoice and receipt numbering (SFG/00001/25-26 and SFG-R/00001/25-26), where ours were untouched.
update public.studios set settings = settings
  || jsonb_build_object('invoice', settings->'invoice' || '{"width": 5, "zero_fill": true, "restart": "year", "prefix": "SFG/", "suffix": "/25-26"}'::jsonb)
  || jsonb_build_object('receipt', settings->'receipt' || '{"width": 5, "zero_fill": true, "restart": "year", "prefix": "SFG-R/", "suffix": "/25-26"}'::jsonb)
where slug = 'shaan-fitness' and settings->'invoice'->>'prefix' = 'SF-INV-' and settings->'receipt'->>'prefix' = 'SF-';

-- The studio's ESSL face device (eTime server).
insert into public.biometric_devices (studio_id, serial, name, device_type, storage_types, scan_type, expiry_rule, server)
select s.id, 'CUB7235300639', 'Shaan Fitness Gym (Godari Gunta)', 'etime', '{customers}', 'face', true, 'ETIME'
from public.studios s where s.slug = 'shaan-fitness'
on conflict (studio_id, serial) do nothing;

-- Shaan Fitness's YDL action items and quick action items (own icons; YDL's pictures stay with YDL).
insert into public.app_actions (studio_id, kind, name, icon, color, active, link, show_to, ordering, created_at)
select s.id, a.kind, a.name, a.icon, a.color, true, a.link, 'both', 0, a.at::timestamptz
from public.studios s
cross join (values
  ('action', 'Browse Plans', 'browse_plans', '#000000', 'SUBSCRIPTIONS', '2024-03-09 10:00+05:30'),
  ('action', 'Track Workout', 'free_workout', '#000000', 'TRACK_WORKOUT', '2024-03-09 10:01+05:30'),
  ('action', 'Track Diet', 'track_diet', '#000000', 'DIET_PLAN', '2024-03-09 10:02+05:30'),
  ('action', 'Our Trainers', 'personal_trainer', '#000000', 'TRAINERS_LIST', '2024-03-09 10:03+05:30'),
  ('action', 'Recipes', 'recipes', '#000000', 'RECIPE_LIST', '2024-03-09 10:04+05:30'),
  ('action', 'About Us', 'browse_plans', '#000000', 'ABOUT_US', '2024-03-09 10:05+05:30'),
  ('action', 'Premium Free Trail', 'body_transformation', '#000000', 'FREE_TRIAL', '2024-03-22 10:00+05:30'),
  ('action', 'Friend Requests', 'refer_friend', '#000000', null, '2024-03-22 10:01+05:30'),
  ('action', 'Challenges', 'our_blogs', '#000000', 'CHALLENGE_LIST', '2024-04-02 10:00+05:30'),
  ('quick', 'Online Coach', null, '#ff0000', 'PT_TAB', '2024-04-08 10:00+05:30'),
  ('quick', 'Refer & Earn', 'claim_free_course', '#000000', null, '2025-04-01 10:00+05:30')
) as a(kind, name, icon, color, link, at)
where s.slug = 'shaan-fitness' and not exists (select 1 from public.app_actions x where x.studio_id = s.id);

-- Shaan Fitness's YDL notices.
insert into public.notices (studio_id, title, description, audience, active, created_at)
select s.id, n.title, n.description, 'customer', n.active, n.at::timestamptz
from public.studios s
cross join (values
  ('No Holiday on Ugadi & Ramadhan', E'Attention Shaan Fitness Gym Members!\n\nPush Through, No Pause on Progress!\n\nThis Ugadi and Ramadan, while we honor the festive spirit of our diverse team, we want to remind you that your fitness journey doesn''t take a holiday! \n\nPlease note:\n- Our Hindu trainers and staff will be celebrating Ugadi and will not be present.\n- Our Muslim trainers and staff will be observing Ramadan on their respective days.\n\nBut fear not, the gym will remain open for all members! This is your chance to show your dedication and keep the momentum going strong. Let''s turn these days into opportunities for self-improvement and personal victories.\n\nRemember, every day is a chance to be better than yesterday. So, let''s make these festive days count!\n\nYour Workout Waits for No One!\n\nStay strong, stay motivated, and most importantly, stay on track. We believe in you!\n\nShaan Fitness Gym Management', false, '2024-04-01 10:00+05:30'),
  ('Eid al-Fitr', 'Shaan Fitness Gym will be closed on 11th April for Eid-ul-Fitr. We’ll reopen on 12th April. Thanks for your understanding.', true, '2024-04-09 10:00+05:30'),
  ('Eid al-Fitr', 'Shaan Fitness Gym will be closed on 11th April for Eid-ul-Fitr. We’ll reopen on 12th April. Thanks for your understanding.', true, '2024-04-09 10:01+05:30')
) as n(title, description, active, at)
where s.slug = 'shaan-fitness' and not exists (select 1 from public.notices x where x.studio_id = s.id);

-- ===== versions =====
create table if not exists app.schema_migrations (version text primary key, applied_at timestamptz not null default now());
insert into app.schema_migrations (version) values ('20261008000001_foundation') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261008000002_memberships') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261008000003_schedule') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261008000004_follow_ups') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261008000005_expenses') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261008000006_client_views') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261008000007_member_billing') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261008000008_registers') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261008000009_classes') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261009000010_team') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261009000011_site') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261009000012_center') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261011000013_analysis') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261011000014_training') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261011000015_messaging') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261012000016_community') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261012000017_wallet_store') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261016000018_member_app') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261016000019_health') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261016000020_coach_app') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261016000021_ydl_import') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261024000022_site_leads') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261115000023_site_offers') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261121000024_ydl_parity') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261121000025_device_push') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261130000026_online_booking') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261201000027_booking_funnel') on conflict do nothing;
insert into app.schema_migrations (version) values ('20261202000028_day_club_name') on conflict do nothing;

commit;

-- ===== check =====
select (select count(*) from public.list_items) as dropdown_options,
       (select count(*) from public.services) as services,
       (select count(*) from public.plans) as plans,
       (select count(*) from public.batches) as batches,
       (select count(*) from public.staff where user_id is not null) as linked_logins,
       'Shaan Fitness database is ready' as status;
