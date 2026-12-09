-- Shaan Fitness · part 36: when the gym's WhatsApp can't send (Green API's free plan used up, a wrong token, the
-- service down), clients aren't stopped. A code that can't go out on WhatsApp answers "not sent" instead of an error: a
-- password reset then tries their email, and online booking stops asking for the WhatsApp code until WhatsApp works again
-- (3 hours after the last failure, or at once when a code goes out). The owner sees why on the WhatsApp page.

create table if not exists app.channel_faults (
  studio_id uuid not null references public.studios(id) on delete cascade,
  channel text not null check (channel in ('whatsapp', 'email')),
  since timestamptz not null default now(),
  last_at timestamptz not null default now(),
  error text,
  primary key (studio_id, channel)
);
alter table app.channel_faults enable row level security;
revoke all on app.channel_faults from public, anon, authenticated;

-- A failure on the gym's side, not the recipient's: the plan's quota (Green API 466), the token, the service, no answer.
create or replace function app.provider_fault(p_error text)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(p_error, '') = ''
      or p_error ~* '(\m466\M|quota|\m401\M|\m403\M|unauthori|not ?authori|forbidden|timed? ?out|no answer|\m50[0-9]\M|not connected|not set|http extension)';
$$;

create or replace function app.channel_fault_note(p_studio uuid, p_channel text, p_ok boolean, p_error text)
returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  if p_ok then
    delete from app.channel_faults where studio_id = p_studio and channel = p_channel;
  elsif app.provider_fault(p_error) then
    insert into app.channel_faults (studio_id, channel, error) values (p_studio, p_channel, left(coalesce(p_error, 'no answer'), 500))
    on conflict (studio_id, channel) do update set last_at = now(), error = excluded.error;
  end if;
end $$;
revoke all on function app.channel_fault_note(uuid, text, boolean, text) from public, anon, authenticated;

create or replace function app.channel_down(p_studio uuid, p_channel text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from app.channel_faults f where f.studio_id = p_studio and f.channel = p_channel and f.last_at > now() - interval '3 hours');
$$;
revoke all on function app.channel_down(uuid, text) from public, anon, authenticated;

-- Makes a code and sends it now. Returns {sent, token, channel, to}, or {sent: false, reason} when the channel is off or down.
create or replace function app.otp_issue(p_studio uuid, p_purpose text, p_channel text, p_address text, p_user uuid default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_id uuid := gen_random_uuid(); v_code text; x public.messages; r jsonb; v_name text;
begin
  if not app.channel_ready(p_studio, p_channel) or not app.http_ready() then
    return jsonb_build_object('sent', false, 'reason', p_channel || '_off');
  end if;
  if (select count(*) from app.otp_codes where address = p_address and created_at > now() - interval '10 minutes') >= 3
     or (select count(*) from app.otp_codes where address = p_address and created_at > now() - interval '1 day') >= 10 then
    raise exception 'Too many codes asked for. Please wait a few minutes and try again.';
  end if;
  if (select count(*) from app.otp_codes where studio_id = p_studio and created_at > now() - interval '1 hour') >= 300 then
    raise exception 'Codes are paused for a few minutes. Please try again soon, or call us.';
  end if;
  v_code := lpad((('x' || substr(md5(gen_random_uuid()::text), 1, 8))::bit(32)::bigint % 1000000)::text, 6, '0');
  select name into v_name from public.studios where id = p_studio;
  insert into app.otp_codes (id, studio_id, purpose, channel, address, user_id, code_hash, expires_at)
  values (v_id, p_studio, p_purpose, p_channel, p_address, p_user, app.otp_hash(v_id, v_code), now() + interval '10 minutes');
  x.id := gen_random_uuid(); x.studio_id := p_studio; x.channel := p_channel; x.to_address := p_address; x.to_name := null;
  x.subject := coalesce(v_name, 'Shaan Fitness') || ' code ' || v_code;
  x.body := v_code || ' is your ' || coalesce(v_name, 'Shaan Fitness') || ' code. It works for 10 minutes. Don''t share it with anyone.';
  x.html := case when p_channel = 'email' then app.email_html(p_studio, 'Your code: ' || v_code,
    '<p style="margin:0;font-size:15px;line-height:1.7">Enter <b style="font-size:22px;letter-spacing:4px">' || v_code
    || '</b> to confirm. It works for 10 minutes. If you didn''t ask for it, ignore this email.</p>') end;
  begin
    r := case p_channel when 'whatsapp' then app.deliver_whatsapp(x) else app.deliver_email(x) end;
  exception when others then r := jsonb_build_object('ok', false, 'error', sqlerrm);
  end;
  perform app.channel_fault_note(p_studio, p_channel, coalesce((r->>'ok')::boolean, false), r->>'error');
  if not coalesce((r->>'ok')::boolean, false) then
    delete from app.otp_codes where id = v_id;
    -- The gym's side can't send (plan used up, a wrong token, the service down): say so plainly, without the details.
    if app.provider_fault(r->>'error') then return jsonb_build_object('sent', false, 'reason', p_channel || '_down'); end if;
    raise exception 'The code couldn''t be sent on % to %. Check it and try again.', case p_channel when 'whatsapp' then 'WhatsApp' else 'email' end,
      case p_channel when 'whatsapp' then 'this number' else 'this email' end;
  end if;
  return jsonb_build_object('sent', true, 'token', v_id, 'channel', p_channel, 'to', app.mask_address(p_address));
end $$;
revoke all on function app.otp_issue(uuid, text, text, text, uuid) from public, anon, authenticated;

-- Whether bookings need the mobile number confirmed: WhatsApp connected and working, and not turned off (booking setting mobile_otp).
create or replace function app.otp_required(p_studio uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.channel_ready(p_studio, 'whatsapp') and coalesce((app.booking_settings(p_studio)->>'mobile_otp')::boolean, true)
     and not app.channel_down(p_studio, 'whatsapp');
$$;

-- For the owner and staff: is the gym's WhatsApp failing, since when, and why.
create or replace function public.whatsapp_fault(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_staff(p_studio) then raise exception 'Not allowed'; end if;
  return (select jsonb_build_object('since', f.since, 'last_at', f.last_at, 'error', f.error, 'down', f.last_at > now() - interval '3 hours')
            from app.channel_faults f where f.studio_id = p_studio and f.channel = 'whatsapp');
end $$;
revoke all on function public.whatsapp_fault(uuid) from public, anon;
grant execute on function public.whatsapp_fault(uuid) to authenticated;
