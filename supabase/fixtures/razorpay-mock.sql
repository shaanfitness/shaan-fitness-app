-- A stand-in for Razorpay's API, for the local database only (tests and the local stack). Never run on Supabase.
-- Orders get made-up ids; payments are whatever a test puts in app.rzp_mock_payments; every call is logged.
create table if not exists app.rzp_mock_log (id bigserial primary key, method text, path text, body jsonb, at timestamptz default now());
create table if not exists app.rzp_mock_payments (id text primary key, order_id text, status text, amount bigint, method text);

create or replace function app.http_ready()
returns boolean language sql stable set search_path = '' as $$ select true $$;

create or replace function app.razorpay(p_studio uuid, p_method text, p_path text, p_body jsonb default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_id text; r app.rzp_mock_payments;
begin
  insert into app.rzp_mock_log (method, path, body) values (upper(p_method), p_path, p_body);
  if upper(p_method) = 'POST' and p_path = '/orders' then
    if (p_body->>'amount')::bigint <= 0 then return jsonb_build_object('status', 400, 'body', jsonb_build_object('error', jsonb_build_object('description', 'Bad amount'))); end if;
    v_id := 'order_' || substr(md5(random()::text || clock_timestamp()::text), 1, 14);
    return jsonb_build_object('status', 200, 'body', jsonb_build_object('id', v_id, 'amount', p_body->'amount', 'currency', 'INR', 'status', 'created'));
  elsif upper(p_method) = 'GET' and p_path ~ '^/orders/[^/]+/payments$' then
    return jsonb_build_object('status', 200, 'body', jsonb_build_object('items', coalesce((
      select jsonb_agg(jsonb_build_object('id', x.id, 'order_id', x.order_id, 'status', x.status, 'amount', x.amount, 'method', x.method))
      from app.rzp_mock_payments x where x.order_id = split_part(p_path, '/', 3)), '[]'::jsonb)));
  elsif upper(p_method) = 'GET' and p_path ~ '^/payments/[^/]+$' then
    select * into r from app.rzp_mock_payments where id = split_part(p_path, '/', 3);
    if r.id is null then return jsonb_build_object('status', 200, 'body', jsonb_build_object('id', split_part(p_path, '/', 3), 'status', 'captured', 'method', 'upi')); end if;
    return jsonb_build_object('status', 200, 'body', jsonb_build_object('id', r.id, 'order_id', r.order_id, 'status', r.status, 'amount', r.amount, 'method', r.method));
  elsif upper(p_method) = 'POST' and p_path ~ '^/payments/[^/]+/capture$' then
    update app.rzp_mock_payments set status = 'captured' where id = split_part(p_path, '/', 3) returning * into r;
    return jsonb_build_object('status', 200, 'body', jsonb_build_object('id', split_part(p_path, '/', 3), 'status', 'captured', 'method', coalesce(r.method, 'card')));
  end if;
  return jsonb_build_object('status', 404, 'body', jsonb_build_object('error', jsonb_build_object('description', 'Not found')));
end $$;
