-- Part 62: no sun salutations (owner, 13 Dec 2026). Part 77's catalogue swaps the "12 sun salutations" habit for
-- "15 min bodyweight workout" and renames "Breathwork or pranayama" to "Breathing exercises".
-- * Anyone who had picked sun salutations keeps their run: the pick and the days they ticked move to the bodyweight workout.
-- * The staff exercise list's Surya Namaskar (from the first setup) is switched off. Nothing is deleted.

update public.challenge_runs r
set picks = (select jsonb_agg(case when x = 'sun_salute' then 'bodyweight15' else x end order by o) from jsonb_array_elements_text(r.picks) with ordinality p(x, o)),
    habits = (select coalesce(jsonb_object_agg(k, (select coalesce(jsonb_agg(distinct case when y = 'sun_salute' then 'bodyweight15' else y end), '[]'::jsonb)
                                                   from jsonb_array_elements_text(v) y)), '{}'::jsonb)
              from jsonb_each(r.habits) e(k, v) where jsonb_typeof(v) = 'array'),
    updated_at = now()
where coalesce(r.picks, '[]'::jsonb) ? 'sun_salute'
   or exists (select 1 from jsonb_each(r.habits) e(k, v) where jsonb_typeof(v) = 'array' and v ? 'sun_salute');

update public.exercises set active = false where active and lower(trim(name)) in ('surya namaskar', 'surya namaskara', 'sun salutation', 'sun salutations');
