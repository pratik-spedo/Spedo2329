create table if not exists public.users (
  id uuid primary key references auth.users(id) on delete cascade,
  name text,
  email text,
  app_version text,
  language text default 'gu',
  last_active_at timestamptz default now()
);

create table if not exists public.history (
  id bigint generated always as identity primary key,
  user_id uuid references auth.users(id) on delete cascade,
  email text,
  companion text default '23',
  query text not null,
  reply text,
  language text default 'gu',
  source text default 'offline_jarvis',
  created_at timestamptz default now()
);

alter table public.history add column if not exists companion text default '23';

create table if not exists public.app_config (
  id int primary key default 1,
  latest_version text default '1.6.0',
  force_update boolean default false,
  download_url text default 'https://spedo2329.netlify.app',
  announcement text default '',
  maintenance_mode boolean default false,
  live_prompt text default '',
  enable_voice boolean default true,
  enable_iot boolean default true,
  updated_at timestamptz default now()
);

alter table public.app_config add column if not exists announcement text default '';
alter table public.app_config add column if not exists maintenance_mode boolean default false;
alter table public.app_config add column if not exists live_prompt text default '';
alter table public.app_config add column if not exists enable_voice boolean default true;
alter table public.app_config add column if not exists enable_iot boolean default true;
alter table public.app_config add column if not exists daily_live_limit_minutes int default 5;
alter table public.app_config add column if not exists updated_at timestamptz default now();

create table if not exists public.live_usage (
  user_id uuid references auth.users(id) on delete cascade,
  usage_date date not null default current_date,
  seconds_used int not null default 0,
  updated_at timestamptz default now(),
  primary key (user_id, usage_date)
);

alter table public.live_usage enable row level security;

drop policy if exists "Users manage own live_usage" on public.live_usage;
create policy "Users manage own live_usage" on public.live_usage
  for all to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

insert into public.app_config (id, latest_version, force_update, download_url)
values (1, '1.6.0', false, 'https://spedo2329.netlify.app')
on conflict (id) do nothing;

create or replace function public.is_spedo_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select lower(coalesce(auth.jwt() ->> 'email', '')) in (
    'lathiyapratik2329@gmail.com',
    'manojlathya07@gmail.com'
  );
$$;

revoke all on function public.is_spedo_admin() from public;
grant execute on function public.is_spedo_admin() to authenticated;

alter table public.users enable row level security;
alter table public.history enable row level security;
alter table public.app_config enable row level security;

drop policy if exists "Users upsert own profile" on public.users;
create policy "Users upsert own profile" on public.users
  for all to authenticated
  using (auth.uid() = id)
  with check (auth.uid() = id);

drop policy if exists "Admins read all users" on public.users;
create policy "Admins read all users" on public.users
  for select to authenticated
  using (public.is_spedo_admin());

drop policy if exists "Users insert own history" on public.history;
create policy "Users insert own history" on public.history
  for insert to authenticated
  with check (auth.uid() = user_id);

drop policy if exists "Users read own history" on public.history;
create policy "Users read own history" on public.history
  for select to authenticated
  using (auth.uid() = user_id);

drop policy if exists "Users delete own history" on public.history;
create policy "Users delete own history" on public.history
  for delete to authenticated
  using (auth.uid() = user_id);

drop policy if exists "Admins read all history" on public.history;
create policy "Admins read all history" on public.history
  for select to authenticated
  using (public.is_spedo_admin());

drop policy if exists "Public read app_config" on public.app_config;
create policy "Public read app_config" on public.app_config
  for select to anon, authenticated
  using (true);

drop policy if exists "Admins write app_config" on public.app_config;
create policy "Admins write app_config" on public.app_config
  for all to authenticated
  using (public.is_spedo_admin())
  with check (public.is_spedo_admin());