-- 群內成員平常每場最多帶 1 位群外朋友；臨打開放日之後的第一個星期五 00:00
-- （台灣時間）起，可以再多帶 1 位（最多 2 位）。主揪不受限。
-- 原本是開放後第一個星期二 23:59 之後；開搶改到星期四後改為星期五。
-- 截止時間與前端 src/utils/pickupPriority.js、Edge Function _shared/pickup-priority.ts
-- 的 pickupSecondGuestCutoff 相同，且只適用 2026-10-01 以後的場次。

create or replace function public.pickup_second_guest_cutoff(
  p_activity_date date,
  p_pickup_open_days_before integer
)
returns timestamptz
language sql
stable
as $$
  select case
    when p_activity_date is null or p_activity_date < date '2026-10-01' then null
    when p_pickup_open_days_before is not null then
      (((p_activity_date - p_pickup_open_days_before)
        + ((5 - extract(dow from (p_activity_date - p_pickup_open_days_before))::integer + 6) % 7)
        + 1)::timestamp) at time zone 'Asia/Taipei'
    else
      ((p_activity_date
        - coalesce(nullif((extract(dow from p_activity_date)::integer - 5 + 7) % 7, 0), 7))::timestamp) at time zone 'Asia/Taipei'
  end;
$$;

create or replace function public.pickup_guest_invitation_limit(
  p_activity_date date,
  p_pickup_open_days_before integer,
  p_now timestamptz
)
returns integer
language sql
stable
as $$
  select case
    when public.pickup_second_guest_cutoff(p_activity_date, p_pickup_open_days_before) is not null
      and p_now >= public.pickup_second_guest_cutoff(p_activity_date, p_pickup_open_days_before)
    then 2
    else 1
  end;
$$;

grant execute on function public.pickup_second_guest_cutoff(date, integer) to service_role;
