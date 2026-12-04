-- Automatic occupancy per professional. No changes to existing records.
BEGIN;
SET LOCAL lock_timeout='2s';
SET LOCAL statement_timeout='30s';
-- Abort rather than overwrite a definition changed since verified baseline capture.
DO $p0_preflight$
DECLARE v record;
BEGIN
 FOR v IN SELECT * FROM (VALUES
('public.confirm_paid_joint_booking(uuid,text)','d02f1fd1a43c987152bf489ae991b268'),
('public.create_manual_multi_professional_appointment(uuid,jsonb,timestamp with time zone,uuid,text,text,text)','53cd3235959a73d7b2c0cd3f4e6d37a8'),
('public.create_public_joint_booking(text,timestamp with time zone,jsonb,text,text,text,text,text)','6649d7e5413300b58c662f852526bf79'),
('public.create_studio_walkin_appointment(uuid,jsonb,timestamp with time zone,uuid,text,text,text)','b16e7cdab24bf85cb76c71aff2432a2b'),
('public.diagnose_studio_reschedule_slot(uuid,uuid,date,time without time zone)','d188acd89dc653882701034c8221ef46'),
('public.edit_owner_resolved_appointment(uuid,uuid,text,timestamp with time zone,jsonb,numeric,text,uuid)','b24d7e2fd8230f0516e0d28e18d5caa0'),
('public.edit_studio_appointment(uuid,uuid,timestamp with time zone,jsonb,numeric,text)','53bb25c407218cee5ff3731ba89ac999'),
('public.edit_studio_appointment_structure_unpaid(uuid,uuid,timestamp with time zone,jsonb,numeric,text)','2e799abde97633f02e89c2f574756512'),
('public.is_staff_managerial_slot_bookable(uuid,uuid,timestamp with time zone,integer,uuid)','c1e49d3eac622dc635f12c3f40e82df3'),
('public.move_studio_appointment_stage2(uuid,uuid,timestamp with time zone,jsonb,uuid)','e89731632a3d8a7a5c6bc9c82a2e0cea'),
('public.move_studio_appointment_stage2(uuid,uuid,timestamp with time zone,jsonb,uuid,boolean)','04322ec89fcd74651349d461e0d400bf'),
('public.preview_studio_schedule_change(uuid,uuid,timestamp with time zone,integer,uuid[])','c0b6412f1211bd70d2b687e421c674a3'),
('public.release_unpaid_booking_holds_for_owner_fit(uuid,jsonb,uuid,uuid[])','6c94af950874cb34f2754ea357b6fefb'),
('public.reschedule_joint_service(uuid,uuid,uuid,timestamp with time zone,uuid)','d2b7ff64d07c1726f2d6b12c1b70e36b')
 ) AS expected(signature,expected_hash) LOOP
   IF to_regprocedure(v.signature) IS NULL OR md5(pg_get_functiondef(to_regprocedure(v.signature))) IS DISTINCT FROM v.expected_hash THEN
     RAISE EXCEPTION 'P0 scheduling baseline drift: %',v.signature;
   END IF;
 END LOOP;
END
$p0_preflight$;
ALTER TABLE public.appointments ADD COLUMN schedule_mode text;
ALTER TABLE public.appointments ADD CONSTRAINT appointment_schedule_mode_valid
 CHECK(schedule_mode IS NULL OR schedule_mode IN ('sequential','simultaneous'));

-- Existing booking_requests are the primary hold; joint_booking_holds are
-- the actual secondary lanes. Retain expiry, status and tenant boundaries.
CREATE FUNCTION public.active_staff_booking_holds(p_studio_id uuid,p_staff_id uuid)
RETURNS TABLE(id uuid, starts_at timestamptz, ends_at timestamptz, status text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
 SELECT r.id,r.starts_at,r.ends_at,r.status
 FROM public.booking_payment_requests r
 WHERE r.studio_id=p_studio_id AND r.staff_id=p_staff_id
  AND r.status IN ('awaiting_payment','processing','paid') AND r.expires_at>now()
 UNION ALL
 SELECT r.id,h.starts_at,h.ends_at,r.status
 FROM public.joint_booking_holds h JOIN public.booking_payment_requests r
  ON r.id=h.booking_request_id AND r.studio_id=h.studio_id
 WHERE h.studio_id=p_studio_id AND h.staff_id=p_staff_id AND h.active
  AND r.status IN ('awaiting_payment','processing','paid') AND r.expires_at>now()
$$;
REVOKE ALL ON FUNCTION public.active_staff_booking_holds(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.active_staff_booking_holds(uuid,uuid) TO service_role;


CREATE OR REPLACE FUNCTION public.is_staff_managerial_slot_bookable(p_studio_id uuid, p_staff_id uuid, p_starts_at timestamp with time zone, p_duration_min integer, p_ignore_appointment_id uuid DEFAULT NULL::uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF p_studio_id IS NULL
     OR p_staff_id IS NULL
     OR p_starts_at IS NULL
     OR p_duration_min IS NULL
     OR p_duration_min <= 0
     OR p_duration_min > 720 THEN
    RETURN false;
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.studios AS studio
    JOIN public.staff AS staff
      ON staff.studio_id = studio.id
     AND staff.id = p_staff_id
     AND staff.is_active = true
     AND COALESCE(staff.current_status, 'online') <> 'absent'
    WHERE studio.id = p_studio_id
      AND studio.is_active = true
  ) THEN
    RETURN false;
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.staff_time_off AS time_off
    WHERE time_off.staff_id = p_staff_id
      AND tstzrange(time_off.starts_at, time_off.ends_at, '[)') &&
          tstzrange(
            p_starts_at,
            p_starts_at + make_interval(mins => p_duration_min),
            '[)'
          )
  ) THEN
    RETURN false;
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.appointments appointment
    WHERE appointment.studio_id=p_studio_id
      AND (p_ignore_appointment_id IS NULL OR appointment.id<>p_ignore_appointment_id)
      AND appointment.status::text NOT IN ('cancelled','canceled','no_show')
      AND (
        (NOT EXISTS(SELECT 1 FROM public.appointment_services l
           WHERE l.appointment_id=appointment.id AND l.staff_id IS NOT NULL)
         AND appointment.staff_id=p_staff_id
         AND tstzrange(appointment.starts_at,appointment.ends_at,'[)') &&
             tstzrange(p_starts_at,p_starts_at+make_interval(mins=>p_duration_min),'[)'))
        OR EXISTS(SELECT 1 FROM public.appointment_services l
          WHERE l.appointment_id=appointment.id AND l.staff_id=p_staff_id
            AND l.service_state IS DISTINCT FROM 'cancelled'
            AND tstzrange(l.starts_at,l.ends_at,'[)') &&
              tstzrange(p_starts_at,p_starts_at+make_interval(mins=>p_duration_min),'[)'))
      )
  ) THEN RETURN false; END IF;
  IF EXISTS (
    SELECT 1 FROM public.active_staff_booking_holds(p_studio_id,p_staff_id) h
    WHERE tstzrange(h.starts_at,h.ends_at,'[)') &&
          tstzrange(p_starts_at,p_starts_at+make_interval(mins=>p_duration_min),'[)')
  ) THEN RETURN false; END IF;

  RETURN true;
END
$function$;

CREATE OR REPLACE FUNCTION public.preview_studio_schedule_change(p_studio_id uuid, p_staff_id uuid, p_starts_at timestamp with time zone, p_duration_min integer, p_ignore_appointment_ids uuid[] DEFAULT ARRAY[]::uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_ends_at timestamptz;
  v_conflicts jsonb;
  v_blocks jsonb;
  v_holds jsonb;
  v_staff_available boolean;
  v_within_availability boolean;
  v_timezone text;
  v_local_start timestamp;
  v_local_end timestamp;
BEGIN
  IF p_studio_id IS NULL OR p_staff_id IS NULL OR p_starts_at IS NULL
     OR p_duration_min IS NULL OR p_duration_min < 5 OR p_duration_min > 720 THEN
    RAISE EXCEPTION 'invalid_schedule_change';
  END IF;
  v_ends_at := p_starts_at + make_interval(mins => p_duration_min);
  SELECT COALESCE(NULLIF(timezone, ''), 'Europe/Lisbon') INTO v_timezone
  FROM public.studios WHERE id = p_studio_id;
  v_local_start := p_starts_at AT TIME ZONE COALESCE(v_timezone, 'Europe/Lisbon');
  v_local_end := v_ends_at AT TIME ZONE COALESCE(v_timezone, 'Europe/Lisbon');

  WITH occupancy AS (
    SELECT appointment.id, appointment.client_id, appointment.staff_id,
      appointment.starts_at, appointment.ends_at, NULL::text AS service_name
    FROM public.appointments AS appointment
    WHERE appointment.studio_id = p_studio_id
      AND appointment.status::text NOT IN ('cancelled', 'canceled', 'no_show')
      AND NOT EXISTS (
        SELECT 1 FROM public.appointment_services AS explicit_line
        WHERE explicit_line.appointment_id = appointment.id
          AND explicit_line.staff_id IS NOT NULL
      )
    UNION ALL
    SELECT appointment.id, appointment.client_id, segment.staff_id,
      segment.starts_at, segment.ends_at, service.name
    FROM public.appointments AS appointment
    JOIN public.appointment_services AS segment ON segment.appointment_id = appointment.id
    JOIN public.services AS service ON service.id = segment.service_id
    WHERE appointment.studio_id = p_studio_id
      AND appointment.status::text NOT IN ('cancelled', 'canceled', 'no_show')
      AND segment.staff_id IS NOT NULL
      AND segment.service_state IS DISTINCT FROM 'cancelled'
  )
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'appointmentId', conflict.id,
    'clientName', COALESCE(client.name, 'Cliente'),
    'professionalName', COALESCE(professional.name, 'Profissional'),
    'serviceName', COALESCE(conflict.service_name, service_names.names, 'Serviço'),
    'startsAt', conflict.starts_at,
    'endsAt', conflict.ends_at,
    'overlapStartsAt', GREATEST(conflict.starts_at, p_starts_at),
    'overlapEndsAt', LEAST(conflict.ends_at, v_ends_at)
  ) ORDER BY conflict.starts_at), '[]'::jsonb)
  INTO v_conflicts
  FROM occupancy AS conflict
  LEFT JOIN public.clients AS client ON client.id = conflict.client_id
  LEFT JOIN public.staff AS professional ON professional.id = conflict.staff_id
  LEFT JOIN LATERAL (
    SELECT string_agg(service.name, ', ' ORDER BY line.id) AS names
    FROM public.appointment_services AS line
    JOIN public.services AS service ON service.id = line.service_id
    WHERE line.appointment_id = conflict.id
  ) AS service_names ON true
  WHERE conflict.staff_id = p_staff_id
    AND NOT (conflict.id = ANY(COALESCE(p_ignore_appointment_ids, ARRAY[]::uuid[])))
    AND tstzrange(conflict.starts_at, conflict.ends_at, '[)') &&
        tstzrange(p_starts_at, v_ends_at, '[)');

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'blockId', id, 'reason', reason, 'startsAt', starts_at, 'endsAt', ends_at
  ) ORDER BY starts_at), '[]'::jsonb) INTO v_blocks
  FROM public.staff_time_off
  WHERE studio_id = p_studio_id AND staff_id = p_staff_id
    AND tstzrange(starts_at, ends_at, '[)') && tstzrange(p_starts_at, v_ends_at, '[)');

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'requestId', id, 'startsAt', starts_at, 'endsAt', ends_at, 'status', status
  ) ORDER BY starts_at), '[]'::jsonb) INTO v_holds
  FROM public.active_staff_booking_holds(p_studio_id,p_staff_id)
  WHERE tstzrange(starts_at, ends_at, '[)') && tstzrange(p_starts_at, v_ends_at, '[)');

  SELECT EXISTS (
    SELECT 1 FROM public.staff
    WHERE id = p_staff_id AND studio_id = p_studio_id AND is_active = true
      AND COALESCE(current_status, 'online') <> 'absent'
  ) INTO v_staff_available;
  SELECT EXISTS (
    SELECT 1 FROM public.staff_availability
    WHERE studio_id = p_studio_id AND staff_id = p_staff_id
      AND weekday = EXTRACT(DOW FROM v_local_start)::integer
      AND start_time <= v_local_start::time AND end_time >= v_local_end::time
  ) INTO v_within_availability;

  RETURN jsonb_build_object(
    'startsAt', p_starts_at, 'endsAt', v_ends_at, 'durationMin', p_duration_min,
    'conflicts', v_conflicts, 'blocks', v_blocks, 'paymentHolds', v_holds,
    'staffAvailable', v_staff_available, 'withinAvailability', v_within_availability,
    'hasConflict', jsonb_array_length(v_conflicts) > 0,
    'hardBlocked', NOT v_staff_available OR jsonb_array_length(v_blocks) > 0
      OR jsonb_array_length(v_holds) > 0,
    'canOverride', v_staff_available AND jsonb_array_length(v_blocks) = 0
      AND jsonb_array_length(v_holds) = 0 AND jsonb_array_length(v_conflicts) > 0
  );
END
$function$;

CREATE OR REPLACE FUNCTION public.release_unpaid_booking_holds_for_owner_fit(p_studio_id uuid, p_segments jsonb, p_actor_id uuid, p_expected_request_ids uuid[])
 RETURNS uuid[]
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_actual_ids uuid[];
BEGIN
  IF p_actor_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.user_roles
    WHERE user_id = p_actor_id AND studio_id = p_studio_id
      AND role IN ('studio_owner', 'saas_owner')
  ) THEN RAISE EXCEPTION 'not_authorized'; END IF;
  IF jsonb_typeof(p_segments) <> 'array'
     OR jsonb_array_length(p_segments) NOT BETWEEN 1 AND 20
     OR cardinality(COALESCE(p_expected_request_ids, ARRAY[]::uuid[])) = 0 THEN
    RAISE EXCEPTION 'invalid_hold_override';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_to_recordset(p_segments) AS segment(
      "staffId" uuid, "startsAt" timestamptz, "endsAt" timestamptz
    )
    WHERE segment."staffId" IS NULL OR segment."startsAt" IS NULL
      OR segment."endsAt" IS NULL OR segment."endsAt" <= segment."startsAt"
      OR segment."endsAt" > segment."startsAt" + interval '12 hours'
  ) THEN RAISE EXCEPTION 'invalid_hold_override'; END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_studio_id::text, 726354));

  SELECT COALESCE(array_agg(id ORDER BY id), ARRAY[]::uuid[]) INTO v_actual_ids
  FROM (
    SELECT DISTINCT hold.id
    FROM jsonb_to_recordset(p_segments) AS segment(
      "staffId" uuid, "startsAt" timestamptz, "endsAt" timestamptz
    )
    CROSS JOIN LATERAL public.active_staff_booking_holds(p_studio_id,segment."staffId") AS hold
    WHERE tstzrange(hold.starts_at, hold.ends_at, '[)') &&
          tstzrange(segment."startsAt", segment."endsAt", '[)')
  ) AS active_holds;

  IF v_actual_ids <> (SELECT array_agg(id ORDER BY id) FROM unnest(p_expected_request_ids) AS id)
     OR cardinality(v_actual_ids) <> cardinality(p_expected_request_ids) THEN
    RAISE EXCEPTION 'payment_holds_changed';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.payment_intents
    WHERE booking_request_id = ANY(v_actual_ids) AND status = 'succeeded'
  ) OR EXISTS (
    SELECT 1 FROM public.booking_payment_requests
    WHERE id = ANY(v_actual_ids) AND status = 'paid'
  ) THEN RAISE EXCEPTION 'payment_already_succeeded'; END IF;

  UPDATE public.booking_payment_requests
  SET status = 'canceled', failure_reason = 'studio_owner_manual_fit', updated_at = now()
  WHERE id = ANY(v_actual_ids) AND status IN ('awaiting_payment', 'processing');

  UPDATE public.payment_intents
  SET status = 'expired', failure_reason = 'studio_owner_manual_fit', updated_at = now()
  WHERE booking_request_id = ANY(v_actual_ids)
    AND status IN ('requires_action', 'processing');

  RETURN v_actual_ids;
END
$function$;

