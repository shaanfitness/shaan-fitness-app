-- Part 64: finding a client by mobile number uses an index, and a bill's plan is picked the same way every time.
-- Bringing YDL's 2,000+ clients over looks each one up by mobile; without this every lookup read the whole client
-- list, and a few hundred clients took a minute. The desk's lookups by mobile get the same speed-up.
create index if not exists members_import_phone_idx on public.members (studio_id, app.import_phone(phone)) where deleted_at is null;

-- Two plans with the same name (YDL has two "One Week" plans) were picked in no fixed order, so a second import could
-- add the same bill again under the other one. The choice is now fixed: active first, then the oldest, then by id.
do $$
declare d text;
begin
  d := pg_get_functiondef('app.import_subscription_row(uuid, jsonb)'::regprocedure);
  if strpos(d, 'order by pl.active desc, pl.created_at limit 1') > 0 then
    execute replace(d, 'order by pl.active desc, pl.created_at limit 1', 'order by pl.active desc, pl.created_at, pl.id limit 1');
  end if;
end $$;
