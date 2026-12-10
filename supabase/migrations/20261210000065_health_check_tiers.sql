-- Shaan Fitness · part 51: the health check every client fills, and the app's three levels.
--
-- * Every client answers a full health check in the app (asked at first entry; clients already using the app are asked on
--   their next visit): medical questions (PAR-Q), conditions, spine and joint problems, injuries, medicines, blood report,
--   food (diet, allergies, dislikes, likes, notes) and habits. It is kept with the coach's brief (client_briefs), so the
--   coach studio, the workout and diet makers and the plan check all use it. The answers also fill the old PAR-Q form.
-- * Risk from the answers and BMI: high (needs a doctor's OK; the front desk is told), moderate, low. The app recommends a
--   coaching plan for high risk and Premium or coaching for moderate.
-- * Levels: Basic (free app), Premium (a plan marked "App Premium"), Coaching (a plan with a personal coach, PT, or a plan
--   from a coach that is running).
-- * The coach's answers to the plan check (changed, or kept with a reason) are kept with the plan.

alter table public.client_briefs
  add column if not exists medicines text[] not null default '{}',
  add column if not exists allergies text[] not null default '{}',
  add column if not exists dislikes text[] not null default '{}',
  add column if not exists likes text[] not null default '{}',
  add column if not exists food_notes text,
  add column if not exists answers jsonb not null default '{}'::jsonb,
  add column if not exists risk text,
  add column if not exists checked_at timestamptz;
alter table public.client_briefs drop constraint if exists client_briefs_risk_check;
alter table public.client_briefs add constraint client_briefs_risk_check check (risk is null or risk in ('low', 'moderate', 'high'));

alter table public.plans add column if not exists app_level text;
alter table public.plans drop constraint if exists plans_app_level_check;
alter table public.plans add constraint plans_app_level_check check (app_level is null or app_level in ('premium', 'coaching'));

alter table public.workout_plans add column if not exists review jsonb;
alter table public.diet_plans add column if not exists review jsonb;

alter table public.staff_alerts drop constraint if exists staff_alerts_kind_check;
alter table public.staff_alerts add constraint staff_alerts_kind_check
  check (kind in ('signup', 'trial', 'callback', 'plan', 'referral', 'feedback', 'appointment', 'order', 'post', 'freeze', 'extension', 'booking', 'door', 'time', 'lead', 'food', 'health'));

-- Codes (conditions, medicines): lower-case words with underscores. Words (allergies, dislikes): short plain words.
create or replace function app.clean_codes(p jsonb, p_max int default 40)
returns text[] language sql immutable as $$
  select coalesce(array_agg(distinct x order by x), '{}') from (
    select lower(trim(v)) x from jsonb_array_elements_text(case when jsonb_typeof(p) = 'array' then p else '[]'::jsonb end) v limit 200) s
  where x ~ '^[a-z0-9_]{2,40}$'
$$;
create or replace function app.clean_words(p jsonb)
returns text[] language sql immutable as $$
  select coalesce((array_agg(distinct x order by x))[1:30], '{}') from (
    select lower(regexp_replace(trim(v), '\s+', ' ', 'g')) x from jsonb_array_elements_text(case when jsonb_typeof(p) = 'array' then p else '[]'::jsonb end) v limit 100) s
  where length(x) between 2 and 40 and x !~ '[<>{}]'
$$;

-- The app level: coaching, premium or basic.
create or replace function app.member_tier(p_member uuid)
returns text language sql stable security definer set search_path = '' as $$
  select case
    when exists (select 1 from public.subscriptions s left join public.plans p on p.id = s.plan_id
                 where s.member_id = p_member and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
                   and app.subscription_state(s) in ('active', 'frozen')
                   and (s.kind = 'pt' or coalesce(p.includes_personal_coach, false) or p.app_level = 'coaching'))
      or exists (select 1 from public.member_workouts w where w.member_id = p_member and w.active and w.assigned_by is not null and w.expires_on >= current_date)
      or exists (select 1 from public.member_diets d where d.member_id = p_member and d.active and d.assigned_by is not null and d.expires_on >= current_date)
      then 'coaching'
    when exists (select 1 from public.subscriptions s join public.plans p on p.id = s.plan_id
                 where s.member_id = p_member and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
                   and app.subscription_state(s) in ('active', 'frozen') and p.app_level = 'premium')
      then 'premium'
    else 'basic' end
$$;

-- The member's level and the plans that give more.
create or replace function public.my_app_tier()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row();
begin
  if m.id is null then return null; end if;
  return jsonb_build_object(
    'tier', app.member_tier(m.id),
    'premium', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'price', p.total_price, 'tenure', p.tenure_value, 'unit', p.tenure_unit) order by p.total_price)
                         from public.plans p where p.studio_id = m.studio_id and p.active and p.show_in_app and p.app_level = 'premium'), '[]'::jsonb),
    'coaching', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'price', p.total_price, 'tenure', p.tenure_value, 'unit', p.tenure_unit) order by p.total_price)
                          from public.plans p where p.studio_id = m.studio_id and p.active and p.show_in_app
                            and (p.includes_personal_coach or p.kind = 'pt' or p.app_level = 'coaching')), '[]'::jsonb));
