create table if not exists public.community_configs (
    id uuid primary key default gen_random_uuid(),
    created_by uuid references auth.users (id) on delete set null,
    name text not null,
    description text not null default '',
    config jsonb not null,
    platform text not null default '',
    tags text[] not null default '{}',
    status text not null default 'pending' check (status in ('pending', 'published', 'hidden')),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table if not exists public.community_config_reports (
    id uuid primary key default gen_random_uuid(),
    config_id uuid not null references public.community_configs (id) on delete cascade,
    reporter_id uuid not null references auth.users (id) on delete cascade,
    reason text not null check (char_length(reason) between 1 and 200),
    details text not null default '',
    status text not null default 'open' check (status in ('open', 'reviewed', 'dismissed')),
    created_at timestamptz not null default now()
);

create index if not exists community_configs_status_updated_idx on public.community_configs (status, updated_at desc);
create index if not exists community_config_reports_config_idx on public.community_config_reports (config_id);
create index if not exists community_config_reports_reporter_idx on public.community_config_reports (reporter_id);

create or replace function public.nexus_touch_updated_at()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
    new.updated_at := now();
    return new;
end;
$$;

create trigger community_configs_touch_updated_at
    before update on public.community_configs
    for each row execute function public.nexus_touch_updated_at();

create or replace function public.nexus_is_moderator()
returns boolean
language sql
stable
set search_path = public, pg_temp
as $$
    select coalesce((auth.jwt() -> 'app_metadata' ->> 'nexus_role') = 'moderator', false)
        or coalesce((auth.jwt() ->> 'role') = 'service_role', false);
$$;

alter table public.community_configs enable row level security;
alter table public.community_config_reports enable row level security;

create policy community_configs_select_published on public.community_configs
    for select to anon, authenticated
    using (status = 'published');
create policy community_configs_select_moderator on public.community_configs
    for select to authenticated
    using (public.nexus_is_moderator());
create policy community_configs_insert_moderator on public.community_configs
    for insert to authenticated
    with check (public.nexus_is_moderator());
create policy community_configs_update_moderator on public.community_configs
    for update to authenticated
    using (public.nexus_is_moderator())
    with check (public.nexus_is_moderator());
create policy community_configs_delete_moderator on public.community_configs
    for delete to authenticated
    using (public.nexus_is_moderator());

create policy community_config_reports_insert_own on public.community_config_reports
    for insert to authenticated
    with check (auth.uid() = reporter_id);
create policy community_config_reports_select_own on public.community_config_reports
    for select to authenticated
    using (auth.uid() = reporter_id or public.nexus_is_moderator());
create policy community_config_reports_update_moderator on public.community_config_reports
    for update to authenticated
    using (public.nexus_is_moderator())
    with check (public.nexus_is_moderator());
create policy community_config_reports_delete_moderator on public.community_config_reports
    for delete to authenticated
    using (public.nexus_is_moderator());

revoke all on table public.community_configs from anon;
revoke all on table public.community_configs from authenticated;
grant select on table public.community_configs to anon, authenticated;
grant insert, update, delete on table public.community_configs to authenticated;

revoke all on table public.community_config_reports from anon;
revoke all on table public.community_config_reports from authenticated;
grant select, insert, update, delete on table public.community_config_reports to authenticated;