CREATE OR REPLACE FUNCTION public.diagnose_studio_reschedule_slot(p_appointment_id uuid, p_studio_id uuid, p_local_date date, p_local_time time without time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_appt record;
  v_duration integer;
  v_starts_at timestamptz;
  v_ends_at timestamptz;
  v_local_start timestamp;
  v_local_end timestamp;
  v_conflict record;
BEGIN
  SELECT
    a.id,
    a.staff_id,
    a.status,
    a.starts_at,
    a.ends_at,
    a.total_duration_min,
    s.is_active AS studio_active,
    COALESCE(s.timezone, 'Europe/Lisbon') AS timezone
  INTO v_appt
  FROM public.appointments AS a
  JOIN public.studios AS s ON s.id = a.studio_id
  WHERE a.id = p_appointment_id
    AND a.studio_id = p_studio_id;

  IF v_appt.id IS NULL THEN
    RETURN jsonb_build_object('reason', 'appointment_not_found');
  END IF;

  SELECT COALESCE(SUM(aps.duration_min), 0)::integer
  INTO v_duration
  FROM public.appointment_services AS aps
  WHERE aps.appointment_id = v_appt.id;

  v_duration := COALESCE(
    NULLIF(v_appt.total_duration_min, 0),
    NULLIF(v_duration, 0),
    GREATEST(
      15,
      CEIL(EXTRACT(EPOCH FROM (v_appt.ends_at - v_appt.starts_at)) / 60)::integer
    )
  );
  v_starts_at := (p_local_date::timestamp + p_local_time) AT TIME ZONE v_appt.timezone;
  v_ends_at := v_starts_at + make_interval(mins => v_duration);
  v_local_start := v_starts_at AT TIME ZONE v_appt.timezone;
  v_local_end := v_ends_at AT TIME ZONE v_appt.timezone;

  IF NOT v_appt.studio_active THEN
    RETURN jsonb_build_object('reason', 'studio_inactive');
  END IF;

  SELECT st.id, st.is_active, st.current_status
  INTO v_conflict
  FROM public.staff AS st
  WHERE st.id = v_appt.staff_id
    AND st.studio_id = p_studio_id;

  IF v_conflict.id IS NULL THEN
    RETURN jsonb_build_object('reason', 'staff_not_found');
  END IF;
  IF NOT v_conflict.is_active THEN
    RETURN jsonb_build_object('reason', 'staff_inactive');
  END IF;
  IF COALESCE(v_conflict.current_status, 'online') = 'absent' THEN
    RETURN jsonb_build_object('reason', 'staff_absent');
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.staff_availability AS sa
    WHERE sa.studio_id = p_studio_id
      AND sa.staff_id = v_appt.staff_id
      AND sa.weekday = EXTRACT(DOW FROM v_local_start)::integer
      AND sa.start_time <= v_local_start::time
      AND sa.end_time >= v_local_end::time
  ) THEN
    RETURN jsonb_build_object(
      'reason', 'outside_staff_availability',
      'weekday', EXTRACT(DOW FROM v_local_start)::integer,
      'local_start', to_char(v_local_start, 'YYYY-MM-DD HH24:MI'),
      'local_end', to_char(v_local_end, 'YYYY-MM-DD HH24:MI'),
      'duration_min', v_duration
    );
  END IF;

  SELECT t.id, t.starts_at, t.ends_at
  INTO v_conflict
  FROM public.staff_time_off AS t
  WHERE t.staff_id = v_appt.staff_id
    AND tstzrange(t.starts_at, t.ends_at, '[)') && tstzrange(v_starts_at, v_ends_at, '[)')
  ORDER BY t.starts_at
  LIMIT 1;
  IF v_conflict.id IS NOT NULL THEN
    RETURN jsonb_build_object(
      'reason', 'staff_time_off',
      'conflict_id', v_conflict.id,
      'conflict_start', v_conflict.starts_at,
      'conflict_end', v_conflict.ends_at
    );
  END IF;

  SELECT a.id, a.status, a.starts_at, a.ends_at
  INTO v_conflict
  FROM (
    SELECT p.id,p.status,p.starts_at,p.ends_at,p.staff_id FROM public.appointments p
     WHERE p.studio_id=p_studio_id AND NOT EXISTS(SELECT 1 FROM public.appointment_services l
      WHERE l.appointment_id=p.id AND l.staff_id IS NOT NULL)
    UNION ALL
    SELECT p.id,p.status,l.starts_at,l.ends_at,l.staff_id FROM public.appointments p
      JOIN public.appointment_services l ON l.appointment_id=p.id
      WHERE p.studio_id=p_studio_id AND l.staff_id IS NOT NULL AND l.service_state IS DISTINCT FROM 'cancelled'
  ) a
  WHERE a.staff_id=v_appt.staff_id AND a.id<>v_appt.id AND a.status::text NOT IN ('cancelled','canceled','no_show')
    AND tstzrange(a.starts_at,a.ends_at,'[)') && tstzrange(v_starts_at,v_ends_at,'[)')
  ORDER BY a.starts_at
  LIMIT 1;
  IF v_conflict.id IS NOT NULL THEN
    RETURN jsonb_build_object(
      'reason', 'active_appointment_conflict',
      'conflict_id', v_conflict.id,
      'conflict_status', v_conflict.status,
      'conflict_start', v_conflict.starts_at,
      'conflict_end', v_conflict.ends_at
    );
  END IF;

  SELECT bpr.id, bpr.status, bpr.starts_at, bpr.ends_at
  INTO v_conflict
  FROM public.active_staff_booking_holds(p_studio_id,v_appt.staff_id) AS bpr
  WHERE tstzrange(bpr.starts_at, bpr.ends_at, '[)') && tstzrange(v_starts_at, v_ends_at, '[)')
  ORDER BY bpr.starts_at
  LIMIT 1;
  IF v_conflict.id IS NOT NULL THEN
    RETURN jsonb_build_object(
      'reason', 'active_payment_request_conflict',
      'conflict_id', v_conflict.id,
      'conflict_status', v_conflict.status,
      'conflict_start', v_conflict.starts_at,
      'conflict_end', v_conflict.ends_at
    );
  END IF;

  RETURN jsonb_build_object(
    'reason', 'bookable_or_constraint_race',
    'local_start', to_char(v_local_start, 'YYYY-MM-DD HH24:MI'),
    'local_end', to_char(v_local_end, 'YYYY-MM-DD HH24:MI'),
    'duration_min', v_duration
  );
END
$function$;

CREATE OR REPLACE FUNCTION public.create_public_joint_booking(p_studio_slug text, p_starts_at timestamp with time zone, p_service_assignments jsonb, p_client_name text, p_client_phone text, p_client_email text DEFAULT NULL::text, p_notes text DEFAULT NULL::text, p_customer_referral_code text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_studio_id uuid;
  v_payment_policy text;
  v_min_notice integer;
  v_client_id uuid;
  v_existing_client_id uuid;
  v_client_was_existing boolean;
  v_client_email text := nullif(trim(coalesce(p_client_email, '')), '');
  v_client_phone text := trim(coalesce(p_client_phone, ''));
  v_service_ids uuid[];
  v_staff_count integer;
  v_total_price numeric(10,2);
  v_duration integer;
  v_primary_staff_id uuid;
  v_request_id uuid;
  v_appointment_id uuid;
  v_staff record;
BEGIN
  IF auth.role() <> 'service_role' THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF p_client_name IS NULL OR length(trim(p_client_name)) < 2 THEN
    RAISE EXCEPTION 'invalid_name';
  END IF;
  IF length(regexp_replace(v_client_phone, '\D', '', 'g')) < 9 THEN
    RAISE EXCEPTION 'invalid_phone';
  END IF;
  IF p_service_assignments IS NULL
     OR jsonb_typeof(p_service_assignments) <> 'array'
     OR jsonb_array_length(p_service_assignments) < 2
     OR jsonb_array_length(p_service_assignments) > 12 THEN
    RAISE EXCEPTION 'joint_service_assignments_invalid';
  END IF;

  SELECT studio.id,
    CASE WHEN public.studio_has_entitlement(studio.id, 'online_payments')
      THEN studio.payment_policy ELSE 'pay_in_studio' END,
    COALESCE(studio.min_booking_notice_min, 30)
  INTO v_studio_id, v_payment_policy, v_min_notice
  FROM public.studios AS studio
  WHERE studio.slug = p_studio_slug
    AND studio.is_active
    AND public.studio_has_entitlement(studio.id, 'online_booking');
  IF v_studio_id IS NULL THEN RAISE EXCEPTION 'studio_not_available'; END IF;
  IF p_starts_at < now() + make_interval(mins => v_min_notice) THEN
    RAISE EXCEPTION 'booking_too_soon';
  END IF;
  PERFORM public.expire_pending_appointments();
  PERFORM public.raise_client_booking_block_if_needed(v_studio_id, v_client_phone);

  SELECT array_agg(line.service_id ORDER BY line.position),
    count(DISTINCT line.staff_id)
  INTO v_service_ids, v_staff_count
  FROM jsonb_to_recordset(p_service_assignments)
    AS line(service_id uuid, staff_id uuid, position integer);
  IF v_service_ids IS NULL
     OR cardinality(v_service_ids) <> jsonb_array_length(p_service_assignments)
     OR (SELECT count(DISTINCT id) FROM unnest(v_service_ids) AS service(id))
        <> cardinality(v_service_ids)
     OR v_staff_count < 2 THEN
    RAISE EXCEPTION 'joint_service_assignments_invalid';
  END IF;
  IF EXISTS (
    SELECT 1
    FROM jsonb_to_recordset(p_service_assignments)
      AS line(service_id uuid, staff_id uuid, position integer)
    WHERE line.service_id IS NULL OR line.staff_id IS NULL OR line.position IS NULL
      OR NOT EXISTS (
        SELECT 1 FROM public.staff_services AS skill
        JOIN public.services AS service ON service.id = skill.service_id
        JOIN public.staff AS professional ON professional.id = skill.staff_id
        WHERE skill.service_id = line.service_id
          AND skill.staff_id = line.staff_id
          AND service.studio_id = v_studio_id AND service.is_active
          AND professional.studio_id = v_studio_id AND professional.is_active
          AND COALESCE(professional.current_status, 'online') <> 'absent'
          AND public.studio_staff_is_within_plan(v_studio_id, professional.id)
      )
  ) THEN RAISE EXCEPTION 'staff_cannot_perform_service'; END IF;
  IF (SELECT count(*) FROM public.resolve_booking_service_pricing(v_studio_id, v_service_ids))
     <> cardinality(v_service_ids) THEN
    RAISE EXCEPTION 'invalid_services';
  END IF;

  SELECT COALESCE(sum(price), 0)::numeric(10,2)
  INTO v_total_price
  FROM public.resolve_booking_service_pricing(v_studio_id, v_service_ids);

  -- Lock all professionals in a stable order. Every slot is checked before
  -- either the request or appointment is persisted.
  FOR v_staff IN
    SELECT staff_id FROM jsonb_to_recordset(p_service_assignments)
      AS line(service_id uuid, staff_id uuid, position integer)
    GROUP BY staff_id ORDER BY staff_id
  LOOP
    PERFORM pg_advisory_xact_lock(hashtextextended(v_staff.staff_id::text, 918273));
  END LOOP;
  FOR v_staff IN
    SELECT assignment.staff_id,
      sum(priced.duration_min)::integer AS duration_min
    FROM jsonb_to_recordset(p_service_assignments)
      AS assignment(service_id uuid, staff_id uuid, position integer)
    JOIN public.resolve_booking_service_pricing(v_studio_id, v_service_ids) AS priced
      ON priced.service_id = assignment.service_id
    GROUP BY assignment.staff_id ORDER BY duration_min DESC, assignment.staff_id
  LOOP
    IF v_primary_staff_id IS NULL THEN
      v_primary_staff_id := v_staff.staff_id;
      v_duration := v_staff.duration_min;
    END IF;
    IF NOT public.is_staff_slot_bookable(
      v_studio_id, v_staff.staff_id, p_starts_at, v_staff.duration_min
    ) THEN RAISE EXCEPTION 'slot_unavailable'; END IF;
  END LOOP;
  IF v_duration IS NULL OR v_duration <= 0 THEN RAISE EXCEPTION 'invalid_services'; END IF;

  SELECT r.client_id, r.was_existing INTO v_existing_client_id, v_client_was_existing
        FROM public.resolve_booking_client_identity(v_studio_id, p_client_name,
          v_client_phone, v_client_email, false) AS r;

  IF v_payment_policy = 'pre_payment' THEN
    INSERT INTO public.booking_payment_requests (
      studio_id, staff_id, service_ids, starts_at, ends_at, total_price,
      total_duration_min, client_name, client_phone, client_email, notes,
      status, expires_at, joint_service_assignments
    ) VALUES (
      v_studio_id, v_primary_staff_id, v_service_ids, p_starts_at,
      p_starts_at + make_interval(mins => v_duration), v_total_price,
      v_duration, trim(p_client_name), v_client_phone, v_client_email,
      nullif(trim(coalesce(p_notes, '')), ''), 'awaiting_payment',
      now() + interval '15 minutes', p_service_assignments
    ) RETURNING id INTO v_request_id;

    INSERT INTO public.joint_booking_holds (
      booking_request_id, studio_id, staff_id, starts_at, ends_at
    )
    SELECT v_request_id, v_studio_id, staff_duration.staff_id,
      p_starts_at, p_starts_at + make_interval(mins => staff_duration.duration_min)
    FROM (
      SELECT assignment.staff_id,
        sum(priced.duration_min)::integer AS duration_min
      FROM jsonb_to_recordset(p_service_assignments)
        AS assignment(service_id uuid, staff_id uuid, position integer)
      JOIN public.resolve_booking_service_pricing(v_studio_id, v_service_ids) AS priced
        ON priced.service_id = assignment.service_id
      WHERE assignment.staff_id <> v_primary_staff_id
      GROUP BY assignment.staff_id
    ) AS staff_duration;

    IF public.studio_has_entitlement(v_studio_id, 'loyalty') THEN
      PERFORM public.record_customer_referral_intent(
        v_studio_id, p_customer_referral_code, v_request_id,
        NULL, NULL, v_client_was_existing
      );
    END IF;
    RETURN jsonb_build_object(
      'booking_request_id', v_request_id, 'appointment_id', NULL,
      'studio_id', v_studio_id, 'starts_at', p_starts_at,
      'ends_at', p_starts_at + make_interval(mins => v_duration),
      'total_price', v_total_price, 'total_duration_min', v_duration,
      'requires_payment', true, 'reservation_status', 'awaiting_payment',
      'payment_status', 'not_started'
    );
  END IF;

  SELECT r.client_id INTO v_client_id
        FROM public.resolve_booking_client_identity(v_studio_id, p_client_name,
          v_client_phone, v_client_email, true) AS r;
  INSERT INTO public.appointments (
    studio_id, staff_id, client_id, starts_at, ends_at, status,
    total_price, total_duration_min, notes,schedule_mode
  ) VALUES (
    v_studio_id, v_primary_staff_id, v_client_id, p_starts_at,
    p_starts_at + make_interval(mins => v_duration), 'confirmed',
    v_total_price, v_duration, nullif(trim(coalesce(p_notes, '')), ''),'simultaneous'
  ) RETURNING id INTO v_appointment_id;

  WITH assignments AS (
    SELECT line.service_id, line.staff_id, line.position
    FROM jsonb_to_recordset(p_service_assignments)
      AS line(service_id uuid, staff_id uuid, position integer)
  ), segments AS (
    SELECT assignments.*, priced.price, priced.duration_min, priced.is_upsell,
      COALESCE(sum(priced.duration_min) OVER (
        PARTITION BY assignments.staff_id ORDER BY assignments.position
        ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
      ), 0)::integer AS offset_min
    FROM assignments
    JOIN public.resolve_booking_service_pricing(v_studio_id, v_service_ids) AS priced
      ON priced.service_id = assignments.service_id
  )
  INSERT INTO public.appointment_services (
    appointment_id, service_id, staff_id, starts_at, ends_at, position,
    is_upsell, price, duration_min, service_state,
    professional_commission_percent_snapshot
  )
  SELECT v_appointment_id, segment.service_id, segment.staff_id,
    p_starts_at + make_interval(mins => segment.offset_min),
    p_starts_at + make_interval(mins => segment.offset_min + segment.duration_min),
    segment.position, segment.is_upsell, round(segment.price, 2),
    segment.duration_min, 'confirmed',
    COALESCE(professional.commission_percent, service.commission_percent,
      studio.commission_percent, 0)
  FROM segments AS segment
  JOIN public.staff AS professional ON professional.id = segment.staff_id
  JOIN public.services AS service ON service.id = segment.service_id
  JOIN public.studios AS studio ON studio.id = v_studio_id
  ORDER BY segment.position;

  IF public.studio_has_entitlement(v_studio_id, 'promotions') THEN
    PERFORM public.record_upsell_acceptances_for_services(v_studio_id, v_service_ids);
  END IF;
  IF public.studio_has_entitlement(v_studio_id, 'loyalty') THEN
    PERFORM public.record_customer_referral_intent(
      v_studio_id, p_customer_referral_code, NULL,
      v_appointment_id, v_client_id, v_client_was_existing
    );
  END IF;
  RETURN jsonb_build_object(
    'appointment_id', v_appointment_id, 'booking_request_id', NULL,
    'studio_id', v_studio_id, 'starts_at', p_starts_at,
    'ends_at', p_starts_at + make_interval(mins => v_duration),
    'total_price', v_total_price, 'total_duration_min', v_duration,
    'requires_payment', false, 'reservation_status', 'confirmed',
    'payment_status', 'pay_in_studio'
  );
EXCEPTION
  WHEN exclusion_violation THEN RAISE EXCEPTION 'slot_unavailable';
END;
$function$;

CREATE OR REPLACE FUNCTION public.confirm_paid_joint_booking(p_request_id uuid, p_stripe_payment_intent_id text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_request public.booking_payment_requests%ROWTYPE;
  v_payment_status text;
  v_client_id uuid;
  v_existing_client_id uuid;
  v_appointment_id uuid;
  v_staff record;
  v_assignment_count integer;
BEGIN
  IF auth.role() <> 'service_role' THEN RAISE EXCEPTION 'forbidden'; END IF;
  SELECT * INTO v_request FROM public.booking_payment_requests
  WHERE id = p_request_id FOR UPDATE;
  IF NOT FOUND OR v_request.joint_service_assignments IS NULL THEN
    RAISE EXCEPTION 'joint_booking_request_not_found';
  END IF;
  IF p_stripe_payment_intent_id IS NULL THEN
    RAISE EXCEPTION 'stripe_payment_intent_id_required';
  END IF;
  SELECT status INTO v_payment_status FROM public.payment_intents
  WHERE booking_request_id = p_request_id
    AND studio_id = v_request.studio_id
    AND stripe_payment_intent_id = p_stripe_payment_intent_id
  ORDER BY created_at DESC LIMIT 1;
  IF v_payment_status IS DISTINCT FROM 'succeeded' THEN
    RAISE EXCEPTION 'payment_not_succeeded';
  END IF;
  IF v_request.status = 'converted' THEN
    IF EXISTS (
      SELECT 1 FROM public.appointments
      WHERE id = v_request.appointment_id
        AND studio_id = v_request.studio_id
        AND status IN ('confirmed', 'completed', 'no_show', 'cancelled')
    ) THEN
      UPDATE public.payment_intents
      SET appointment_id = v_request.appointment_id, updated_at = now()
      WHERE booking_request_id = p_request_id
        AND studio_id = v_request.studio_id
        AND stripe_payment_intent_id = p_stripe_payment_intent_id
        AND appointment_id IS DISTINCT FROM v_request.appointment_id;
      RETURN v_request.appointment_id;
    END IF;
    RETURN NULL;
  END IF;
  IF v_request.status = 'paid_conflict' THEN RETURN NULL; END IF;
  IF v_request.status = 'canceled' THEN
    UPDATE public.booking_payment_requests
    SET status = 'paid_conflict', failure_reason = 'paid_request_was_canceled',
      updated_at = now()
    WHERE id = p_request_id;
    RETURN NULL;
  END IF;
  IF v_request.starts_at <= now() THEN
    UPDATE public.booking_payment_requests
    SET status = 'paid_conflict',
      failure_reason = 'paid_booking_requires_manual_review', updated_at = now()
    WHERE id = p_request_id;
    RETURN NULL;
  END IF;

  SELECT count(*) INTO v_assignment_count
  FROM jsonb_to_recordset(v_request.joint_service_assignments)
    AS line(service_id uuid, staff_id uuid, position integer)
  JOIN jsonb_to_recordset(v_request.pricing_snapshot)
    AS priced(service_id uuid, price numeric, duration_min integer)
    USING (service_id)
  JOIN public.staff AS professional
    ON professional.id = line.staff_id
    AND professional.studio_id = v_request.studio_id
    AND professional.is_active
  JOIN public.staff_services AS skill
    ON skill.staff_id = line.staff_id AND skill.service_id = line.service_id;
  IF v_assignment_count <> cardinality(v_request.service_ids) THEN
    UPDATE public.booking_payment_requests
    SET status = 'paid_conflict', failure_reason = 'booking_studio_binding_invalid',
      updated_at = now()
    WHERE id = p_request_id;
    RETURN NULL;
  END IF;

  -- Lock every assigned professional before checking the complete joint slot.
  FOR v_staff IN
    SELECT staff_id FROM jsonb_to_recordset(v_request.joint_service_assignments)
      AS line(service_id uuid, staff_id uuid, position integer)
    GROUP BY staff_id ORDER BY staff_id
  LOOP
    PERFORM pg_advisory_xact_lock(hashtextextended(v_staff.staff_id::text, 918273));
  END LOOP;
  FOR v_staff IN
    SELECT line.staff_id, sum(priced.duration_min)::integer AS duration_min
    FROM jsonb_to_recordset(v_request.joint_service_assignments)
      AS line(service_id uuid, staff_id uuid, position integer)
    JOIN jsonb_to_recordset(v_request.pricing_snapshot)
      AS priced(service_id uuid, duration_min integer)
      ON priced.service_id = line.service_id
    GROUP BY line.staff_id
  LOOP
    IF NOT public.is_staff_slot_bookable(
      v_request.studio_id, v_staff.staff_id, v_request.starts_at,
      v_staff.duration_min, v_request.id, NULL
    ) THEN
      UPDATE public.booking_payment_requests
      SET status = 'paid_conflict',
        failure_reason = 'slot_unavailable_after_payment', updated_at = now()
      WHERE id = p_request_id;
      RETURN NULL;
    END IF;
  END LOOP;

  SELECT id INTO v_existing_client_id FROM public.clients
  WHERE studio_id = v_request.studio_id
    AND phone = trim(v_request.client_phone)
  ORDER BY (phone LIKE 'account:%') ASC, updated_at DESC LIMIT 1;
  v_client_id := v_existing_client_id;
  IF v_client_id IS NULL THEN
    INSERT INTO public.clients (studio_id, name, phone, email)
    VALUES (
      v_request.studio_id, trim(v_request.client_name),
      trim(v_request.client_phone),
      nullif(trim(coalesce(v_request.client_email, '')), '')
    )
    ON CONFLICT (studio_id, phone) DO NOTHING RETURNING id INTO v_client_id;
    IF v_client_id IS NULL THEN
      SELECT id INTO v_client_id FROM public.clients
      WHERE studio_id = v_request.studio_id
        AND phone = trim(v_request.client_phone) LIMIT 1;
    END IF;
  END IF;
  IF v_client_id IS NULL THEN RAISE EXCEPTION 'client_identity_resolution_failed'; END IF;

  -- The original payment and hold stay linked to this one parent appointment.
  UPDATE public.booking_payment_requests
  SET status = 'paid', updated_at = now() WHERE id = p_request_id;
  PERFORM set_config(
    'bellza.confirming_booking_request_id', p_request_id::text, true
  );
  INSERT INTO public.appointments (
    studio_id, staff_id, client_id, starts_at, ends_at, status,
    total_price, total_duration_min, notes,schedule_mode
  ) VALUES (
    v_request.studio_id, v_request.staff_id, v_client_id,
    v_request.starts_at, v_request.ends_at, 'confirmed',
    v_request.total_price, v_request.total_duration_min, v_request.notes,'simultaneous'
  ) RETURNING id INTO v_appointment_id;

  WITH assignments AS (
    SELECT line.service_id, line.staff_id, line.position
    FROM jsonb_to_recordset(v_request.joint_service_assignments)
      AS line(service_id uuid, staff_id uuid, position integer)
  ), segments AS (
    SELECT assignment.*, priced.price, priced.duration_min, priced.is_upsell,
      COALESCE(sum(priced.duration_min) OVER (
        PARTITION BY assignment.staff_id ORDER BY assignment.position
        ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
      ), 0)::integer AS offset_min
    FROM assignments AS assignment
    JOIN jsonb_to_recordset(v_request.pricing_snapshot)
      AS priced(service_id uuid, price numeric, duration_min integer, is_upsell boolean)
      ON priced.service_id = assignment.service_id
  )
  INSERT INTO public.appointment_services (
    appointment_id, service_id, staff_id, starts_at, ends_at, position,
    is_upsell, price, duration_min, service_state,
    professional_commission_percent_snapshot
  )
  SELECT v_appointment_id, segment.service_id, segment.staff_id,
    v_request.starts_at + make_interval(mins => segment.offset_min),
    v_request.starts_at + make_interval(mins => segment.offset_min + segment.duration_min),
    segment.position, segment.is_upsell, round(segment.price, 2),
    segment.duration_min, 'confirmed',
    COALESCE(professional.commission_percent, service.commission_percent,
      studio.commission_percent, 0)
  FROM segments AS segment
  JOIN public.staff AS professional ON professional.id = segment.staff_id
  JOIN public.services AS service ON service.id = segment.service_id
  JOIN public.studios AS studio ON studio.id = v_request.studio_id
  ORDER BY segment.position;

  PERFORM public.record_upsell_acceptances_for_services(
    v_request.studio_id, v_request.service_ids
  );
  UPDATE public.booking_payment_requests
  SET status = 'converted', appointment_id = v_appointment_id, updated_at = now()
  WHERE id = p_request_id;
  UPDATE public.customer_referrals
  SET referred_client_id = v_client_id,
    appointment_id = v_appointment_id,
    referred_client_was_existing =
      COALESCE(referred_client_was_existing, false) OR (v_existing_client_id IS NOT NULL),
    status = CASE
      WHEN referrer_client_id = v_client_id THEN 'rejected'
      WHEN COALESCE(referred_client_was_existing, false) OR (v_existing_client_id IS NOT NULL)
        THEN 'rejected'
      ELSE status END,
    rejection_reason = CASE
      WHEN referrer_client_id = v_client_id THEN 'self_referral'
      WHEN COALESCE(referred_client_was_existing, false) OR (v_existing_client_id IS NOT NULL)
        THEN 'existing_client'
      ELSE rejection_reason END,
    updated_at = now()
  WHERE studio_id = v_request.studio_id AND booking_request_id = p_request_id;
  UPDATE public.payment_intents
  SET appointment_id = v_appointment_id, updated_at = now()
  WHERE booking_request_id = p_request_id
    AND studio_id = v_request.studio_id
    AND stripe_payment_intent_id = p_stripe_payment_intent_id;
  RETURN v_appointment_id;
EXCEPTION
  WHEN exclusion_violation THEN
    UPDATE public.booking_payment_requests
    SET status = 'paid_conflict',
      failure_reason = 'slot_unavailable_after_payment', updated_at = now()
    WHERE id = p_request_id;
    RETURN NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION public.create_manual_multi_professional_appointment(p_studio_id uuid, p_assignments jsonb, p_starts_at timestamp with time zone, p_client_id uuid DEFAULT NULL::uuid, p_client_name text DEFAULT NULL::text, p_client_phone text DEFAULT NULL::text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_client_id uuid;
  v_phone text;
  v_appointment_id uuid;
  v_first_staff_id uuid;
  v_service_id uuid;
  v_staff_id uuid;
  v_duration integer;
  v_price numeric(10,2);
  v_total_duration integer := 0;
  v_total_price numeric(10,2) := 0;
  v_cursor timestamptz := p_starts_at;
  v_preview jsonb;
  v_item jsonb;
  v_position bigint;
  v_parallel boolean:=false;
  v_staff_totals jsonb:='{}'::jsonb;
  v_lane_offset integer;
BEGIN
  IF NOT (public.can_use_studio(auth.uid(), p_studio_id) OR public.can_use_agenda_desk(auth.uid(), p_studio_id)) THEN RAISE EXCEPTION 'not_authorized'; END IF;
  IF p_starts_at IS NULL OR jsonb_typeof(p_assignments) <> 'array'
     OR jsonb_array_length(p_assignments) < 1 OR jsonb_array_length(p_assignments) > 20 THEN
    RAISE EXCEPTION 'services_required';
  END IF;
  IF (SELECT count(DISTINCT value->>'serviceId') FROM jsonb_array_elements(p_assignments))
     <> jsonb_array_length(p_assignments) THEN RAISE EXCEPTION 'duplicate_services'; END IF;

  v_parallel:=EXISTS(SELECT 1 FROM jsonb_array_elements(p_assignments) x WHERE x->>'scheduleMode'='simultaneous');
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_assignments) x
    WHERE (v_parallel AND x->>'scheduleMode' IS DISTINCT FROM 'simultaneous')
      OR (NOT v_parallel AND x ? 'scheduleMode' AND x->>'scheduleMode' IS DISTINCT FROM 'sequential'))
  THEN RAISE EXCEPTION 'invalid_schedule_mode'; END IF;
  FOR v_staff_id IN
    SELECT DISTINCT (value->>'staffId')::uuid
    FROM jsonb_array_elements(p_assignments) ORDER BY 1
  LOOP
    PERFORM pg_advisory_xact_lock(hashtextextended(v_staff_id::text, 918273));
  END LOOP;

  FOR v_item, v_position IN
    SELECT value, ordinality FROM jsonb_array_elements(p_assignments) WITH ORDINALITY
  LOOP
    v_service_id := (v_item->>'serviceId')::uuid;
    v_staff_id := (v_item->>'staffId')::uuid;
    IF v_first_staff_id IS NULL THEN v_first_staff_id := v_staff_id; END IF;
    SELECT duration_min, price INTO v_duration, v_price
    FROM public.services
    WHERE id = v_service_id AND studio_id = p_studio_id AND is_active = true;
    IF v_duration IS NULL THEN RAISE EXCEPTION 'service_not_found'; END IF;
    IF v_item ? 'durationMin' THEN
      IF jsonb_typeof(v_item->'durationMin') <> 'number'
         OR (v_item->>'durationMin') !~ '^[0-9]+$' THEN
        RAISE EXCEPTION 'invalid_duration';
      END IF;
      IF (v_item->>'durationMin')::numeric < 5
         OR (v_item->>'durationMin')::numeric > v_duration THEN
        RAISE EXCEPTION 'invalid_duration';
      END IF;
      v_duration := (v_item->>'durationMin')::integer;
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM public.staff
      WHERE id = v_staff_id AND studio_id = p_studio_id AND is_active = true
        AND COALESCE(current_status, 'online') <> 'absent'
    ) THEN RAISE EXCEPTION 'staff_unavailable'; END IF;
    IF NOT EXISTS (
      SELECT 1 FROM public.staff_services
      WHERE staff_id = v_staff_id AND service_id = v_service_id
    ) THEN RAISE EXCEPTION 'staff_service_unavailable'; END IF;
    IF v_parallel THEN
      v_lane_offset:=coalesce((v_staff_totals->>v_staff_id::text)::integer,0);
      v_cursor:=p_starts_at+make_interval(mins=>v_lane_offset);
    END IF;
    v_preview := public.preview_studio_schedule_change(
      p_studio_id, v_staff_id, v_cursor, v_duration, ARRAY[]::uuid[]
    );
    IF COALESCE((v_preview->>'hardBlocked')::boolean, false) THEN
      RAISE EXCEPTION 'schedule_hard_blocked';
    END IF;
    IF COALESCE((v_preview->>'hasConflict')::boolean, false)
       OR (v_parallel AND NOT COALESCE((v_preview->>'withinAvailability')::boolean,false)) THEN
      RAISE EXCEPTION 'slot_unavailable';
    END IF;
    IF v_parallel THEN
      v_staff_totals:=jsonb_set(v_staff_totals,ARRAY[v_staff_id::text],to_jsonb(v_lane_offset+v_duration));
      v_total_duration:=greatest(v_total_duration,v_lane_offset+v_duration);
    ELSE v_total_duration := v_total_duration+v_duration; END IF;
    v_total_price := v_total_price + v_price;
    v_cursor := v_cursor + make_interval(mins => v_duration);
  END LOOP;

  IF p_client_id IS NOT NULL THEN
    SELECT id INTO v_client_id FROM public.clients
    WHERE id = p_client_id AND studio_id = p_studio_id;
    IF v_client_id IS NULL THEN RAISE EXCEPTION 'client_not_found'; END IF;
  ELSE
    v_phone := NULLIF(trim(COALESCE(p_client_phone, '')), '');
    IF NULLIF(trim(COALESCE(p_client_name, '')), '') IS NULL OR v_phone IS NULL THEN
      RAISE EXCEPTION 'client_details_required';
    END IF;
    SELECT r.client_id INTO v_client_id
          FROM public.resolve_booking_client_identity(p_studio_id, trim(p_client_name),
            v_phone, NULL, true) AS r;
  END IF;

  PERFORM set_config('bellza.allow_manual_overlap', 'on', true);
  INSERT INTO public.appointments (
    studio_id, client_id, staff_id, starts_at, ends_at, status,
    total_price, total_duration_min, notes, notification_suppressed, updated_at,schedule_mode
  ) VALUES (
    p_studio_id, v_client_id, v_first_staff_id, p_starts_at,
    p_starts_at + make_interval(mins => v_total_duration), 'confirmed',
    v_total_price, v_total_duration, NULLIF(trim(COALESCE(p_notes, '')), ''), false, now(),CASE WHEN v_parallel THEN 'simultaneous' ELSE 'sequential' END
  ) RETURNING id INTO v_appointment_id;
  PERFORM set_config('bellza.allow_manual_overlap', 'off', true);

  v_cursor := p_starts_at;
  v_staff_totals:='{}'::jsonb;
  FOR v_item, v_position IN
    SELECT value, ordinality FROM jsonb_array_elements(p_assignments) WITH ORDINALITY
  LOOP
    v_service_id := (v_item->>'serviceId')::uuid;
    v_staff_id := (v_item->>'staffId')::uuid;
    SELECT duration_min, price INTO v_duration, v_price FROM public.services WHERE id = v_service_id;
    IF v_item ? 'durationMin' THEN v_duration := (v_item->>'durationMin')::integer; END IF;
    IF v_parallel THEN
      v_lane_offset:=coalesce((v_staff_totals->>v_staff_id::text)::integer,0);
      v_cursor:=p_starts_at+make_interval(mins=>v_lane_offset);
      v_staff_totals:=jsonb_set(v_staff_totals,ARRAY[v_staff_id::text],to_jsonb(v_lane_offset+v_duration));
    END IF;
    INSERT INTO public.appointment_services (
      appointment_id, service_id, is_upsell, price, duration_min,
      staff_id, starts_at, ends_at, position
    ) VALUES (
      v_appointment_id, v_service_id, false, v_price, v_duration,
      v_staff_id, v_cursor, v_cursor + make_interval(mins => v_duration), v_position - 1
    );
    v_cursor := v_cursor + make_interval(mins => v_duration);
  END LOOP;

  RETURN jsonb_build_object(
    'appointment_id', v_appointment_id, 'client_id', v_client_id,
    'starts_at', p_starts_at, 'ends_at', p_starts_at+make_interval(mins=>v_total_duration),
    'total_duration_min', v_total_duration, 'total_price', v_total_price,
    'service_count', jsonb_array_length(p_assignments)
  );
