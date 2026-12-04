CREATE OR REPLACE FUNCTION auth.role()
 RETURNS text
 LANGUAGE sql
 STABLE
AS $function$
  select 
  coalesce(
    nullif(current_setting('request.jwt.claim.role', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role')
  )::text
$function$;

CREATE OR REPLACE FUNCTION auth.uid()
 RETURNS uuid
 LANGUAGE sql
 STABLE
AS $function$
  select 
  coalesce(
    nullif(current_setting('request.jwt.claim.sub', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')
  )::uuid
$function$;

CREATE OR REPLACE FUNCTION public.can_use_agenda_desk(p_user_id uuid, p_studio_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
            SELECT EXISTS (
                SELECT 1 FROM public.user_roles AS membership
                    JOIN public.staff AS professional
                          ON professional.user_id = membership.user_id
                               AND professional.studio_id = membership.studio_id
                                    AND professional.is_active = true
                                        JOIN public.studios AS studio
                                              ON studio.id = membership.studio_id AND studio.is_active = true
                                                  WHERE membership.user_id = p_user_id
                                                        AND membership.studio_id = p_studio_id
                                                              AND membership.role = 'desk_staff'
                                                                )
                                                                $function$;

CREATE OR REPLACE FUNCTION public.can_use_studio(_user_id uuid, _studio_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.user_roles AS membership
    WHERE membership.user_id = _user_id
      AND membership.studio_id = _studio_id
      AND (
        membership.role IN ('studio_owner', 'saas_owner')
        OR (
          membership.role = 'manager'
          AND public.studio_has_entitlement(_studio_id, 'team_management')
        )
        OR (
          membership.role = 'staff'
          AND EXISTS (
            SELECT 1
            FROM public.staff AS professional
            WHERE professional.studio_id = _studio_id
              AND professional.user_id = _user_id
              AND professional.is_active = true
              AND public.studio_staff_is_within_plan(_studio_id, professional.id)
          )
        )
      )
  ) AND EXISTS (
    SELECT 1 FROM public.studios AS studio
    WHERE studio.id = _studio_id AND studio.is_active = true
  )
$function$;

CREATE OR REPLACE FUNCTION public.has_privileged_studio_access(_user_id uuid, _studio_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.user_roles ur
    WHERE ur.user_id = _user_id
      AND ur.studio_id = _studio_id
      AND ur.role::text IN ('saas_owner', 'studio_owner', 'manager')
  )
$function$;

CREATE OR REPLACE FUNCTION public.has_role(_user_id uuid, _studio_id uuid, _role app_role)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles
    WHERE user_id = _user_id AND studio_id = _studio_id AND role = _role
  )
$function$;

CREATE OR REPLACE FUNCTION public.staff_owns_appointment(_user_id uuid, _appointment_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.appointments a
    JOIN public.staff st
      ON st.id = a.staff_id
     AND st.studio_id = a.studio_id
     AND st.is_active = true
    JOIN public.user_roles ur
      ON ur.user_id = _user_id
     AND ur.studio_id = a.studio_id
     AND ur.role::text = 'staff'
    WHERE a.id = _appointment_id
      AND st.user_id = _user_id
  )
$function$;
ALTER TABLE public.appointments ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.appointments TO authenticated;
GRANT ALL ON public.appointments TO service_role;

ALTER TABLE public.appointment_services ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.appointment_services TO authenticated;
GRANT ALL ON public.appointment_services TO service_role;

CREATE POLICY "Privileged members manage appointment services" ON public.appointment_services AS PERMISSIVE FOR ALL TO authenticated USING ((EXISTS ( SELECT 1
   FROM appointments a
  WHERE ((a.id = appointment_services.appointment_id) AND has_privileged_studio_access(( SELECT auth.uid() AS uid), a.studio_id))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM appointments a
  WHERE ((a.id = appointment_services.appointment_id) AND has_privileged_studio_access(( SELECT auth.uid() AS uid), a.studio_id)))));

CREATE POLICY "Professionals manage own appointment services" ON public.appointment_services AS PERMISSIVE FOR ALL TO authenticated USING (staff_owns_appointment(( SELECT auth.uid() AS uid), appointment_id)) WITH CHECK (staff_owns_appointment(( SELECT auth.uid() AS uid), appointment_id));

CREATE POLICY "Privileged members manage appointments" ON public.appointments AS PERMISSIVE FOR ALL TO authenticated USING (has_privileged_studio_access(( SELECT auth.uid() AS uid), studio_id)) WITH CHECK (has_privileged_studio_access(( SELECT auth.uid() AS uid), studio_id));

CREATE POLICY "Professionals manage own appointments" ON public.appointments AS PERMISSIVE FOR ALL TO authenticated USING (staff_owns_appointment(( SELECT auth.uid() AS uid), id)) WITH CHECK ((has_privileged_studio_access(( SELECT auth.uid() AS uid), studio_id) OR (EXISTS ( SELECT 1
   FROM (staff st
     JOIN user_roles ur ON (((ur.user_id = ( SELECT auth.uid() AS uid)) AND (ur.studio_id = appointments.studio_id) AND ((ur.role)::text = 'staff'::text))))
  WHERE ((st.id = appointments.staff_id) AND (st.studio_id = appointments.studio_id) AND (st.user_id = ( SELECT auth.uid() AS uid)) AND (st.is_active = true))))));

REVOKE EXECUTE ON FUNCTION public.can_use_agenda_desk(p_user_id uuid, p_studio_id uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.can_use_agenda_desk(p_user_id uuid, p_studio_id uuid) TO service_role;

REVOKE EXECUTE ON FUNCTION public.can_use_studio(_user_id uuid, _studio_id uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.can_use_studio(_user_id uuid, _studio_id uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_use_studio(_user_id uuid, _studio_id uuid) TO service_role;

REVOKE EXECUTE ON FUNCTION public.confirm_paid_joint_booking(p_request_id uuid, p_stripe_payment_intent_id text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.confirm_paid_joint_booking(p_request_id uuid, p_stripe_payment_intent_id text) TO service_role;

REVOKE EXECUTE ON FUNCTION public.create_manual_multi_professional_appointment(p_studio_id uuid, p_assignments jsonb, p_starts_at timestamp with time zone, p_client_id uuid, p_client_name text, p_client_phone text, p_notes text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.create_manual_multi_professional_appointment(p_studio_id uuid, p_assignments jsonb, p_starts_at timestamp with time zone, p_client_id uuid, p_client_name text, p_client_phone text, p_notes text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_manual_multi_professional_appointment(p_studio_id uuid, p_assignments jsonb, p_starts_at timestamp with time zone, p_client_id uuid, p_client_name text, p_client_phone text, p_notes text) TO service_role;

REVOKE EXECUTE ON FUNCTION public.create_public_joint_booking(p_studio_slug text, p_starts_at timestamp with time zone, p_service_assignments jsonb, p_client_name text, p_client_phone text, p_client_email text, p_notes text, p_customer_referral_code text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.create_public_joint_booking(p_studio_slug text, p_starts_at timestamp with time zone, p_service_assignments jsonb, p_client_name text, p_client_phone text, p_client_email text, p_notes text, p_customer_referral_code text) TO service_role;

REVOKE EXECUTE ON FUNCTION public.create_studio_walkin_appointment(p_studio_id uuid, p_assignments jsonb, p_starts_at timestamp with time zone, p_client_id uuid, p_client_name text, p_client_phone text, p_notes text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.create_studio_walkin_appointment(p_studio_id uuid, p_assignments jsonb, p_starts_at timestamp with time zone, p_client_id uuid, p_client_name text, p_client_phone text, p_notes text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_studio_walkin_appointment(p_studio_id uuid, p_assignments jsonb, p_starts_at timestamp with time zone, p_client_id uuid, p_client_name text, p_client_phone text, p_notes text) TO service_role;

REVOKE EXECUTE ON FUNCTION public.edit_owner_resolved_appointment(p_studio_id uuid, p_appointment_id uuid, p_expected_status text, p_starts_at timestamp with time zone, p_assignments jsonb, p_total_price numeric, p_notes text, p_actor_id uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.edit_owner_resolved_appointment(p_studio_id uuid, p_appointment_id uuid, p_expected_status text, p_starts_at timestamp with time zone, p_assignments jsonb, p_total_price numeric, p_notes text, p_actor_id uuid) TO service_role;

REVOKE EXECUTE ON FUNCTION public.edit_studio_appointment(p_studio_id uuid, p_appointment_id uuid, p_starts_at timestamp with time zone, p_assignments jsonb, p_total_price numeric, p_notes text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.edit_studio_appointment(p_studio_id uuid, p_appointment_id uuid, p_starts_at timestamp with time zone, p_assignments jsonb, p_total_price numeric, p_notes text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.edit_studio_appointment(p_studio_id uuid, p_appointment_id uuid, p_starts_at timestamp with time zone, p_assignments jsonb, p_total_price numeric, p_notes text) TO service_role;

REVOKE EXECUTE ON FUNCTION public.has_privileged_studio_access(_user_id uuid, _studio_id uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.has_privileged_studio_access(_user_id uuid, _studio_id uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.has_privileged_studio_access(_user_id uuid, _studio_id uuid) TO service_role;

REVOKE EXECUTE ON FUNCTION public.is_staff_managerial_slot_bookable(p_studio_id uuid, p_staff_id uuid, p_starts_at timestamp with time zone, p_duration_min integer, p_ignore_appointment_id uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.is_staff_managerial_slot_bookable(p_studio_id uuid, p_staff_id uuid, p_starts_at timestamp with time zone, p_duration_min integer, p_ignore_appointment_id uuid) TO service_role;

REVOKE EXECUTE ON FUNCTION public.is_staff_slot_bookable(p_studio_id uuid, p_staff_id uuid, p_starts_at timestamp with time zone, p_duration_min integer, p_ignore_booking_request_id uuid, p_ignore_appointment_id uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.is_staff_slot_bookable(p_studio_id uuid, p_staff_id uuid, p_starts_at timestamp with time zone, p_duration_min integer, p_ignore_booking_request_id uuid, p_ignore_appointment_id uuid) TO anon;
GRANT EXECUTE ON FUNCTION public.is_staff_slot_bookable(p_studio_id uuid, p_staff_id uuid, p_starts_at timestamp with time zone, p_duration_min integer, p_ignore_booking_request_id uuid, p_ignore_appointment_id uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_staff_slot_bookable(p_studio_id uuid, p_staff_id uuid, p_starts_at timestamp with time zone, p_duration_min integer, p_ignore_booking_request_id uuid, p_ignore_appointment_id uuid) TO service_role;

REVOKE EXECUTE ON FUNCTION public.move_studio_appointment_stage2(p_studio_id uuid, p_appointment_id uuid, p_starts_at timestamp with time zone, p_assignments jsonb, p_actor_id uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.move_studio_appointment_stage2(p_studio_id uuid, p_appointment_id uuid, p_starts_at timestamp with time zone, p_assignments jsonb, p_actor_id uuid) TO service_role;

REVOKE EXECUTE ON FUNCTION public.move_studio_appointment_stage2(p_studio_id uuid, p_appointment_id uuid, p_starts_at timestamp with time zone, p_assignments jsonb, p_actor_id uuid, p_manual_fit boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.move_studio_appointment_stage2(p_studio_id uuid, p_appointment_id uuid, p_starts_at timestamp with time zone, p_assignments jsonb, p_actor_id uuid, p_manual_fit boolean) TO service_role;

REVOKE EXECUTE ON FUNCTION public.preview_studio_schedule_change(p_studio_id uuid, p_staff_id uuid, p_starts_at timestamp with time zone, p_duration_min integer, p_ignore_appointment_ids uuid[]) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.preview_studio_schedule_change(p_studio_id uuid, p_staff_id uuid, p_starts_at timestamp with time zone, p_duration_min integer, p_ignore_appointment_ids uuid[]) TO service_role;

REVOKE EXECUTE ON FUNCTION public.reschedule_joint_service(p_studio_id uuid, p_service_line_id uuid, p_staff_id uuid, p_starts_at timestamp with time zone, p_actor_id uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.reschedule_joint_service(p_studio_id uuid, p_service_line_id uuid, p_staff_id uuid, p_starts_at timestamp with time zone, p_actor_id uuid) TO service_role;

REVOKE EXECUTE ON FUNCTION public.staff_owns_appointment(_user_id uuid, _appointment_id uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.staff_owns_appointment(_user_id uuid, _appointment_id uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.staff_owns_appointment(_user_id uuid, _appointment_id uuid) TO service_role;

GRANT USAGE ON SCHEMA public,auth TO authenticated,anon,service_role;
ALTER ROLE service_role BYPASSRLS;
CREATE ROLE authenticator NOINHERIT LOGIN; GRANT anon,authenticated,service_role TO authenticator;

CREATE OR REPLACE FUNCTION public.normalized_client_phone(p_phone text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  WITH raw AS (SELECT regexp_replace(COALESCE(p_phone, ''), '\D', '', 'g') AS digits),
  international AS (SELECT CASE WHEN digits LIKE '00%' THEN substr(digits, 3) ELSE digits END AS digits FROM raw)
  SELECT CASE WHEN length(digits) = 9 AND digits LIKE '9%' THEN '351' || digits
    WHEN length(digits) BETWEEN 10 AND 15 THEN digits ELSE '' END FROM international
$function$;
