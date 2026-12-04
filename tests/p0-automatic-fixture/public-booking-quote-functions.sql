CREATE OR REPLACE FUNCTION public.resolve_booking_service_pricing(p_studio_id uuid, p_service_ids uuid[])
 RETURNS TABLE(service_id uuid, price numeric, duration_min integer, is_upsell boolean, offer_id uuid)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  WITH requested AS (
    SELECT u.service_id, u.ordinality::integer AS position
    FROM unnest(p_service_ids) WITH ORDINALITY AS u(service_id, ordinality)
  ),
  trigger_service AS (
    SELECT service_id AS id
    FROM requested
    WHERE position = 1
  )
  SELECT
    service.id AS service_id,
    CASE
      WHEN requested.position > 1 AND offer.id IS NOT NULL
        THEN round(offer.discounted_price::numeric, 2)
      ELSE round(service.price::numeric, 2)
    END AS price,
    CASE
      WHEN requested.position > 1 AND offer.id IS NOT NULL
        THEN COALESCE(offer.duration_min, service.duration_min)
      ELSE service.duration_min
    END AS duration_min,
    (requested.position > 1 AND offer.id IS NOT NULL) AS is_upsell,
    offer.id AS offer_id
  FROM requested
  JOIN public.services AS service
    ON service.id = requested.service_id
   AND service.studio_id = p_studio_id
   AND service.is_active = true
  CROSS JOIN trigger_service
  LEFT JOIN public.upsell_offers AS offer
    ON public.studio_has_entitlement(p_studio_id, 'promotions')
   AND offer.studio_id = p_studio_id
   AND offer.trigger_service_id = trigger_service.id
   AND offer.offered_service_id = service.id
   AND offer.is_active = true
  ORDER BY requested.position;
$function$
;
CREATE OR REPLACE FUNCTION public.quote_public_booking(p_studio_slug text, p_service_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_studio_id uuid;
  v_lines jsonb;
  v_total_price numeric(10,2);
  v_total_duration integer;
BEGIN
  IF array_length(p_service_ids, 1) IS NULL OR array_length(p_service_ids, 1) > 12 THEN
    RAISE EXCEPTION 'invalid_services';
  END IF;

  SELECT studio.id INTO v_studio_id
  FROM public.studios AS studio
  WHERE studio.slug = p_studio_slug
    AND studio.is_active = true
    AND public.studio_has_entitlement(studio.id, 'online_booking');
  IF v_studio_id IS NULL THEN RAISE EXCEPTION 'studio_not_available'; END IF;

  SELECT
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'service_id', priced.service_id,
          'price', round(priced.price, 2),
          'duration_min', priced.duration_min,
          'is_upsell', priced.is_upsell
        ) ORDER BY priced.position
      ),
      '[]'::jsonb
    ),
    COALESCE(sum(priced.price), 0)::numeric(10,2),
    COALESCE(sum(priced.duration_min), 0)::integer
  INTO v_lines, v_total_price, v_total_duration
  FROM (
    SELECT
      array_position(p_service_ids, resolved.service_id)::integer AS position,
      resolved.*
    FROM public.resolve_booking_service_pricing(v_studio_id, p_service_ids) AS resolved
  ) AS priced;

  IF jsonb_array_length(v_lines) <> array_length(p_service_ids, 1) OR v_total_duration <= 0 THEN
    RAISE EXCEPTION 'invalid_services';
  END IF;

  RETURN jsonb_build_object(
    'studio_id', v_studio_id,
    'total_price', v_total_price,
    'total_duration_min', v_total_duration,
    'lines', v_lines
  );
END;
$function$
;
