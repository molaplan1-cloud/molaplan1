-- MPL-41 (R797–R803): sellable Molaplan devices (ESP32) – factory registration, claim by the buyer,
-- release for resale, broker authentication. Idempotent (tool/rls_test.sh runs every migration twice).
--
-- * The factory tool registers a device with sha256 hashes of its secret and its one-time claim code
--   (mp_factory_register, database owner only). Plain secrets and codes never reach the server.
-- * A signed-in user claims it with the code (mp_claim_device): the device is bound to that account and
--   the code stops working for good. Failed attempts are counted per user (5 per 15 min, 20 per day).
-- * The owner can release it (mp_release_device): ownership ends and a NEW one-time code is returned once
--   for the next owner. A factory reset on the device does not touch any of this.
-- * Only the owner sees the device (RLS); the hashes are never readable through the API (column grants).
-- * The MQTT broker checks a device's secret with mp_device_auth (no service key needed in the broker).

create table if not exists public.mp_devices (
  id text primary key check (id ~ '^[0-9a-f]{16}$'),
  model text not null default 'ilp' check (model ~ '^[a-z0-9_-]{1,32}$'),
  secret_hash text not null check (secret_hash ~ '^[0-9a-f]{64}$'),
  claim_hash text check (claim_hash ~ '^[0-9a-f]{64}$'),
  owner uuid references auth.users (id) on delete set null,
  name text not null default '' check (length(name) <= 80),
  notify_topic text,
  claimed_at timestamptz,
  created_at timestamptz not null default now(),
  fw text,
  last_seen timestamptz
);
create unique index if not exists mp_devices_claim_hash on public.mp_devices (claim_hash) where claim_hash is not null;
create index if not exists mp_devices_owner on public.mp_devices (owner);
alter table public.mp_devices enable row level security;

revoke all on public.mp_devices from public, anon, authenticated;
grant select (id, model, owner, name, notify_topic, claimed_at, created_at, fw, last_seen)
  on public.mp_devices to authenticated;
grant update (name) on public.mp_devices to authenticated;

drop policy if exists mp_devices_owner_select on public.mp_devices;
create policy mp_devices_owner_select on public.mp_devices for select to authenticated
  using (owner = auth.uid());
drop policy if exists mp_devices_owner_update on public.mp_devices;
create policy mp_devices_owner_update on public.mp_devices for update to authenticated
  using (owner = auth.uid()) with check (owner = auth.uid());

-- Claim attempts (rate limit). Not readable through the API.
create table if not exists public.mp_claim_attempts (
  id bigserial primary key,
  user_id uuid not null,
  ok boolean not null default false,
  at timestamptz not null default now()
);
create index if not exists mp_claim_attempts_user_at on public.mp_claim_attempts (user_id, at);
alter table public.mp_claim_attempts enable row level security;
revoke all on public.mp_claim_attempts from public, anon, authenticated;

-- Web Push subscriptions of a user's installed web app (iPhone home-screen app, desktop browsers).
create table if not exists public.mp_push_subs (
  id bigserial primary key,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  endpoint text not null check (endpoint ~ '^https://' and length(endpoint) <= 1024),
  p256dh text not null check (length(p256dh) between 40 and 200),
  auth text not null check (length(auth) between 8 and 64),
  created_at timestamptz not null default now(),
  unique (user_id, endpoint)
);
alter table public.mp_push_subs enable row level security;
revoke all on public.mp_push_subs from public, anon, authenticated;
grant select, insert, delete on public.mp_push_subs to authenticated;
grant usage, select on sequence public.mp_push_subs_id_seq to authenticated;
drop policy if exists mp_push_subs_own on public.mp_push_subs;
create policy mp_push_subs_own on public.mp_push_subs for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- Helpers ---------------------------------------------------------------------------------------
create or replace function public.mp_norm_code(p text) returns text language sql immutable as $$
  select upper(regexp_replace(coalesce(p, ''), '[^0-9A-Za-z]', '', 'g')) $$;

create or replace function public.mp_hash(p text) returns text language sql immutable as $$
  select encode(sha256(convert_to(p, 'UTF8')), 'hex') $$;

-- 10 characters from a 32-letter alphabet without 0/O/1/I (50 bits), from gen_random_uuid() bytes.
create or replace function public.mp_new_code() returns text language plpgsql volatile as $$
declare
  alphabet constant text := '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
  b bytea := uuid_send(gen_random_uuid()) || uuid_send(gen_random_uuid());
  out text := '';
  i int;
begin
  for i in 0..9 loop
    out := out || substr(alphabet, (get_byte(b, i) % 32) + 1, 1);
  end loop;
  return out;
end $$;

create or replace function public.mp_new_topic() returns text language sql volatile as $$
  select 'mpn-' || replace(gen_random_uuid()::text, '-', '') || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8) $$;