END
$function$;

CREATE OR REPLACE FUNCTION public.create_studio_walkin_appointment(p_studio_id uuid, p_assignments jsonb, p_starts_at timestamp with time zone, p_client_id uuid DEFAULT NULL::uuid, p_client_name text DEFAULT NULL::text, p_client_phone text DEFAULT NULL::text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_client_id uuid;
  v_phone text;
  v_appointment_id uuid;
  v_first_staff_id uuid;
  v_service_id uuid;
  v_staff_id uuid;
  v_duration integer;
  v_price numeric(10,2);
  v_total_duration integer := 0;
  v_total_price numeric(10,2) := 0;
  v_cursor timestamptz := p_starts_at;
  v_preview jsonb;
  v_item jsonb;
  v_position bigint;
  v_parallel boolean:=false;
  v_staff_totals jsonb:='{}'::jsonb;
  v_lane_offset integer;
BEGIN
  IF NOT (public.can_use_studio(auth.uid(), p_studio_id) OR public.can_use_agenda_desk(auth.uid(), p_studio_id)) THEN RAISE EXCEPTION 'not_authorized'; END IF;
  IF p_starts_at IS NULL OR jsonb_typeof(p_assignments) <> 'array'
     OR jsonb_array_length(p_assignments) < 1 OR jsonb_array_length(p_assignments) > 20 THEN
    RAISE EXCEPTION 'services_required';
  END IF;
  IF (SELECT count(DISTINCT value->>'serviceId') FROM jsonb_array_elements(p_assignments))
     <> jsonb_array_length(p_assignments) THEN RAISE EXCEPTION 'duplicate_services'; END IF;

  v_parallel:=EXISTS(SELECT 1 FROM jsonb_array_elements(p_assignments) x WHERE x->>'scheduleMode'='simultaneous');
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_assignments) x
    WHERE (v_parallel AND x->>'scheduleMode' IS DISTINCT FROM 'simultaneous')
      OR (NOT v_parallel AND x ? 'scheduleMode' AND x->>'scheduleMode' IS DISTINCT FROM 'sequential'))
  THEN RAISE EXCEPTION 'invalid_schedule_mode'; END IF;
  FOR v_staff_id IN
    SELECT DISTINCT (value->>'staffId')::uuid
    FROM jsonb_array_elements(p_assignments) ORDER BY 1
  LOOP
    PERFORM pg_advisory_xact_lock(hashtextextended(v_staff_id::text, 918273));
  END LOOP;

  FOR v_item, v_position IN
    SELECT value, ordinality FROM jsonb_array_elements(p_assignments) WITH ORDINALITY
  LOOP
    v_service_id := (v_item->>'serviceId')::uuid;
    v_staff_id := (v_item->>'staffId')::uuid;
    IF v_first_staff_id IS NULL THEN v_first_staff_id := v_staff_id; END IF;
    SELECT duration_min, price INTO v_duration, v_price
    FROM public.services
    WHERE id = v_service_id AND studio_id = p_studio_id AND is_active = true;
    IF v_duration IS NULL THEN RAISE EXCEPTION 'service_not_found'; END IF;
    IF v_item ? 'durationMin' THEN
      IF jsonb_typeof(v_item->'durationMin') <> 'number'
         OR (v_item->>'durationMin') !~ '^[0-9]+$' THEN
        RAISE EXCEPTION 'invalid_duration';
      END IF;
      IF (v_item->>'durationMin')::numeric < 5
         OR (v_item->>'durationMin')::numeric > v_duration THEN
        RAISE EXCEPTION 'invalid_duration';
      END IF;
      v_duration := (v_item->>'durationMin')::integer;
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM public.staff
      WHERE id = v_staff_id AND studio_id = p_studio_id AND is_active = true
        AND COALESCE(current_status, 'online') <> 'absent'
    ) THEN RAISE EXCEPTION 'staff_unavailable'; END IF;
    IF NOT EXISTS (
      SELECT 1 FROM public.staff_services
      WHERE staff_id = v_staff_id AND service_id = v_service_id
    ) THEN RAISE EXCEPTION 'staff_service_unavailable'; END IF;
    IF v_parallel THEN
      v_lane_offset:=coalesce((v_staff_totals->>v_staff_id::text)::integer,0);
      v_cursor:=p_starts_at+make_interval(mins=>v_lane_offset);
    END IF;
    v_preview := public.preview_studio_schedule_change(
      p_studio_id, v_staff_id, v_cursor, v_duration, ARRAY[]::uuid[]
    );
    IF COALESCE((v_preview->>'hardBlocked')::boolean, false) THEN
      RAISE EXCEPTION 'schedule_hard_blocked';
    END IF;
    IF COALESCE((v_preview->>'hasConflict')::boolean, false)
       OR (v_parallel AND NOT COALESCE((v_preview->>'withinAvailability')::boolean,false)) THEN
      RAISE EXCEPTION 'slot_unavailable';
    END IF;
    IF v_parallel THEN
      v_staff_totals:=jsonb_set(v_staff_totals,ARRAY[v_staff_id::text],to_jsonb(v_lane_offset+v_duration));
      v_total_duration:=greatest(v_total_duration,v_lane_offset+v_duration);
    ELSE v_total_duration := v_total_duration+v_duration; END IF;
    v_total_price := v_total_price + v_price;
    v_cursor := v_cursor + make_interval(mins => v_duration);
  END LOOP;

  IF p_client_id IS NOT NULL OR p_client_name IS NOT NULL OR p_client_phone IS NOT NULL THEN
    RAISE EXCEPTION 'walkin_client_must_be_empty';
  END IF;
  v_client_id := NULL;

  PERFORM set_config('bellza.allow_manual_overlap', 'on', true);
  INSERT INTO public.appointments (
    studio_id, client_id, staff_id, starts_at, ends_at, status,
    total_price, total_duration_min, notes, notification_suppressed, updated_at,schedule_mode
  ) VALUES (
    p_studio_id, v_client_id, v_first_staff_id, p_starts_at,
    p_starts_at + make_interval(mins => v_total_duration), 'confirmed',
    v_total_price, v_total_duration, NULLIF(trim(COALESCE(p_notes, '')), ''), false, now(),CASE WHEN v_parallel THEN 'simultaneous' ELSE 'sequential' END
  ) RETURNING id INTO v_appointment_id;
  PERFORM set_config('bellza.allow_manual_overlap', 'off', true);

  v_cursor := p_starts_at;
  v_staff_totals:='{}'::jsonb;
  FOR v_item, v_position IN
    SELECT value, ordinality FROM jsonb_array_elements(p_assignments) WITH ORDINALITY
  LOOP
    v_service_id := (v_item->>'serviceId')::uuid;
    v_staff_id := (v_item->>'staffId')::uuid;
    SELECT duration_min, price INTO v_duration, v_price FROM public.services WHERE id = v_service_id;
    IF v_item ? 'durationMin' THEN v_duration := (v_item->>'durationMin')::integer; END IF;
    IF v_parallel THEN
      v_lane_offset:=coalesce((v_staff_totals->>v_staff_id::text)::integer,0);
      v_cursor:=p_starts_at+make_interval(mins=>v_lane_offset);
      v_staff_totals:=jsonb_set(v_staff_totals,ARRAY[v_staff_id::text],to_jsonb(v_lane_offset+v_duration));
    END IF;
    INSERT INTO public.appointment_services (
      appointment_id, service_id, is_upsell, price, duration_min,
      staff_id, starts_at, ends_at, position
    ) VALUES (
      v_appointment_id, v_service_id, false, v_price, v_duration,
      v_staff_id, v_cursor, v_cursor + make_interval(mins => v_duration), v_position - 1
    );
    v_cursor := v_cursor + make_interval(mins => v_duration);
  END LOOP;

  RETURN jsonb_build_object(
    'appointment_id', v_appointment_id, 'client_id', v_client_id,
    'starts_at', p_starts_at, 'ends_at', p_starts_at+make_interval(mins=>v_total_duration),
    'total_duration_min', v_total_duration, 'total_price', v_total_price,
    'service_count', jsonb_array_length(p_assignments)
  );
