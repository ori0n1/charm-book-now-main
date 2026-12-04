CREATE TYPE appointment_status AS ENUM('pending','confirmed','completed','cancelled','no_show','pending_payment');
CREATE TABLE public.appointments("id" uuid DEFAULT gen_random_uuid() NOT NULL,
"studio_id" uuid NOT NULL,
"staff_id" uuid NOT NULL,
"client_id" uuid,
"starts_at" timestamp with time zone NOT NULL,
"ends_at" timestamp with time zone NOT NULL,
"status" appointment_status DEFAULT 'pending'::appointment_status NOT NULL,
"total_price" numeric(10,2) DEFAULT 0 NOT NULL,
"total_duration_min" integer DEFAULT 0 NOT NULL,
"notes" text,
"cancellation_reason" text,
"reminder_sent_at" timestamp with time zone,
"confirmation_sent_at" timestamp with time zone,
"created_at" timestamp with time zone DEFAULT now() NOT NULL,
"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
"public_token" text,
"notification_suppressed" boolean DEFAULT false NOT NULL,
"studio_commission_percent_snapshot" numeric(5,2) NOT NULL,
"lifecycle_activated_at" timestamp with time zone,
"attendance_confirmation_requested_at" timestamp with time zone,
"attendance_resolved_at" timestamp with time zone,
"attendance_resolved_by" uuid,
"is_manual_fit" boolean DEFAULT false NOT NULL,
"duration_overridden" boolean DEFAULT false NOT NULL,
"cancelled_at" timestamp with time zone,
"cancelled_by" uuid,
"deposit_rule_snapshot" jsonb,
"whatsapp_reminder_confirmed_at" timestamp with time zone);
CREATE TABLE public.appointment_services("id" uuid DEFAULT gen_random_uuid() NOT NULL,
"appointment_id" uuid NOT NULL,
"service_id" uuid NOT NULL,
"is_upsell" boolean DEFAULT false NOT NULL,
"price" numeric(10,2) NOT NULL,
"duration_min" integer NOT NULL,
"studio_commission_percent_snapshot" numeric(5,2) NOT NULL,
"staff_id" uuid,
"starts_at" timestamp with time zone,
"ends_at" timestamp with time zone,
"position" integer,
"service_state" text,
"service_state_changed_at" timestamp with time zone,
"service_state_changed_by" uuid,
"potential_refund_cents" integer,
"professional_commission_percent_snapshot" numeric(5,2));
CREATE TABLE public.booking_payment_requests("id" uuid DEFAULT gen_random_uuid() NOT NULL,
"studio_id" uuid NOT NULL,
"staff_id" uuid NOT NULL,
"service_ids" uuid[] NOT NULL,
"starts_at" timestamp with time zone NOT NULL,
"ends_at" timestamp with time zone NOT NULL,
"total_price" numeric(10,2) DEFAULT 0 NOT NULL,
"total_duration_min" integer DEFAULT 0 NOT NULL,
"client_name" text NOT NULL,
"client_phone" text NOT NULL,
"client_email" text,
"notes" text,
"status" text DEFAULT 'awaiting_payment'::text NOT NULL,
"failure_reason" text,
"appointment_id" uuid,
"expires_at" timestamp with time zone DEFAULT (now() + '00:30:00'::interval) NOT NULL,
"created_at" timestamp with time zone DEFAULT now() NOT NULL,
"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
"pricing_snapshot" jsonb DEFAULT '[]'::jsonb NOT NULL,
"joint_service_assignments" jsonb,
"deposit_rule_snapshot" jsonb);
CREATE TABLE public.joint_booking_holds("id" uuid DEFAULT gen_random_uuid() NOT NULL,
"booking_request_id" uuid NOT NULL,
"studio_id" uuid NOT NULL,
"staff_id" uuid NOT NULL,
"starts_at" timestamp with time zone NOT NULL,
"ends_at" timestamp with time zone NOT NULL,
"active" boolean DEFAULT true NOT NULL);
ALTER TABLE public.appointment_services ADD CONSTRAINT "appointment_services_pkey" PRIMARY KEY (id);
ALTER TABLE public.appointments ADD CONSTRAINT "appointments_pkey" PRIMARY KEY (id);
ALTER TABLE public.booking_payment_requests ADD CONSTRAINT "booking_payment_requests_pkey" PRIMARY KEY (id);
ALTER TABLE public.joint_booking_holds ADD CONSTRAINT "joint_booking_holds_pkey" PRIMARY KEY (id);
ALTER TABLE public.appointment_services ADD CONSTRAINT "appointment_services_appointment_id_fkey" FOREIGN KEY (appointment_id) REFERENCES appointments(id) ON DELETE CASCADE;
ALTER TABLE public.appointment_services ADD CONSTRAINT "appointment_services_joint_state_check" CHECK (((service_state IS NULL) OR (service_state = ANY (ARRAY['confirmed'::text, 'completed'::text, 'cancelled'::text, 'no_show'::text]))));
ALTER TABLE public.appointment_services ADD CONSTRAINT "appointment_services_potential_refund_check" CHECK (((potential_refund_cents IS NULL) OR (potential_refund_cents >= 0)));
ALTER TABLE public.appointment_services ADD CONSTRAINT "appointment_services_professional_commission_check" CHECK (((professional_commission_percent_snapshot IS NULL) OR ((professional_commission_percent_snapshot >= (0)::numeric) AND (professional_commission_percent_snapshot <= (100)::numeric))));
ALTER TABLE public.appointment_services ADD CONSTRAINT "appointment_services_segment_shape" CHECK ((((staff_id IS NULL) AND (starts_at IS NULL) AND (ends_at IS NULL) AND ("position" IS NULL)) OR ((staff_id IS NOT NULL) AND (starts_at IS NOT NULL) AND (ends_at IS NOT NULL) AND ("position" IS NOT NULL) AND ("position" >= 0) AND (ends_at > starts_at))));
ALTER TABLE public.appointment_services ADD CONSTRAINT "appointment_services_service_id_fkey" FOREIGN KEY (service_id) REFERENCES services(id) ON DELETE RESTRICT;
ALTER TABLE public.appointment_services ADD CONSTRAINT "appointment_services_staff_id_fkey" FOREIGN KEY (staff_id) REFERENCES staff(id) ON DELETE RESTRICT;
ALTER TABLE public.appointment_services ADD CONSTRAINT "appointment_services_studio_commission_snapshot_range" CHECK (((studio_commission_percent_snapshot IS NULL) OR ((studio_commission_percent_snapshot >= (0)::numeric) AND (studio_commission_percent_snapshot <= (100)::numeric))));
ALTER TABLE public.appointments ADD CONSTRAINT "appointments_cancelled_by_fkey" FOREIGN KEY (cancelled_by) REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE public.appointments ADD CONSTRAINT "appointments_check" CHECK ((ends_at > starts_at));
ALTER TABLE public.appointments ADD CONSTRAINT "appointments_client_id_fkey" FOREIGN KEY (client_id) REFERENCES clients(id) ON DELETE RESTRICT;
ALTER TABLE public.appointments ADD CONSTRAINT "appointments_client_same_studio" FOREIGN KEY (client_id, studio_id) REFERENCES clients(id, studio_id);
ALTER TABLE public.appointments ADD CONSTRAINT "appointments_public_token_key" UNIQUE (public_token);
ALTER TABLE public.appointments ADD CONSTRAINT "appointments_staff_id_fkey" FOREIGN KEY (staff_id) REFERENCES staff(id) ON DELETE RESTRICT;
ALTER TABLE public.appointments ADD CONSTRAINT "appointments_staff_same_studio" FOREIGN KEY (staff_id, studio_id) REFERENCES staff(id, studio_id);
ALTER TABLE public.appointments ADD CONSTRAINT "appointments_studio_commission_snapshot_range" CHECK (((studio_commission_percent_snapshot IS NULL) OR ((studio_commission_percent_snapshot >= (0)::numeric) AND (studio_commission_percent_snapshot <= (100)::numeric))));
ALTER TABLE public.appointments ADD CONSTRAINT "appointments_studio_id_fkey" FOREIGN KEY (studio_id) REFERENCES studios(id) ON DELETE CASCADE;
ALTER TABLE public.booking_payment_requests ADD CONSTRAINT "booking_payment_requests_appointment_id_fkey" FOREIGN KEY (appointment_id) REFERENCES appointments(id) ON DELETE SET NULL;
ALTER TABLE public.booking_payment_requests ADD CONSTRAINT "booking_payment_requests_check" CHECK ((ends_at > starts_at));
ALTER TABLE public.booking_payment_requests ADD CONSTRAINT "booking_payment_requests_no_active_overlap" EXCLUDE USING gist (staff_id WITH =, tstzrange(starts_at, ends_at, '[)'::text) WITH &&) WHERE ((status = ANY (ARRAY['awaiting_payment'::text, 'processing'::text])));
ALTER TABLE public.booking_payment_requests ADD CONSTRAINT "booking_payment_requests_pricing_snapshot_array" CHECK ((jsonb_typeof(pricing_snapshot) = 'array'::text));
ALTER TABLE public.booking_payment_requests ADD CONSTRAINT "booking_payment_requests_service_ids_check" CHECK ((array_length(service_ids, 1) IS NOT NULL));
ALTER TABLE public.booking_payment_requests ADD CONSTRAINT "booking_payment_requests_staff_id_fkey" FOREIGN KEY (staff_id) REFERENCES staff(id) ON DELETE RESTRICT;
ALTER TABLE public.booking_payment_requests ADD CONSTRAINT "booking_payment_requests_status_check" CHECK ((status = ANY (ARRAY['awaiting_payment'::text, 'processing'::text, 'paid'::text, 'converted'::text, 'expired'::text, 'failed'::text, 'canceled'::text, 'paid_conflict'::text])));
ALTER TABLE public.booking_payment_requests ADD CONSTRAINT "booking_payment_requests_studio_id_fkey" FOREIGN KEY (studio_id) REFERENCES studios(id) ON DELETE CASCADE;
ALTER TABLE public.booking_payment_requests ADD CONSTRAINT "booking_payment_requests_total_duration_min_check" CHECK ((total_duration_min > 0));
ALTER TABLE public.booking_payment_requests ADD CONSTRAINT "booking_payment_requests_total_price_check" CHECK ((total_price >= (0)::numeric));
ALTER TABLE public.booking_payment_requests ADD CONSTRAINT "no_overlap_active_booking_payment_requests" EXCLUDE USING gist (staff_id WITH =, tstzrange(starts_at, ends_at, '[)'::text) WITH &&) WHERE ((status = ANY (ARRAY['awaiting_payment'::text, 'processing'::text, 'paid'::text])));
ALTER TABLE public.joint_booking_holds ADD CONSTRAINT "joint_booking_holds_booking_request_id_fkey" FOREIGN KEY (booking_request_id) REFERENCES booking_payment_requests(id) ON DELETE CASCADE;
ALTER TABLE public.joint_booking_holds ADD CONSTRAINT "joint_booking_holds_interval_check" CHECK ((ends_at > starts_at));
ALTER TABLE public.joint_booking_holds ADD CONSTRAINT "joint_booking_holds_no_overlap" EXCLUDE USING gist (staff_id WITH =, tstzrange(starts_at, ends_at, '[)'::text) WITH &&) WHERE (active);
ALTER TABLE public.joint_booking_holds ADD CONSTRAINT "joint_booking_holds_request_staff_unique" UNIQUE (booking_request_id, staff_id);
ALTER TABLE public.joint_booking_holds ADD CONSTRAINT "joint_booking_holds_staff_id_fkey" FOREIGN KEY (staff_id) REFERENCES staff(id) ON DELETE RESTRICT;
ALTER TABLE public.joint_booking_holds ADD CONSTRAINT "joint_booking_holds_studio_id_fkey" FOREIGN KEY (studio_id) REFERENCES studios(id) ON DELETE CASCADE;