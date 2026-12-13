-- Cat Catcher public map: schema, row-level security, functions and storage.
-- Run once in the Supabase dashboard SQL editor (see docs/supabase-setup.md).
-- Safe to re-run: tables use IF NOT EXISTS, and policies, triggers and functions are
-- dropped/replaced before being created.

create extension if not exists postgis with schema extensions;

-- ---------------------------------------------------------------------------
-- Helper: true when the current statement comes from the app (PostgREST roles),
-- false for the dashboard, SQL editor, service role and security definer functions.
-- ---------------------------------------------------------------------------
create or replace function public.is_api_client()
returns boolean
language sql
stable
set search_path = ''
as $$
  select current_user in ('anon', 'authenticated');
$$;

-- updated_at maintenance
create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

-- ---------------------------------------------------------------------------
-- profiles
-- ---------------------------------------------------------------------------
create table if not exists public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  display_name text not null
    constraint profiles_display_name_format check (display_name ~ '^[A-Za-z0-9_.]{3,20}$'),
  banned boolean not null default false,
  created_at timestamptz not null default now()
);

create unique index if not exists profiles_display_name_lower_key
  on public.profiles (lower(display_name));

alter table public.profiles enable row level security;

drop policy if exists "profiles readable by sessions" on public.profiles;
create policy "profiles readable by sessions" on public.profiles
  for select to authenticated
  using (true);

drop policy if exists "profiles insert own" on public.profiles;
create policy "profiles insert own" on public.profiles
  for insert to authenticated
  with check (id = (select auth.uid()));

drop policy if exists "profiles update own" on public.profiles;
create policy "profiles update own" on public.profiles
  for update to authenticated
  using (id = (select auth.uid()))
  with check (id = (select auth.uid()));

-- The app can never set or change `banned`; only the dashboard can.
create or replace function public.profiles_protect_banned()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if public.is_api_client() then
    if tg_op = 'INSERT' then
      new.banned := false;
    else
      new.banned := old.banned;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists profiles_protect_banned on public.profiles;
create trigger profiles_protect_banned
  before insert or update on public.profiles
  for each row execute function public.profiles_protect_banned();

-- Clients may not read `banned`: column-level select grant without it. Policies and the
-- map RPC check bans through this security definer helper instead. Clients must select
-- explicit profile columns (not `*`) and write profiles with `returning: .minimal` or an
-- explicit select of (id, display_name, created_at).
create or replace function public.is_banned(uid uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((select p.banned from public.profiles p where p.id = uid), false);
$$;

revoke all on function public.is_banned(uuid) from public, anon;
grant execute on function public.is_banned(uuid) to authenticated;

revoke select on public.profiles from anon, authenticated;
grant select (id, display_name, created_at) on public.profiles to authenticated;

-- ---------------------------------------------------------------------------
-- public_cats
-- ---------------------------------------------------------------------------
create table if not exists public.public_cats (
  owner_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  id uuid not null,
  name text,
  cover_sighting_id uuid,
  hidden boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (owner_id, id)
);

alter table public.public_cats enable row level security;

drop policy if exists "public_cats readable" on public.public_cats;
create policy "public_cats readable" on public.public_cats
  for select to authenticated
  using (
    owner_id = (select auth.uid())
    or (
      not hidden
      and not public.is_banned(owner_id)
    )
  );

drop policy if exists "public_cats insert own" on public.public_cats;
create policy "public_cats insert own" on public.public_cats
  for insert to authenticated
  with check (owner_id = (select auth.uid()));

drop policy if exists "public_cats update own" on public.public_cats;
create policy "public_cats update own" on public.public_cats
  for update to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));

drop policy if exists "public_cats delete own" on public.public_cats;
create policy "public_cats delete own" on public.public_cats
  for delete to authenticated
  using (owner_id = (select auth.uid()));

