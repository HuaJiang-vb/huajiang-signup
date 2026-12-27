-- 冷氣改以月為單位開關。
-- seasons.ac_months 存放開冷氣的月份（YYYY-MM）；某一場是否開冷氣，由該場日期的月份
-- 是否在 ac_months 內決定。季打總額只對開冷氣月份的場次加計冷氣費。
-- 舊的整季開關 seasons.ac_enabled 保留為相容欄位，改由 ac_months 是否為空推得。

alter table public.seasons
  add column if not exists ac_months text[] not null default '{}'::text[];

-- 原本整季開冷氣的活動，視為每個有場次的月份都開冷氣。
-- 既有的季打總額不在此重算，避免更動已公告的金額；之後編輯活動或切換月份時才會重算。
update public.seasons as season
set ac_months = coalesce((
  select array_agg(distinct to_char(activity_date.activity_date, 'YYYY-MM') order by to_char(activity_date.activity_date, 'YYYY-MM'))
  from public.activity_dates as activity_date
  where activity_date.season_id = season.id
), '{}'::text[])
where season.ac_enabled;

-- 依 activity_dates 與 ac_months 重算季打總額，規則與
-- supabase/functions/_shared/activity-fees.ts 的 calculateSeasonTotals 相同。
create or replace function public.recalculate_season_totals(p_season_id bigint)
returns void
language sql
set search_path = pg_catalog, pg_temp
as $$
  with target as (
    select
      coalesce(season.season_fee_per_session, 0) as season_fee,
      coalesce(season.season_half_year_fee_per_session, 0) as half_year_fee,
      case when coalesce(season.season_include_ac, false) then coalesce(season.ac_fee, 0) else 0 end as ac_fee,
      season.ac_months
    from public.seasons as season
    where season.id = p_season_id
  ), cutoff as (
    select (date_trunc('month', min(activity_date.activity_date)) + interval '3 months')::date as value
    from public.activity_dates as activity_date
    where activity_date.season_id = p_season_id
  ), priced as (
    select
      activity_date.activity_date,
      target.season_fee,
      target.half_year_fee,
      case when to_char(activity_date.activity_date, 'YYYY-MM') = any(target.ac_months) then target.ac_fee else 0 end as session_ac_fee
    from public.activity_dates as activity_date
    cross join target
    where activity_date.season_id = p_season_id
  ), totals as (
    select
      coalesce(sum(priced.season_fee + priced.session_ac_fee) filter (where priced.activity_date < cutoff.value), 0) as quarter_total,
      coalesce(sum(priced.season_fee + priced.session_ac_fee) filter (where priced.activity_date >= cutoff.value), 0) as late_total,
      coalesce(sum(priced.half_year_fee + priced.session_ac_fee), 0) as half_year_total
    from priced
    cross join cutoff
  )
  update public.seasons as season
  set season_total_fee = totals.quarter_total,
      season_late_total_fee = totals.late_total,
      season_half_year_total_fee = totals.half_year_total
  from totals
  where season.id = p_season_id;
$$;

revoke all on function public.recalculate_season_totals(bigint) from public, anon, authenticated;
grant execute on function public.recalculate_season_totals(bigint) to service_role;