END
$function$;

CREATE OR REPLACE FUNCTION public.edit_studio_appointment(p_studio_id uuid, p_appointment_id uuid, p_starts_at timestamp with time zone, p_assignments jsonb, p_total_price numeric, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_appt public.appointments%ROWTYPE;
  v_line public.appointment_services%ROWTYPE;
  v_service public.services%ROWTYPE;
  v_item jsonb; v_lines jsonb := '[]'::jsonb; v_before_lines jsonb;
  v_staff uuid; v_duration integer; v_catalog_duration integer; v_delta integer := 0;
  v_cursor timestamptz; v_start timestamptz; v_end timestamptz;
  v_preview jsonb; v_schedule_changed boolean := false;
  v_explicit boolean; v_price numeric; v_allocated numeric := 0;
  v_weight numeric := 0; v_index integer := 0; v_count integer;
  v_parallel boolean;v_legacy_overlap boolean;v_lane_offsets jsonb:='{}';v_lane_offset integer;v_parallel_end timestamptz;
  v_old_override text := COALESCE(current_setting('bellza.allow_manual_overlap', true), 'off');
BEGIN
  IF NOT (public.can_use_studio(auth.uid(), p_studio_id) OR public.can_use_agenda_desk(auth.uid(), p_studio_id)) THEN RAISE EXCEPTION 'not_authorized'; END IF;
  SELECT * INTO v_appt FROM public.appointments
    WHERE id = p_appointment_id AND studio_id = p_studio_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'appointment_not_found'; END IF;
  IF v_appt.status IN ('cancelled','no_show','completed') THEN RAISE EXCEPTION 'appointment_not_editable'; END IF;
  IF p_starts_at IS NULL OR p_total_price IS NULL OR p_total_price < 0
     OR p_total_price > 99999999.99 OR p_total_price <> round(p_total_price,2)
     OR p_total_price::text IN ('NaN','Infinity','-Infinity') THEN RAISE EXCEPTION 'invalid_appointment_value'; END IF;
  IF p_assignments IS NULL OR jsonb_typeof(p_assignments) <> 'array' THEN RAISE EXCEPTION 'services_required'; END IF;
  SELECT count(*), COALESCE(sum(price),0), jsonb_agg(to_jsonb(s) ORDER BY position NULLS LAST,id)
    INTO v_count,v_weight,v_before_lines FROM public.appointment_services s WHERE appointment_id=v_appt.id;
  IF v_count <> jsonb_array_length(p_assignments)
    OR EXISTS (SELECT 1 FROM jsonb_array_elements(p_assignments) AS item(value)
      WHERE item.value->>'isNew' = 'true') THEN
    RETURN public.edit_studio_appointment_structure_unpaid(
      p_studio_id,p_appointment_id,p_starts_at,p_assignments,p_total_price,p_notes);
  END IF;
  IF v_count = 0 OR v_count <> jsonb_array_length(p_assignments) OR v_count > 20
    OR (SELECT count(DISTINCT value->>'lineId') FROM jsonb_array_elements(p_assignments)) <> v_count
    THEN RAISE EXCEPTION 'invalid_service_lines'; END IF;
  v_schedule_changed := p_starts_at IS DISTINCT FROM v_appt.starts_at;
  -- Lock old and new professionals in a stable order, sharing the current schedule locks.
  FOR v_staff IN
    SELECT DISTINCT id FROM (
      SELECT (value->>'staffId')::uuid id FROM jsonb_array_elements(p_assignments)
      UNION SELECT COALESCE(staff_id,v_appt.staff_id) FROM public.appointment_services WHERE appointment_id=v_appt.id
    ) ids ORDER BY id
  LOOP PERFORM pg_advisory_xact_lock(hashtextextended(v_staff::text,918273)); END LOOP;
  v_cursor := p_starts_at;v_parallel:=v_appt.schedule_mode='simultaneous';v_parallel_end:=p_starts_at;
  v_legacy_overlap:=v_appt.schedule_mode IS NULL AND EXISTS(
    SELECT 1 FROM public.appointment_services a JOIN public.appointment_services b
      ON a.appointment_id=b.appointment_id AND a.id<>b.id AND a.staff_id<>b.staff_id
     AND tstzrange(a.starts_at,a.ends_at,'[)') && tstzrange(b.starts_at,b.ends_at,'[)')
    WHERE a.appointment_id=v_appt.id AND a.starts_at IS NOT NULL AND b.starts_at IS NOT NULL);

  FOR v_item IN SELECT value FROM jsonb_array_elements(p_assignments)
    ORDER BY (SELECT position FROM public.appointment_services WHERE id=(value->>'lineId')::uuid AND appointment_id=v_appt.id) NULLS LAST,
      (SELECT starts_at FROM public.appointment_services WHERE id=(value->>'lineId')::uuid AND appointment_id=v_appt.id) NULLS LAST,
      (value->>'lineId')::uuid
  LOOP
    SELECT * INTO v_line FROM public.appointment_services
      WHERE id=(v_item->>'lineId')::uuid AND appointment_id=v_appt.id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'invalid_service_lines'; END IF;
    v_staff := (v_item->>'staffId')::uuid;
    IF v_staff IS NULL OR (v_item->>'serviceId') IS NULL THEN RAISE EXCEPTION 'services_required'; END IF;
    v_duration := CASE WHEN v_count=1 AND v_line.service_id=(v_item->>'serviceId')::uuid
      THEN round(EXTRACT(EPOCH FROM (v_appt.ends_at-v_appt.starts_at))/60)::integer ELSE v_line.duration_min END;
    IF v_line.service_id IS DISTINCT FROM (v_item->>'serviceId')::uuid THEN
      SELECT * INTO v_service FROM public.services WHERE id=(v_item->>'serviceId')::uuid AND studio_id=p_studio_id AND is_active;
      IF NOT FOUND THEN RAISE EXCEPTION 'service_not_found'; END IF;
      v_duration := v_service.duration_min;
    END IF;
    IF v_item ? 'durationMin' THEN
      SELECT duration_min INTO v_catalog_duration FROM public.services
        WHERE id=(v_item->>'serviceId')::uuid AND studio_id=p_studio_id;
      IF v_catalog_duration IS NULL THEN RAISE EXCEPTION 'service_not_found'; END IF;
      IF jsonb_typeof(v_item->'durationMin') <> 'number'
         OR (v_item->>'durationMin') !~ '^[0-9]+$' THEN
        RAISE EXCEPTION 'invalid_duration';
      END IF;
      IF (v_item->>'durationMin')::numeric < 5
         OR (v_item->>'durationMin')::numeric > v_catalog_duration THEN
        RAISE EXCEPTION 'invalid_duration';
      END IF;
      v_duration := (v_item->>'durationMin')::integer;
    END IF;
    IF v_duration IS DISTINCT FROM (CASE WHEN v_count=1 THEN
      round(EXTRACT(EPOCH FROM (v_appt.ends_at-v_appt.starts_at))/60)::integer
      ELSE v_line.duration_min END) THEN
      v_schedule_changed := true;
    END IF;
    IF v_staff IS DISTINCT FROM COALESCE(v_line.staff_id,v_appt.staff_id)
       OR v_line.service_id IS DISTINCT FROM (v_item->>'serviceId')::uuid THEN
      v_schedule_changed := true;
    END IF;
    IF v_parallel THEN
      v_lane_offset:=coalesce((v_lane_offsets->>v_staff::text)::integer,0);
      v_start:=p_starts_at+make_interval(mins=>v_lane_offset);
      v_end:=v_start+make_interval(mins=>v_duration);
      v_lane_offsets:=jsonb_set(v_lane_offsets,ARRAY[v_staff::text],to_jsonb(v_lane_offset+v_duration));
      v_parallel_end:=greatest(v_parallel_end,v_end);
    ELSIF v_legacy_overlap THEN
      IF v_duration IS DISTINCT FROM v_line.duration_min OR
         v_staff IS DISTINCT FROM coalesce(v_line.staff_id,v_appt.staff_id) OR
         v_line.service_id IS DISTINCT FROM (v_item->>'serviceId')::uuid THEN
         RAISE EXCEPTION 'invalid_service_segments';
      END IF;
      v_start:=p_starts_at+(v_line.starts_at-v_appt.starts_at);
      v_end:=v_start+make_interval(mins=>v_duration);
    ELSE
    v_start := CASE WHEN v_line.starts_at IS NOT NULL
      THEN p_starts_at+(v_line.starts_at-v_appt.starts_at)+make_interval(mins=>v_delta) ELSE v_cursor END;
    v_end := v_start+make_interval(mins=>v_duration);
    END IF;
    v_delta := v_delta + v_duration - CASE WHEN v_count=1 THEN round(EXTRACT(EPOCH FROM (v_appt.ends_at-v_appt.starts_at))/60)::integer ELSE v_line.duration_min END;
    v_cursor := v_end;
    v_lines := v_lines || jsonb_build_array(jsonb_build_object('id',v_line.id,'serviceId',v_item->>'serviceId',
      'staffId',v_staff,'startsAt',v_start,'endsAt',v_end,'duration',v_duration,'price',v_line.price,
      'explicit',v_line.staff_id IS NOT NULL,'position',v_line.position));
  END LOOP;
  IF v_schedule_changed THEN
    FOR v_item IN SELECT value FROM jsonb_array_elements(v_lines)
    LOOP
      v_staff := (v_item->>'staffId')::uuid;
      IF NOT EXISTS (SELECT 1 FROM public.staff WHERE id=v_staff AND studio_id=p_studio_id AND is_active
        AND COALESCE(current_status,'online') <> 'absent') THEN RAISE EXCEPTION 'staff_unavailable'; END IF;
      IF NOT EXISTS (SELECT 1 FROM public.staff_services WHERE staff_id=v_staff AND service_id=(v_item->>'serviceId')::uuid)
        THEN RAISE EXCEPTION 'staff_service_unavailable'; END IF;
      v_preview := public.preview_studio_schedule_change(p_studio_id,v_staff,(v_item->>'startsAt')::timestamptz,
        (v_item->>'duration')::integer,ARRAY[v_appt.id]);
      IF COALESCE((v_preview->>'hardBlocked')::boolean,false) THEN RAISE EXCEPTION 'schedule_hard_blocked'; END IF;
      IF COALESCE((v_preview->>'hasConflict')::boolean,false)
        OR (NOT COALESCE((v_preview->>'withinAvailability')::boolean,false) AND NOT v_appt.is_manual_fit)
        THEN RAISE EXCEPTION 'slot_unavailable'; END IF;
    END LOOP;
    -- Keep every line ID. Clear the explicit segment shape only inside this transaction,
    -- then let the existing segment trigger validate the final intervals.
    UPDATE public.appointment_services SET staff_id=NULL,starts_at=NULL,ends_at=NULL,position=NULL
      WHERE appointment_id=v_appt.id AND staff_id IS NOT NULL;
    PERFORM set_config('bellza.allow_manual_overlap','on',true);
    UPDATE public.appointments SET staff_id=(v_lines->0->>'staffId')::uuid, starts_at=p_starts_at,
      ends_at=CASE WHEN v_parallel THEN v_parallel_end ELSE v_appt.ends_at+(p_starts_at-v_appt.starts_at)+make_interval(mins=>v_delta) END,
      total_duration_min=CASE WHEN v_parallel THEN round(EXTRACT(EPOCH FROM(v_parallel_end-p_starts_at))/60)::integer ELSE COALESCE(v_appt.total_duration_min,round(EXTRACT(EPOCH FROM(v_appt.ends_at-v_appt.starts_at))/60)::integer)+v_delta END,
      updated_at=now() WHERE id=v_appt.id;
    PERFORM set_config('bellza.allow_manual_overlap',v_old_override,true);
  END IF;
  FOR v_item IN SELECT value FROM jsonb_array_elements(v_lines)
  LOOP
    v_index := v_index+1;
    v_price := CASE WHEN p_total_price=v_appt.total_price THEN (v_item->>'price')::numeric
      WHEN v_index=v_count THEN p_total_price-v_allocated
      WHEN v_weight>0 THEN trunc(p_total_price*(v_item->>'price')::numeric/v_weight,2)
      ELSE trunc(p_total_price/v_count,2) END;
    v_allocated := v_allocated+v_price;
    IF v_schedule_changed THEN
      v_explicit := (v_item->>'explicit')::boolean OR v_count>1;
      UPDATE public.appointment_services SET service_id=(v_item->>'serviceId')::uuid,price=v_price,
        duration_min=(v_item->>'duration')::integer,
        staff_id=CASE WHEN v_explicit THEN (v_item->>'staffId')::uuid ELSE NULL END,
        starts_at=CASE WHEN v_explicit THEN (v_item->>'startsAt')::timestamptz ELSE NULL END,
        ends_at=CASE WHEN v_explicit THEN (v_item->>'endsAt')::timestamptz ELSE NULL END,
        position=CASE WHEN v_explicit THEN COALESCE((v_item->>'position')::integer,v_index-1) ELSE NULL END
        WHERE id=(v_item->>'id')::uuid AND appointment_id=v_appt.id;
    ELSIF p_total_price IS DISTINCT FROM v_appt.total_price THEN
      UPDATE public.appointment_services SET price=v_price WHERE id=(v_item->>'id')::uuid AND appointment_id=v_appt.id;
    END IF;
  END LOOP;
  UPDATE public.appointments SET total_price=p_total_price,notes=p_notes,updated_at=now() WHERE id=v_appt.id;
  IF v_schedule_changed THEN
    INSERT INTO public.appointment_schedule_events(studio_id,appointment_id,actor_id,operation,previous_state,next_state)
      SELECT p_studio_id,v_appt.id,auth.uid(),CASE WHEN p_starts_at<>v_appt.starts_at THEN 'move' ELSE 'duration' END,
        jsonb_build_object('startsAt',v_appt.starts_at,'endsAt',v_appt.ends_at,'staffId',v_appt.staff_id,'services',v_before_lines),
        jsonb_build_object('startsAt',a.starts_at,'endsAt',a.ends_at,'staffId',a.staff_id,'services',v_lines)
      FROM public.appointments a WHERE a.id=v_appt.id;
  END IF;
  RETURN jsonb_build_object('appointment_id',v_appt.id,'updated',true);
END
$function$;

CREATE OR REPLACE FUNCTION public.edit_studio_appointment_structure_unpaid(p_studio_id uuid, p_appointment_id uuid, p_starts_at timestamp with time zone, p_assignments jsonb, p_total_price numeric, p_notes text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_appt public.appointments%ROWTYPE;
  v_existing public.appointment_services%ROWTYPE;
  v_service public.services%ROWTYPE;
  v_item jsonb;
  v_line jsonb;
  v_lines jsonb := '[]'::jsonb;
  v_before_lines jsonb;
  v_line_id uuid;
  v_service_id uuid;
  v_staff_id uuid;
  v_duration integer;
  v_count integer;
  v_index integer := 0;
  v_weight numeric := 0;
  v_allocated numeric := 0;
  v_price numeric;
  v_cursor timestamptz;
  v_parallel boolean; v_lane_offsets jsonb:='{}';v_lane_offset integer;v_parallel_end timestamptz;
  v_preview jsonb;
  v_stateful boolean;
  v_explicit boolean;
  v_is_new boolean;
  v_old_override text := COALESCE(current_setting('bellza.allow_manual_overlap', true), 'off');
BEGIN
  IF NOT (public.can_use_studio(auth.uid(), p_studio_id)
    OR public.can_use_agenda_desk(auth.uid(), p_studio_id)) THEN
    RAISE EXCEPTION 'not_authorized';
  END IF;
  SELECT * INTO v_appt FROM public.appointments
    WHERE id=p_appointment_id AND studio_id=p_studio_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'appointment_not_found'; END IF;
  IF v_appt.status <> 'confirmed' THEN RAISE EXCEPTION 'appointment_not_editable'; END IF;
  IF v_appt.schedule_mode IS NULL AND EXISTS(
    SELECT 1 FROM public.appointment_services a JOIN public.appointment_services b
      ON a.appointment_id=b.appointment_id AND a.id<>b.id AND a.staff_id<>b.staff_id
     AND tstzrange(a.starts_at,a.ends_at,'[)') && tstzrange(b.starts_at,b.ends_at,'[)')
    WHERE a.appointment_id=v_appt.id AND a.starts_at IS NOT NULL AND b.starts_at IS NOT NULL)
  THEN RAISE EXCEPTION 'invalid_service_segments'; END IF;

  IF p_starts_at IS NULL OR p_total_price IS NULL OR p_total_price < 0
    OR p_total_price > 99999999.99 OR p_total_price <> round(p_total_price,2)
    OR p_total_price::text IN ('NaN','Infinity','-Infinity') THEN
    RAISE EXCEPTION 'invalid_appointment_value';
  END IF;
  IF p_assignments IS NULL OR jsonb_typeof(p_assignments) <> 'array'
    OR jsonb_array_length(p_assignments) NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'services_required';
  END IF;
  v_count := jsonb_array_length(p_assignments);
  PERFORM 1 FROM public.appointment_services
    WHERE appointment_id=p_appointment_id FOR UPDATE;
  SELECT COALESCE(jsonb_agg(to_jsonb(line) ORDER BY position NULLS LAST,id),'[]'::jsonb)
    INTO v_before_lines FROM public.appointment_services line
    WHERE appointment_id=p_appointment_id;
  SELECT EXISTS (SELECT 1 FROM public.appointment_services
    WHERE appointment_id=p_appointment_id AND service_state IS NOT NULL) INTO v_stateful;
  IF EXISTS (SELECT 1 FROM public.appointment_services
    WHERE appointment_id=p_appointment_id AND service_state IS NOT NULL
      AND service_state <> 'confirmed') THEN
    RAISE EXCEPTION 'joint_service_state_locked';
  END IF;

  -- Any received or active payment record locks the service structure.
  IF EXISTS (SELECT 1 FROM public.payment_intents WHERE appointment_id=p_appointment_id)
    OR EXISTS (SELECT 1 FROM public.cash_register_movements
      WHERE appointment_id=p_appointment_id AND movement_type='service_payment')
    OR EXISTS (SELECT 1 FROM public.joint_payment_attempts WHERE appointment_id=p_appointment_id)
    OR EXISTS (SELECT 1 FROM public.joint_service_payment_allocations WHERE appointment_id=p_appointment_id)
    OR EXISTS (SELECT 1 FROM public.booking_payment_requests
      WHERE appointment_id=p_appointment_id AND status IN ('awaiting_payment','processing','paid')) THEN
    RAISE EXCEPTION 'received_reservation_financial_fields_locked';
  END IF;
  IF (SELECT count(DISTINCT item.value->>'lineId')
      FROM jsonb_array_elements(p_assignments) AS item(value)) <> v_count
    OR (SELECT count(DISTINCT item.value->>'serviceId')
      FROM jsonb_array_elements(p_assignments) AS item(value)) <> v_count THEN
    RAISE EXCEPTION 'duplicate_services';
  END IF;

  -- Reuse the existing schedule locks and preview for each sequential segment.
  FOR v_staff_id IN
    SELECT DISTINCT id FROM (
      SELECT (value->>'staffId')::uuid AS id FROM jsonb_array_elements(p_assignments)
      UNION SELECT COALESCE(staff_id,v_appt.staff_id)
        FROM public.appointment_services WHERE appointment_id=p_appointment_id
    ) staff_ids ORDER BY id
  LOOP
    PERFORM pg_advisory_xact_lock(hashtextextended(v_staff_id::text,918273));
  END LOOP;

  v_cursor := p_starts_at;v_parallel:=v_appt.schedule_mode='simultaneous';v_parallel_end:=p_starts_at;
  FOR v_item IN SELECT value FROM jsonb_array_elements(p_assignments) WITH ORDINALITY AS items(value,ordinal)
    ORDER BY ordinal
  LOOP
    v_line_id := (v_item->>'lineId')::uuid;
    v_service_id := (v_item->>'serviceId')::uuid;
    v_staff_id := (v_item->>'staffId')::uuid;
    v_is_new := COALESCE((v_item->>'isNew')::boolean,false);
    IF v_line_id IS NULL OR v_service_id IS NULL OR v_staff_id IS NULL THEN
      RAISE EXCEPTION 'services_required';
    END IF;
    SELECT * INTO v_existing FROM public.appointment_services WHERE id=v_line_id;
    IF v_is_new THEN
      IF FOUND THEN RAISE EXCEPTION 'invalid_service_lines'; END IF;
    ELSIF NOT FOUND OR v_existing.appointment_id <> p_appointment_id THEN
      RAISE EXCEPTION 'invalid_service_lines';
    END IF;
    SELECT * INTO v_service FROM public.services
      WHERE id=v_service_id AND studio_id=p_studio_id AND is_active;
    IF NOT FOUND THEN RAISE EXCEPTION 'service_not_found'; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.staff WHERE id=v_staff_id
      AND studio_id=p_studio_id AND is_active
      AND COALESCE(current_status,'online') <> 'absent') THEN
      RAISE EXCEPTION 'staff_unavailable';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.staff_services
      WHERE staff_id=v_staff_id AND service_id=v_service_id) THEN
      RAISE EXCEPTION 'staff_service_unavailable';
    END IF;
    v_duration := CASE WHEN NOT v_is_new AND v_existing.service_id=v_service_id
      THEN v_existing.duration_min ELSE v_service.duration_min END;
    IF v_item ? 'durationMin' THEN
      IF jsonb_typeof(v_item->'durationMin') <> 'number'
        OR (v_item->>'durationMin') !~ '^[0-9]+$' THEN
        RAISE EXCEPTION 'invalid_duration';
      END IF;
      v_duration := (v_item->>'durationMin')::integer;
    END IF;
    IF v_duration NOT BETWEEN 5 AND v_service.duration_min THEN
      RAISE EXCEPTION 'invalid_duration';
    END IF;
    IF v_parallel THEN
      v_lane_offset:=coalesce((v_lane_offsets->>v_staff_id::text)::integer,0);
      v_cursor:=p_starts_at+make_interval(mins=>v_lane_offset);
      v_lane_offsets:=jsonb_set(v_lane_offsets,ARRAY[v_staff_id::text],to_jsonb(v_lane_offset+v_duration));
      v_parallel_end:=greatest(v_parallel_end,v_cursor+make_interval(mins=>v_duration));
    END IF;
    v_preview := public.preview_studio_schedule_change(
      p_studio_id,v_staff_id,v_cursor,v_duration,ARRAY[p_appointment_id]);
    IF COALESCE((v_preview->>'hardBlocked')::boolean,false) THEN
      RAISE EXCEPTION 'schedule_hard_blocked';
    END IF;
    IF COALESCE((v_preview->>'hasConflict')::boolean,false)
      OR (NOT COALESCE((v_preview->>'withinAvailability')::boolean,false)
        AND NOT v_appt.is_manual_fit) THEN
      RAISE EXCEPTION 'slot_unavailable';
    END IF;
    v_weight := v_weight + v_service.price;
    v_explicit := v_count > 1 OR v_stateful
      OR (NOT v_is_new AND v_existing.staff_id IS NOT NULL);
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'id',v_line_id,'serviceId',v_service_id,'staffId',v_staff_id,
      'startsAt',v_cursor,'endsAt',v_cursor+make_interval(mins=>v_duration),
      'duration',v_duration,'weightPrice',v_service.price,
      'isNew',v_is_new,'explicit',v_explicit));
    v_cursor := v_cursor + make_interval(mins=>v_duration);
  END LOOP;

  IF v_parallel THEN v_cursor:=v_parallel_end; END IF;
  UPDATE public.appointment_services SET staff_id=NULL,starts_at=NULL,ends_at=NULL,position=NULL
    WHERE appointment_id=p_appointment_id AND staff_id IS NOT NULL;
  DELETE FROM public.appointment_services WHERE appointment_id=p_appointment_id
    AND id NOT IN (SELECT (item.value->>'id')::uuid
      FROM jsonb_array_elements(v_lines) AS item(value)
      WHERE NOT (item.value->>'isNew')::boolean);
  PERFORM set_config('bellza.allow_manual_overlap','on',true);
  UPDATE public.appointments SET
    staff_id=(v_lines->0->>'staffId')::uuid,
    starts_at=p_starts_at, ends_at=v_cursor,
    total_duration_min=round(EXTRACT(EPOCH FROM (v_cursor-p_starts_at))/60)::integer,
    total_price=p_total_price, notes=p_notes, updated_at=now()
    WHERE id=p_appointment_id;

  FOR v_line IN SELECT value FROM jsonb_array_elements(v_lines) WITH ORDINALITY AS lines(value,ordinal)
    ORDER BY ordinal
  LOOP
    v_index := v_index+1;
    v_price := CASE WHEN v_index=v_count THEN p_total_price-v_allocated
      WHEN v_weight>0 THEN trunc(p_total_price*(v_line->>'weightPrice')::numeric/v_weight,2)
      ELSE trunc(p_total_price/v_count,2) END;
    v_allocated := v_allocated+v_price;
    v_explicit := (v_line->>'explicit')::boolean;
    IF (v_line->>'isNew')::boolean THEN
      INSERT INTO public.appointment_services
        (id,appointment_id,service_id,is_upsell,price,duration_min,
          staff_id,starts_at,ends_at,position,service_state)
      VALUES ((v_line->>'id')::uuid,p_appointment_id,(v_line->>'serviceId')::uuid,
        false,v_price,(v_line->>'duration')::integer,
        CASE WHEN v_explicit THEN (v_line->>'staffId')::uuid ELSE NULL END,
        CASE WHEN v_explicit THEN (v_line->>'startsAt')::timestamptz ELSE NULL END,
        CASE WHEN v_explicit THEN (v_line->>'endsAt')::timestamptz ELSE NULL END,
        CASE WHEN v_explicit THEN v_index-1 ELSE NULL END,
        CASE WHEN v_stateful THEN 'confirmed' ELSE NULL END);
    ELSE
      UPDATE public.appointment_services SET
        service_id=(v_line->>'serviceId')::uuid,price=v_price,
        duration_min=(v_line->>'duration')::integer,
        staff_id=CASE WHEN v_explicit THEN (v_line->>'staffId')::uuid ELSE NULL END,
        starts_at=CASE WHEN v_explicit THEN (v_line->>'startsAt')::timestamptz ELSE NULL END,
        ends_at=CASE WHEN v_explicit THEN (v_line->>'endsAt')::timestamptz ELSE NULL END,
        position=CASE WHEN v_explicit THEN v_index-1 ELSE NULL END
      WHERE id=(v_line->>'id')::uuid AND appointment_id=p_appointment_id;
    END IF;
  END LOOP;
  PERFORM set_config('bellza.allow_manual_overlap',v_old_override,true);
  INSERT INTO public.appointment_schedule_events
    (studio_id,appointment_id,actor_id,operation,previous_state,next_state)
  VALUES (p_studio_id,p_appointment_id,auth.uid(),'duration',
    jsonb_build_object('startsAt',v_appt.starts_at,'endsAt',v_appt.ends_at,
      'staffId',v_appt.staff_id,'services',v_before_lines),
    jsonb_build_object('startsAt',p_starts_at,'endsAt',v_cursor,
      'staffId',(v_lines->0->>'staffId')::uuid,'services',v_lines));
  RETURN jsonb_build_object('appointment_id',p_appointment_id,'updated',true);