end $$;
revoke all on function public.my_app_tier() from public, anon;
grant execute on function public.my_app_tier() to authenticated;

-- The member's health check as kept (null: not done yet), with their level.
create or replace function public.my_health_check()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); b public.client_briefs; v_h numeric; v_w numeric;
begin
  if m.id is null then return null; end if;
  select * into b from public.client_briefs where member_id = m.id;
  select x.height_cm into v_h from public.measurements x where x.member_id = m.id and x.height_cm is not null order by x.measured_on desc limit 1;
  select x.weight_kg into v_w from public.measurements x where x.member_id = m.id and x.weight_kg is not null order by x.measured_on desc limit 1;
  return jsonb_build_object(
    'checked_at', b.checked_at, 'risk', b.risk, 'tier', app.member_tier(m.id),
    'conditions', coalesce(to_jsonb(b.conditions), '[]'), 'injuries', coalesce(b.injuries, '[]'), 'medicines', coalesce(to_jsonb(b.medicines), '[]'),
    'allergies', coalesce(to_jsonb(b.allergies), '[]'), 'dislikes', coalesce(to_jsonb(b.dislikes), '[]'), 'likes', coalesce(to_jsonb(b.likes), '[]'),
    'food_notes', b.food_notes, 'labs', coalesce(b.labs, '{}'), 'habits', coalesce(b.habits, '{}'), 'answers', coalesce(b.answers, '{}'),
    'assessment', coalesce(b.assessment, '{}'), 'dob', m.date_of_birth, 'gender', m.gender, 'height_cm', v_h, 'weight_kg', v_w);
end $$;
revoke all on function public.my_health_check() from public, anon;
grant execute on function public.my_health_check() to authenticated;

