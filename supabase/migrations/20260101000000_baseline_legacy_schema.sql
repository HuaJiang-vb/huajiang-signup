-- 基礎結構：尚未套用任何版本化 migration 之前的 legacy schema。
-- 來源是既有系統 2026-09-23 的 public schema 結構匯出（不含任何資料），
-- 讓全新的 Supabase 專案可以從零開始依序套用後續 migration。
-- 已移除：schema 本身的建立、Supabase 內建的 rls_auto_enable、序列目前值、
-- 以及只有 supabase_admin 才能設定的預設權限。

-- 後續 migration 會用到排程（pg_cron）與 HTTP 請求（pg_net），新專案預設未啟用。
create extension if not exists pg_cron with schema pg_catalog;
create extension if not exists pg_net with schema extensions;

set check_function_bodies = false;

--
-- Name: registration_attending_season_people_count(bigint, text, uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.registration_attending_season_people_count(target_activity_id bigint, target_activity_date text, excluded_registration_id uuid) RETURNS integer
    LANGUAGE sql STABLE
    AS $$
  select coalesce(sum(greatest(coalesce(r.self_count, 0), 0)), 0)::integer
  from public.registrations r
  where r.activity_id = target_activity_id
    and r.activity_date is null
    and r.status = 'active'
    and not (coalesce(to_jsonb(r.leave_dates), '[]'::jsonb) ? target_activity_date)
    and (excluded_registration_id is null or r.id <> excluded_registration_id);
$$;


ALTER FUNCTION public.registration_attending_season_people_count(target_activity_id bigint, target_activity_date text, excluded_registration_id uuid) OWNER TO postgres;

--
-- Name: registration_enforce_capacity(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.registration_enforce_capacity() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
declare
  activity_row public.activities;
  excluded_id uuid;
  capacity integer;
  total_people integer;
begin
  if new.status is distinct from 'active' then
    return new;
  end if;

  select *
  into activity_row
  from public.activities
  where id = new.activity_id
  for update;

  if not found then
    raise exception 'activity_not_found' using errcode = 'P0001';
  end if;

  excluded_id := case when tg_op = 'UPDATE' then old.id else null end;

  -- 只檢查季打報名人數上限 (season_capacity)
  -- single_capacity 只用於前端顯示候補，不做寫入限制
  if new.activity_date is null then
    capacity := public.registration_season_capacity(activity_row);
    if capacity is not null and capacity > 0 then
      select coalesce(sum(public.registration_people_count(r.self_count, r.guest_count)), 0)::integer
      into total_people
      from public.registrations r
      where r.activity_id = new.activity_id
        and r.activity_date is null
        and r.status = 'active'
        and (excluded_id is null or r.id <> excluded_id);

      total_people := total_people + public.registration_people_count(new.self_count, new.guest_count);
      if total_people > capacity then
        raise exception 'season_capacity_exceeded' using errcode = 'P0001';
      end if;
    end if;
  end if;

  return new;
end;
$$;


ALTER FUNCTION public.registration_enforce_capacity() OWNER TO postgres;

--
-- Name: registration_guest_count_from_guests(jsonb); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.registration_guest_count_from_guests(guests_value jsonb) RETURNS integer
    LANGUAGE sql IMMUTABLE
    AS $$
  select case
    when jsonb_typeof(coalesce(guests_value, '[]'::jsonb)) = 'array'
      then jsonb_array_length(coalesce(guests_value, '[]'::jsonb))
    else 0
  end;
$$;


ALTER FUNCTION public.registration_guest_count_from_guests(guests_value jsonb) OWNER TO postgres;

--
-- Name: registration_people_count(integer, integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.registration_people_count(self_count_value integer, guest_count_value integer) RETURNS integer
    LANGUAGE sql IMMUTABLE
    AS $$
  select greatest(coalesce(self_count_value, 0), 0) + greatest(coalesce(guest_count_value, 0), 0);
$$;


ALTER FUNCTION public.registration_people_count(self_count_value integer, guest_count_value integer) OWNER TO postgres;

--
-- Name: registration_pickup_people_count(bigint, text, uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.registration_pickup_people_count(target_activity_id bigint, target_activity_date text, excluded_registration_id uuid) RETURNS integer
    LANGUAGE sql STABLE
    AS $$
  select coalesce(sum(public.registration_people_count(r.self_count, r.guest_count)), 0)::integer
  from public.registrations r
  where r.activity_id = target_activity_id
    and r.activity_date::text = target_activity_date
    and r.status = 'active'
    and (excluded_registration_id is null or r.id <> excluded_registration_id);
$$;


ALTER FUNCTION public.registration_pickup_people_count(target_activity_id bigint, target_activity_date text, excluded_registration_id uuid) OWNER TO postgres;



--
-- Name: activities; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.activities (
    id bigint NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    title text,
    location text,
    dates jsonb,
    start_time text,
    end_time text,
    season_fee_per_session integer NOT NULL,
    pickup_fee_per_session integer NOT NULL,
    ac_fee integer NOT NULL,
    single_capacity integer,
    season_enabled boolean,
    season_include_ac boolean,
    season_total_fee integer,
    season_capacity text,
    season_open_date text DEFAULT ''::text,
    season_open_time text DEFAULT ''::text,
    season_deadline_type text DEFAULT ''::text,
    season_close_date text DEFAULT ''::text,
    season_close_time text DEFAULT ''::text,
    pickup_open_days_before integer,
    pickup_open_time text DEFAULT ''::text,
    pickup_deadline_type text,
    pickup_close_days_before integer,
    pickup_close_time text,
    game_type text,
    ac_enabled boolean DEFAULT false NOT NULL,
    ac_fee_per_session integer DEFAULT 0 NOT NULL,
    pickup_label text,
    reminder_enabled boolean DEFAULT false,
    reminder_days_before integer,
    reminder_time time without time zone,
    season_half_year_total_fee numeric DEFAULT 0,
    season_half_year_fee_per_session numeric DEFAULT 0
);


ALTER TABLE public.activities OWNER TO postgres;

--
-- Name: registration_season_capacity(public.activities); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.registration_season_capacity(activity_row public.activities) RETURNS integer
    LANGUAGE plpgsql STABLE
    AS $_$
declare
  capacity_text text;
begin
  capacity_text := nullif(activity_row.season_capacity::text, '');
  if capacity_text is null or lower(capacity_text) = 'unlimited' then
    return null;
  end if;
  if capacity_text !~ '^\d+$' then
    return null;
  end if;
  return capacity_text::integer;
end;
$_$;


ALTER FUNCTION public.registration_season_capacity(activity_row public.activities) OWNER TO postgres;

--
-- Name: registration_sync_guest_count(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.registration_sync_guest_count() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
begin
  new.guest_count := public.registration_guest_count_from_guests(to_jsonb(new.guests));
  return new;
end;
$$;


ALTER FUNCTION public.registration_sync_guest_count() OWNER TO postgres;

--
-- Name: sync_season_member(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.sync_season_member() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    AS $$
begin
  update members m
  set is_season = exists (
    select 1 from registrations r
    where r.user_id = m.user_id
      and r.activity_id = (
        select id from activities
        where season_enabled = true
        order by created_at desc limit 1
      )
      and r.activity_date is null
      and r.status = 'active'
  )
  where m.user_id = NEW.user_id;
  return NEW;
end;
$$;


ALTER FUNCTION public.sync_season_member() OWNER TO postgres;

--
-- Name: unsync_season_member(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.unsync_season_member() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    AS $$
begin
  update members m
  set is_season = exists (
    select 1 from registrations r
    where r.user_id = m.user_id
      and r.activity_id = (
        select id from activities
        where season_enabled = true
        order by created_at desc limit 1
      )
      and r.activity_date is null
      and r.status = 'active'
  )
  where m.user_id = OLD.user_id;
  return OLD;
end;
$$;


ALTER FUNCTION public.unsync_season_member() OWNER TO postgres;

--
-- Name: update_updated_at_column(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.update_updated_at_column() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$$;


ALTER FUNCTION public.update_updated_at_column() OWNER TO postgres;

--
-- Name: activities_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

ALTER TABLE public.activities ALTER COLUMN id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.activities_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: members; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.members (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id text NOT NULL,
    role text DEFAULT 'member'::text NOT NULL,
    display_name text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    gender text,
    is_season boolean DEFAULT false NOT NULL,
    CONSTRAINT members_gender_check CHECK ((gender = ANY (ARRAY['male'::text, 'female'::text, 'other'::text]))),
    CONSTRAINT members_role_check CHECK ((role = ANY (ARRAY['organizer'::text, 'engineer'::text, 'member'::text])))
);


ALTER TABLE public.members OWNER TO postgres;

--
-- Name: registrations; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.registrations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    activity_id bigint,
    activity_date text,
    user_id text NOT NULL,
    display_name text NOT NULL,
    picture_url text,
    self_count integer DEFAULT 0,
    guest_count integer DEFAULT 0,
    guests jsonb DEFAULT '[]'::jsonb,
    status text DEFAULT 'active'::text,
    created_at timestamp with time zone DEFAULT now(),
    self_added_at timestamp with time zone,
    paid_court boolean DEFAULT false NOT NULL,
    paid_ac boolean DEFAULT false NOT NULL,
    cancelled_guests jsonb DEFAULT '[]'::jsonb NOT NULL,
    leave_dates text[] DEFAULT '{}'::text[],
    rejoin_times jsonb DEFAULT '{}'::jsonb NOT NULL,
    cancelled_members jsonb DEFAULT '[]'::jsonb NOT NULL,
    season_plan text DEFAULT 'quarter'::text,
    leave_times jsonb DEFAULT '{}'::jsonb
);


ALTER TABLE public.registrations OWNER TO postgres;

--
-- Name: member_pickup_summary; Type: VIEW; Schema: public; Owner: postgres
--

CREATE VIEW public.member_pickup_summary AS
 SELECT m.user_id,
    m.display_name,
    r.activity_id,
    count(r.id) AS pickup_count,
    array_agg(r.activity_date ORDER BY r.activity_date) AS pickup_dates
   FROM (public.members m
     JOIN public.registrations r ON (((r.user_id = m.user_id) AND (r.activity_date IS NOT NULL) AND (r.status = 'active'::text))))
  GROUP BY m.user_id, m.display_name, r.activity_id;


ALTER VIEW public.member_pickup_summary OWNER TO postgres;

--
-- Data for Name: activities; Type: TABLE DATA; Schema: public; Owner: postgres
--



--
-- Data for Name: members; Type: TABLE DATA; Schema: public; Owner: postgres
--



--
-- Data for Name: registrations; Type: TABLE DATA; Schema: public; Owner: postgres
--



--
-- Name: activities activities_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.activities
    ADD CONSTRAINT activities_pkey PRIMARY KEY (id);


--
-- Name: members members_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.members
    ADD CONSTRAINT members_pkey PRIMARY KEY (id);


--
-- Name: members members_user_id_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.members
    ADD CONSTRAINT members_user_id_key UNIQUE (user_id);


--
-- Name: registrations registrations_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.registrations
    ADD CONSTRAINT registrations_pkey PRIMARY KEY (id);


--
-- Name: registrations_active_pickup_user_unique; Type: INDEX; Schema: public; Owner: postgres
--

CREATE UNIQUE INDEX registrations_active_pickup_user_unique ON public.registrations USING btree (activity_id, activity_date, user_id) WHERE ((status = 'active'::text) AND (activity_date IS NOT NULL));


--
-- Name: registrations_active_season_user_unique; Type: INDEX; Schema: public; Owner: postgres
--

CREATE UNIQUE INDEX registrations_active_season_user_unique ON public.registrations USING btree (activity_id, user_id) WHERE ((status = 'active'::text) AND (activity_date IS NULL));


--
-- Name: registrations_season_unique; Type: INDEX; Schema: public; Owner: postgres
--

CREATE UNIQUE INDEX registrations_season_unique ON public.registrations USING btree (user_id, activity_id) WHERE (activity_date IS NULL);


--
-- Name: registrations aaa_registrations_sync_guest_count; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER aaa_registrations_sync_guest_count BEFORE INSERT OR UPDATE ON public.registrations FOR EACH ROW EXECUTE FUNCTION public.registration_sync_guest_count();


--
-- Name: members members_updated_at; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER members_updated_at BEFORE UPDATE ON public.members FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();


--
-- Name: registrations registrations_enforce_capacity; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER registrations_enforce_capacity BEFORE INSERT OR UPDATE OF activity_id, activity_date, status, self_count, guest_count, guests, leave_dates ON public.registrations FOR EACH ROW EXECUTE FUNCTION public.registration_enforce_capacity();


--
-- Name: registrations trg_season_member_on_cancel; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_season_member_on_cancel AFTER DELETE ON public.registrations FOR EACH ROW EXECUTE FUNCTION public.unsync_season_member();


--
-- Name: registrations trg_season_member_on_register; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_season_member_on_register AFTER INSERT ON public.registrations FOR EACH ROW EXECUTE FUNCTION public.sync_season_member();


--
-- Name: registrations registrations_activity_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.registrations
    ADD CONSTRAINT registrations_activity_id_fkey FOREIGN KEY (activity_id) REFERENCES public.activities(id) ON DELETE CASCADE;


--
-- Name: members Allow anon insert; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Allow anon insert" ON public.members FOR INSERT TO anon WITH CHECK (true);


--
-- Name: members Allow anon select; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Allow anon select" ON public.members FOR SELECT TO anon USING (true);


--
-- Name: members Allow anon update members; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Allow anon update members" ON public.members FOR UPDATE TO anon USING (true) WITH CHECK (true);


--
-- Name: activities; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.activities ENABLE ROW LEVEL SECURITY;

--
-- Name: registrations anon can delete registrations; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "anon can delete registrations" ON public.registrations FOR DELETE TO anon USING (true);


--
-- Name: registrations anon can insert registrations; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "anon can insert registrations" ON public.registrations FOR INSERT TO anon WITH CHECK (true);


--
-- Name: registrations anon can read registrations; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "anon can read registrations" ON public.registrations FOR SELECT TO anon USING (true);


--
-- Name: registrations anon can update registrations; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "anon can update registrations" ON public.registrations FOR UPDATE TO anon USING (true);


--
-- Name: members; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.members ENABLE ROW LEVEL SECURITY;

--
-- Name: activities public read activities; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "public read activities" ON public.activities FOR SELECT TO authenticated, anon USING (true);


--
-- Name: members public read members; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "public read members" ON public.members FOR SELECT TO authenticated, anon USING (true);


--
-- Name: registrations public read registrations; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "public read registrations" ON public.registrations FOR SELECT TO authenticated, anon USING (true);


--
-- Name: registrations; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.registrations ENABLE ROW LEVEL SECURITY;

--
-- Name: SCHEMA public; Type: ACL; Schema: -; Owner: pg_database_owner
--

GRANT USAGE ON SCHEMA public TO postgres;
GRANT USAGE ON SCHEMA public TO anon;
GRANT USAGE ON SCHEMA public TO authenticated;
GRANT USAGE ON SCHEMA public TO service_role;


--
-- Name: FUNCTION registration_attending_season_people_count(target_activity_id bigint, target_activity_date text, excluded_registration_id uuid); Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON FUNCTION public.registration_attending_season_people_count(target_activity_id bigint, target_activity_date text, excluded_registration_id uuid) TO anon;
GRANT ALL ON FUNCTION public.registration_attending_season_people_count(target_activity_id bigint, target_activity_date text, excluded_registration_id uuid) TO authenticated;
GRANT ALL ON FUNCTION public.registration_attending_season_people_count(target_activity_id bigint, target_activity_date text, excluded_registration_id uuid) TO service_role;


--
-- Name: FUNCTION registration_enforce_capacity(); Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON FUNCTION public.registration_enforce_capacity() TO anon;
GRANT ALL ON FUNCTION public.registration_enforce_capacity() TO authenticated;
GRANT ALL ON FUNCTION public.registration_enforce_capacity() TO service_role;


--
-- Name: FUNCTION registration_guest_count_from_guests(guests_value jsonb); Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON FUNCTION public.registration_guest_count_from_guests(guests_value jsonb) TO anon;
GRANT ALL ON FUNCTION public.registration_guest_count_from_guests(guests_value jsonb) TO authenticated;
GRANT ALL ON FUNCTION public.registration_guest_count_from_guests(guests_value jsonb) TO service_role;


--
-- Name: FUNCTION registration_people_count(self_count_value integer, guest_count_value integer); Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON FUNCTION public.registration_people_count(self_count_value integer, guest_count_value integer) TO anon;
GRANT ALL ON FUNCTION public.registration_people_count(self_count_value integer, guest_count_value integer) TO authenticated;
GRANT ALL ON FUNCTION public.registration_people_count(self_count_value integer, guest_count_value integer) TO service_role;


--
-- Name: FUNCTION registration_pickup_people_count(target_activity_id bigint, target_activity_date text, excluded_registration_id uuid); Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON FUNCTION public.registration_pickup_people_count(target_activity_id bigint, target_activity_date text, excluded_registration_id uuid) TO anon;
GRANT ALL ON FUNCTION public.registration_pickup_people_count(target_activity_id bigint, target_activity_date text, excluded_registration_id uuid) TO authenticated;
GRANT ALL ON FUNCTION public.registration_pickup_people_count(target_activity_id bigint, target_activity_date text, excluded_registration_id uuid) TO service_role;


--
-- Name: TABLE activities; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE public.activities TO anon;
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE public.activities TO authenticated;
GRANT ALL ON TABLE public.activities TO service_role;


--
-- Name: FUNCTION registration_season_capacity(activity_row public.activities); Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON FUNCTION public.registration_season_capacity(activity_row public.activities) TO anon;
GRANT ALL ON FUNCTION public.registration_season_capacity(activity_row public.activities) TO authenticated;
GRANT ALL ON FUNCTION public.registration_season_capacity(activity_row public.activities) TO service_role;


--
-- Name: FUNCTION registration_sync_guest_count(); Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON FUNCTION public.registration_sync_guest_count() TO anon;
GRANT ALL ON FUNCTION public.registration_sync_guest_count() TO authenticated;
GRANT ALL ON FUNCTION public.registration_sync_guest_count() TO service_role;


--
-- Name: FUNCTION sync_season_member(); Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON FUNCTION public.sync_season_member() TO anon;
GRANT ALL ON FUNCTION public.sync_season_member() TO authenticated;
GRANT ALL ON FUNCTION public.sync_season_member() TO service_role;


--
-- Name: FUNCTION unsync_season_member(); Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON FUNCTION public.unsync_season_member() TO anon;
GRANT ALL ON FUNCTION public.unsync_season_member() TO authenticated;
GRANT ALL ON FUNCTION public.unsync_season_member() TO service_role;


--
-- Name: FUNCTION update_updated_at_column(); Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON FUNCTION public.update_updated_at_column() TO anon;
GRANT ALL ON FUNCTION public.update_updated_at_column() TO authenticated;
GRANT ALL ON FUNCTION public.update_updated_at_column() TO service_role;


--
-- Name: SEQUENCE activities_id_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON SEQUENCE public.activities_id_seq TO anon;
GRANT ALL ON SEQUENCE public.activities_id_seq TO authenticated;
GRANT ALL ON SEQUENCE public.activities_id_seq TO service_role;


--
-- Name: TABLE members; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE public.members TO anon;
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE public.members TO authenticated;
GRANT ALL ON TABLE public.members TO service_role;


--
-- Name: TABLE registrations; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE public.registrations TO anon;
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE public.registrations TO authenticated;
GRANT ALL ON TABLE public.registrations TO service_role;


--
-- Name: COLUMN registrations.id; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT(id) ON TABLE public.registrations TO anon;
GRANT SELECT(id) ON TABLE public.registrations TO authenticated;


--
-- Name: COLUMN registrations.activity_id; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT(activity_id) ON TABLE public.registrations TO anon;
GRANT SELECT(activity_id) ON TABLE public.registrations TO authenticated;


--
-- Name: COLUMN registrations.activity_date; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT(activity_date) ON TABLE public.registrations TO anon;
GRANT SELECT(activity_date) ON TABLE public.registrations TO authenticated;


--
-- Name: COLUMN registrations.status; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT(status) ON TABLE public.registrations TO anon;
GRANT SELECT(status) ON TABLE public.registrations TO authenticated;


--
-- Name: TABLE member_pickup_summary; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.member_pickup_summary TO anon;
GRANT ALL ON TABLE public.member_pickup_summary TO authenticated;
GRANT ALL ON TABLE public.member_pickup_summary TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR SEQUENCES; Type: DEFAULT ACL; Schema: public; Owner: postgres
--

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON SEQUENCES TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON SEQUENCES TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON SEQUENCES TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON SEQUENCES TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR FUNCTIONS; Type: DEFAULT ACL; Schema: public; Owner: postgres
--

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON FUNCTIONS TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON FUNCTIONS TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON FUNCTIONS TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON FUNCTIONS TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR TABLES; Type: DEFAULT ACL; Schema: public; Owner: postgres
--

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON TABLES TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON TABLES TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON TABLES TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON TABLES TO service_role;

reset check_function_bodies;