revoke all on function public.mp_norm_code(text) from public, anon, authenticated;
revoke all on function public.mp_hash(text) from public, anon, authenticated;
revoke all on function public.mp_new_code() from public, anon, authenticated;
revoke all on function public.mp_new_topic() from public, anon, authenticated;

-- Factory -----------------------------------------------------------------------------------------
-- Run by the factory tool as the database owner (Supabase SQL API). Never callable through the API.
create or replace function public.mp_factory_register(p_id text, p_secret_hash text, p_claim_hash text,
                                                      p_model text default 'ilp')
returns text language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from mp_devices where id = p_id and owner is not null) then
    raise exception 'device % is already owned – release it first', p_id;
  end if;
  insert into mp_devices (id, model, secret_hash, claim_hash)
  values (p_id, coalesce(p_model, 'ilp'), p_secret_hash, p_claim_hash)
  on conflict (id) do update
    set model = excluded.model, secret_hash = excluded.secret_hash, claim_hash = excluded.claim_hash,
        owner = null, name = '', notify_topic = null, claimed_at = null;
  return p_id;
end $$;
revoke all on function public.mp_factory_register(text, text, text, text) from public, anon, authenticated;

-- Claim -------------------------------------------------------------------------------------------
create or replace function public.mp_claim_device(p_code text, p_name text default '')
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  code text := mp_norm_code(p_code);
  fails_recent int;
  fails_day int;
  d mp_devices%rowtype;
begin
  if uid is null then
    return jsonb_build_object('ok', false, 'error', 'not_signed_in');
  end if;
  select count(*) filter (where at > now() - interval '15 minutes'), count(*)
    into fails_recent, fails_day
    from mp_claim_attempts where user_id = uid and not ok and at > now() - interval '1 day';
  if fails_recent >= 5 or fails_day >= 20 then
    return jsonb_build_object('ok', false, 'error', 'rate_limited');
  end if;
  if length(code) <> 10 then
    insert into mp_claim_attempts (user_id, ok) values (uid, false);
    return jsonb_build_object('ok', false, 'error', 'bad_code');
  end if;
  select * into d from mp_devices where claim_hash = mp_hash(code) for update;
  if not found then
    insert into mp_claim_attempts (user_id, ok) values (uid, false);
    return jsonb_build_object('ok', false, 'error', 'bad_code');
  end if;
  if d.owner is not null and d.owner <> uid then
    insert into mp_claim_attempts (user_id, ok) values (uid, false);
    return jsonb_build_object('ok', false, 'error', 'already_claimed');
  end if;
  update mp_devices
     set owner = uid, claimed_at = now(), claim_hash = null,
         notify_topic = mp_new_topic(),
         name = coalesce(nullif(left(trim(coalesce(p_name, '')), 80), ''), name)
   where id = d.id
   returning * into d;
  insert into mp_claim_attempts (user_id, ok) values (uid, true);
  return jsonb_build_object('ok', true, 'id', d.id, 'model', d.model, 'name', d.name);
end $$;
revoke all on function public.mp_claim_device(text, text) from public, anon;
grant execute on function public.mp_claim_device(text, text) to authenticated;

-- Release (resale): only the owner; returns a new one-time code once.
create or replace function public.mp_release_device(p_id text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  code text := mp_new_code();
begin
  if uid is null then
    return jsonb_build_object('ok', false, 'error', 'not_signed_in');
  end if;
  update mp_devices
     set owner = null, claimed_at = null, notify_topic = null, name = '', claim_hash = mp_hash(code)
   where id = p_id and owner = uid;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_owner');
  end if;
  return jsonb_build_object('ok', true, 'id', p_id, 'code', code);
end $$;
revoke all on function public.mp_release_device(text) from public, anon;
grant execute on function public.mp_release_device(text) to authenticated;

-- Broker: is this the device's secret? Returns the owner and the owner's notification targets.
create or replace function public.mp_device_auth(p_id text, p_secret text, p_fw text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  d mp_devices%rowtype;
  subs jsonb;
begin
  if p_id is null or p_id !~ '^[0-9a-f]{16}$' or length(coalesce(p_secret, '')) < 32 then
    return jsonb_build_object('ok', false);
  end if;
  select * into d from mp_devices where id = p_id;
  if not found or d.secret_hash <> mp_hash(p_secret) then
    return jsonb_build_object('ok', false);
  end if;
  update mp_devices set last_seen = now(), fw = coalesce(left(p_fw, 32), fw) where id = p_id;
  select coalesce(jsonb_agg(jsonb_build_object('endpoint', endpoint, 'p256dh', p256dh, 'auth', auth)), '[]'::jsonb)
    into subs from mp_push_subs where user_id = d.owner;
  return jsonb_build_object('ok', true, 'owner', d.owner, 'topic', d.notify_topic, 'model', d.model,
                            'name', d.name, 'push', subs);
end $$;
revoke all on function public.mp_device_auth(text, text, text) from public;
grant execute on function public.mp_device_auth(text, text, text) to anon, authenticated;