-- The member saves their health check. p: {dob, gender, height_cm, weight_kg, answers: {key: bool}, conditions: [], injuries: [],
-- medicines: [], labs: {}, habits: {}, allergies: [], dislikes: [], likes: [], food_notes, goal}
create or replace function public.my_health_check_save(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  m public.members := app.my_member_row(); v_answers jsonb := '{}'; k text; v_inj jsonb := '[]'; i jsonb; v_cond text[]; v_meds text[];
  v_h numeric := nullif(p->>'height_cm', '')::numeric; v_w numeric := nullif(p->>'weight_kg', '')::numeric; v_bmi numeric; v_age int; v_risk text := 'low';
  v_red text[] := '{}'; v_labs jsonb := '{}'; v_habits jsonb := '{}';
  v_keys text[] := array['heart', 'chest_pain', 'faint', 'high_bp', 'diabetes', 'asthma', 'surgery', 'pregnant', 'doctor_limit', 'joint_pain', 'medication', 'smoker'];
begin
  if m.id is null then raise exception 'Sign in as a member to fill your health check'; end if;
  if jsonb_typeof(p) is distinct from 'object' then raise exception 'Answer the questions'; end if;
  if v_h is not null and v_h not between 90 and 250 then raise exception 'Height in centimetres, between 90 and 250'; end if;
  if v_w is not null and v_w not between 25 and 300 then raise exception 'Weight in kilograms, between 25 and 300'; end if;
  foreach k in array v_keys loop
    if jsonb_typeof(p->'answers'->k) = 'boolean' then v_answers := v_answers || jsonb_build_object(k, p->'answers'->k); end if;
  end loop;
  if jsonb_typeof(p->'answers'->'diabetes_type') = 'string' and p->'answers'->>'diabetes_type' in ('type1', 'type2', 'unsure') then
    v_answers := v_answers || jsonb_build_object('diabetes_type', p->'answers'->>'diabetes_type');
  end if;
  for i in select * from jsonb_array_elements(case when jsonb_typeof(p->'injuries') = 'array' then p->'injuries' else '[]'::jsonb end) limit 12 loop
    if coalesce(i->>'area', '') ~ '^[a-z_]{2,20}$' then
      v_inj := v_inj || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('area', i->>'area',
        'side', case when i->>'side' in ('left', 'right', 'both') then i->>'side' end,
        'severity', case when i->>'severity' in ('mild', 'moderate', 'severe') then i->>'severity' else 'mild' end,
        'notes', left(nullif(trim(coalesce(i->>'notes', '')), ''), 200))));
    end if;
  end loop;
  v_cond := app.clean_codes(p->'conditions');
  v_meds := app.clean_codes(p->'medicines');
  if jsonb_typeof(p->'labs') = 'object' then
    select coalesce(jsonb_object_agg(key, jsonb_build_object('value', (value->>'value')::numeric, 'on', nullif(value->>'on', ''))), '{}') into v_labs
    from jsonb_each(p->'labs') where key ~ '^[a-z0-9_]{2,20}$' and jsonb_typeof(value) = 'object' and coalesce(value->>'value', '') ~ '^\d{1,5}(\.\d{1,3})?$';
  end if;
  if jsonb_typeof(p->'habits') = 'object' then
    select coalesce(jsonb_object_agg(key, value), '{}') into v_habits from jsonb_each(p->'habits')
    where key in ('sleep', 'water', 'alcohol', 'smoking', 'eating_out', 'eats', 'meals', 'activity', 'tea_coffee', 'stress', 'training_before') and jsonb_typeof(value) in ('string', 'number');
  end if;
  -- Who they are.
  update public.members set date_of_birth = coalesce(nullif(p->>'dob', '')::date, date_of_birth),
    gender = coalesce(case when p->>'gender' in ('male', 'female', 'other') then p->>'gender' end, gender)
  where id = m.id returning * into m;
  if v_h is not null or v_w is not null then
    if exists (select 1 from public.measurements x where x.member_id = m.id and x.measured_on = app.today(m.studio_id)) then
      update public.measurements set height_cm = coalesce(v_h, height_cm), weight_kg = coalesce(v_w, weight_kg) where member_id = m.id and measured_on = app.today(m.studio_id);
    else
      insert into public.measurements (studio_id, member_id, measured_on, height_cm, weight_kg) values (m.studio_id, m.id, app.today(m.studio_id), v_h, v_w);
    end if;
  end if;
  select coalesce(v_h, (select x.height_cm from public.measurements x where x.member_id = m.id and x.height_cm is not null order by x.measured_on desc limit 1)),
         coalesce(v_w, (select x.weight_kg from public.measurements x where x.member_id = m.id and x.weight_kg is not null order by x.measured_on desc limit 1)) into v_h, v_w;
  v_bmi := case when v_h > 0 and v_w > 0 then round(v_w / ((v_h / 100) ^ 2), 1) end;
  v_age := case when m.date_of_birth is not null then extract(year from age(m.date_of_birth))::int end;
  -- Red flags: a doctor's OK first.
  if coalesce((v_answers->>'heart')::boolean, false) or 'heart' = any(v_cond) then v_red := array_append(v_red, 'heart'); end if;
  if coalesce((v_answers->>'chest_pain')::boolean, false) then v_red := array_append(v_red, 'chest_pain'); end if;
  if coalesce((v_answers->>'faint')::boolean, false) then v_red := array_append(v_red, 'faint'); end if;
  if coalesce((v_answers->>'doctor_limit')::boolean, false) then v_red := array_append(v_red, 'doctor_limit'); end if;
  if coalesce((v_answers->>'surgery')::boolean, false) or 'recent_surgery' = any(v_cond) then v_red := array_append(v_red, 'surgery'); end if;
  if coalesce((v_answers->>'pregnant')::boolean, false) or 'pregnancy' = any(v_cond) then v_red := array_append(v_red, 'pregnant'); end if;
  if cardinality(v_red) > 0 or v_cond && array['disc_herniation', 'osteoporosis', 'kidney', 'ankylosing_spondylitis', 'hernia', 'vertigo']
     or exists (select 1 from jsonb_array_elements(v_inj) x where x->>'severity' = 'severe') or v_bmi >= 35 or v_bmi < 17
     or (v_answers->>'diabetes_type') = 'type1' then
    v_risk := 'high';
  elsif cardinality(v_cond) > 0 or jsonb_array_length(v_inj) > 0 or cardinality(v_meds) > 0 or v_bmi >= 30 or v_bmi < 18.5 or v_age >= 55
     or coalesce((v_answers->>'high_bp')::boolean, false) or coalesce((v_answers->>'diabetes')::boolean, false) or coalesce((v_answers->>'joint_pain')::boolean, false) then
    v_risk := 'moderate';
  end if;
  insert into public.client_briefs (member_id, studio_id, conditions, injuries, medicines, labs, habits, allergies, dislikes, likes, food_notes, answers, risk, checked_at,
                                    assessment, updated_at)
  values (m.id, m.studio_id, v_cond, v_inj, v_meds, v_labs, v_habits, app.clean_words(p->'allergies'), app.clean_words(p->'dislikes'), app.clean_words(p->'likes'),
          left(nullif(trim(coalesce(p->>'food_notes', '')), ''), 1000), v_answers, v_risk, now(),
          case when nullif(p->>'goal', '') is not null then jsonb_build_object('goal', left(p->>'goal', 200)) else '{}'::jsonb end, now())
  on conflict (member_id) do update set conditions = excluded.conditions, injuries = excluded.injuries, medicines = excluded.medicines,
    labs = public.client_briefs.labs || excluded.labs, habits = public.client_briefs.habits || excluded.habits, allergies = excluded.allergies,
    dislikes = excluded.dislikes, likes = excluded.likes, food_notes = excluded.food_notes, answers = excluded.answers, risk = excluded.risk,
    checked_at = now(), assessment = public.client_briefs.assessment || excluded.assessment, updated_at = now();
  -- The old PAR-Q form, for the desk and the doctor.
  insert into public.member_medical (member_id, studio_id, answers, note, updated_at, filled_by_member_at)
  values (m.id, m.studio_id, jsonb_strip_nulls(jsonb_build_object(
      'heart_problem', v_answers->'heart', 'diabetes', v_answers->'diabetes', 'chest_pain_while_exercise', v_answers->'chest_pain', 'feel_faint', v_answers->'faint',
      'back_pain_or_joints_pain', v_answers->'joint_pain', 'asthma', v_answers->'asthma', 'medication', v_answers->'medication', 'any_surgery', v_answers->'surgery',
      'any_reason_to_modify_exercise', v_answers->'doctor_limit', 'pregnant', v_answers->'pregnant', 'allergies', to_jsonb(cardinality(app.clean_words(p->'allergies')) > 0),
      'medical_problem', to_jsonb(cardinality(v_cond) > 0))), 'From the app health check', now(), now())
  on conflict (member_id) do update set answers = excluded.answers, updated_at = now(), filled_by_member_at = now();
  if cardinality(v_red) > 0 then
    perform app.add_alert(m.studio_id, 'health', m.id, m.full_name || ' needs a doctor''s OK before hard training',
      'Health check: ' || array_to_string(v_red, ', ') || '. Their plans keep to light work until the coach clears them.', '/clients/' || m.id, null);
  end if;
  return jsonb_build_object('risk', v_risk, 'red_flags', to_jsonb(v_red), 'bmi', v_bmi, 'tier', app.member_tier(m.id));
