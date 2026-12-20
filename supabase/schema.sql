-- Night Sky Dating: database (Supabase / Postgres).
-- Run once in the Supabase SQL editor. Safe to re-run: everything is "create or replace" / "if not exists".
--
-- Privacy model: every table has row-level security. People can read and change only their own rows.
-- Anything shown about another person (deck cards, match cards) goes through the security-definer
-- functions below, which return only public profile fields (never ZIP, coordinates or recovery email).

-- ───────────────────────── tables ─────────────────────────

create table if not exists public.profiles (
  id uuid primary key references auth.users on delete cascade,
  username text not null unique check (username ~ '^[a-z0-9_.]{3,20}$'),
  name text not null default '' check (length(name) <= 30),
  age int check (age between 18 and 99),
  age_at date not null default current_date,           -- age as entered on this day; ages up yearly
  gender text check (gender in ('w','m','x')),          -- woman, man, nonbinary
  showme text check (showme in ('Women','Men','Everyone')),
  zip text check (zip ~ '^[0-9]{5}$'),
  lat double precision, lng double precision,           -- from the ZIP, never shown to anyone
  place text,                                           -- city, ST from the ZIP
  stars text[] not null default '{}' check (cardinality(stars) <= 3),
  looking text, kids text, faith text,
  dist_mi int not null default 10 check (dist_mi in (5,10,25)),
  amin int check (amin between 18 and 99), amax int check (amax between 18 and 99),
  prompt text not null default '' check (length(prompt) <= 200),
  vibe text, budget text,
  photos jsonb not null default '[]',                    -- [{path, live}] in display order
  photo_at timestamptz,                                  -- when the live photo was taken
  supporter boolean not null default false,
  ref_code text unique default substr(md5(random()::text), 1, 8),
  referred_by text,
  recovery_email text check (recovery_email is null or recovery_email ~ '^[^\s@]+@[^\s@]+\.[^\s@]+$'),
  tz text not null default 'America/New_York',
  onboarded boolean not null default false,
  hidden boolean not null default false,
  last_active timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.likes (
  liker uuid not null references public.profiles on delete cascade,
  likee uuid not null references public.profiles on delete cascade,
  yes boolean not null,
  created_at timestamptz not null default now(),
  primary key (liker, likee)
);
create index if not exists likes_likee on public.likes (likee) where yes;

create table if not exists public.matches (
  id uuid primary key default gen_random_uuid(),
  a uuid not null references public.profiles on delete cascade,
  b uuid not null references public.profiles on delete cascade,
  status text not null default 'active' check (status in ('active','passed','blocked')),
  ended_by uuid,
  created_at timestamptz not null default now(),
  check (a < b), unique (a, b)
);
create index if not exists matches_b on public.matches (b);

create table if not exists public.messages (
  id bigint generated always as identity primary key,
  match_id uuid not null references public.matches on delete cascade,
  sender uuid not null references public.profiles on delete cascade,
  body text not null check (length(body) between 1 and 280),
  created_at timestamptz not null default now()
);
create index if not exists messages_match on public.messages (match_id, id);

-- One date plan per match at a time: offered -> accepted -> times -> booked (or declined / canceled).
create table if not exists public.dates (
  id uuid primary key default gen_random_uuid(),
  match_id uuid not null references public.matches on delete cascade,
  proposer uuid not null references public.profiles on delete cascade,
  status text not null default 'offered' check (status in ('offered','accepted','times','booked','declined','canceled')),
  idea jsonb,
  respins int not null default 1,
  times timestamptz[] not null default '{}',
  times_by uuid,
  chosen timestamptz,
  moved boolean not null default false,
  late_cancel boolean not null default false,
  canceled_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists dates_match on public.dates (match_id);

create table if not exists public.feedback (
  date_id uuid not null references public.dates on delete cascade,
  rater uuid not null references public.profiles on delete cascade,
  ratee uuid not null references public.profiles on delete cascade,
  showed text not null check (showed in ('Yes, on time','Yes, late','No')),
  respect int not null check (respect between 1 and 5),
  photo text not null check (photo in ('Yes','Mostly','No')),
  again text not null check (again in ('Yes','No')),
  created_at timestamptz not null default now(),
  primary key (date_id, rater)
);
create index if not exists feedback_ratee on public.feedback (ratee);

create table if not exists public.blocks (
  blocker uuid not null references public.profiles on delete cascade,
  blocked uuid not null references public.profiles on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker, blocked)
);

create table if not exists public.reports (
  id bigint generated always as identity primary key,
  reporter uuid references public.profiles on delete set null,
  reported uuid references public.profiles on delete set null,
  reason text not null check (length(reason) <= 60),
  details text check (length(details) <= 1000),
  status text not null default 'open',
  created_at timestamptz not null default now()
);

-- ───────────────────────── row-level security ─────────────────────────

alter table public.profiles enable row level security;
alter table public.likes enable row level security;
alter table public.matches enable row level security;
alter table public.messages enable row level security;
alter table public.dates enable row level security;
alter table public.feedback enable row level security;
alter table public.blocks enable row level security;
alter table public.reports enable row level security;

drop policy if exists "own profile" on public.profiles;
create policy "own profile" on public.profiles for all to authenticated
  using (id = auth.uid()) with check (id = auth.uid());

drop policy if exists "own likes" on public.likes;
create policy "own likes" on public.likes for select to authenticated using (liker = auth.uid());

drop policy if exists "my matches" on public.matches;
create policy "my matches" on public.matches for select to authenticated using (auth.uid() in (a, b));

drop policy if exists "read my chats" on public.messages;
create policy "read my chats" on public.messages for select to authenticated
  using (exists (select 1 from public.matches m where m.id = match_id and auth.uid() in (m.a, m.b)));
drop policy if exists "write my chats" on public.messages;
create policy "write my chats" on public.messages for insert to authenticated
  with check (sender = auth.uid() and exists (select 1 from public.matches m where m.id = match_id and auth.uid() in (m.a, m.b)));

drop policy if exists "my dates" on public.dates;
create policy "my dates" on public.dates for select to authenticated
  using (exists (select 1 from public.matches m where m.id = match_id and auth.uid() in (m.a, m.b)));

drop policy if exists "my ratings" on public.feedback;
create policy "my ratings" on public.feedback for select to authenticated using (rater = auth.uid());

drop policy if exists "my blocks" on public.blocks;
create policy "my blocks" on public.blocks for select to authenticated using (blocker = auth.uid());

drop policy if exists "file a report" on public.reports;
create policy "file a report" on public.reports for insert to authenticated with check (reporter = auth.uid());

-- ───────────────────────── helpers ─────────────────────────

create or replace function public.age_now(p public.profiles) returns int language sql immutable as $$
  select p.age + extract(year from age(current_date, p.age_at))::int
$$;

create or replace function public.dist_mi(lat1 double precision, lng1 double precision, lat2 double precision, lng2 double precision)
returns double precision language sql immutable as $$
  select 3958.8 * 2 * asin(sqrt(power(sin(radians(lat2 - lat1) / 2), 2) + cos(radians(lat1)) * cos(radians(lat2)) * power(sin(radians(lng2 - lng1) / 2), 2)))
$$;

-- Start of tonight's sky: the most recent 8 PM in the person's time zone.
create or replace function public.night_start(tz text) returns timestamptz language sql stable as $$
  select case when (now() at time zone tz)::time >= time '20:00'
              then ((now() at time zone tz)::date + time '20:00') at time zone tz
              else (((now() at time zone tz)::date - 1) + time '20:00') at time zone tz end
$$;

create or replace function public.tonight_count(uid uuid) returns int language sql stable security definer set search_path = public as $$
  select count(*)::int from matches m, profiles p
  where p.id = uid and uid in (m.a, m.b) and m.created_at >= night_start(p.tz)
$$;

create or replace function public.blocked_between(x uuid, y uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from blocks where (blocker = x and blocked = y) or (blocker = y and blocked = x))
$$;

-- Reliability from real dates: only people who actually met someone can rate them.
create or replace function public.reliability(uid uuid) returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'dates', count(*),
    'showed', count(*) filter (where showed <> 'No'),
    'respect', round(avg(respect)::numeric, 1),
    'photo', case when count(*) = 0 then null else round(100.0 * count(*) filter (where photo <> 'No') / count(*)) end
  ) from feedback where ratee = uid