-- True when at least three distinct people reported this cat. Reports outlive the cat
-- (no FK to public_cats), so deleting and re-creating a cat keeps it hidden.
-- plpgsql so the body is not checked before `reports` exists below.
create or replace function public.cat_is_reported(cat_owner uuid, cat uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  return (
    select count(distinct r.reporter_id) >= 3
    from public.reports r
    where r.owner_id = cat_owner and r.cat_id = cat
  );
end;
$$;

revoke all on function public.cat_is_reported(uuid, uuid) from public, anon;
-- The protect-hidden trigger runs as the app's role, so it needs execute.
grant execute on function public.cat_is_reported(uuid, uuid) to authenticated;

-- The app can never set or change `hidden`; only moderation (dashboard) and the report
-- trigger (security definer, so not an API role) can. A new row starts hidden if the
-- cat already has enough reports.
create or replace function public.public_cats_protect_hidden()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if public.is_api_client() then
    if tg_op = 'INSERT' then
      new.hidden := public.cat_is_reported(new.owner_id, new.id);
    else
      new.hidden := old.hidden;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists public_cats_protect_hidden on public.public_cats;
create trigger public_cats_protect_hidden
  before insert or update on public.public_cats
  for each row execute function public.public_cats_protect_hidden();

drop trigger if exists public_cats_set_updated_at on public.public_cats;
create trigger public_cats_set_updated_at
  before update on public.public_cats
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------
-- public_sightings
-- `location` is already blurred on the phone. Clients write it as
-- 'SRID=4326;POINT(<lon> <lat>)'.
-- ---------------------------------------------------------------------------
create table if not exists public.public_sightings (
  owner_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  id uuid not null,
  cat_id uuid not null,
  captured_at timestamptz not null,
  location extensions.geography(Point, 4326),
  area_name text,
  sticker_path text,
  photo_path text,
  primary key (owner_id, id),
  foreign key (owner_id, cat_id) references public.public_cats (owner_id, id) on delete cascade
);

create index if not exists public_sightings_cat_idx
  on public.public_sightings (owner_id, cat_id);
create index if not exists public_sightings_location_geom_idx
  on public.public_sightings using gist ((location::extensions.geometry));
create index if not exists public_sightings_captured_at_idx
  on public.public_sightings (captured_at desc);

alter table public.public_sightings enable row level security;

-- Visibility follows the parent cat: the subquery is itself filtered by public_cats RLS.
drop policy if exists "public_sightings readable" on public.public_sightings;
create policy "public_sightings readable" on public.public_sightings
  for select to authenticated
  using (
    exists (
      select 1 from public.public_cats c
      where c.owner_id = public_sightings.owner_id and c.id = public_sightings.cat_id
    )
  );

drop policy if exists "public_sightings insert own" on public.public_sightings;
create policy "public_sightings insert own" on public.public_sightings
  for insert to authenticated
  with check (owner_id = (select auth.uid()));

drop policy if exists "public_sightings update own" on public.public_sightings;
create policy "public_sightings update own" on public.public_sightings
  for update to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));

drop policy if exists "public_sightings delete own" on public.public_sightings;
create policy "public_sightings delete own" on public.public_sightings
  for delete to authenticated
  using (owner_id = (select auth.uid()));

-- ---------------------------------------------------------------------------
-- reports: insert only. Never readable through the API (dashboard only).
-- Clients must insert with `returning: .minimal` (no RETURNING), since there is no
-- select policy.
-- ---------------------------------------------------------------------------
create table if not exists public.reports (
  id bigserial primary key,
  reporter_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  owner_id uuid not null,
  cat_id uuid not null,
  reason text not null
    constraint reports_reason_check
    check (reason in ('Not a cat', 'Inappropriate', 'Shows private information', 'Other')),
  created_at timestamptz not null default now(),
  -- No foreign key to public_cats: reports outlive the cat on purpose (see cat_is_reported).
  constraint reports_one_per_reporter unique (reporter_id, owner_id, cat_id)
);

-- Earlier drafts of this file had a cascading FK here; drop it on re-run.
alter table public.reports drop constraint if exists reports_owner_id_cat_id_fkey;

alter table public.reports enable row level security;

revoke select, update, delete, truncate on public.reports from anon, authenticated;

drop policy if exists "reports insert own" on public.reports;
create policy "reports insert own" on public.reports
  for insert to authenticated
  with check (
    reporter_id = (select auth.uid())
    and owner_id <> (select auth.uid())
    -- Only cats the reporter can currently see (subject to public_cats RLS).
    and exists (
      select 1 from public.public_cats c
      where c.owner_id = reports.owner_id and c.id = reports.cat_id
    )
  );

-- Three distinct reporters hide the cat.
create or replace function public.reports_hide_cat()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- Serialise reports on the same cat so concurrent inserts can't both miss the threshold.
  perform pg_advisory_xact_lock(hashtextextended(new.owner_id::text || '/' || new.cat_id::text, 0));
  if (
    select count(distinct r.reporter_id)
    from public.reports r
    where r.owner_id = new.owner_id and r.cat_id = new.cat_id
  ) >= 3 then
    update public.public_cats
    set hidden = true
    where owner_id = new.owner_id and id = new.cat_id and not hidden;
  end if;
  return null;
end;
$$;

revoke all on function public.reports_hide_cat() from public, anon, authenticated;

drop trigger if exists reports_hide_cat on public.reports;
create trigger reports_hide_cat
  after insert on public.reports
  for each row execute function public.reports_hide_cat();