end $$;
revoke all on function public.my_health_check_save(jsonb) from public, anon;
grant execute on function public.my_health_check_save(jsonb) to authenticated;

-- The member's food notes from the diet assistant: allergies, dislikes, likes, notes.
create or replace function public.my_food_prefs_save(p jsonb)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row();
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  insert into public.client_briefs (member_id, studio_id, allergies, dislikes, likes, food_notes, updated_at)
  values (m.id, m.studio_id, app.clean_words(p->'allergies'), app.clean_words(p->'dislikes'), app.clean_words(p->'likes'), left(nullif(trim(coalesce(p->>'food_notes', '')), ''), 1000), now())
  on conflict (member_id) do update set
    allergies = case when p ? 'allergies' then excluded.allergies else public.client_briefs.allergies end,
    dislikes = case when p ? 'dislikes' then excluded.dislikes else public.client_briefs.dislikes end,
    likes = case when p ? 'likes' then excluded.likes else public.client_briefs.likes end,
    food_notes = case when p ? 'food_notes' then excluded.food_notes else public.client_briefs.food_notes end, updated_at = now();
end $$;
revoke all on function public.my_food_prefs_save(jsonb) from public, anon;
grant execute on function public.my_food_prefs_save(jsonb) to authenticated;

-- The coach's answers to the plan check, kept with the plan: [{id, level, text, decision: changed|kept, reason}].
create or replace function public.coach_plan_review_save(p_plan uuid, p_kind text, p_review jsonb)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare v_member uuid;
begin
  if p_kind = 'workout' then select for_member_id into v_member from public.workout_plans where id = p_plan;
  elsif p_kind = 'diet' then select for_member_id into v_member from public.diet_plans where id = p_plan;
  else raise exception 'Unknown plan kind'; end if;
  if v_member is null or not app.trains_member(v_member) then raise exception 'You can''t review this plan'; end if;
  if jsonb_typeof(p_review) is distinct from 'array' or jsonb_array_length(p_review) > 80 or length(p_review::text) > 40000 then raise exception 'Review too long'; end if;
  if exists (select 1 from jsonb_array_elements(p_review) x where x->>'level' in ('critical', 'warning') and x->>'decision' = 'kept' and length(trim(coalesce(x->>'reason', ''))) < 3) then
    raise exception 'Give a reason for each point you keep';
  end if;
  if p_kind = 'workout' then update public.workout_plans set review = p_review where id = p_plan;
  else update public.diet_plans set review = p_review where id = p_plan; end if;