$$;

-- What another person may see about a profile. No ZIP, coordinates, username or email.
create or replace function public.card(p public.profiles, viewer public.profiles) returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'id', p.id, 'name', p.name, 'age', age_now(p), 'g', p.gender,
    'dist', case when p.lat is null or viewer.lat is null then null else round(dist_mi(p.lat, p.lng, viewer.lat, viewer.lng)) end,
    'place', p.place, 'stars', p.stars, 'looking', p.looking, 'kids', p.kids, 'faith', p.faith,
    'prompt', p.prompt, 'vibe', p.vibe, 'budget', p.budget, 'photos', p.photos, 'photo_at', p.photo_at,
    'supporter', p.supporter, 'rel', reliability(p.id),
    'likes_me', exists (select 1 from likes l where l.liker = p.id and l.likee = viewer.id and l.yes)
  )
$$;

-- ───────────────────────── account ─────────────────────────

create or replace function public.username_taken(u text) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where username = lower(u))
$$;
grant execute on function public.username_taken(text) to anon, authenticated;

create or replace function public.touch_profile() returns trigger language plpgsql as $$
begin new.updated_at := now(); new.last_active := now(); return new; end $$;
drop trigger if exists profiles_touch on public.profiles;
create trigger profiles_touch before update on public.profiles for each row execute function public.touch_profile();

