-- Part 44 (9 Dec 2026): the days a client trained, for streaks and the daily, weekly and monthly views in Plan ›
-- Progress. A day counts when they checked in at the gym (fingerprint, card, door QR or the desk), ticked or logged
-- an exercise in their plan, or saved a Train now workout.

create or replace function public.my_training_days(p_days int default 400)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_today date; v_from date;
begin
  if m.id is null then return jsonb_build_object('today', null, 'days', '[]'::jsonb); end if;
  v_today := app.today(m.studio_id);
  v_from := v_today - least(greatest(coalesce(p_days, 400), 7), 800);
  return jsonb_build_object('today', v_today, 'from', v_from, 'days', coalesce((
    select jsonb_agg(jsonb_build_object('d', x.d, 'gym', x.gym, 'workout', x.wo) order by x.d)
    from (
      select d, bool_or(gym) as gym, bool_or(not gym) as wo from (
        select a.date as d, true as gym from public.attendance a where a.member_id = m.id and a.status = 'present' and a.date between v_from and v_today
        union all select l.date, false from public.workout_logs l where l.member_id = m.id and l.date between v_from and v_today
        union all select s.date, false from public.workout_sessions s where s.member_id = m.id and s.date between v_from and v_today
        union all select s.date, false from public.set_logs s where s.member_id = m.id and s.date between v_from and v_today) y
      group by d) x), '[]'::jsonb));
end $$;
revoke all on function public.my_training_days(int) from public, anon;
grant execute on function public.my_training_days(int) to authenticated;
