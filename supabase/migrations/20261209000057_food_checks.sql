-- Part 43 (9 Dec 2026): the gym checks the packaged foods clients add by barcode. A new client food goes to the desk's
-- notifications ("Food to check"), and Diets › Foods has a "Waiting for a check" tab with the barcode, brand, label
-- values and who added it, to verify, correct or remove.

alter table public.staff_alerts drop constraint if exists staff_alerts_kind_check;
alter table public.staff_alerts add constraint staff_alerts_kind_check
  check (kind in ('signup', 'trial', 'callback', 'plan', 'referral', 'feedback', 'appointment', 'order', 'post', 'freeze', 'extension', 'booking', 'door', 'time', 'lead', 'food'));

create or replace function app.alert_new_food()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_who text;
begin
  if new.studio_id is null or new.source not in ('member', 'off') or new.is_verified then return null; end if;
  select m.full_name into v_who from public.members m where m.id = new.added_by_member;
  begin
    perform app.add_alert(new.studio_id, 'food', new.added_by_member, 'Food to check: ' || new.name,
      coalesce(v_who || ' added it by barcode', 'Added by barcode') || coalesce(' (' || new.barcode || ')', '') || '. Check its label values, then verify it.',
      '/diets/foods?tab=check', new.id);
  exception when check_violation then null;   -- a database without the "food" kind yet: the food is still added
  end;
  return null;
end $$;
drop trigger if exists foods_alert_new on public.foods;
create trigger foods_alert_new after insert on public.foods for each row execute function app.alert_new_food();

-- Verifying or removing a client food closes its notification.
create or replace function app.food_alert_done()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' then
    update public.staff_alerts set done_at = now(), done_by = app.my_staff_id(old.studio_id) where kind = 'food' and ref_id = old.id and done_at is null;
  elsif new.is_verified then
    update public.staff_alerts set done_at = now(), done_by = app.my_staff_id(new.studio_id) where kind = 'food' and ref_id = new.id and done_at is null;
  end if;
  return null;
end $$;
drop trigger if exists foods_alert_done on public.foods;
create trigger foods_alert_done after update of is_verified or delete on public.foods for each row execute function app.food_alert_done();