-- Profile fields a person may never set on their own row.
create or replace function public.guard_profile() returns trigger language plpgsql as $$
begin
  if tg_op = 'UPDATE' then
    new.supporter := old.supporter; new.ref_code := old.ref_code; new.referred_by := old.referred_by;
    new.username := old.username; new.created_at := old.created_at;
  else
    new.supporter := false; new.ref_code := substr(md5(random()::text), 1, 8);
  end if;
  return new;
end $$;
drop trigger if exists profiles_guard on public.profiles;
create trigger profiles_guard before insert or update on public.profiles for each row execute function public.guard_profile();

create or replace function public.delete_account() returns void language plpgsql security definer set search_path = public, auth as $$
begin
  delete from auth.users where id = auth.uid();
end $$;

-- ───────────────────────── tonight's deck ─────────────────────────

create or replace function public.discover(lim int default 20) returns setof jsonb language sql stable security definer set search_path = public as $$
  with me as (select * from profiles where id = auth.uid())
  select card(p.*, me.*)
  from profiles p, me
  where p.id <> me.id and p.onboarded and not p.hidden
    and p.last_active > now() - interval '45 days'
    and jsonb_array_length(p.photos) > 0
    and not exists (select 1 from likes l where l.liker = me.id and l.likee = p.id)
    and not exists (select 1 from matches m where m.a = least(me.id, p.id) and m.b = greatest(me.id, p.id))
    and not blocked_between(me.id, p.id)
    and (me.showme = 'Everyone' or (me.showme = 'Women' and p.gender = 'w') or (me.showme = 'Men' and p.gender = 'm'))
    and (p.showme = 'Everyone' or (p.showme = 'Women' and me.gender = 'w') or (p.showme = 'Men' and me.gender = 'm'))
    and age_now(p) between coalesce(me.amin, 18) and coalesce(me.amax, 99)
    and age_now(me) between coalesce(p.amin, 18) and coalesce(p.amax, 99)
    and (case when me.lat is null or p.lat is null then left(me.zip, 3) = left(p.zip, 3)
              else dist_mi(me.lat, me.lng, p.lat, p.lng) <= least(me.dist_mi, p.dist_mi) end)
    and tonight_count(p.id) < 3   -- anyone with 3 matches tonight sits out until 8 PM, so every like can match back
  order by exists (select 1 from likes l where l.liker = p.id and l.likee = me.id and l.yes) desc,
           cardinality(array(select unnest(p.stars) intersect select unnest(me.stars))) desc,
           p.last_active desc
  limit least(lim, 50)
