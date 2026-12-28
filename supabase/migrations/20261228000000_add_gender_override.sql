-- 最後 1 個臨打名額只留給能讓男女都成雙的性別，性別不符的人排在候補。
-- 主揪按「補上」時記下時間，名單計算就不再對這個人套用性別限制。
-- 正取／候補仍由前端與 Edge Function 依名單順序計算（_shared/pickup-placement.ts），
-- 資料庫只保存這個標記。
alter table public.registrations add column gender_override_at timestamptz;
alter table public.registration_guests add column gender_override_at timestamptz;

-- 名單回傳補上標記，讓所有人看到的正取／候補一致。
create or replace function public.registration_roster_entry(p_entry jsonb, p_season bigint, p_date text, p_viewer text)
returns jsonb
language sql stable
set search_path = pg_catalog, pg_temp
as $$
  select jsonb_build_object(
    'id', p_entry -> 'id',
    'is_self_registration', p_entry -> 'is_self_registration',
    'season_id', p_season,
    'activity_date_id', p_entry -> 'activity_date_id',
    'activity_date', p_entry -> 'activity_date',
    'user_id', case when p_entry ->> 'user_id' = p_viewer then p_viewer
      else 'roster-' || md5(p_season::text || ':' || m.id::text) end,
    'display_name', p_entry -> 'display_name',
    'picture_url', p_entry -> 'picture_url',
    'member_gender', p_entry -> 'member_gender',
    'created_at', p_entry -> 'created_at',
    'cancelled_at', p_entry -> 'cancelled_at',
    'season_plan', p_entry -> 'season_plan',
    'gender_override_at', case when p_entry ->> 'id' ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' then (
      select r.gender_override_at from public.registrations r where r.id = (p_entry ->> 'id')::uuid
    ) end,
    'paid_court', case when p_entry ->> 'user_id' = p_viewer then p_entry -> 'paid_court' end,
    'paid_ac', case when p_entry ->> 'user_id' = p_viewer then p_entry -> 'paid_ac' end,
    'leave_dates', case when (p_entry -> 'leave_dates') ? p_date then jsonb_build_array(p_date) else '[]'::jsonb end,
    'leave_times', case when (p_entry -> 'leave_times') ? p_date then jsonb_build_object(p_date, p_entry -> 'leave_times' -> p_date) else '{}'::jsonb end,
    'rejoin_times', case when (p_entry -> 'rejoin_times') ? p_date then jsonb_build_object(p_date, p_entry -> 'rejoin_times' -> p_date) else '{}'::jsonb end,
    'guests', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', guest -> 'id', 'name', guest -> 'name', 'gender', guest -> 'gender',
        'created_at', guest -> 'created_at', 'cancelled_at', guest -> 'cancelled_at',
        'gender_override_at', case when guest ->> 'id' ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' then (
          select g.gender_override_at from public.registration_guests g where g.id = (guest ->> 'id')::uuid
        ) end,
        'paid_court', case when p_entry ->> 'user_id' = p_viewer then guest -> 'paid_court' end,
        'paid_ac', case when p_entry ->> 'user_id' = p_viewer then guest -> 'paid_ac' end
      ) order by ord)
      from jsonb_array_elements(coalesce(p_entry -> 'guests', '[]'::jsonb)) with ordinality as guests(guest, ord)
    ), '[]'::jsonb)
  ) from public.members m where m.user_id = p_entry ->> 'user_id';
$$;