-- ---------------------------------------------------------------------------
-- blocks: owner-only.
-- ---------------------------------------------------------------------------
create table if not exists public.blocks (
  blocker_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  blocked_id uuid not null references auth.users (id) on delete cascade,
  primary key (blocker_id, blocked_id)
);

alter table public.blocks enable row level security;

drop policy if exists "blocks select own" on public.blocks;
create policy "blocks select own" on public.blocks
  for select to authenticated
  using (blocker_id = (select auth.uid()));

drop policy if exists "blocks insert own" on public.blocks;
create policy "blocks insert own" on public.blocks
  for insert to authenticated
  with check (blocker_id = (select auth.uid()));

drop policy if exists "blocks delete own" on public.blocks;
create policy "blocks delete own" on public.blocks
  for delete to authenticated
  using (blocker_id = (select auth.uid()));

-- ---------------------------------------------------------------------------
-- public_sightings_in_rect: public sightings inside a map rectangle, newest first.
-- Excludes the caller's own rows, owners the caller blocked, hidden cats and banned
-- owners. Security invoker, so RLS applies as well. The rectangle must not cross the
-- antimeridian (min_lon <= max_lon); the client splits such a rectangle in two.
-- ---------------------------------------------------------------------------
drop function if exists public.public_sightings_in_rect(double precision, double precision, double precision, double precision, integer);
create function public.public_sightings_in_rect(
  min_lat double precision,
  min_lon double precision,
  max_lat double precision,
  max_lon double precision,
  max_count integer default 300
)
returns table (
  sighting_id uuid,
  cat_id uuid,
  owner_id uuid,
  lat double precision,
  lon double precision,
  captured_at timestamptz,
  area_name text,
  sticker_path text,
  cat_name text,
  display_name text
)
language sql
stable
security invoker
set search_path = extensions, public
as $$
  select
    s.id,
    s.cat_id,
    s.owner_id,
    extensions.st_y(s.location::extensions.geometry),
    extensions.st_x(s.location::extensions.geometry),
    s.captured_at,
    s.area_name,
    s.sticker_path,
    c.name,
    p.display_name
  from public.public_sightings s
  join public.public_cats c on c.owner_id = s.owner_id and c.id = s.cat_id
  join public.profiles p on p.id = s.owner_id
  where s.location is not null
    and (s.location::extensions.geometry)
        && extensions.st_makeenvelope(min_lon, min_lat, max_lon, max_lat, 4326)
    and s.owner_id <> auth.uid()
    and not c.hidden
    and not public.is_banned(s.owner_id)
    and not exists (
      select 1 from public.blocks b
      where b.blocker_id = auth.uid() and b.blocked_id = s.owner_id
    )
  order by s.captured_at desc
  limit least(greatest(coalesce(max_count, 300), 0), 1000);
$$;

revoke all on function public.public_sightings_in_rect(double precision, double precision, double precision, double precision, integer) from public, anon;
grant execute on function public.public_sightings_in_rect(double precision, double precision, double precision, double precision, integer) to authenticated;

-- ---------------------------------------------------------------------------
-- delete_my_data: removes the caller's profile (cascading to cats and sightings),
-- reports, blocks, and the anonymous auth user. Storage files must be removed by the
-- client first, through the Storage API.
-- ---------------------------------------------------------------------------
create or replace function public.delete_my_data()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := auth.uid();
begin
  if uid is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;
  delete from public.profiles where id = uid;
  delete from public.reports where reporter_id = uid;
  delete from public.blocks where blocker_id = uid or blocked_id = uid;
  delete from auth.users where id = uid;
end;
$$;

revoke all on function public.delete_my_data() from public, anon;
grant execute on function public.delete_my_data() to authenticated;

-- ---------------------------------------------------------------------------
-- Storage: public-read bucket `cat-images`, paths `<owner_id>/<sighting_id>/sticker.png`
-- and `.../photo.jpg`. Writes only under the caller's own `<owner_id>/` folder.
-- Public URLs need no select policy; the owner select policy lets upsert and remove work.
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('cat-images', 'cat-images', true, 10485760, array['image/png', 'image/jpeg'])
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "cat-images select own" on storage.objects;
create policy "cat-images select own" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'cat-images'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

drop policy if exists "cat-images insert own" on storage.objects;
create policy "cat-images insert own" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'cat-images'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

drop policy if exists "cat-images update own" on storage.objects;
create policy "cat-images update own" on storage.objects
  for update to authenticated
  using (
    bucket_id = 'cat-images'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  )
  with check (
    bucket_id = 'cat-images'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

drop policy if exists "cat-images delete own" on storage.objects;
create policy "cat-images delete own" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'cat-images'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );
