create sequence if not exists public.nexus_change_seq as bigint;

create table if not exists public.devices (
    user_id uuid not null references auth.users (id) on delete cascade,
    id uuid not null,
    name text not null default '',
    platform text not null default '',
    app_version text not null default '',
    last_seen_at timestamptz not null default now(),
    created_at timestamptz not null default now(),
    primary key (user_id, id)
);

create table if not exists public.app_records (
    user_id uuid not null references auth.users (id) on delete cascade,
    app_id text not null,
    payload jsonb,
    revision bigint not null default 1,
    updated_at timestamptz not null default now(),
    deleted_at timestamptz,
    change_seq bigint not null default nextval('public.nexus_change_seq'),
    primary key (user_id, app_id)
);

create table if not exists public.setting_records (
    user_id uuid not null references auth.users (id) on delete cascade,
    key text not null,
    value jsonb,
    revision bigint not null default 1,
    updated_at timestamptz not null default now(),
    deleted_at timestamptz,
    change_seq bigint not null default nextval('public.nexus_change_seq'),
    primary key (user_id, key)
);

create table if not exists public.source_records (
    user_id uuid not null references auth.users (id) on delete cascade,
    source_id text not null,
    definition jsonb,
    revision bigint not null default 1,
    updated_at timestamptz not null default now(),
    deleted_at timestamptz,
    change_seq bigint not null default nextval('public.nexus_change_seq'),
    primary key (user_id, source_id)
);

create table if not exists public.sync_state (
    user_id uuid not null references auth.users (id) on delete cascade,
    device_id uuid not null,
    last_cursor bigint not null default 0,
    updated_at timestamptz not null default now(),
    primary key (user_id, device_id)
);

create index if not exists app_records_user_change_seq_idx on public.app_records (user_id, change_seq);
create index if not exists setting_records_user_change_seq_idx on public.setting_records (user_id, change_seq);
create index if not exists source_records_user_change_seq_idx on public.source_records (user_id, change_seq);

alter table public.devices enable row level security;
alter table public.app_records enable row level security;
alter table public.setting_records enable row level security;
alter table public.source_records enable row level security;
alter table public.sync_state enable row level security;

create policy devices_select_own on public.devices
    for select to authenticated
    using (auth.uid() = user_id);
create policy devices_insert_own on public.devices
    for insert to authenticated
    with check (auth.uid() = user_id);
create policy devices_update_own on public.devices
    for update to authenticated
    using (auth.uid() = user_id)
    with check (auth.uid() = user_id);
create policy devices_delete_own on public.devices
    for delete to authenticated
    using (auth.uid() = user_id);

create policy app_records_select_own on public.app_records
    for select to authenticated
    using (auth.uid() = user_id);
create policy setting_records_select_own on public.setting_records
    for select to authenticated
    using (auth.uid() = user_id);
create policy source_records_select_own on public.source_records
    for select to authenticated
    using (auth.uid() = user_id);
create policy sync_state_select_own on public.sync_state
    for select to authenticated
    using (auth.uid() = user_id);

revoke all on table public.devices from anon;
revoke all on table public.app_records from anon;
revoke all on table public.setting_records from anon;
revoke all on table public.source_records from anon;
revoke all on table public.sync_state from anon;

revoke insert, update, delete on table public.app_records from authenticated;
revoke insert, update, delete on table public.setting_records from authenticated;
revoke insert, update, delete on table public.source_records from authenticated;
revoke insert, update, delete on table public.sync_state from authenticated;

grant select on table public.devices to authenticated;
grant insert, update, delete on table public.devices to authenticated;
grant select on table public.app_records to authenticated;
grant select on table public.setting_records to authenticated;
grant select on table public.source_records to authenticated;
grant select on table public.sync_state to authenticated;

create or replace function public.nexus_prepare_sync_record()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
    if tg_op = 'INSERT' then
        new.revision := 1;
    else
        new.revision := old.revision + 1;
    end if;
    new.updated_at := now();
    new.change_seq := nextval('public.nexus_change_seq');
    return new;
end;
$$;

create trigger app_records_prepare_sync_record
    before insert or update on public.app_records
    for each row execute function public.nexus_prepare_sync_record();
create trigger setting_records_prepare_sync_record
    before insert or update on public.setting_records
    for each row execute function public.nexus_prepare_sync_record();
create trigger source_records_prepare_sync_record
    before insert or update on public.source_records
    for each row execute function public.nexus_prepare_sync_record();

create or replace function public.nexus_push_record(
    p_kind text,
    p_record_id text,
    p_expected_revision bigint,
    p_payload jsonb,
    p_deleted boolean default false
)
returns table (
    status text,
    kind text,
    record_id text,
    revision bigint,
    updated_at timestamptz,
    deleted_at timestamptz,
    payload jsonb
)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_user uuid := auth.uid();
    v_table text;
    v_id_col text;
    v_payload_col text;
    v_current_revision bigint;
    v_current_updated_at timestamptz;
    v_current_deleted_at timestamptz;
    v_current_payload jsonb;
    v_new_revision bigint;
    v_new_updated_at timestamptz;
    v_new_deleted_at timestamptz;
    v_new_payload jsonb;
    v_deleted boolean := coalesce(p_deleted, false);
