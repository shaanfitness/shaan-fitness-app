-- Part 83 (2): YDL's history registers come over as they were (deleted, cancelled, transferred, upgraded and
-- downgraded plans, trials, feedback), each row with YDL's own columns, linked to the client where the code or mobile
-- matches. Their effect on bills and balances came over already; this keeps the record. Filled by the YDL history paste.
create table if not exists public.ydl_history (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  register text not null check (register in ('deleted', 'cancelled', 'transfer', 'upgrade', 'downgrade', 'trial', 'feedback', 'writeoff', 'freeze', 'extension')),
  ydl_ref text not null,
  member_id uuid references public.members(id) on delete set null,
  client text,
  cols jsonb not null check (jsonb_typeof(cols) = 'object'),
  happened_on date,
  created_at timestamptz not null default now(),
  unique (studio_id, register, ydl_ref)
);
create index if not exists ydl_history_member_idx on public.ydl_history (member_id) where member_id is not null;
alter table public.ydl_history enable row level security;
drop policy if exists ydl_history_read on public.ydl_history;
create policy ydl_history_read on public.ydl_history for select to authenticated using (studio_id in (select app.desk_studios()));
grant select on public.ydl_history to authenticated;