$$;

-- Swipe. Returns {matched, match_id}.
create or replace function public.decide(target uuid, p_yes boolean) returns jsonb language plpgsql security definer set search_path = public as $$
declare mid uuid; me uuid := auth.uid();
begin
  if me is null or target = me then raise exception 'Not allowed'; end if;
  if tonight_count(me) >= 3 then raise exception 'You have your 3 stars for tonight. More at 8 PM.'; end if;
  if blocked_between(me, target) then raise exception 'Not available'; end if;
  insert into likes (liker, likee, yes) values (me, target, p_yes)
    on conflict (liker, likee) do update set yes = excluded.yes, created_at = now();
  update profiles set last_active = now() where id = me;
  if p_yes and exists (select 1 from likes l where l.liker = target and l.likee = me and l.yes) then
    insert into matches (a, b) values (least(me, target), greatest(me, target))
      on conflict (a, b) do nothing returning id into mid;
    if mid is null then select id into mid from matches where a = least(me, target) and b = greatest(me, target); end if;
    return jsonb_build_object('matched', true, 'match_id', mid);
  end if;
  return jsonb_build_object('matched', false);
end $$;

-- Undo the last swipe (free). A match is undone too, unless you've already talked or offered a date.
create or replace function public.undo_swipe(target uuid) returns void language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); mid uuid;
begin
  select id into mid from matches where a = least(me, target) and b = greatest(me, target);
  if mid is not null then
    if exists (select 1 from messages where match_id = mid) or exists (select 1 from dates where match_id = mid) then
      raise exception 'You''ve already started talking, so that match stays.';
    end if;
    delete from matches where id = mid;
  end if;
  delete from likes where liker = me and likee = target;
end $$;

-- ───────────────────────── matches ─────────────────────────

-- My matches with the other person's public card, newest first.
create or replace function public.my_matches() returns setof jsonb language sql stable security definer set search_path = public as $$
  with me as (select * from profiles where id = auth.uid())
  select jsonb_build_object('id', m.id, 'status', m.status, 'created_at', m.created_at, 'ended_by', m.ended_by,
                            'tonight', m.created_at >= night_start(me.tz), 'person', card(o.*, me.*))
  from matches m, me, profiles o
  where me.id in (m.a, m.b) and o.id = case when m.a = me.id then m.b else m.a end
    and m.status = 'active'
  order by m.created_at desc
$$;

create or replace function public.pass_match(mid uuid) returns void language plpgsql security definer set search_path = public as $$
begin
  update matches set status = 'passed', ended_by = auth.uid() where id = mid and auth.uid() in (a, b);
  update dates set status = 'canceled', canceled_by = auth.uid(), updated_at = now()
    where match_id = mid and status in ('offered','accepted','times');
end $$;

create or replace function public.guard_message() returns trigger language plpgsql security definer set search_path = public as $$
declare m matches; n int;
begin
  select * into m from matches where id = new.match_id;
  if m.id is null or new.sender <> auth.uid() or auth.uid() not in (m.a, m.b) then raise exception 'Not your match'; end if;
  if m.status <> 'active' then raise exception 'This match has ended.'; end if;
  new.body := left(btrim(new.body), 280);
  new.created_at := now();
  if not exists (select 1 from dates where match_id = m.id and status = 'booked') then
    select count(*) into n from messages where match_id = m.id;
    if n >= 10 then raise exception 'That''s 10 messages. Offer a date to keep talking.'; end if;
    if now() > m.created_at + interval '72 hours' then raise exception '72 hours are up. Offer a date to keep talking.'; end if;
  end if;
  update profiles set last_active = now() where id = new.sender;
  return new;
end $$;
drop trigger if exists messages_guard on public.messages;
create trigger messages_guard before insert on public.messages for each row execute function public.guard_message();

-- ───────────────────────── dates ─────────────────────────

