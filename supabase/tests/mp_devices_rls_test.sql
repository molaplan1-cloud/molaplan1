-- RLS / function tests for MPL-41 (R797–R803): factory registration, claim, release, broker auth.
\set ON_ERROR_STOP on
begin;

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-00000000a001', 'buyer@example.test'),
  ('00000000-0000-0000-0000-00000000b002', 'other@example.test');

create or replace function pg_temp.as_user(u text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', u, true);
  execute 'set local role authenticated';
end $$;
create or replace function pg_temp.expect_fail(q text, what text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then return; end;
  raise exception 'EXPECTED FAILURE did not happen: %', what;
end $$;
create or replace function pg_temp.expect_rows(q text, n int, what text) returns void language plpgsql as $$
declare got int;
begin
  execute 'select count(*) from (' || q || ') x' into got;
  if got <> n then raise exception 'FAIL %: expected % rows, got %', what, n, got; end if;
end $$;
create or replace function pg_temp.expect(cond boolean, what text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'FAIL %', what; end if; end $$;

-- Factory registers two devices (as the database owner).
select public.mp_factory_register('0123456789abcdef', public.mp_hash('S'||repeat('x', 42)), public.mp_hash('ABCDEFGH23'));
select public.mp_factory_register('fedcba9876543210', public.mp_hash('T'||repeat('y', 42)), public.mp_hash('ZZZZZZZZ22'));

-- Users cannot call the factory function or read hashes.
select pg_temp.as_user('00000000-0000-0000-0000-00000000a001');
select pg_temp.expect_fail($q$ select public.mp_factory_register('1111111111111111', repeat('a',64), repeat('b',64)) $q$, 'user calls factory');
select pg_temp.expect_fail($q$ select secret_hash from public.mp_devices $q$, 'user reads secret hash');
select pg_temp.expect_fail($q$ select claim_hash from public.mp_devices $q$, 'user reads claim hash');
select pg_temp.expect_fail($q$ insert into public.mp_devices (id, secret_hash) values ('2222222222222222', repeat('a',64)) $q$, 'user inserts device');
select pg_temp.expect_rows($q$ select id from public.mp_devices $q$, 0, 'unclaimed devices invisible');

-- Wrong code, then the right one (typed with a dash and lower case).
select pg_temp.expect((public.mp_claim_device('NOPE-NOPE-22')->>'error') = 'bad_code', 'wrong code');
select pg_temp.expect((public.mp_claim_device('abcd-efgh-23', 'Olohuone')->>'ok')::boolean, 'claim ok');
select pg_temp.expect_rows($q$ select id from public.mp_devices where name = 'Olohuone' and notify_topic like 'mpn-%' $q$, 1, 'owner sees device');
select pg_temp.expect_fail($q$ update public.mp_devices set owner = '00000000-0000-0000-0000-00000000b002' $q$, 'owner column not updatable');
update public.mp_devices set name = 'Makuuhuone' where id = '0123456789abcdef';
select pg_temp.expect_rows($q$ select id from public.mp_devices where name = 'Makuuhuone' $q$, 1, 'rename');
reset role;

-- The code no longer works for anybody.
select pg_temp.as_user('00000000-0000-0000-0000-00000000b002');
select pg_temp.expect((public.mp_claim_device('ABCDEFGH23')->>'error') = 'bad_code', 'used code rejected');
select pg_temp.expect_rows($q$ select id from public.mp_devices $q$, 0, 'other user sees nothing');
update public.mp_devices set name = 'hijack';
select pg_temp.expect((public.mp_release_device('0123456789abcdef')->>'error') = 'not_owner', 'other user cannot release');
-- Rate limit: 5 failures in 15 min, then even a right code is refused.
select count(public.mp_claim_device('XXXXXXXXXX')) from generate_series(1, 4);
select pg_temp.expect((public.mp_claim_device('ZZZZ-ZZZZ-22')->>'error') = 'rate_limited', 'rate limited');
reset role;
select pg_temp.expect((select owner from public.mp_devices where id = 'fedcba9876543210') is null, 'rate limited claim did not bind');
select pg_temp.expect((select name from public.mp_devices where id = '0123456789abcdef') = 'Makuuhuone', 'hijack rename had no effect');

-- Broker auth (anon): wrong secret, right secret.
set local role anon;
select pg_temp.expect(not (public.mp_device_auth('0123456789abcdef', repeat('z', 43))->>'ok')::boolean, 'wrong secret');
select pg_temp.expect((public.mp_device_auth('0123456789abcdef', 'S'||repeat('x', 42), '1.0.0')->>'owner') = '00000000-0000-0000-0000-00000000a001', 'device auth gives owner');
select pg_temp.expect_fail($q$ select id from public.mp_devices $q$, 'anon reads devices');
select pg_temp.expect_fail($q$ select public.mp_claim_device('ABCDEFGH23') $q$, 'anon claims');
reset role;

-- Release: new code is returned once and works for the next owner; the old owner loses it.
select pg_temp.as_user('00000000-0000-0000-0000-00000000a001');
create temp table rel as select public.mp_release_device('0123456789abcdef') as r;
grant select on rel to authenticated;
select pg_temp.expect((select (r->>'ok')::boolean and length(r->>'code') = 10 from rel), 'release gives a code');
select pg_temp.expect_rows($q$ select id from public.mp_devices $q$, 0, 'released device gone from old owner');
reset role;
delete from public.mp_claim_attempts;  -- clear the rate limit of the test user
select pg_temp.as_user('00000000-0000-0000-0000-00000000b002');
select pg_temp.expect((public.mp_claim_device((select r->>'code' from rel))->>'ok')::boolean, 'next owner claims with new code');
select pg_temp.expect_rows($q$ select id from public.mp_devices where name = '' $q$, 1, 'new owner sees it, old name cleared');
reset role;

-- Push subscriptions are private.
select pg_temp.as_user('00000000-0000-0000-0000-00000000b002');
insert into public.mp_push_subs (endpoint, p256dh, auth) values ('https://push.example.test/x', repeat('B', 87), repeat('a', 22));
select pg_temp.expect_fail($q$ insert into public.mp_push_subs (user_id, endpoint, p256dh, auth) values ('00000000-0000-0000-0000-00000000a001', 'https://e.test/y', repeat('B', 87), repeat('a', 22)) $q$, 'sub for someone else');
reset role;
select pg_temp.as_user('00000000-0000-0000-0000-00000000a001');
select pg_temp.expect_rows($q$ select id from public.mp_push_subs $q$, 0, 'other users subs invisible');
reset role;

rollback;
\echo 'mp_devices RLS tests passed'
