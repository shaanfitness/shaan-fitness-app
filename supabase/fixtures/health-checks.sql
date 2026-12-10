-- Local testing only (part 51): the demo members who can sign in have done their health check, so the app opens
-- straight to their pages. Tests of the health check itself clear it first.
insert into public.client_briefs (member_id, studio_id, checked_at, risk)
select m.id, m.studio_id, now(), 'low' from public.members m where m.user_id is not null and m.deleted_at is null
on conflict (member_id) do update set checked_at = coalesce(public.client_briefs.checked_at, now()), risk = coalesce(public.client_briefs.risk, 'low');