create or replace function public.date_row(did uuid) returns public.dates language plpgsql stable security definer set search_path = public as $$
declare d dates;
begin
  select dt.* into d from dates dt join matches m on m.id = dt.match_id where dt.id = did and auth.uid() in (m.a, m.b);
  if d.id is null then raise exception 'Date not found'; end if;
  return d;
end $$;

create or replace function public.offer_date(mid uuid) returns uuid language plpgsql security definer set search_path = public as $$
declare m matches; did uuid;
begin
  select * into m from matches where id = mid and auth.uid() in (a, b);
  if m.id is null or m.status <> 'active' then raise exception 'This match has ended.'; end if;
  select id into did from dates where match_id = mid and status in ('offered','accepted','times','booked');
  if did is not null then return did; end if;
  insert into dates (match_id, proposer) values (mid, auth.uid()) returning id into did;
  return did;
end $$;

create or replace function public.answer_offer(did uuid, accept boolean) returns void language plpgsql security definer set search_path = public as $$
declare d dates := date_row(did);
begin
  if d.status <> 'offered' or d.proposer = auth.uid() then raise exception 'Nothing to answer'; end if;
  update dates set status = case when accept then 'accepted' else 'declined' end, updated_at = now() where id = did;
end $$;

-- The proposer spins once the other person says yes (one respin).
create or replace function public.set_idea(did uuid, p_idea jsonb, p_respin boolean) returns void language plpgsql security definer set search_path = public as $$
declare d dates := date_row(did);
begin
  if d.status <> 'accepted' or d.proposer <> auth.uid() then raise exception 'Not your spin'; end if;
  if p_respin and d.respins <= 0 then raise exception 'No respins left'; end if;
  if d.idea is not null and not p_respin then raise exception 'Already spun'; end if;
  update dates set idea = p_idea, respins = dates.respins - case when p_respin then 1 else 0 end, updated_at = now() where id = did;
end $$;

-- Offer 2 or 3 times. First time: the proposer, after spinning. Rescheduling a booked date: either person.
create or replace function public.send_times(did uuid, t timestamptz[]) returns void language plpgsql security definer set search_path = public as $$
declare d dates := date_row(did);
begin
  if cardinality(t) not between 2 and 3 or exists (select 1 from unnest(t) x where x < now() + interval '1 hour' or x > now() + interval '15 days') then
    raise exception 'Pick 2 or 3 times in the next two weeks';
  end if;
  if d.status = 'accepted' and d.proposer = auth.uid() and d.idea is not null then
    update dates set status = 'times', times = t, times_by = auth.uid(), updated_at = now() where id = did;
  elsif d.status = 'booked' then
    update dates set status = 'times', times = t, times_by = auth.uid(), moved = true, updated_at = now() where id = did;
  elsif d.status = 'times' and d.times_by <> auth.uid() and not d.moved then
    -- none of the offered times work: send back your own, once
    update dates set times = t, times_by = auth.uid(), moved = true, updated_at = now() where id = did;
  else
    raise exception 'Can''t send times right now';
  end if;
end $$;

create or replace function public.pick_time(did uuid, t timestamptz) returns void language plpgsql security definer set search_path = public as $$
declare d dates := date_row(did);
begin
  if d.status <> 'times' or d.times_by = auth.uid() or not (t = any (d.times)) then raise exception 'That time isn''t available'; end if;
  update dates set status = 'booked', chosen = t, updated_at = now() where id = did;
end $$;

create or replace function public.cancel_date(did uuid) returns boolean language plpgsql security definer set search_path = public as $$
declare d dates := date_row(did); late boolean;
begin
  if d.status in ('declined','canceled') then return false; end if;
  late := d.status = 'booked' and d.chosen is not null and d.chosen - now() < interval '24 hours';
  update dates set status = 'canceled', canceled_by = auth.uid(), late_cancel = late, updated_at = now() where id = did;
  return late;
end $$;