END
$function$;

CREATE OR REPLACE FUNCTION public.move_studio_appointment_stage2(p_studio_id uuid, p_appointment_id uuid, p_starts_at timestamp with time zone, p_assignments jsonb, p_actor_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_appt public.appointments%ROWTYPE;
  v_line public.appointment_services%ROWTYPE;
  v_item jsonb;
  v_lines jsonb := '[]'::jsonb;
  v_before_lines jsonb;
  v_preview jsonb;
  v_conflicts jsonb := '[]'::jsonb;
  v_staff uuid;
  v_first_staff uuid;
  v_duration integer;
  v_old_duration integer;
  v_buffer integer;
  v_count integer;
  v_delta interval := interval '0 minutes';
  v_parallel boolean;
  v_legacy_overlap boolean;
  v_staff_ends jsonb:='{}';
  v_lane_offset integer;
  v_parallel_end timestamptz;
  v_start timestamptz;
  v_end timestamptz;
  v_last_end timestamptz;
  v_new_end timestamptz;
  v_duration_changed boolean := false;
  v_staff_changed boolean := false;
  v_has_conflict boolean := false;
  v_outside boolean := false;
  v_auto_fit_before boolean := false;
  v_auto_fit_after boolean := false;
  v_manual_fit_after boolean;
  v_privileged boolean;
  v_actor_staff uuid;
  v_changed boolean;
  v_old_override text := coalesce(current_setting('bellza.allow_manual_overlap', true), 'off');
BEGIN
  IF auth.role() <> 'service_role' THEN RAISE EXCEPTION 'not_authorized'; END IF;
  IF p_studio_id IS NULL OR p_appointment_id IS NULL OR p_actor_id IS NULL
    OR p_starts_at IS NULL OR p_assignments IS NULL
    OR jsonb_typeof(p_assignments) <> 'array'
    OR jsonb_array_length(p_assignments) NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'invalid_schedule_change';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.user_roles
    WHERE user_id=p_actor_id AND studio_id=p_studio_id
      AND role IN ('saas_owner','studio_owner','manager','staff','desk_staff')) THEN
    RAISE EXCEPTION 'not_authorized';
  END IF;
  SELECT EXISTS (SELECT 1 FROM public.user_roles
    WHERE user_id=p_actor_id AND studio_id=p_studio_id
      AND role IN ('saas_owner','studio_owner','manager')) INTO v_privileged;
  IF NOT v_privileged THEN
    SELECT id INTO v_actor_staff FROM public.staff
      WHERE studio_id=p_studio_id AND user_id=p_actor_id AND is_active
      ORDER BY id LIMIT 1;
    IF v_actor_staff IS NULL THEN RAISE EXCEPTION 'not_authorized'; END IF;
  END IF;
  -- Share the lock order with the published agenda RPCs.
  PERFORM pg_advisory_xact_lock(hashtextextended(p_studio_id::text,726354));
  SELECT * INTO v_appt FROM public.appointments
    WHERE id=p_appointment_id AND studio_id=p_studio_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'appointment_not_found'; END IF;
  IF v_appt.status::text <> 'confirmed' THEN RAISE EXCEPTION 'appointment_not_editable'; END IF;
  SELECT count(*), jsonb_agg(to_jsonb(s) ORDER BY position NULLS LAST,starts_at NULLS LAST,id)
    INTO v_count,v_before_lines FROM public.appointment_services s
    WHERE appointment_id=p_appointment_id;
  IF v_count <> jsonb_array_length(p_assignments)
    OR (SELECT count(DISTINCT value->>'lineId') FROM jsonb_array_elements(p_assignments)) <> v_count
    OR EXISTS (SELECT 1 FROM jsonb_array_elements(p_assignments) AS item(value)
      WHERE NOT EXISTS (SELECT 1 FROM public.appointment_services s
        WHERE s.id=(item.value->>'lineId')::uuid AND s.appointment_id=p_appointment_id)) THEN
    RAISE EXCEPTION 'invalid_service_lines';
  END IF;
  IF EXISTS (SELECT 1 FROM public.appointment_services
    WHERE appointment_id=p_appointment_id AND service_state IS NOT NULL
      AND service_state <> 'confirmed') THEN
    RAISE EXCEPTION 'joint_service_state_locked';
  END IF;
  PERFORM 1 FROM public.appointment_services
    WHERE appointment_id=p_appointment_id FOR UPDATE;
  FOR v_staff IN SELECT DISTINCT id FROM (
    SELECT (value->>'staffId')::uuid AS id FROM jsonb_array_elements(p_assignments)
    UNION SELECT coalesce(staff_id,v_appt.staff_id) FROM public.appointment_services
      WHERE appointment_id=p_appointment_id
  ) AS staff_ids WHERE id IS NOT NULL ORDER BY id LOOP
    PERFORM pg_advisory_xact_lock(hashtextextended(v_staff::text,918273));
  END LOOP;

  v_parallel:=coalesce(v_appt.schedule_mode='simultaneous',false);
  v_legacy_overlap:=v_appt.schedule_mode IS NULL AND EXISTS(
    SELECT 1 FROM public.appointment_services a JOIN public.appointment_services b
      ON a.appointment_id=b.appointment_id AND a.id<>b.id AND a.staff_id<>b.staff_id
      AND tstzrange(a.starts_at,a.ends_at,'[)') && tstzrange(b.starts_at,b.ends_at,'[)')
    WHERE a.appointment_id=p_appointment_id AND a.starts_at IS NOT NULL AND b.starts_at IS NOT NULL);
  v_parallel_end:=p_starts_at;
  FOR v_line IN SELECT * FROM public.appointment_services
    WHERE appointment_id=p_appointment_id
    ORDER BY position NULLS LAST, starts_at NULLS LAST, id LOOP
    SELECT value INTO v_item FROM jsonb_array_elements(p_assignments) AS item(value)
      WHERE item.value->>'lineId'=v_line.id::text;
    v_staff := (v_item->>'staffId')::uuid;
    IF v_staff IS NULL OR jsonb_typeof(v_item->'durationMin') <> 'number'
      OR (v_item->>'durationMin') !~ '^[0-9]+$' THEN
      RAISE EXCEPTION 'invalid_schedule_change';
    END IF;
    v_duration := (v_item->>'durationMin')::integer;
    IF v_duration NOT BETWEEN 5 AND 720 THEN RAISE EXCEPTION 'invalid_duration'; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.staff
      WHERE id=v_staff AND studio_id=p_studio_id AND is_active
        AND coalesce(current_status,'online') <> 'absent') THEN
      RAISE EXCEPTION 'staff_unavailable';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.staff_services
      WHERE staff_id=v_staff AND service_id=v_line.service_id) THEN
      RAISE EXCEPTION 'staff_service_unavailable';
    END IF;
    v_old_duration := CASE WHEN v_count=1 THEN
      round(extract(epoch FROM (v_appt.ends_at-v_appt.starts_at))/60)::integer
      ELSE v_line.duration_min END;
    v_buffer := CASE WHEN v_count>1 AND v_line.starts_at IS NOT NULL
      AND v_line.ends_at IS NOT NULL THEN
      round(extract(epoch FROM (v_line.ends_at-v_line.starts_at))/60)::integer-v_line.duration_min
      ELSE 0 END;
    IF v_buffer < 0 THEN RAISE EXCEPTION 'invalid_service_segments'; END IF;
    v_duration_changed := v_duration_changed OR v_duration <> v_old_duration;
    v_staff_changed := v_staff_changed OR v_staff IS DISTINCT FROM coalesce(v_line.staff_id,v_appt.staff_id);
    IF v_parallel THEN
      v_lane_offset:=coalesce((v_staff_ends->>v_staff::text)::integer,0);
      v_start:=p_starts_at+make_interval(mins=>v_lane_offset);
      v_end:=v_start+make_interval(mins=>v_duration+v_buffer);
      v_staff_ends:=jsonb_set(v_staff_ends,ARRAY[v_staff::text],to_jsonb(v_lane_offset+v_duration+v_buffer));
      v_parallel_end:=greatest(v_parallel_end,v_end);
    ELSIF v_legacy_overlap THEN
      IF v_duration_changed OR v_staff_changed THEN RAISE EXCEPTION 'invalid_service_segments'; END IF;
      v_start:=p_starts_at+(v_line.starts_at-v_appt.starts_at);
      v_end:=v_start+make_interval(mins=>v_duration+v_buffer);
      IF EXISTS(SELECT 1 FROM jsonb_array_elements(v_lines) x
        WHERE (x->>'staffId')::uuid=v_staff AND tstzrange((x->>'startsAt')::timestamptz,(x->>'endsAt')::timestamptz,'[)') &&
             tstzrange(v_start,v_end,'[)')) THEN RAISE EXCEPTION 'joint_service_segments_overlap'; END IF;
      v_parallel_end:=greatest(v_parallel_end,v_end);
    ELSE
    v_start := CASE WHEN v_line.starts_at IS NOT NULL THEN
      p_starts_at + (v_line.starts_at-v_appt.starts_at) + v_delta
      ELSE coalesce(v_last_end,p_starts_at) END;
    v_end := v_start + make_interval(mins=>v_duration+v_buffer);
    IF v_last_end IS NOT NULL AND v_start < v_last_end THEN
      RAISE EXCEPTION 'joint_service_segments_overlap';
    END IF;
    END IF;
    v_delta := v_delta + make_interval(mins=>v_duration-v_old_duration);
    v_last_end := v_end;
    IF v_first_staff IS NULL THEN v_first_staff := v_staff; END IF;
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'id',v_line.id,'staffId',v_staff,'startsAt',v_start,'endsAt',v_end,
      'durationMin',v_duration,'explicit',v_line.staff_id IS NOT NULL,
      'position',v_line.position,
      'studioCommission',v_line.studio_commission_percent_snapshot,
      'professionalCommission',v_line.professional_commission_percent_snapshot));
  END LOOP;
  v_new_end := CASE WHEN v_parallel THEN v_parallel_end
   ELSE v_appt.ends_at + (p_starts_at-v_appt.starts_at) + v_delta END;
  IF v_last_end IS NULL OR v_new_end < v_last_end OR v_new_end <= p_starts_at
    OR v_new_end > p_starts_at + interval '1440 minutes' THEN
    RAISE EXCEPTION 'invalid_duration';
  END IF;
  IF v_staff_changed AND (
    EXISTS (SELECT 1 FROM public.payment_intents WHERE appointment_id=p_appointment_id)
    OR EXISTS (SELECT 1 FROM public.cash_register_movements WHERE appointment_id=p_appointment_id)
    OR EXISTS (SELECT 1 FROM public.booking_payment_requests
      WHERE appointment_id=p_appointment_id AND status IN ('awaiting_payment','processing','paid'))
  ) THEN RAISE EXCEPTION 'received_reservation_financial_fields_locked'; END IF;

  -- Recheck every segment inside the transaction; the client preview is advisory.
  FOR v_item IN SELECT value FROM jsonb_array_elements(v_lines) AS item(value) LOOP
    v_preview := public.preview_studio_schedule_change(
      p_studio_id,(v_item->>'staffId')::uuid,(v_item->>'startsAt')::timestamptz,
      round(extract(epoch FROM ((v_item->>'endsAt')::timestamptz-
        (v_item->>'startsAt')::timestamptz))/60)::integer,ARRAY[p_appointment_id]);
    IF coalesce((v_preview->>'hardBlocked')::boolean,false) THEN
      RAISE EXCEPTION 'schedule_hard_blocked';
    END IF;
    v_has_conflict := v_has_conflict OR coalesce((v_preview->>'hasConflict')::boolean,false);
    v_outside := v_outside OR NOT coalesce((v_preview->>'withinAvailability')::boolean,false);
    v_conflicts := v_conflicts || coalesce(v_preview->'conflicts','[]'::jsonb);
  END LOOP;
  SELECT coalesce((next_state->>'manualFitAuto')::boolean,false)
    INTO v_auto_fit_before FROM public.appointment_schedule_events
    WHERE studio_id=p_studio_id AND appointment_id=p_appointment_id
    ORDER BY created_at DESC LIMIT 1;
  v_auto_fit_before := coalesce(v_auto_fit_before,false);
  v_auto_fit_after := (v_has_conflict OR v_outside)
    AND (NOT coalesce(v_appt.is_manual_fit,false) OR v_auto_fit_before);
  v_manual_fit_after := v_has_conflict OR v_outside OR
    (coalesce(v_appt.is_manual_fit,false) AND NOT v_auto_fit_before);
  -- A professional may edit their own free schedule. Exceptions and staff
  -- transfers require the studio owner or manager, as in the owner drag flow.
  IF NOT v_privileged AND (v_has_conflict OR v_outside OR v_staff_changed OR
    v_appt.staff_id IS DISTINCT FROM v_actor_staff OR
    EXISTS (SELECT 1 FROM public.appointment_services s
      WHERE s.appointment_id=p_appointment_id
        AND coalesce(s.staff_id,v_appt.staff_id) IS DISTINCT FROM v_actor_staff)) THEN
    RAISE EXCEPTION 'not_authorized';
  END IF;
  v_changed := p_starts_at IS DISTINCT FROM v_appt.starts_at
    OR v_new_end IS DISTINCT FROM v_appt.ends_at OR v_staff_changed OR v_duration_changed
    OR v_manual_fit_after IS DISTINCT FROM coalesce(v_appt.is_manual_fit,false);
  IF NOT v_changed THEN
    RETURN jsonb_build_object('appointmentId',p_appointment_id,'startsAt',v_appt.starts_at,
      'endsAt',v_appt.ends_at,'durationMin',v_appt.total_duration_min,
      'isManualFit',v_appt.is_manual_fit,'changed',false,'shouldNotify',false,
      'conflicts',v_conflicts,'services',v_lines);
  END IF;

  -- Detach explicit segments only for this transaction. Never change service ID,
  -- price or any financial row; restore commission snapshots after staff triggers.
  UPDATE public.appointment_services SET staff_id=NULL,starts_at=NULL,ends_at=NULL,position=NULL
    WHERE appointment_id=p_appointment_id AND staff_id IS NOT NULL;
  PERFORM set_config('bellza.allow_manual_overlap','on',true);
  IF v_first_staff IS DISTINCT FROM v_appt.staff_id THEN
    UPDATE public.appointments SET staff_id=v_first_staff,starts_at=p_starts_at,ends_at=v_new_end,
      total_duration_min=round(extract(epoch FROM (v_new_end-p_starts_at))/60)::integer,
      duration_overridden=coalesce(duration_overridden,false) OR v_duration_changed,
      is_manual_fit=v_manual_fit_after,updated_at=now()
      WHERE id=p_appointment_id AND studio_id=p_studio_id;
    -- A staff reassignment fires the published commission trigger. Keep the
    -- reservation's recorded snapshot; the line snapshots are restored below.
    UPDATE public.appointments SET
      studio_commission_percent_snapshot=v_appt.studio_commission_percent_snapshot
      WHERE id=p_appointment_id AND studio_id=p_studio_id
        AND studio_commission_percent_snapshot IS DISTINCT FROM
          v_appt.studio_commission_percent_snapshot;
  ELSE
    -- Omitting staff_id avoids firing that trigger on a pure time/duration edit.
    UPDATE public.appointments SET starts_at=p_starts_at,ends_at=v_new_end,
      total_duration_min=round(extract(epoch FROM (v_new_end-p_starts_at))/60)::integer,
      duration_overridden=coalesce(duration_overridden,false) OR v_duration_changed,
      is_manual_fit=v_manual_fit_after,updated_at=now()
      WHERE id=p_appointment_id AND studio_id=p_studio_id;
  END IF;
  FOR v_item IN SELECT value FROM jsonb_array_elements(v_lines) AS item(value) LOOP
    UPDATE public.appointment_services SET
      duration_min=(v_item->>'durationMin')::integer,
      staff_id=CASE WHEN (v_item->>'explicit')::boolean OR v_count>1
        THEN (v_item->>'staffId')::uuid ELSE NULL END,
      starts_at=CASE WHEN (v_item->>'explicit')::boolean OR v_count>1
        THEN (v_item->>'startsAt')::timestamptz ELSE NULL END,
      ends_at=CASE WHEN (v_item->>'explicit')::boolean OR v_count>1
        THEN (v_item->>'endsAt')::timestamptz ELSE NULL END,
      position=CASE WHEN (v_item->>'explicit')::boolean OR v_count>1
        THEN (v_item->>'position')::integer ELSE NULL END
      WHERE id=(v_item->>'id')::uuid AND appointment_id=p_appointment_id;
    UPDATE public.appointment_services SET
      studio_commission_percent_snapshot=(v_item->>'studioCommission')::numeric,
      professional_commission_percent_snapshot=(v_item->>'professionalCommission')::numeric
      WHERE id=(v_item->>'id')::uuid AND appointment_id=p_appointment_id;
  END LOOP;
  PERFORM set_config('bellza.allow_manual_overlap',v_old_override,true);
  IF EXISTS (SELECT 1 FROM public.appointment_services s
    JOIN jsonb_array_elements(v_lines) AS item(value) ON s.id=(item.value->>'id')::uuid
    WHERE s.appointment_id=p_appointment_id AND (
      s.studio_commission_percent_snapshot IS DISTINCT FROM (item.value->>'studioCommission')::numeric
      OR s.professional_commission_percent_snapshot IS DISTINCT FROM (item.value->>'professionalCommission')::numeric
    )) THEN RAISE EXCEPTION 'commission_snapshot_changed'; END IF;
  IF EXISTS (SELECT 1 FROM public.appointments a
    WHERE a.id=p_appointment_id AND a.studio_id=p_studio_id
      AND a.studio_commission_percent_snapshot IS DISTINCT FROM
        v_appt.studio_commission_percent_snapshot) THEN
    RAISE EXCEPTION 'commission_snapshot_changed';
  END IF;
  INSERT INTO public.appointment_schedule_events
    (studio_id,appointment_id,actor_id,operation,previous_state,next_state)
  VALUES (p_studio_id,p_appointment_id,p_actor_id,
    CASE WHEN p_starts_at IS DISTINCT FROM v_appt.starts_at OR v_staff_changed THEN 'move' ELSE 'duration' END,
    jsonb_build_object('startsAt',v_appt.starts_at,'endsAt',v_appt.ends_at,
      'durationMin',v_appt.total_duration_min,'staffId',v_appt.staff_id,
      'isManualFit',v_appt.is_manual_fit,'manualFitAuto',v_auto_fit_before,
      'services',v_before_lines),
    jsonb_build_object('startsAt',p_starts_at,'endsAt',v_new_end,
      'durationMin',round(extract(epoch FROM (v_new_end-p_starts_at))/60)::integer,
      'staffId',v_first_staff,'isManualFit',v_manual_fit_after,
      'manualFitAuto',v_auto_fit_after,'services',v_lines));
  RETURN jsonb_build_object('appointmentId',p_appointment_id,'startsAt',p_starts_at,
    'endsAt',v_new_end,
    'durationMin',round(extract(epoch FROM (v_new_end-p_starts_at))/60)::integer,
    'isManualFit',v_manual_fit_after,'changed',true,
    'shouldNotify',p_starts_at IS DISTINCT FROM v_appt.starts_at OR v_staff_changed,
    'conflicts',v_conflicts,'services',v_lines,
    'autoFitCreated',v_auto_fit_after AND NOT coalesce(v_appt.is_manual_fit,false));
