-- Database tests: a client's trainer is a trainer record (part 76). Runs after 77.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261222000092_trainer_is_a_trainer.sql
\ir ../migrations/20261222000092_trainer_is_a_trainer.sql
create temp table t_q (k text primary key, v text);
insert into t_q select 'owner', id::text from public.staff where studio_id = :studio and role = 'owner' and full_name = 'Sabir Rasool' order by created_at limit 1;
insert into t_q select 'coach', id::text from public.staff where studio_id = :studio and role = 'coach' and full_name = 'Sabir Rasool' order by created_at limit 1;
insert into t_q select 'mid', id::text from public.members where studio_id = :studio and deleted_at is null order by created_at limit 1;
-- Only a desk record of the same person: a trainer with another name keeps nobody's record.
insert into public.staff (studio_id, role, first_name, last_name, access_type) values (:studio, 'front_desk', 'Desk', 'Only', 'front_desk_exec');
insert into t_q select 'desk', id::text from public.staff where studio_id = :studio and full_name = 'Desk Only';

update public.members set trainer_id = (select v::uuid from t_q where k = 'owner') where id = (select v::uuid from t_q where k = 'mid');
select test.eq((select trainer_id::text from public.members where id = (select v::uuid from t_q where k = 'mid')), (select v from t_q where k = 'coach'), 'owner record as trainer becomes the trainer record');
update public.members set trainer_id = (select v::uuid from t_q where k = 'desk') where id = (select v::uuid from t_q where k = 'mid');
select test.eq((select trainer_id::text from public.members where id = (select v::uuid from t_q where k = 'mid')), (select v from t_q where k = 'desk'), 'no trainer record of that name: left as it is');
-- Existing rows are fixed by the migration.
alter table public.members disable trigger members_trainer_record;
update public.members set trainer_id = (select v::uuid from t_q where k = 'owner') where id = (select v::uuid from t_q where k = 'mid');
alter table public.members enable trigger members_trainer_record;
\ir ../migrations/20261222000092_trainer_is_a_trainer.sql
select test.eq((select trainer_id::text from public.members where id = (select v::uuid from t_q where k = 'mid')), (select v from t_q where k = 'coach'), 'existing ones fixed');
-- A new client with the owner record as trainer.
insert into public.members (studio_id, kind, first_name, phone_withheld, trainer_id) values (:studio, 'member', 'Trainer test', true, (select v::uuid from t_q where k = 'owner'));
select test.eq((select trainer_id::text from public.members where first_name = 'Trainer test'), (select v from t_q where k = 'coach'), 'new client too');
delete from public.members where first_name = 'Trainer test';
update public.members set trainer_id = null where id = (select v::uuid from t_q where k = 'mid');
delete from public.staff where full_name = 'Desk Only';
select 'trainer is a trainer: ok';
