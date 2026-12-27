-- Part 88 (27 Dec 2026): a partner's link records each person as the partner's referral.
--
-- A local partner (an influencer, like Youga) shares a link marked as a referral: utm_medium=referral and
-- utm_source=<their name> (www.shaanfitness.com/youga is one). Whoever comes through it and leaves their details, in
-- any of the website's ways, is recorded as that partner's referral: Clients › Client Referrals shows them as
-- "Third party" with the partner's name (members.third_party_referral), next to referrals by clients and the team.
-- * their WhatsApp number for their plan (booking_plan_lead);
-- * a booking that becomes an enquiry for the desk: a request, a by-request time, a payment their bank stopped, or
--   details left without paying (app.booking_lead sets the booking's client);
-- * a paid booking (app.booking_finalize sets the booking's client).
-- First come, first kept: a person already referred (by a client, the team or another partner), or already known to
-- the studio before today, keeps what they have. No new table: the link carries the partner, so a partner needs no
-- setup, and a link already shared works as it is.

create or replace function app.partner_name(p_source jsonb)
returns text language sql immutable as $$
  select case when p_source->>'utm_medium' = 'referral' and nullif(trim(p_source->>'utm_source'), '') is not null
    then left(initcap(trim(regexp_replace(p_source->>'utm_source', '[._/-]+', ' ', 'g'))), 60) end
$$;

create or replace function app.credit_partner(p_member uuid, p_source jsonb)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare v_name text := app.partner_name(p_source);
begin
  if v_name is null or p_member is null then return; end if;
  update public.members set third_party_referral = v_name
  where id = p_member and deleted_at is null
    and referred_by_member_id is null and referred_by_staff_id is null and nullif(trim(coalesce(third_party_referral, '')), '') is null
    and created_at > now() - interval '1 day';
end $$;

-- A booking gets its client when it becomes an enquiry for the desk or is paid: credit the link's partner then.
create or replace function app.online_booking_partner()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.member_id is not null and new.member_id is distinct from old.member_id then
    perform app.credit_partner(new.member_id, new.source);
  end if;
  return new;
end $$;
revoke all on function app.credit_partner(uuid, jsonb), app.online_booking_partner() from public, anon, authenticated;
drop trigger if exists online_bookings_partner on public.online_bookings;
create trigger online_bookings_partner after update of member_id on public.online_bookings
  for each row execute function app.online_booking_partner();

-- Their WhatsApp number for their plan (part 29), now crediting the link's partner. Otherwise as it was.
create or replace function public.booking_plan_lead(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_name text; v_digits text; v_phone text; m public.members;
  v_first text; v_last text; v_summary text; v_url text; v_text text; v_source jsonb := app.clean_source(p->'source'); v_msg uuid;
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
  v_msg := app.queue_message(m, 'whatsapp', 'enquiry', v_text, null, 'plan:' || m.id || ':' || to_char(now(), 'YYYYMMDD'));
  update public.messages set scope = 'website' where id = v_msg;
  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, source)
  values (v_studio, m.id, 'Ready To Sign Up', now(), 'open', 'Phone',
    'Asked for their plan on WhatsApp: ' || (v_prog->>'name') || ' recommended.' || coalesce(' ' || v_summary, '')
    || coalesce(' Came from: ' || app.source_name(v_source) || '.', '') || ' Call to help them pick a time and book.', 'system')
  on conflict do nothing;
  perform app.add_alert(v_studio, 'booking', m.id, coalesce(nullif(v_name, ''), m.first_name) || ' asked for their plan: ' || (v_prog->>'name'),
    coalesce(v_summary, 'From the website consultation.'), '/online-bookings', null);
  perform app.credit_partner(m.id, v_source);   -- part 88: a partner's link makes them the partner's referral
  perform app.track_event(v_studio, p->>'session', 'lead', v_prog->>'code', null, v_source);
  return jsonb_build_object('ok', true);
end $$;