END
$function$;

CREATE OR REPLACE FUNCTION public.move_studio_appointment_stage2(p_studio_id uuid, p_appointment_id uuid, p_starts_at timestamp with time zone, p_assignments jsonb, p_actor_id uuid, p_manual_fit boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_appt public.appointments%ROWTYPE;
  v_line public.appointment_services%ROWTYPE;
  v_item jsonb;
  v_lines jsonb := '[]'::jsonb;
  v_before_lines jsonb;
  v_preview jsonb;
  v_conflicts jsonb := '[]'::jsonb;
  v_staff uuid;
  v_first_staff uuid;
  v_duration integer;
  v_old_duration integer;
  v_buffer integer;
  v_count integer;
  v_delta interval := interval '0 minutes';
  v_parallel boolean;
  v_legacy_overlap boolean;
  v_staff_ends jsonb:='{}';
  v_lane_offset integer;
  v_parallel_end timestamptz;
  v_start timestamptz;
  v_end timestamptz;
  v_last_end timestamptz;
  v_new_end timestamptz;
  v_duration_changed boolean := false;
  v_staff_changed boolean := false;
  v_has_conflict boolean := false;
  v_outside boolean := false;
  v_hard_blocked boolean := false;
  v_auto_fit_before boolean := false;
  v_auto_fit_after boolean := false;
  v_manual_fit_after boolean;
  v_privileged boolean;
  v_actor_staff uuid;
  v_changed boolean;
  v_old_override text := coalesce(current_setting('bellza.allow_manual_overlap', true), 'off');
BEGIN
  IF auth.role() <> 'service_role' THEN RAISE EXCEPTION 'not_authorized'; END IF;
  IF p_studio_id IS NULL OR p_appointment_id IS NULL OR p_actor_id IS NULL
    OR p_starts_at IS NULL OR p_assignments IS NULL
    OR jsonb_typeof(p_assignments) <> 'array'
    OR jsonb_array_length(p_assignments) NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'invalid_schedule_change';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.user_roles
    WHERE user_id=p_actor_id AND studio_id=p_studio_id
      AND role IN ('saas_owner','studio_owner','manager','staff','desk_staff')) THEN
    RAISE EXCEPTION 'not_authorized';
  END IF;
  SELECT EXISTS (SELECT 1 FROM public.user_roles
    WHERE user_id=p_actor_id AND studio_id=p_studio_id
      AND role IN ('saas_owner','studio_owner','manager')) INTO v_privileged;
  IF p_manual_fit IS NOT NULL AND NOT v_privileged THEN
    RAISE EXCEPTION 'not_authorized';
  END IF;
  IF NOT v_privileged THEN
    SELECT id INTO v_actor_staff FROM public.staff
      WHERE studio_id=p_studio_id AND user_id=p_actor_id AND is_active
      ORDER BY id LIMIT 1;
    IF v_actor_staff IS NULL THEN RAISE EXCEPTION 'not_authorized'; END IF;
  END IF;
  -- Share the lock order with the published agenda RPCs.
  PERFORM pg_advisory_xact_lock(hashtextextended(p_studio_id::text,726354));
  SELECT * INTO v_appt FROM public.appointments
    WHERE id=p_appointment_id AND studio_id=p_studio_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'appointment_not_found'; END IF;
  IF v_appt.status::text <> 'confirmed' THEN RAISE EXCEPTION 'appointment_not_editable'; END IF;
  SELECT count(*), jsonb_agg(to_jsonb(s) ORDER BY position NULLS LAST,starts_at NULLS LAST,id)
    INTO v_count,v_before_lines FROM public.appointment_services s
    WHERE appointment_id=p_appointment_id;
  IF v_count <> jsonb_array_length(p_assignments)
    OR (SELECT count(DISTINCT value->>'lineId') FROM jsonb_array_elements(p_assignments)) <> v_count
    OR EXISTS (SELECT 1 FROM jsonb_array_elements(p_assignments) AS item(value)
      WHERE NOT EXISTS (SELECT 1 FROM public.appointment_services s
        WHERE s.id=(item.value->>'lineId')::uuid AND s.appointment_id=p_appointment_id)) THEN
    RAISE EXCEPTION 'invalid_service_lines';
  END IF;
  IF EXISTS (SELECT 1 FROM public.appointment_services
    WHERE appointment_id=p_appointment_id AND service_state IS NOT NULL
      AND service_state <> 'confirmed') THEN
    RAISE EXCEPTION 'joint_service_state_locked';
  END IF;
  PERFORM 1 FROM public.appointment_services
    WHERE appointment_id=p_appointment_id FOR UPDATE;
  FOR v_staff IN SELECT DISTINCT id FROM (
    SELECT (value->>'staffId')::uuid AS id FROM jsonb_array_elements(p_assignments)
    UNION SELECT coalesce(staff_id,v_appt.staff_id) FROM public.appointment_services
      WHERE appointment_id=p_appointment_id
  ) AS staff_ids WHERE id IS NOT NULL ORDER BY id LOOP
    PERFORM pg_advisory_xact_lock(hashtextextended(v_staff::text,918273));
  END LOOP;

  v_parallel:=coalesce(v_appt.schedule_mode='simultaneous',false);
  v_legacy_overlap:=v_appt.schedule_mode IS NULL AND EXISTS(
    SELECT 1 FROM public.appointment_services a JOIN public.appointment_services b
      ON a.appointment_id=b.appointment_id AND a.id<>b.id AND a.staff_id<>b.staff_id
      AND tstzrange(a.starts_at,a.ends_at,'[)') && tstzrange(b.starts_at,b.ends_at,'[)')
    WHERE a.appointment_id=p_appointment_id AND a.starts_at IS NOT NULL AND b.starts_at IS NOT NULL);
  v_parallel_end:=p_starts_at;
  FOR v_line IN SELECT * FROM public.appointment_services
    WHERE appointment_id=p_appointment_id
    ORDER BY position NULLS LAST, starts_at NULLS LAST, id LOOP
    SELECT value INTO v_item FROM jsonb_array_elements(p_assignments) AS item(value)
      WHERE item.value->>'lineId'=v_line.id::text;
    v_staff := (v_item->>'staffId')::uuid;
    IF v_staff IS NULL OR jsonb_typeof(v_item->'durationMin') <> 'number'
      OR (v_item->>'durationMin') !~ '^[0-9]+$' THEN
      RAISE EXCEPTION 'invalid_schedule_change';
    END IF;
    v_duration := (v_item->>'durationMin')::integer;
    IF v_duration NOT BETWEEN 5 AND 720 THEN RAISE EXCEPTION 'invalid_duration'; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.staff
      WHERE id=v_staff AND studio_id=p_studio_id AND is_active
        AND coalesce(current_status,'online') <> 'absent') THEN
      RAISE EXCEPTION 'staff_unavailable';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.staff_services
      WHERE staff_id=v_staff AND service_id=v_line.service_id) THEN
      RAISE EXCEPTION 'staff_service_unavailable';
    END IF;
    v_old_duration := CASE WHEN v_count=1 THEN
      round(extract(epoch FROM (v_appt.ends_at-v_appt.starts_at))/60)::integer
      ELSE v_line.duration_min END;
    v_buffer := CASE WHEN v_count>1 AND v_line.starts_at IS NOT NULL
      AND v_line.ends_at IS NOT NULL THEN
      round(extract(epoch FROM (v_line.ends_at-v_line.starts_at))/60)::integer-v_line.duration_min
      ELSE 0 END;
    IF v_buffer < 0 THEN RAISE EXCEPTION 'invalid_service_segments'; END IF;
    v_duration_changed := v_duration_changed OR v_duration <> v_old_duration;
    v_staff_changed := v_staff_changed OR v_staff IS DISTINCT FROM coalesce(v_line.staff_id,v_appt.staff_id);
    IF v_parallel THEN
      v_lane_offset:=coalesce((v_staff_ends->>v_staff::text)::integer,0);
      v_start:=p_starts_at+make_interval(mins=>v_lane_offset);
      v_end:=v_start+make_interval(mins=>v_duration+v_buffer);
      v_staff_ends:=jsonb_set(v_staff_ends,ARRAY[v_staff::text],to_jsonb(v_lane_offset+v_duration+v_buffer));
      v_parallel_end:=greatest(v_parallel_end,v_end);
    ELSIF v_legacy_overlap THEN
      IF v_duration_changed OR v_staff_changed THEN RAISE EXCEPTION 'invalid_service_segments'; END IF;
      v_start:=p_starts_at+(v_line.starts_at-v_appt.starts_at);
      v_end:=v_start+make_interval(mins=>v_duration+v_buffer);
      IF EXISTS(SELECT 1 FROM jsonb_array_elements(v_lines) x
        WHERE (x->>'staffId')::uuid=v_staff AND tstzrange((x->>'startsAt')::timestamptz,(x->>'endsAt')::timestamptz,'[)') &&
             tstzrange(v_start,v_end,'[)')) THEN RAISE EXCEPTION 'joint_service_segments_overlap'; END IF;
      v_parallel_end:=greatest(v_parallel_end,v_end);
    ELSE
    v_start := CASE WHEN v_line.starts_at IS NOT NULL THEN
      p_starts_at + (v_line.starts_at-v_appt.starts_at) + v_delta
      ELSE coalesce(v_last_end,p_starts_at) END;
    v_end := v_start + make_interval(mins=>v_duration+v_buffer);
    IF v_last_end IS NOT NULL AND v_start < v_last_end THEN
      RAISE EXCEPTION 'joint_service_segments_overlap';
    END IF;
    END IF;
    v_delta := v_delta + make_interval(mins=>v_duration-v_old_duration);
    v_last_end := v_end;
    IF v_first_staff IS NULL THEN v_first_staff := v_staff; END IF;
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'id',v_line.id,'staffId',v_staff,'startsAt',v_start,'endsAt',v_end,
      'durationMin',v_duration,'explicit',v_line.staff_id IS NOT NULL,
      'position',v_line.position,
      'studioCommission',v_line.studio_commission_percent_snapshot,
      'professionalCommission',v_line.professional_commission_percent_snapshot));
  END LOOP;
  v_new_end := CASE WHEN v_parallel THEN v_parallel_end
   ELSE v_appt.ends_at + (p_starts_at-v_appt.starts_at) + v_delta END;
  IF v_last_end IS NULL OR v_new_end < v_last_end OR v_new_end <= p_starts_at
    OR v_new_end > p_starts_at + interval '1440 minutes' THEN
    RAISE EXCEPTION 'invalid_duration';
  END IF;
  IF v_staff_changed AND (
    EXISTS (SELECT 1 FROM public.payment_intents WHERE appointment_id=p_appointment_id)
    OR EXISTS (SELECT 1 FROM public.cash_register_movements WHERE appointment_id=p_appointment_id)
    OR EXISTS (SELECT 1 FROM public.booking_payment_requests
      WHERE appointment_id=p_appointment_id AND status IN ('awaiting_payment','processing','paid'))
  ) THEN RAISE EXCEPTION 'received_reservation_financial_fields_locked'; END IF;

  -- Recheck every segment inside the transaction; the client preview is advisory.
  FOR v_item IN SELECT value FROM jsonb_array_elements(v_lines) AS item(value) LOOP
    v_preview := public.preview_studio_schedule_change(
      p_studio_id,(v_item->>'staffId')::uuid,(v_item->>'startsAt')::timestamptz,
      round(extract(epoch FROM ((v_item->>'endsAt')::timestamptz-
        (v_item->>'startsAt')::timestamptz))/60)::integer,ARRAY[p_appointment_id]);
    v_hard_blocked := coalesce((v_preview->>'hardBlocked')::boolean,false);
    -- Time off and ordinary schedule blocks are intentional fit opportunities
    -- for an owner/manager. Absent staff and online payment holds remain locked.
    IF NOT coalesce((v_preview->>'staffAvailable')::boolean,false)
      OR jsonb_array_length(coalesce(v_preview->'paymentHolds','[]'::jsonb)) > 0
      OR (v_hard_blocked AND NOT v_privileged) THEN
      RAISE EXCEPTION 'schedule_hard_blocked';
    END IF;
    v_has_conflict := v_has_conflict OR coalesce((v_preview->>'hasConflict')::boolean,false)
      OR jsonb_array_length(coalesce(v_preview->'blocks','[]'::jsonb)) > 0;
    v_outside := v_outside OR NOT coalesce((v_preview->>'withinAvailability')::boolean,false);
    v_conflicts := v_conflicts || coalesce(v_preview->'conflicts','[]'::jsonb);
  END LOOP;
  SELECT coalesce((next_state->>'manualFitAuto')::boolean,false)
    INTO v_auto_fit_before FROM public.appointment_schedule_events
    WHERE studio_id=p_studio_id AND appointment_id=p_appointment_id
    ORDER BY created_at DESC LIMIT 1;
  v_auto_fit_before := coalesce(v_auto_fit_before,false);
  IF p_manual_fit IS TRUE THEN
    v_auto_fit_after := false;
    v_manual_fit_after := true;
  ELSIF p_manual_fit IS FALSE THEN
    v_auto_fit_after := v_has_conflict OR v_outside;
    v_manual_fit_after := v_auto_fit_after;
  ELSE
    v_auto_fit_after := (v_has_conflict OR v_outside)
      AND (NOT coalesce(v_appt.is_manual_fit,false) OR v_auto_fit_before);
    v_manual_fit_after := v_has_conflict OR v_outside OR
      (coalesce(v_appt.is_manual_fit,false) AND NOT v_auto_fit_before);
  END IF;
  -- A professional may edit their own free schedule. Exceptions and staff
  -- transfers require the studio owner or manager, as in the owner drag flow.
  IF NOT v_privileged AND (v_has_conflict OR v_outside OR v_staff_changed OR
    v_appt.staff_id IS DISTINCT FROM v_actor_staff OR
    EXISTS (SELECT 1 FROM public.appointment_services s
      WHERE s.appointment_id=p_appointment_id
        AND coalesce(s.staff_id,v_appt.staff_id) IS DISTINCT FROM v_actor_staff)) THEN
    RAISE EXCEPTION 'not_authorized';
  END IF;
  v_changed := p_starts_at IS DISTINCT FROM v_appt.starts_at
    OR v_new_end IS DISTINCT FROM v_appt.ends_at OR v_staff_changed OR v_duration_changed
    OR v_manual_fit_after IS DISTINCT FROM coalesce(v_appt.is_manual_fit,false);
  IF NOT v_changed THEN
    RETURN jsonb_build_object('appointmentId',p_appointment_id,'startsAt',v_appt.starts_at,
      'endsAt',v_appt.ends_at,'durationMin',v_appt.total_duration_min,
      'isManualFit',v_appt.is_manual_fit,'changed',false,'shouldNotify',false,
      'conflicts',v_conflicts,'services',v_lines);
  END IF;

  -- Detach explicit segments only for this transaction. Never change service ID,
  -- price or any financial row; restore commission snapshots after staff triggers.
  UPDATE public.appointment_services SET staff_id=NULL,starts_at=NULL,ends_at=NULL,position=NULL
    WHERE appointment_id=p_appointment_id AND staff_id IS NOT NULL;
  PERFORM set_config('bellza.allow_manual_overlap','on',true);
  IF v_first_staff IS DISTINCT FROM v_appt.staff_id THEN
    UPDATE public.appointments SET staff_id=v_first_staff,starts_at=p_starts_at,ends_at=v_new_end,
      total_duration_min=round(extract(epoch FROM (v_new_end-p_starts_at))/60)::integer,
      duration_overridden=coalesce(duration_overridden,false) OR v_duration_changed,
      is_manual_fit=v_manual_fit_after,updated_at=now()
      WHERE id=p_appointment_id AND studio_id=p_studio_id;
    -- A staff reassignment fires the published commission trigger. Keep the
    -- reservation's recorded snapshot; the line snapshots are restored below.
    UPDATE public.appointments SET
      studio_commission_percent_snapshot=v_appt.studio_commission_percent_snapshot
      WHERE id=p_appointment_id AND studio_id=p_studio_id
        AND studio_commission_percent_snapshot IS DISTINCT FROM
          v_appt.studio_commission_percent_snapshot;
  ELSE
    -- Omitting staff_id avoids firing that trigger on a pure time/duration edit.
    UPDATE public.appointments SET starts_at=p_starts_at,ends_at=v_new_end,
      total_duration_min=round(extract(epoch FROM (v_new_end-p_starts_at))/60)::integer,
      duration_overridden=coalesce(duration_overridden,false) OR v_duration_changed,
      is_manual_fit=v_manual_fit_after,updated_at=now()
      WHERE id=p_appointment_id AND studio_id=p_studio_id;
  END IF;
  FOR v_item IN SELECT value FROM jsonb_array_elements(v_lines) AS item(value) LOOP
    UPDATE public.appointment_services SET
      duration_min=(v_item->>'durationMin')::integer,
      staff_id=CASE WHEN (v_item->>'explicit')::boolean OR v_count>1
        THEN (v_item->>'staffId')::uuid ELSE NULL END,
      starts_at=CASE WHEN (v_item->>'explicit')::boolean OR v_count>1
        THEN (v_item->>'startsAt')::timestamptz ELSE NULL END,
      ends_at=CASE WHEN (v_item->>'explicit')::boolean OR v_count>1
        THEN (v_item->>'endsAt')::timestamptz ELSE NULL END,
      position=CASE WHEN (v_item->>'explicit')::boolean OR v_count>1
        THEN (v_item->>'position')::integer ELSE NULL END
      WHERE id=(v_item->>'id')::uuid AND appointment_id=p_appointment_id;
    UPDATE public.appointment_services SET
      studio_commission_percent_snapshot=(v_item->>'studioCommission')::numeric,
      professional_commission_percent_snapshot=(v_item->>'professionalCommission')::numeric
      WHERE id=(v_item->>'id')::uuid AND appointment_id=p_appointment_id;
  END LOOP;
  PERFORM set_config('bellza.allow_manual_overlap',v_old_override,true);
  IF EXISTS (SELECT 1 FROM public.appointment_services s
    JOIN jsonb_array_elements(v_lines) AS item(value) ON s.id=(item.value->>'id')::uuid
    WHERE s.appointment_id=p_appointment_id AND (
      s.studio_commission_percent_snapshot IS DISTINCT FROM (item.value->>'studioCommission')::numeric
      OR s.professional_commission_percent_snapshot IS DISTINCT FROM (item.value->>'professionalCommission')::numeric
    )) THEN RAISE EXCEPTION 'commission_snapshot_changed'; END IF;
  IF EXISTS (SELECT 1 FROM public.appointments a
    WHERE a.id=p_appointment_id AND a.studio_id=p_studio_id
      AND a.studio_commission_percent_snapshot IS DISTINCT FROM
        v_appt.studio_commission_percent_snapshot) THEN
    RAISE EXCEPTION 'commission_snapshot_changed';
  END IF;
  INSERT INTO public.appointment_schedule_events
    (studio_id,appointment_id,actor_id,operation,previous_state,next_state)
  VALUES (p_studio_id,p_appointment_id,p_actor_id,
    CASE WHEN p_starts_at IS DISTINCT FROM v_appt.starts_at OR v_staff_changed THEN 'move' ELSE 'duration' END,
    jsonb_build_object('startsAt',v_appt.starts_at,'endsAt',v_appt.ends_at,
      'durationMin',v_appt.total_duration_min,'staffId',v_appt.staff_id,
      'isManualFit',v_appt.is_manual_fit,'manualFitAuto',v_auto_fit_before,
      'services',v_before_lines),
    jsonb_build_object('startsAt',p_starts_at,'endsAt',v_new_end,
      'durationMin',round(extract(epoch FROM (v_new_end-p_starts_at))/60)::integer,
      'staffId',v_first_staff,'isManualFit',v_manual_fit_after,
      'manualFitAuto',v_auto_fit_after,'services',v_lines));
  RETURN jsonb_build_object('appointmentId',p_appointment_id,'startsAt',p_starts_at,
    'endsAt',v_new_end,
    'durationMin',round(extract(epoch FROM (v_new_end-p_starts_at))/60)::integer,
    'isManualFit',v_manual_fit_after,'changed',true,
    'shouldNotify',p_starts_at IS DISTINCT FROM v_appt.starts_at OR v_staff_changed,
    'conflicts',v_conflicts,'services',v_lines,
    'autoFitCreated',v_auto_fit_after AND NOT coalesce(v_appt.is_manual_fit,false));
