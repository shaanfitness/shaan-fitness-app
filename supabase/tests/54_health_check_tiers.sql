-- Database tests: part 51 (the health check, app levels, plan reviews). Runs after 53.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261210000065_health_check_tiers.sql
create temp table t_h (k text primary key, v text);
grant all on t_h to anon, authenticated;
insert into t_h select 'mid', m.id::text from public.members m where m.phone = '9703188981';
insert into t_h select 'u', m.user_id::text from public.members m where m.phone = '9703188981';
update public.client_briefs set checked_at = null, risk = null where member_id = (select v::uuid from t_h where k = 'mid');
delete from public.staff_alerts where kind = 'health';
-- Her plan: no personal coach; no plans from a coach.
update public.member_workouts set active = false where member_id = (select v::uuid from t_h where k = 'mid');
update public.member_diets set active = false where member_id = (select v::uuid from t_h where k = 'mid');
update public.plans set includes_personal_coach = false, app_level = null
where id in (select plan_id from public.subscriptions where member_id = (select v::uuid from t_h where k = 'mid'));
update public.subscriptions set kind = 'gym' where member_id = (select v::uuid from t_h where k = 'mid') and kind = 'pt';

-- Not done yet; basic --------------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select v from t_h where k = 'u'), false);
set role authenticated;
select test.eq((select public.my_health_check()->>'checked_at'), null, 'not done yet');
select test.eq((select public.my_app_tier()->>'tier'), 'basic', 'the free app');
-- A moderate check: a condition, an injury, a medicine.
select test.eq((public.my_health_check_save(jsonb_build_object('gender', 'female', 'height_cm', 160, 'weight_kg', 70, 'dob', '1990-05-01',
  'answers', jsonb_build_object('high_bp', true, 'joint_pain', true, 'bogus', true),
  'conditions', jsonb_build_array('hypertension', 'osteoarthritis_knee', 'Not A Code!'),
  'injuries', jsonb_build_array(jsonb_build_object('area', 'knee', 'side', 'left', 'severity', 'moderate')),
  'medicines', jsonb_build_array('bp_tablet'), 'allergies', jsonb_build_array('Peanuts', ' prawns '), 'dislikes', jsonb_build_array('bitter gourd'),
  'labs', jsonb_build_object('vit_d', jsonb_build_object('value', 14), 'hb', jsonb_build_object('value', 'abc')),
  'habits', jsonb_build_object('eats', 'veg', 'tea_coffee', 3, 'hack', 'x'), 'food_notes', 'No onion on Tuesdays')))->>'risk', 'moderate', 'moderate risk');
reset role;
select test.eq((select array_to_string(conditions, ',') || '|' || array_to_string(allergies, ',') || '|' || array_to_string(medicines, ',') || '|' || (labs ? 'vit_d')::text
                || '|' || (labs ? 'hb')::text || '|' || (habits ? 'hack')::text || '|' || (answers ? 'bogus')::text
                from public.client_briefs where member_id = (select v::uuid from t_h where k = 'mid')),
  'hypertension,osteoarthritis_knee|peanuts,prawns|bp_tablet|true|false|false|false', 'clean codes, words, labs and habits');
select test.eq((select count(*)::int from public.measurements where member_id = (select v::uuid from t_h where k = 'mid') and measured_on = app.today(:studio) and height_cm = 160 and weight_kg = 70), 1, 'height and weight kept');
select test.eq((select (answers->>'back_pain_or_joints_pain') from public.member_medical where member_id = (select v::uuid from t_h where k = 'mid')), 'true', 'and the PAR-Q form filled');
select test.eq((select count(*)::int from public.staff_alerts where kind = 'health'), 0, 'no doctor alert for moderate risk');

-- High risk: chest pain → a doctor's OK, and the desk is told.
select set_config('request.jwt.claim.sub', (select v from t_h where k = 'u'), false);
set role authenticated;
select test.eq((select r->>'risk' || '|' || (r->'red_flags')::text from public.my_health_check_save(jsonb_build_object('answers', jsonb_build_object('chest_pain', true), 'conditions', '[]'::jsonb)) r),
  'high|["chest_pain"]', 'chest pain: high risk, a red flag');
select test.eq((select public.my_health_check()->>'risk'), 'high', 'kept');
select test.fails($$select public.my_health_check_save('{"height_cm": 20}')$$, 'Height', 'heights are checked');
-- Food notes from the assistant change only what's sent.
select public.my_food_prefs_save('{"dislikes": ["karela", "brinjal"]}');
reset role;
select test.eq((select array_to_string(dislikes, ',') || '|' || array_to_string(allergies, ',') from public.client_briefs where member_id = (select v::uuid from t_h where k = 'mid')),
  'brinjal,karela|', 'dislikes changed; allergies as last saved');
select test.eq((select count(*)::int from public.staff_alerts where kind = 'health'), 1, 'the desk is told');

-- Levels: Premium from an "App Premium" plan, coaching from a personal coach --------------------------------------------------------
update public.plans set app_level = 'premium' where id in (select plan_id from public.subscriptions where member_id = (select v::uuid from t_h where k = 'mid'));
select test.eq(app.member_tier((select v::uuid from t_h where k = 'mid')), 'premium', 'premium plan: premium');
update public.plans set includes_personal_coach = true where id in (select plan_id from public.subscriptions where member_id = (select v::uuid from t_h where k = 'mid'));
select test.eq(app.member_tier((select v::uuid from t_h where k = 'mid')), 'coaching', 'personal coach: coaching');
update public.plans set includes_personal_coach = false, app_level = null where id in (select plan_id from public.subscriptions where member_id = (select v::uuid from t_h where k = 'mid'));

-- The coach's plan review --------------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
insert into t_h select 'wp', public.coach_workout_save((select v::uuid from t_h where k = 'mid'), jsonb_build_object('name', 'Checked plan', 'weekdays', '[1,3]'::jsonb,
  'start', app.today(:studio), 'ends', app.today(:studio) + 13, 'items', '[{"day": 1, "exercise_name": "Leg press", "sets": 3, "reps": 12}]'::jsonb))::text;
select test.eq((select (x->>'checked') || ' ' || (x->>'risk') from jsonb_array_elements(public.coach_clients()) x where x->>'id' = (select v from t_h where k = 'mid')), 'true high',
  'the coach''s list shows the health check and its risk');
select test.fails(format($$select public.coach_plan_review_save(%L, 'workout', '[{"id": "x", "level": "warning", "decision": "kept", "reason": ""}]')$$, (select v from t_h where k = 'wp')),
  'reason', 'a kept warning needs a reason');
select public.coach_plan_review_save((select v::uuid from t_h where k = 'wp'), 'workout',
  '[{"id": "unsafe:leg-press", "level": "warning", "text": "Knee", "decision": "kept", "reason": "Partial range, cleared by her physio"}]');
reset role;
select test.eq((select review->0->>'reason' from public.workout_plans where id = (select v::uuid from t_h where k = 'wp')), 'Partial range, cleared by her physio', 'the reason is kept with the plan');
select test.eq(app.member_tier((select v::uuid from t_h where k = 'mid')), 'coaching', 'a running plan from a coach: coaching');
select set_config('request.jwt.claim.sub', (select v from t_h where k = 'u'), false);
set role authenticated;
select test.fails(format($$select public.coach_plan_review_save(%L, 'workout', '[]')$$, (select v from t_h where k = 'wp')), 'can''t review', 'a client can''t');
reset role;
select set_config('request.jwt.claim.sub', '', false);
