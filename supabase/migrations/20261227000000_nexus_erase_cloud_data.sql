create or replace function public.nexus_erase_data()
returns void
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

    delete from public.app_records where user_id = v_user;
    delete from public.setting_records where user_id = v_user;
    delete from public.source_records where user_id = v_user;
    delete from public.sync_state where user_id = v_user;
    delete from public.devices where user_id = v_user;
end;
$$;

revoke all on function public.nexus_erase_data() from public, anon, authenticated;
grant execute on function public.nexus_erase_data() to authenticated;
