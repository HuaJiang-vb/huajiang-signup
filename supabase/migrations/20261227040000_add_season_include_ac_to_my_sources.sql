-- 「我的紀錄」的請假退費要連冷氣費一起退：開冷氣月份的請假場次，在季打費用含冷氣
-- （season_include_ac）時多退 ac_fee。前端需要 season_include_ac 才能判斷季打是否含冷氣。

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
    select s.id, s.title, s.end_time, s.ac_enabled, s.ac_months, s.ac_fee, s.season_include_ac, s.season_fee_per_session, s.season_half_year_fee_per_session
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