-- Morning-after check-in. Only for a booked date that has happened, once per person.
create or replace function public.rate_date(did uuid, p_showed text, p_respect int, p_photo text, p_again text) returns void language plpgsql security definer set search_path = public as $$
declare d dates := date_row(did); m matches;
begin
  if d.status <> 'booked' or d.chosen > now() then raise exception 'You can check in after the date'; end if;
  select * into m from matches where id = d.match_id;
  insert into feedback (date_id, rater, ratee, showed, respect, photo, again)
    values (did, auth.uid(), case when m.a = auth.uid() then m.b else m.a end, p_showed, p_respect, p_photo, p_again);
end $$;

create or replace function public.my_reliability() returns jsonb language sql stable security definer set search_path = public as $$
  select reliability(auth.uid())
$$;

-- ───────────────────────── safety ─────────────────────────

create or replace function public.block_person(target uuid) returns void language plpgsql security definer set search_path = public as $$
begin
  insert into blocks (blocker, blocked) values (auth.uid(), target) on conflict do nothing;
  update matches set status = 'blocked', ended_by = auth.uid()
    where a = least(auth.uid(), target) and b = greatest(auth.uid(), target);
end $$;

-- ───────────────────────── the sky near you ─────────────────────────

create or replace function public.sky_count() returns int language sql stable security definer set search_path = public as $$
  with me as (select * from profiles where id = auth.uid())
  select count(*)::int from profiles p, me
  where p.onboarded and not p.hidden and p.last_active > now() - interval '45 days'
    and (me.lat is null or p.lat is null or dist_mi(me.lat, me.lng, p.lat, p.lng) <= 25)
$$;

-- ───────────────────────── permissions ─────────────────────────

revoke all on all functions in schema public from public, anon;
grant execute on function public.username_taken(text) to anon, authenticated;
grant execute on function public.discover(int), public.decide(uuid, boolean), public.undo_swipe(uuid), public.my_matches(),
  public.pass_match(uuid), public.offer_date(uuid), public.answer_offer(uuid, boolean), public.set_idea(uuid, jsonb, boolean),
  public.send_times(uuid, timestamptz[]), public.pick_time(uuid, timestamptz), public.cancel_date(uuid),
  public.rate_date(uuid, text, int, text, text), public.my_reliability(), public.block_person(uuid), public.sky_count(),
  public.delete_account(), public.tonight_count(uuid)
  to authenticated;
-- triggers and internal helpers still run as their owner

-- Table access for signed-in people (row-level security above still decides which rows).
grant select, insert, update, delete on public.profiles to authenticated;
grant select on public.likes, public.matches, public.dates, public.feedback, public.blocks to authenticated;
grant select, insert on public.messages to authenticated;
grant insert on public.reports to authenticated;
grant usage on all sequences in schema public to authenticated;

-- ───────────────────────── live updates and photos (Supabase-only pieces) ─────────────────────────

-- Live chat, new matches and date changes arrive without a refresh (row-level security still applies).
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    begin alter publication supabase_realtime add table public.messages; exception when duplicate_object then null; end;
    begin alter publication supabase_realtime add table public.matches; exception when duplicate_object then null; end;
    begin alter publication supabase_realtime add table public.dates; exception when duplicate_object then null; end;
  end if;
end $$;

-- Profile photos: anyone can view (they're shown to matches and decks); you can only add or remove files in your own folder.
do $$ begin
  if exists (select 1 from information_schema.schemata where schema_name = 'storage') then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
      values ('photos', 'photos', true, 5242880, array['image/jpeg','image/png','image/webp'])
      on conflict (id) do update set public = true, file_size_limit = 5242880, allowed_mime_types = array['image/jpeg','image/png','image/webp'];
    drop policy if exists "own photos insert" on storage.objects;
    create policy "own photos insert" on storage.objects for insert to authenticated
      with check (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text);
    drop policy if exists "own photos select" on storage.objects;
    create policy "own photos select" on storage.objects for select to authenticated
      using (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text);
    drop policy if exists "own photos update" on storage.objects;
    create policy "own photos update" on storage.objects for update to authenticated
      using (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text);
    drop policy if exists "own photos delete" on storage.objects;
    create policy "own photos delete" on storage.objects for delete to authenticated
      using (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text);
  end if;
end $$;