END
$function$;

CREATE OR REPLACE FUNCTION public.reschedule_joint_service(p_studio_id uuid, p_service_line_id uuid, p_staff_id uuid, p_starts_at timestamp with time zone, p_actor_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_parent public.appointments%ROWTYPE;
  v_line public.appointment_services%ROWTYPE;
  v_ends_at timestamptz;
  v_parent_start timestamptz;
  v_parent_end timestamptz;
BEGIN
  IF auth.role() <> 'service_role' THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF p_starts_at IS NULL OR p_starts_at <= now() THEN
    RAISE EXCEPTION 'invalid_reschedule_datetime';
  END IF;
  SELECT parent.* INTO v_parent FROM public.appointments AS parent
  JOIN public.appointment_services AS line ON line.appointment_id = parent.id
  WHERE line.id = p_service_line_id AND parent.studio_id = p_studio_id
  FOR UPDATE OF parent;
  IF NOT FOUND THEN RAISE EXCEPTION 'service_line_not_found'; END IF;
  SELECT * INTO v_line FROM public.appointment_services
  WHERE id = p_service_line_id AND appointment_id = v_parent.id
  FOR UPDATE;
  IF v_line.service_state IS NULL OR (
    SELECT count(DISTINCT staff_id) FROM public.appointment_services
    WHERE appointment_id = v_parent.id AND service_state IS NOT NULL
  ) < 2 THEN RAISE EXCEPTION 'not_joint_service'; END IF;
  IF v_parent.status <> 'confirmed' OR v_line.service_state <> 'confirmed' THEN
    RAISE EXCEPTION 'service_not_reschedulable';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.staff AS professional
    JOIN public.staff_services AS skill ON skill.staff_id = professional.id
    WHERE professional.id = p_staff_id
      AND professional.studio_id = p_studio_id
      AND professional.is_active
      AND skill.service_id = v_line.service_id
  ) THEN RAISE EXCEPTION 'staff_cannot_perform_service'; END IF;
  v_ends_at := p_starts_at + make_interval(mins => v_line.duration_min);
  PERFORM pg_advisory_xact_lock(hashtextextended(p_staff_id::text, 918273));
  IF NOT public.is_staff_slot_bookable(
    p_studio_id, p_staff_id, p_starts_at, v_line.duration_min,
    NULL, v_parent.id
  ) THEN RAISE EXCEPTION 'slot_unavailable'; END IF;

  PERFORM set_config('bellza.joint_service_reschedule', 'on', true);
  -- Expand first so the existing line validator can check the new segment
  -- against a containing parent interval.
  UPDATE public.appointments
  SET starts_at = LEAST(starts_at, p_starts_at),
    ends_at = GREATEST(ends_at, v_ends_at),
    notification_suppressed = true,
    total_duration_min = GREATEST(
      1, extract(epoch FROM GREATEST(ends_at, v_ends_at) -
        LEAST(starts_at, p_starts_at))::integer / 60
    )
  WHERE id = v_parent.id;
  UPDATE public.appointment_services
  SET staff_id = p_staff_id,
    starts_at = p_starts_at,
    ends_at = v_ends_at,
    professional_commission_percent_snapshot =
      COALESCE((SELECT commission_percent FROM public.staff WHERE id = p_staff_id),
        professional_commission_percent_snapshot)
  WHERE id = v_line.id;
  SELECT min(starts_at), max(ends_at) INTO v_parent_start, v_parent_end
  FROM public.appointment_services
  WHERE appointment_id = v_parent.id
    AND service_state IS DISTINCT FROM 'cancelled';
  UPDATE public.appointments
  SET schedule_mode=CASE WHEN schedule_mode='simultaneous' AND (p_starts_at IS DISTINCT FROM v_line.starts_at OR p_staff_id IS DISTINCT FROM v_line.staff_id) THEN NULL ELSE schedule_mode END,
    starts_at = v_parent_start,
    ends_at = v_parent_end,
    notification_suppressed = true,
    total_duration_min = GREATEST(
      1, extract(epoch FROM v_parent_end - v_parent_start)::integer / 60
    )
  WHERE id = v_parent.id;
  UPDATE public.appointments
  SET notification_suppressed = v_parent.notification_suppressed
  WHERE id = v_parent.id;
  RETURN jsonb_build_object(
    'appointment_id', v_parent.id,
    'service_line_id', v_line.id,
    'staff_id', p_staff_id,
    'starts_at', p_starts_at,
    'ends_at', v_ends_at
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.edit_owner_resolved_appointment(p_studio_id uuid, p_appointment_id uuid, p_expected_status text, p_starts_at timestamp with time zone, p_assignments jsonb, p_total_price numeric, p_notes text, p_actor_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_appt public.appointments%ROWTYPE;
  v_line public.appointment_services%ROWTYPE;
  v_service public.services%ROWTYPE;
  v_item jsonb; v_lines jsonb := '[]'::jsonb; v_before_lines jsonb; v_previous_line jsonb;
  v_staff uuid; v_duration integer; v_catalog_duration integer; v_delta integer := 0;
  v_cursor timestamptz; v_start timestamptz; v_end timestamptz;
  v_parallel boolean;v_legacy_overlap boolean;v_lane_offsets jsonb:='{}';v_lane_offset integer;v_parallel_end timestamptz;
  v_preview jsonb; v_schedule_changed boolean := false;
  v_explicit boolean; v_price numeric; v_allocated numeric := 0;
  v_weight numeric := 0; v_index integer := 0; v_count integer;
  v_old_override text := COALESCE(current_setting('bellza.allow_manual_overlap', true), 'off');
  v_attendance_at timestamptz; v_attendance_by uuid;
  v_receipts_before numeric; v_receipts_after numeric;
  v_payment_rows_before jsonb; v_cash_rows_before jsonb;
  v_payment_rows_after jsonb; v_cash_rows_after jsonb;
  v_after public.appointments%ROWTYPE;
  v_after_lines jsonb;
BEGIN
  IF auth.role() <> 'service_role' THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.user_roles
    WHERE user_id=p_actor_id AND studio_id=p_studio_id
      AND role IN ('studio_owner', 'saas_owner', 'manager', 'staff', 'desk_staff')) THEN
    RAISE EXCEPTION 'studio_owner_required';
  END IF;
  SELECT * INTO v_appt FROM public.appointments
    WHERE id = p_appointment_id AND studio_id = p_studio_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'appointment_not_found'; END IF;
  IF p_expected_status NOT IN ('confirmed','completed','no_show') OR v_appt.status::text <> p_expected_status THEN
    RAISE EXCEPTION 'appointment_changed_reload';
  END IF;
  IF p_starts_at IS NULL OR p_total_price IS NULL OR p_total_price < 0
     OR p_total_price > 99999999.99 OR p_total_price <> round(p_total_price,2)
     OR p_total_price::text IN ('NaN','Infinity','-Infinity')
     OR length(coalesce(p_notes,'')) > 5000 THEN RAISE EXCEPTION 'invalid_appointment_value'; END IF;
  v_attendance_at := v_appt.attendance_resolved_at;
  v_attendance_by := v_appt.attendance_resolved_by;
  SELECT COALESCE((SELECT sum(amount_cents)::numeric FROM public.payment_intents
      WHERE appointment_id=v_appt.id AND status='succeeded'),0)
       + COALESCE((SELECT sum(round(amount*100)) FROM public.cash_register_movements
      WHERE appointment_id=v_appt.id AND movement_type='service_payment'),0)
    INTO v_receipts_before;
  SELECT COALESCE(jsonb_agg(to_jsonb(p) ORDER BY p.id),'[]'::jsonb)
    INTO v_payment_rows_before FROM public.payment_intents p WHERE appointment_id=v_appt.id;
  SELECT COALESCE(jsonb_agg(to_jsonb(m) ORDER BY m.id),'[]'::jsonb)
    INTO v_cash_rows_before FROM public.cash_register_movements m WHERE appointment_id=v_appt.id;
  -- Existing receipts are immutable here. A lower value requires the established
  -- refund/receipt-correction flow before editing this appointment.
  IF p_total_price*100 < v_receipts_before THEN RAISE EXCEPTION 'price_below_recorded_receipts'; END IF;
  IF p_assignments IS NULL OR jsonb_typeof(p_assignments) <> 'array' THEN RAISE EXCEPTION 'services_required'; END IF;
  -- A receipt locks service, professional and price at the database boundary.
  -- Schedule, individual duration and notes remain editable on the same row.
  IF v_receipts_before > 0 THEN
    IF p_total_price IS DISTINCT FROM v_appt.total_price OR
       (SELECT count(*) FROM public.appointment_services WHERE appointment_id=v_appt.id)
         <> jsonb_array_length(p_assignments) OR
       EXISTS (
         SELECT 1 FROM jsonb_array_elements(p_assignments) AS item(value)
         LEFT JOIN public.appointment_services line
           ON line.id=(item.value->>'lineId')::uuid AND line.appointment_id=v_appt.id
         WHERE line.id IS NULL
           OR (item.value->>'serviceId')::uuid IS DISTINCT FROM line.service_id
           OR (item.value->>'staffId')::uuid IS DISTINCT FROM COALESCE(line.staff_id,v_appt.staff_id)
       ) THEN
      RAISE EXCEPTION 'received_reservation_financial_fields_locked';
    END IF;
    IF jsonb_array_length(p_assignments)=1 THEN
      SELECT * INTO v_line FROM public.appointment_services WHERE appointment_id=v_appt.id FOR UPDATE;
      v_item := p_assignments->0;
    END IF;
    IF jsonb_array_length(p_assignments)=1 AND p_expected_status IN ('completed','no_show')
       AND COALESCE((v_item->>'durationMin')::integer,
         round(EXTRACT(EPOCH FROM (v_appt.ends_at-v_appt.starts_at))/60)::integer)
         <= greatest((SELECT duration_min FROM public.services WHERE id=v_line.service_id),v_line.duration_min) THEN
      RETURN public.edit_resolved_appointment_schedule(p_studio_id,p_appointment_id,
        p_expected_status,p_starts_at,
        COALESCE((v_item->>'durationMin')::integer,
          round(EXTRACT(EPOCH FROM (v_appt.ends_at-v_appt.starts_at))/60)::integer),
        p_notes,p_actor_id);
    END IF;
  END IF;
  SELECT count(*), COALESCE(sum(price),0), jsonb_agg(to_jsonb(s) ORDER BY position NULLS LAST,id)
    INTO v_count,v_weight,v_before_lines FROM public.appointment_services s WHERE appointment_id=v_appt.id;
  IF v_count = 0 OR v_count <> jsonb_array_length(p_assignments) OR v_count > 20
    OR (SELECT count(DISTINCT value->>'lineId') FROM jsonb_array_elements(p_assignments)) <> v_count
    THEN RAISE EXCEPTION 'invalid_service_lines'; END IF;
  v_schedule_changed := p_starts_at IS DISTINCT FROM v_appt.starts_at;
  -- Lock old and new professionals in a stable order, sharing the current schedule locks.
  FOR v_staff IN
    SELECT DISTINCT id FROM (
      SELECT (value->>'staffId')::uuid id FROM jsonb_array_elements(p_assignments)
      UNION SELECT COALESCE(staff_id,v_appt.staff_id) FROM public.appointment_services WHERE appointment_id=v_appt.id
    ) ids ORDER BY id
  LOOP PERFORM pg_advisory_xact_lock(hashtextextended(v_staff::text,918273)); END LOOP;
  v_cursor := p_starts_at;v_parallel:=v_appt.schedule_mode='simultaneous';v_parallel_end:=p_starts_at;
  v_legacy_overlap:=v_appt.schedule_mode IS NULL AND EXISTS(
    SELECT 1 FROM public.appointment_services a JOIN public.appointment_services b
      ON a.appointment_id=b.appointment_id AND a.id<>b.id AND a.staff_id<>b.staff_id
     AND tstzrange(a.starts_at,a.ends_at,'[)') && tstzrange(b.starts_at,b.ends_at,'[)')
    WHERE a.appointment_id=v_appt.id AND a.starts_at IS NOT NULL AND b.starts_at IS NOT NULL);

  FOR v_item IN SELECT value FROM jsonb_array_elements(p_assignments)
    ORDER BY (SELECT position FROM public.appointment_services WHERE id=(value->>'lineId')::uuid AND appointment_id=v_appt.id) NULLS LAST,
      (SELECT starts_at FROM public.appointment_services WHERE id=(value->>'lineId')::uuid AND appointment_id=v_appt.id) NULLS LAST,
      (value->>'lineId')::uuid
  LOOP
    SELECT * INTO v_line FROM public.appointment_services
      WHERE id=(v_item->>'lineId')::uuid AND appointment_id=v_appt.id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'invalid_service_lines'; END IF;
    v_staff := (v_item->>'staffId')::uuid;
    IF v_staff IS NULL OR (v_item->>'serviceId') IS NULL THEN RAISE EXCEPTION 'services_required'; END IF;
    v_duration := CASE WHEN v_count=1 AND v_line.service_id=(v_item->>'serviceId')::uuid
      THEN round(EXTRACT(EPOCH FROM (v_appt.ends_at-v_appt.starts_at))/60)::integer ELSE v_line.duration_min END;
    IF v_line.service_id IS DISTINCT FROM (v_item->>'serviceId')::uuid THEN
      SELECT * INTO v_service FROM public.services WHERE id=(v_item->>'serviceId')::uuid AND studio_id=p_studio_id AND is_active;
      IF NOT FOUND THEN RAISE EXCEPTION 'service_not_found'; END IF;
      v_duration := v_service.duration_min;
    END IF;
    IF v_item ? 'durationMin' THEN
      SELECT duration_min INTO v_catalog_duration FROM public.services
        WHERE id=(v_item->>'serviceId')::uuid AND studio_id=p_studio_id;
      IF v_catalog_duration IS NULL THEN RAISE EXCEPTION 'service_not_found'; END IF;
      IF jsonb_typeof(v_item->'durationMin') <> 'number'
         OR (v_item->>'durationMin') !~ '^[0-9]+$' THEN
        RAISE EXCEPTION 'invalid_duration';
      END IF;
      IF (v_item->>'durationMin')::numeric < 5
         OR (v_item->>'durationMin')::numeric > 720 THEN
        RAISE EXCEPTION 'invalid_duration';
      END IF;
      v_duration := (v_item->>'durationMin')::integer;
    END IF;
    IF v_duration IS DISTINCT FROM (CASE WHEN v_count=1 THEN
      round(EXTRACT(EPOCH FROM (v_appt.ends_at-v_appt.starts_at))/60)::integer
      ELSE v_line.duration_min END) THEN
      v_schedule_changed := true;
    END IF;
    IF v_staff IS DISTINCT FROM COALESCE(v_line.staff_id,v_appt.staff_id)
       OR v_line.service_id IS DISTINCT FROM (v_item->>'serviceId')::uuid THEN
      v_schedule_changed := true;
    END IF;
    IF v_parallel THEN
      v_lane_offset:=coalesce((v_lane_offsets->>v_staff::text)::integer,0);
      v_start:=p_starts_at+make_interval(mins=>v_lane_offset);
      v_end:=v_start+make_interval(mins=>v_duration);
      v_lane_offsets:=jsonb_set(v_lane_offsets,ARRAY[v_staff::text],to_jsonb(v_lane_offset+v_duration));
      v_parallel_end:=greatest(v_parallel_end,v_end);
    ELSIF v_legacy_overlap THEN
      IF v_duration IS DISTINCT FROM v_line.duration_min OR
         v_staff IS DISTINCT FROM coalesce(v_line.staff_id,v_appt.staff_id) OR
         v_line.service_id IS DISTINCT FROM (v_item->>'serviceId')::uuid THEN
         RAISE EXCEPTION 'invalid_service_segments';
      END IF;
      v_start:=p_starts_at+(v_line.starts_at-v_appt.starts_at);
      v_end:=v_start+make_interval(mins=>v_duration);
    ELSE
    v_start := CASE WHEN v_line.starts_at IS NOT NULL
      THEN p_starts_at+(v_line.starts_at-v_appt.starts_at)+make_interval(mins=>v_delta) ELSE v_cursor END;
    v_end := v_start+make_interval(mins=>v_duration);
    END IF;
    v_delta := v_delta + v_duration - CASE WHEN v_count=1 THEN round(EXTRACT(EPOCH FROM (v_appt.ends_at-v_appt.starts_at))/60)::integer ELSE v_line.duration_min END;
    v_cursor := v_end;
    v_lines := v_lines || jsonb_build_array(jsonb_build_object('id',v_line.id,'serviceId',v_item->>'serviceId',
      'staffId',v_staff,'startsAt',v_start,'endsAt',v_end,'duration',v_duration,'price',v_line.price,
      'explicit',v_line.staff_id IS NOT NULL,'position',v_line.position));
  END LOOP;
  IF v_schedule_changed THEN
    FOR v_item IN SELECT value FROM jsonb_array_elements(v_lines)
    LOOP
      v_staff := (v_item->>'staffId')::uuid;
      IF NOT EXISTS (SELECT 1 FROM public.staff WHERE id=v_staff AND studio_id=p_studio_id AND is_active
        AND COALESCE(current_status,'online') <> 'absent') THEN RAISE EXCEPTION 'staff_unavailable'; END IF;
      IF NOT EXISTS (SELECT 1 FROM public.staff_services WHERE staff_id=v_staff AND service_id=(v_item->>'serviceId')::uuid)
        THEN RAISE EXCEPTION 'staff_service_unavailable'; END IF;
      v_preview := public.preview_studio_schedule_change(p_studio_id,v_staff,(v_item->>'startsAt')::timestamptz,
        (v_item->>'duration')::integer,ARRAY[v_appt.id]);
      IF COALESCE((v_preview->>'hardBlocked')::boolean,false) THEN RAISE EXCEPTION 'schedule_hard_blocked'; END IF;
      IF COALESCE((v_preview->>'hasConflict')::boolean,false)
        OR (NOT COALESCE((v_preview->>'withinAvailability')::boolean,false) AND NOT v_appt.is_manual_fit)
        THEN RAISE EXCEPTION 'slot_unavailable'; END IF;
    END LOOP;
    -- Keep every line ID. Clear the explicit segment shape only inside this transaction,
    -- then let the existing segment trigger validate the final intervals.
    UPDATE public.appointment_services SET staff_id=NULL,starts_at=NULL,ends_at=NULL,position=NULL
      WHERE appointment_id=v_appt.id AND staff_id IS NOT NULL;
    PERFORM set_config('bellza.allow_manual_overlap','on',true);
    IF (v_lines->0->>'staffId')::uuid IS DISTINCT FROM v_appt.staff_id THEN
      UPDATE public.appointments SET staff_id=(v_lines->0->>'staffId')::uuid, starts_at=p_starts_at,
        ends_at=CASE WHEN v_parallel THEN v_parallel_end ELSE v_appt.ends_at+(p_starts_at-v_appt.starts_at)+make_interval(mins=>v_delta) END,
        total_duration_min=CASE WHEN v_parallel THEN round(EXTRACT(EPOCH FROM(v_parallel_end-p_starts_at))/60)::integer ELSE COALESCE(v_appt.total_duration_min,round(EXTRACT(EPOCH FROM(v_appt.ends_at-v_appt.starts_at))/60)::integer)+v_delta END,
        updated_at=now() WHERE id=v_appt.id;
    ELSE
      UPDATE public.appointments SET starts_at=p_starts_at,
        ends_at=CASE WHEN v_parallel THEN v_parallel_end ELSE v_appt.ends_at+(p_starts_at-v_appt.starts_at)+make_interval(mins=>v_delta) END,
        total_duration_min=CASE WHEN v_parallel THEN round(EXTRACT(EPOCH FROM(v_parallel_end-p_starts_at))/60)::integer ELSE COALESCE(v_appt.total_duration_min,round(EXTRACT(EPOCH FROM(v_appt.ends_at-v_appt.starts_at))/60)::integer)+v_delta END,
        updated_at=now() WHERE id=v_appt.id;
    END IF;
    PERFORM set_config('bellza.allow_manual_overlap',v_old_override,true);
  END IF;
  FOR v_item IN SELECT value FROM jsonb_array_elements(v_lines)
  LOOP
    v_index := v_index+1;
    v_price := CASE WHEN p_total_price=v_appt.total_price THEN (v_item->>'price')::numeric
      WHEN v_index=v_count THEN p_total_price-v_allocated
      WHEN v_weight>0 THEN trunc(p_total_price*(v_item->>'price')::numeric/v_weight,2)
      ELSE trunc(p_total_price/v_count,2) END;
    v_allocated := v_allocated+v_price;
    IF v_schedule_changed THEN
      v_explicit := (v_item->>'explicit')::boolean OR v_count>1;
      UPDATE public.appointment_services SET service_id=(v_item->>'serviceId')::uuid,price=v_price,
        duration_min=(v_item->>'duration')::integer,
        staff_id=CASE WHEN v_explicit THEN (v_item->>'staffId')::uuid ELSE NULL END,
        starts_at=CASE WHEN v_explicit THEN (v_item->>'startsAt')::timestamptz ELSE NULL END,
        ends_at=CASE WHEN v_explicit THEN (v_item->>'endsAt')::timestamptz ELSE NULL END,
        position=CASE WHEN v_explicit THEN COALESCE((v_item->>'position')::integer,v_index-1) ELSE NULL END
        WHERE id=(v_item->>'id')::uuid AND appointment_id=v_appt.id;
      -- UPDATE OF service_id fires the snapshot trigger even for an identical ID.
      -- Keep every published snapshot when a paid service is unchanged.
      IF v_receipts_before > 0 THEN
        SELECT previous.value INTO v_previous_line FROM jsonb_array_elements(v_before_lines) AS previous(value)
          WHERE previous.value->>'id'=v_item->>'id';
        UPDATE public.appointment_services s SET
          professional_commission_percent_snapshot=(v_previous_line->>'professional_commission_percent_snapshot')::numeric,
          studio_commission_percent_snapshot=(v_previous_line->>'studio_commission_percent_snapshot')::numeric
          WHERE s.id=(v_item->>'id')::uuid;
      END IF;
    ELSIF p_total_price IS DISTINCT FROM v_appt.total_price THEN
      UPDATE public.appointment_services SET price=v_price WHERE id=(v_item->>'id')::uuid AND appointment_id=v_appt.id;
    END IF;
  END LOOP;
  UPDATE public.appointments SET total_price=p_total_price,notes=p_notes,updated_at=now() WHERE id=v_appt.id;
  IF v_schedule_changed THEN
    INSERT INTO public.appointment_schedule_events(studio_id,appointment_id,actor_id,operation,previous_state,next_state)
      SELECT p_studio_id,v_appt.id,p_actor_id,CASE WHEN p_starts_at<>v_appt.starts_at THEN 'move' ELSE 'duration' END,
        jsonb_build_object('startsAt',v_appt.starts_at,'endsAt',v_appt.ends_at,'staffId',v_appt.staff_id,'services',v_before_lines),
        jsonb_build_object('startsAt',a.starts_at,'endsAt',a.ends_at,'staffId',a.staff_id,'services',v_lines)
      FROM public.appointments a WHERE a.id=v_appt.id;
  END IF;
  -- The published lifecycle trigger clears attendance on a schedule change.
  -- Restore it without touching status, receipts or settlement history.
  UPDATE public.appointments SET attendance_resolved_at=v_attendance_at,
    attendance_resolved_by=v_attendance_by WHERE id=v_appt.id;
  SELECT * INTO v_after FROM public.appointments WHERE id=v_appt.id;
  SELECT jsonb_agg(to_jsonb(s) ORDER BY position NULLS LAST,id) INTO v_after_lines
    FROM public.appointment_services s WHERE appointment_id=v_appt.id;
  SELECT COALESCE((SELECT sum(amount_cents)::numeric FROM public.payment_intents
      WHERE appointment_id=v_appt.id AND status='succeeded'),0)
       + COALESCE((SELECT sum(round(amount*100)) FROM public.cash_register_movements
      WHERE appointment_id=v_appt.id AND movement_type='service_payment'),0)
    INTO v_receipts_after;
  SELECT COALESCE(jsonb_agg(to_jsonb(p) ORDER BY p.id),'[]'::jsonb)
    INTO v_payment_rows_after FROM public.payment_intents p WHERE appointment_id=v_appt.id;
  SELECT COALESCE(jsonb_agg(to_jsonb(m) ORDER BY m.id),'[]'::jsonb)
    INTO v_cash_rows_after FROM public.cash_register_movements m WHERE appointment_id=v_appt.id;
  IF v_after.status IS DISTINCT FROM v_appt.status
     OR v_after.attendance_resolved_at IS DISTINCT FROM v_attendance_at
     OR v_after.attendance_resolved_by IS DISTINCT FROM v_attendance_by
     OR v_receipts_after IS DISTINCT FROM v_receipts_before
     OR v_payment_rows_after IS DISTINCT FROM v_payment_rows_before
     OR v_cash_rows_after IS DISTINCT FROM v_cash_rows_before THEN
    RAISE EXCEPTION 'resolved_edit_integrity_failed';
  END IF;
  INSERT INTO public.financial_audit_logs
    (studio_id,actor_user_id,entity_type,entity_id,action,amount_cents,metadata)
  VALUES (p_studio_id,p_actor_id,'appointment',v_appt.id,
    'resolved_appointment_reservation_edited',0,
    jsonb_build_object('before',jsonb_build_object('status',v_appt.status,
      'startsAt',v_appt.starts_at,'endsAt',v_appt.ends_at,'totalPrice',v_appt.total_price,
      'commissionSnapshot',v_appt.studio_commission_percent_snapshot,'services',v_before_lines),
      'after',jsonb_build_object('status',v_after.status,'startsAt',v_after.starts_at,
      'endsAt',v_after.ends_at,'totalPrice',v_after.total_price,
      'commissionSnapshot',v_after.studio_commission_percent_snapshot,'services',v_after_lines),
      'recordedReceiptCents',v_receipts_before,
      'receiptTransactionCount',jsonb_array_length(v_payment_rows_before)+jsonb_array_length(v_cash_rows_before),
      'changedAt',now()));
  RETURN jsonb_build_object('appointmentId',v_appt.id,'status',v_after.status,
    'updated',true,'recordedReceiptCents',v_receipts_before);
END
$function$;

COMMIT;