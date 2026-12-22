-- Part 76 (22 Dec 2026): a client's trainer is always a trainer record.
--
-- Someone who is both on the team and a trainer (Sabir: owner and Head Trainer; Pavithra: staff and trainer) has two
-- records. Imports find people by name, so a client could get the owner or staff record as their trainer; the 19 Dec
-- move did that for Sabir's 228 clients, so they were missing from his coach app. Now a client's trainer that isn't a
-- trainer record becomes that person's trainer record (same name), whoever sets it, and the existing ones are fixed.

create or replace function app.trainer_record(p_staff uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select coalesce((select c.id from public.staff s join public.staff c on c.studio_id = s.studio_id and c.role = 'coach' and c.deleted_at is null
                     and lower(c.full_name) = lower(s.full_name)
                   where s.id = p_staff and s.role <> 'coach'
                   order by c.active desc, c.created_at limit 1), p_staff);
$$;
revoke all on function app.trainer_record(uuid) from public, anon, authenticated;

create or replace function app.members_trainer_record()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.trainer_id is not null then new.trainer_id := app.trainer_record(new.trainer_id); end if;
  return new;
end $$;
drop trigger if exists members_trainer_record on public.members;
create trigger members_trainer_record before insert or update of trainer_id on public.members
  for each row execute function app.members_trainer_record();

update public.members m set trainer_id = app.trainer_record(m.trainer_id), updated_at = now()
where m.trainer_id is not null and app.trainer_record(m.trainer_id) <> m.trainer_id;
