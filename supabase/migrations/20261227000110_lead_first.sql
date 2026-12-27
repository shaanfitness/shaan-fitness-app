-- Part 91: the lead first. The coaching questions on the website start with the person's name and WhatsApp number, kept
-- at once as a lead for the front desk: an enquiry (same mobile = same person), a follow-up to call them if they don't
-- go on, an alert, and the referral partner's credit when they came through a partner's link. Nothing is sent to them
-- yet: their plan goes on WhatsApp once they've answered the questions (booking_plan_lead, which now takes over the
-- follow-up and counts the lead once).

create or replace function public.booking_start_lead(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); v_name text; v_digits text; v_phone text; m public.members;
  v_first text; v_last text; v_source jsonb := app.clean_source(p->'source'); v_from text;
begin
  if coalesce(p->>'website', '') <> '' then return jsonb_build_object('ok', true); end if;   -- robots
  if v_studio is null then raise exception 'Please call or WhatsApp us.'; end if;
  -- Only letters and spaces: the name may go into a message sent from the studio's number.
  v_name := left(trim(regexp_replace(regexp_replace(trim(coalesce(p->>'name', '')), '[^[:alpha:] .]', '', 'g'), '\s+', ' ', 'g')), 40);
  if length(regexp_replace(v_name, '[^[:alpha:]]', '', 'g')) < 2 then raise exception 'Enter your name.'; end if;
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits
                  when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number.'; end if;
  if (select count(*) from public.booking_events where event = 'lead' and created_at > now() - interval '10 minutes') >= 30 then
    return jsonb_build_object('ok', true);   -- a flood: the lead isn't kept, the visitor goes on
  end if;

  select x.* into m from public.members x
  where x.studio_id = v_studio and x.deleted_at is null and app.same_phone(x.phone, v_phone)
  order by (x.kind = 'member') desc, x.created_at desc limit 1;
  if m.id is null then
    v_first := split_part(v_name, ' ', 1);
    v_last := left(nullif(trim(substr(v_name, length(v_first) + 1)), ''), 60);
    insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date, notes)
    values (v_studio, 'enquiry', v_first, v_last, v_phone, 'Website', app.today(v_studio), 'Started the coaching questions on the website.')
    returning * into m;
  end if;
  perform app.credit_partner(m.id, v_source);   -- part 88: a partner's link makes them the partner's referral
  v_from := app.source_name(v_source);
  -- One follow-up and one alert while it's open: call them if they don't finish or book (their plan replaces it).
  if not exists (select 1 from public.follow_ups f where f.member_id = m.id and f.status = 'open' and f.source = 'system'
                   and f.notes like 'Started the coaching questions%') then
    insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, source)
    values (v_studio, m.id, 'Enquiry', now() + interval '2 hours', 'open', 'Phone',
      'Started the coaching questions on the website as ' || v_name || case when m.kind = 'member' then ' (already a client)' else '' end || '.'
      || coalesce(' Came from: ' || v_from || '.', '') || ' If they haven''t finished the questions or booked, call them.', 'system')
    on conflict do nothing;
    perform app.add_alert(v_studio, 'lead', m.id, v_name || ' started the coaching questions',
      'Name and WhatsApp number left at the start of the website''s coaching questions' || coalesce(' (came from ' || v_from || ')', '') || '.',
      '/clients/' || m.id, null);
  end if;
  perform app.track_event(v_studio, p->>'session', 'lead', null, null, v_source);
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.booking_start_lead(jsonb) from public;
grant execute on function public.booking_start_lead(jsonb) to anon, authenticated;

-- Their plan on WhatsApp (parts 29, 88), now after a lead kept at the start.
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
  -- Part 91: they gave their number at the start of the questions; the plan's follow-up takes over from that one, and
  -- the funnel counts the lead once.
  update public.follow_ups set status = 'done', notes = left(notes || ' Went on to their plan.', 2000)
  where member_id = m.id and status = 'open' and source = 'system' and notes like 'Started the coaching questions%';
  if not exists (select 1 from public.booking_events e where e.session = p->>'session' and e.event = 'lead') then
    perform app.track_event(v_studio, p->>'session', 'lead', v_prog->>'code', null, v_source);
  end if;
  return jsonb_build_object('ok', true);
end $$;