begin
    if v_user is null then
        raise exception 'not authenticated' using errcode = '28000';
    end if;
    if p_kind = 'app' then
        v_table := 'app_records';
        v_id_col := 'app_id';
        v_payload_col := 'payload';
    elsif p_kind = 'setting' then
        v_table := 'setting_records';
        v_id_col := 'key';
        v_payload_col := 'value';
    elsif p_kind = 'source' then
        v_table := 'source_records';
        v_id_col := 'source_id';
        v_payload_col := 'definition';
    else
        raise exception 'invalid record kind' using errcode = '22023';
    end if;
    if p_record_id is null or btrim(p_record_id) = '' then
        raise exception 'invalid record id' using errcode = '22023';
    end if;
    if p_expected_revision is null or p_expected_revision < 0 then
        raise exception 'invalid expected revision' using errcode = '22023';
    end if;
    if v_deleted and p_payload is not null then
        raise exception 'deleted record cannot carry a payload' using errcode = '22023';
    end if;
    if not v_deleted and p_payload is null then
        raise exception 'payload required' using errcode = '22023';
    end if;

    execute format(
        'select r.revision, r.updated_at, r.deleted_at, r.%1$I from public.%2$I r where r.user_id = $1 and r.%3$I = $2',
        v_payload_col, v_table, v_id_col
    )
    into v_current_revision, v_current_updated_at, v_current_deleted_at, v_current_payload
    using v_user, p_record_id;

    if v_current_revision is null then
        if p_expected_revision <> 0 then
            return query
                select 'conflict'::text, p_kind, p_record_id, 0::bigint, null::timestamptz, null::timestamptz, null::jsonb;
            return;
        end if;
        execute format(
            'insert into public.%1$I (user_id, %2$I, %3$I, deleted_at) values ($1, $2, $3, case when $4 then now() else null end) returning revision, updated_at, deleted_at, %3$I',
            v_table, v_id_col, v_payload_col
        )
        into v_new_revision, v_new_updated_at, v_new_deleted_at, v_new_payload
        using v_user, p_record_id, p_payload, v_deleted;
        return query
            select 'applied'::text, p_kind, p_record_id, v_new_revision, v_new_updated_at, v_new_deleted_at, v_new_payload;
        return;
    end if;

    if v_current_revision <> p_expected_revision then
        return query
            select 'conflict'::text, p_kind, p_record_id, v_current_revision, v_current_updated_at, v_current_deleted_at, v_current_payload;
        return;
    end if;

    execute format(
        'update public.%1$I set %2$I = $3, deleted_at = case when $4 then now() else null end where user_id = $1 and %3$I = $2 returning revision, updated_at, deleted_at, %2$I',
        v_table, v_payload_col, v_id_col
    )
    into v_new_revision, v_new_updated_at, v_new_deleted_at, v_new_payload
    using v_user, p_record_id, p_payload, v_deleted;
    return query
        select 'applied'::text, p_kind, p_record_id, v_new_revision, v_new_updated_at, v_new_deleted_at, v_new_payload;
end;
$$;

create or replace function public.nexus_pull_records(
    p_cursor bigint default 0,
    p_limit integer default 500
)
returns table (
    kind text,
    record_id text,
    revision bigint,
    updated_at timestamptz,
    deleted_at timestamptz,
    payload jsonb,
    change_seq bigint
)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_user uuid := auth.uid();
begin
    if v_user is null then
        raise exception 'not authenticated' using errcode = '28000';
    end if;
    if p_cursor is null or p_cursor < 0 then
        raise exception 'invalid cursor' using errcode = '22023';
    end if;
    if p_limit is null or p_limit < 1 or p_limit > 1000 then
        raise exception 'invalid limit' using errcode = '22023';
    end if;
    return query
        select t.kind, t.record_id, t.revision, t.updated_at, t.deleted_at, t.payload, t.change_seq
        from (
            select 'app'::text as kind, a.app_id as record_id, a.revision, a.updated_at, a.deleted_at, a.payload, a.change_seq
            from public.app_records a
            where a.user_id = v_user and a.change_seq > p_cursor
            union all
            select 'setting'::text as kind, s.key as record_id, s.revision, s.updated_at, s.deleted_at, s.value as payload, s.change_seq
            from public.setting_records s
            where s.user_id = v_user and s.change_seq > p_cursor
            union all
            select 'source'::text as kind, r.source_id as record_id, r.revision, r.updated_at, r.deleted_at, r.definition as payload, r.change_seq
            from public.source_records r
            where r.user_id = v_user and r.change_seq > p_cursor
        ) t
        order by t.change_seq asc
        limit p_limit;
end;
$$;

create or replace function public.nexus_save_cursor(
    p_device_id uuid,
    p_cursor bigint
)
returns bigint
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_user uuid := auth.uid();
    v_saved bigint;
begin
    if v_user is null then
        raise exception 'not authenticated' using errcode = '28000';
    end if;
    if p_device_id is null then
        raise exception 'invalid device id' using errcode = '22023';
    end if;
    if p_cursor is null or p_cursor < 0 then
        raise exception 'invalid cursor' using errcode = '22023';
    end if;
    insert into public.sync_state (user_id, device_id, last_cursor, updated_at)
    values (v_user, p_device_id, p_cursor, now())
    on conflict (user_id, device_id) do update
        set last_cursor = greatest(public.sync_state.last_cursor, excluded.last_cursor),
            updated_at = now()
    returning last_cursor into v_saved;
    return v_saved;
end;
$$;

revoke all on function public.nexus_push_record(text, text, bigint, jsonb, boolean) from public, anon;
revoke all on function public.nexus_pull_records(bigint, integer) from public, anon;
revoke all on function public.nexus_save_cursor(uuid, bigint) from public, anon;
grant execute on function public.nexus_push_record(text, text, bigint, jsonb, boolean) to authenticated;
grant execute on function public.nexus_pull_records(bigint, integer) to authenticated;
grant execute on function public.nexus_save_cursor(uuid, bigint) to authenticated;