end $$;
revoke all on function public.coach_plan_review_save(uuid, text, jsonb) from public, anon;
grant execute on function public.coach_plan_review_save(uuid, text, jsonb) to authenticated;

-- The coach's client list: "No brief yet" now means the coach hasn't written one (the client's health check makes the row),
-- with whether they've done their health check and its risk.
create or replace function public.coach_clients()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_staff uuid; v_studio uuid;
begin
  select s.id, s.studio_id into v_staff, v_studio from public.staff s where s.user_id = (select auth.uid()) and s.active
  order by case s.role when 'owner' then 0 when 'coach' then 1 else 2 end limit 1;
  if v_staff is null then raise exception 'Only the team can see this'; end if;
  return coalesce((select jsonb_agg(x order by x->>'sort', x->>'name') from (
    select jsonb_build_object('id', m.id, 'name', m.full_name, 'first', m.first_name, 'photo', m.photo_url, 'phone', m.phone,
      'plan', (select p.name from public.subscriptions s join public.plans p on p.id = s.plan_id where s.member_id = m.id and s.deleted_at is null
               and app.subscription_state(s) = 'active' order by s.end_date desc limit 1),
      'workout', (select jsonb_build_object('name', wp.name, 'ends', w.expires_on, 'mine', w.assigned_by = v_staff, 'coach', w.assigned_by is not null)
                  from public.member_workouts w join public.workout_plans wp on wp.id = w.plan_id where w.member_id = m.id and w.active limit 1),
      'diet', (select jsonb_build_object('name', dp.name, 'ends', d.expires_on, 'mine', d.assigned_by = v_staff, 'coach', d.assigned_by is not null)
               from public.member_diets d join public.diet_plans dp on dp.id = d.plan_id where d.member_id = m.id and d.active limit 1),
      'brief', exists (select 1 from public.client_briefs b where b.member_id = m.id and b.updated_by is not null),
      'checked', exists (select 1 from public.client_briefs b where b.member_id = m.id and b.checked_at is not null),
      'risk', (select b.risk from public.client_briefs b where b.member_id = m.id),
      'flags', (select coalesce(jsonb_array_length(b.injuries), 0) + coalesce(cardinality(b.conditions), 0) from public.client_briefs b where b.member_id = m.id),
      'sort', case when exists (select 1 from public.member_workouts w where w.member_id = m.id and w.active) then '1' else '0' end) as x
    from public.members m
    where m.studio_id = v_studio and m.deleted_at is null and m.kind = 'member' and app.trains_member(m.id)
      and exists (select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null and app.subscription_state(s) in ('active', 'pending', 'frozen'))
    limit 400) y), '[]'::jsonb);
end $$;
revoke all on function public.coach_clients() from public, anon;
grant execute on function public.coach_clients() to authenticated;