-- 主揪在場次頁切換「這個月」的冷氣：授權、更新月份與重算季打總額在同一個交易完成。
create or replace function public.set_season_ac_month_v1(
  p_season_id bigint,
  p_organizer_user_id text,
  p_month text,
  p_enabled boolean
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
begin
  if not exists (
    select 1
    from public.members as member
    where member.user_id = p_organizer_user_id
      and member.role = 'organizer'
  ) then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  if p_enabled is null or p_month is null or p_month !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' then
    raise exception 'invalid_ac_month' using errcode = '22023';
  end if;

  perform 1
  from public.seasons as season
  where season.id = p_season_id
  for update;

  if not found then
    raise exception 'activity_not_found' using errcode = 'P0002';
  end if;

  -- 只能切換活動日期實際涵蓋的月份。
  if not exists (
    select 1
    from public.activity_dates as activity_date
    where activity_date.season_id = p_season_id
      and to_char(activity_date.activity_date, 'YYYY-MM') = p_month
  ) then
    raise exception 'invalid_ac_month' using errcode = '22023';
  end if;

  update public.seasons as season
  set ac_months = case
        when p_enabled then array(
          select distinct month_item.value
          from unnest(season.ac_months || array[p_month]) as month_item(value)
          order by month_item.value
        )
        else array_remove(season.ac_months, p_month)
      end
  where season.id = p_season_id;

  update public.seasons as season
  set ac_enabled = cardinality(season.ac_months) > 0
  where season.id = p_season_id;

  perform public.recalculate_season_totals(p_season_id);
end;
$$;

revoke all on function public.set_season_ac_month_v1(bigint, text, text, boolean) from public, anon, authenticated;
grant execute on function public.set_season_ac_month_v1(bigint, text, text, boolean) to service_role;

-- write_activity_v5 一併寫入冷氣月份；其餘行為與 20260950000000 相同。
create or replace function public.write_activity_v5(
  p_activity_id bigint,
  p_organizer_user_id text,
  p_payload jsonb
)
returns public.seasons
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  activity_row public.seasons;
  removed_activity_date_ids bigint[];
  payload_ac_months text[];
begin
  if p_organizer_user_id is not null and not exists (
    select 1
    from public.members as member
    where member.user_id = p_organizer_user_id
      and member.role = 'organizer'
  ) then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  if jsonb_typeof(p_payload) <> 'object' then
    raise exception 'invalid_activity_payload' using errcode = '22023';
  end if;
  if jsonb_typeof(p_payload -> 'dates') <> 'array' then
    raise exception 'invalid_activity_dates' using errcode = '22023';
  end if;
  if exists (
    select 1
    from jsonb_array_elements_text(p_payload -> 'dates') as date_value(value)
    where public.normalization_safe_date(date_value.value) is null
  ) then
    raise exception 'invalid_activity_dates' using errcode = '22023';
  end if;

  if jsonb_typeof(coalesce(p_payload -> 'removed_activity_date_ids', '[]'::jsonb)) <> 'array' then
    raise exception 'invalid_activity_date_ids' using errcode = '22023';
  end if;
  if exists (
    select 1
    from jsonb_array_elements_text(coalesce(p_payload -> 'removed_activity_date_ids', '[]'::jsonb)) as removed_id(value)
    where removed_id.value !~ '^[1-9][0-9]*$'
      or length(removed_id.value) > 18
  ) then
    raise exception 'invalid_activity_date_ids' using errcode = '22023';
  end if;

  -- 冷氣月份（YYYY-MM）。尚未更新的 Edge Function 不會帶這個欄位，此時保留原設定。
  if p_payload ? 'ac_months' then
    if jsonb_typeof(p_payload -> 'ac_months') <> 'array' or exists (
      select 1
      from jsonb_array_elements(p_payload -> 'ac_months') as month_item(value)
      where jsonb_typeof(month_item.value) <> 'string'
        or (month_item.value #>> '{}') !~ '^[0-9]{4}-(0[1-9]|1[0-2])$'
    ) then
      raise exception 'invalid_ac_months' using errcode = '22023';
    end if;

    select coalesce(array_agg(distinct month_item.value order by month_item.value), '{}'::text[])
      into payload_ac_months
    from jsonb_array_elements_text(p_payload -> 'ac_months') as month_item(value);
  elsif p_activity_id is not null then
    select season.ac_months
      into payload_ac_months
    from public.seasons as season
    where season.id = p_activity_id;
  end if;
  payload_ac_months := coalesce(payload_ac_months, '{}'::text[]);

  select coalesce(array_agg(distinct removed_id.value::bigint), '{}'::bigint[])
    into removed_activity_date_ids
  from jsonb_array_elements_text(coalesce(p_payload -> 'removed_activity_date_ids', '[]'::jsonb)) as removed_id(value);

  if p_activity_id is not null and cardinality(removed_activity_date_ids) > 0 then
    perform 1
    from public.seasons as season
    where season.id = p_activity_id
    for update;

    if not found then
      raise exception 'activity_not_found' using errcode = 'P0002';
    end if;

    if exists (
      select 1
      from unnest(removed_activity_date_ids) as removed_id(id)
      where not exists (
        select 1
        from public.activity_dates as activity_date
        where activity_date.id = removed_id.id
          and activity_date.season_id = p_activity_id
      )
    ) then
      raise exception 'invalid_activity_date_ids' using errcode = '22023';
    end if;

    delete from public.season_registration_date_statuses
    where activity_date_id = any(removed_activity_date_ids);

    delete from public.registration_guests
    where season_id = p_activity_id
      and activity_date_id = any(removed_activity_date_ids);

    delete from public.registrations
    where season_id = p_activity_id
      and activity_date_id = any(removed_activity_date_ids);

    delete from public.activity_dates
    where season_id = p_activity_id
      and id = any(removed_activity_date_ids);
  end if;

  perform set_config('app.normalization_write', 'on', true);

  if p_activity_id is null then
    insert into public.seasons (
      game_type, title, location, start_time, end_time,
      season_fee_per_session, season_half_year_fee_per_session,
      pickup_fee_per_session, ac_fee, ac_months, ac_enabled, single_capacity, season_enabled,
      season_include_ac, season_total_fee, season_half_year_total_fee,
      season_capacity, season_open_date, season_open_time,
      season_deadline_type, season_close_date, season_close_time,
      season_late_enabled, season_late_total_fee,
      season_late_open_date, season_late_open_time,
      season_late_deadline_type, season_late_close_date, season_late_close_time,
      pickup_label, pickup_open_days_before, pickup_open_time,
      pickup_deadline_type, pickup_close_days_before, pickup_close_time,
      reminder_enabled, reminder_days_before, reminder_time
    ) values (
      p_payload ->> 'game_type', p_payload ->> 'title', p_payload ->> 'location',
      nullif(p_payload ->> 'start_time', '')::time,
      nullif(p_payload ->> 'end_time', '')::time,
      (p_payload ->> 'season_fee_per_session')::integer, (p_payload ->> 'season_half_year_fee_per_session')::numeric,
      (p_payload ->> 'pickup_fee_per_session')::integer, (p_payload ->> 'ac_fee')::integer,
      payload_ac_months, cardinality(payload_ac_months) > 0, (p_payload ->> 'single_capacity')::integer,
      (p_payload ->> 'season_enabled')::boolean, (p_payload ->> 'season_include_ac')::boolean,
      (p_payload ->> 'season_total_fee')::integer, (p_payload ->> 'season_half_year_total_fee')::numeric,
      p_payload ->> 'season_capacity',
      nullif(p_payload ->> 'season_open_date', '')::date,
      nullif(p_payload ->> 'season_open_time', '')::time,
      p_payload ->> 'season_deadline_type',
      nullif(p_payload ->> 'season_close_date', '')::date,
      nullif(p_payload ->> 'season_close_time', '')::time,
      coalesce((p_payload ->> 'season_late_enabled')::boolean, false),
      (p_payload ->> 'season_late_total_fee')::numeric,
      nullif(p_payload ->> 'season_late_open_date', '')::date,
      nullif(p_payload ->> 'season_late_open_time', '')::time,
      p_payload ->> 'season_late_deadline_type',
      nullif(p_payload ->> 'season_late_close_date', '')::date,
      nullif(p_payload ->> 'season_late_close_time', '')::time,
      p_payload ->> 'pickup_label', (p_payload ->> 'pickup_open_days_before')::integer,
      nullif(p_payload ->> 'pickup_open_time', '')::time,
      p_payload ->> 'pickup_deadline_type', (p_payload ->> 'pickup_close_days_before')::integer,
      nullif(p_payload ->> 'pickup_close_time', '')::time,
      (p_payload ->> 'reminder_enabled')::boolean, (p_payload ->> 'reminder_days_before')::integer,
      nullif(p_payload ->> 'reminder_time', '')::time
    )
    returning * into activity_row;
  else
    update public.seasons as season
    set game_type = p_payload ->> 'game_type',
        title = p_payload ->> 'title',
        location = p_payload ->> 'location',
        start_time = nullif(p_payload ->> 'start_time', '')::time,
        end_time = nullif(p_payload ->> 'end_time', '')::time,
        season_fee_per_session = (p_payload ->> 'season_fee_per_session')::integer,
        season_half_year_fee_per_session = (p_payload ->> 'season_half_year_fee_per_session')::numeric,
        pickup_fee_per_session = (p_payload ->> 'pickup_fee_per_session')::integer,
        ac_fee = (p_payload ->> 'ac_fee')::integer,
        ac_months = payload_ac_months,
        ac_enabled = cardinality(payload_ac_months) > 0,
        single_capacity = (p_payload ->> 'single_capacity')::integer,
        season_enabled = (p_payload ->> 'season_enabled')::boolean,
        season_include_ac = (p_payload ->> 'season_include_ac')::boolean,
        season_total_fee = (p_payload ->> 'season_total_fee')::integer,
        season_half_year_total_fee = (p_payload ->> 'season_half_year_total_fee')::numeric,
        season_capacity = p_payload ->> 'season_capacity',
        season_open_date = nullif(p_payload ->> 'season_open_date', '')::date,
        season_open_time = nullif(p_payload ->> 'season_open_time', '')::time,
        season_deadline_type = p_payload ->> 'season_deadline_type',
        season_close_date = nullif(p_payload ->> 'season_close_date', '')::date,
        season_close_time = nullif(p_payload ->> 'season_close_time', '')::time,
        season_late_enabled = coalesce((p_payload ->> 'season_late_enabled')::boolean, false),
        season_late_total_fee = (p_payload ->> 'season_late_total_fee')::numeric,
        season_late_open_date = nullif(p_payload ->> 'season_late_open_date', '')::date,
        season_late_open_time = nullif(p_payload ->> 'season_late_open_time', '')::time,
        season_late_deadline_type = p_payload ->> 'season_late_deadline_type',
        season_late_close_date = nullif(p_payload ->> 'season_late_close_date', '')::date,
        season_late_close_time = nullif(p_payload ->> 'season_late_close_time', '')::time,
        pickup_label = p_payload ->> 'pickup_label',
        pickup_open_days_before = (p_payload ->> 'pickup_open_days_before')::integer,
        pickup_open_time = nullif(p_payload ->> 'pickup_open_time', '')::time,
        pickup_deadline_type = p_payload ->> 'pickup_deadline_type',
        pickup_close_days_before = (p_payload ->> 'pickup_close_days_before')::integer,
        pickup_close_time = nullif(p_payload ->> 'pickup_close_time', '')::time,
        reminder_enabled = (p_payload ->> 'reminder_enabled')::boolean,
        reminder_days_before = (p_payload ->> 'reminder_days_before')::integer,
        reminder_time = nullif(p_payload ->> 'reminder_time', '')::time
    where season.id = p_activity_id
    returning * into activity_row;

    if not found then
      raise exception 'activity_not_found' using errcode = 'P0002';
    end if;
  end if;

  with input_dates as (
    select public.normalization_safe_date(item.value) as activity_date
    from jsonb_array_elements_text(p_payload -> 'dates') as item(value)
    group by public.normalization_safe_date(item.value)
  )
  insert into public.activity_dates (season_id, activity_date)
  select activity_row.id, input_dates.activity_date
  from input_dates
  on conflict (season_id, activity_date) do nothing;

  return activity_row;
end;
$$;

revoke all on function public.write_activity_v5(bigint, text, jsonb) from public;
grant execute on function public.write_activity_v5(bigint, text, jsonb) to service_role;

-- 「我的紀錄」判斷臨打是否需繳冷氣費時，需要各活動的冷氣月份。
create or replace function public.get_my_registration_sources(p_user_id text)
returns jsonb
language sql stable
set search_path = pg_catalog, pg_temp
as $$
  with own as (
    select r.id, r.season_id, r.activity_date_id, r.paid_court, r.paid_ac, r.season_plan, r.created_at
    from public.registrations r join public.members m on m.id = r.member_id
    where m.user_id = p_user_id and r.cancelled_at is null
  ), seasons as (
    select s.id, s.title, s.end_time, s.ac_enabled, s.ac_months, s.ac_fee, s.season_fee_per_session, s.season_half_year_fee_per_session
    from public.seasons s where s.id in (select season_id from own)
  )
  select jsonb_build_object(
    'registrations', coalesce((select jsonb_agg(own) from own), '[]'::jsonb),
    'activities', coalesce((select jsonb_agg(seasons) from seasons), '[]'::jsonb),
    'seasonActivityDates', coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'season_id', d.season_id, 'activity_date', d.activity_date) order by d.activity_date)
      from public.activity_dates d where d.season_id in (select season_id from own where activity_date_id is null)), '[]'::jsonb),
    'pickupActivityDates', coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'season_id', d.season_id, 'activity_date', d.activity_date))
      from public.activity_dates d where d.id in (select activity_date_id from own)), '[]'::jsonb),
    'leaveDates', coalesce((select jsonb_agg(jsonb_build_object('registrationId', st.registration_id, 'activityDate', d.activity_date))
      from public.season_registration_date_statuses st join public.activity_dates d on d.id = st.activity_date_id
      where st.is_on_leave and st.registration_id in (select id from own where activity_date_id is null)), '[]'::jsonb)
  );
$$;

revoke execute on function public.get_my_registration_sources(text) from public, anon, authenticated;
grant execute on function public.get_my_registration_sources(text) to service_role;
