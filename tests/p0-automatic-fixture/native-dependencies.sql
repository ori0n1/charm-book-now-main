CREATE TYPE "app_role" AS ENUM('saas_owner','studio_owner','manager','staff','desk_staff');
CREATE TYPE "subscription_plan" AS ENUM('trial','starter','pro','business');
CREATE TABLE public."appointment_schedule_events" ("id" uuid DEFAULT gen_random_uuid() NOT NULL,
"studio_id" uuid NOT NULL,
"appointment_id" uuid NOT NULL,
"related_appointment_id" uuid,
"actor_id" uuid,
"operation" text NOT NULL,
"overlap_confirmed" boolean DEFAULT false NOT NULL,
"previous_state" jsonb DEFAULT '{}'::jsonb NOT NULL,
"next_state" jsonb DEFAULT '{}'::jsonb NOT NULL,
"conflict_snapshot" jsonb DEFAULT '[]'::jsonb NOT NULL,
"correlation_id" uuid,
"created_at" timestamp with time zone DEFAULT now() NOT NULL);
ALTER TABLE public."appointment_schedule_events" ADD CONSTRAINT "appointment_schedule_events_operation_check" CHECK (operation = ANY (ARRAY['move'::text, 'swap'::text, 'duration'::text, 'manual_fit'::text]));
ALTER TABLE public."appointment_schedule_events" ADD CONSTRAINT "appointment_schedule_events_pkey" PRIMARY KEY (id);
CREATE TABLE public."cash_register_movements" ("id" uuid DEFAULT gen_random_uuid() NOT NULL,
"session_id" uuid NOT NULL,
"studio_id" uuid NOT NULL,
"appointment_id" uuid,
"movement_type" text NOT NULL,
"payment_method" text DEFAULT 'cash'::text NOT NULL,
"amount" numeric(10,2) NOT NULL,
"description" text NOT NULL,
"occurred_at" timestamp with time zone DEFAULT now() NOT NULL,
"created_by" uuid,
"created_at" timestamp with time zone DEFAULT now() NOT NULL,
"source_key" text);
ALTER TABLE public."cash_register_movements" ADD CONSTRAINT "cash_register_movements_amount_check" CHECK (amount >= 0::numeric);
ALTER TABLE public."cash_register_movements" ADD CONSTRAINT "cash_register_movements_movement_type_check" CHECK (movement_type = ANY (ARRAY['service_payment'::text, 'product_payment'::text, 'online_payment'::text, 'manual_in'::text, 'manual_out'::text, 'sangria'::text, 'transfer_in'::text, 'transfer_out'::text]));
ALTER TABLE public."cash_register_movements" ADD CONSTRAINT "cash_register_movements_payment_method_check" CHECK (payment_method = ANY (ARRAY['cash'::text, 'mb_way'::text, 'card'::text, 'bank_transfer'::text, 'other'::text]));
ALTER TABLE public."cash_register_movements" ADD CONSTRAINT "cash_register_movements_pkey" PRIMARY KEY (id);
CREATE TABLE public."financial_audit_logs" ("id" uuid DEFAULT gen_random_uuid() NOT NULL,
"studio_id" uuid,
"actor_user_id" uuid,
"entity_type" text NOT NULL,
"entity_id" uuid,
"action" text NOT NULL,
"amount_cents" integer,
"currency" text DEFAULT 'eur'::text NOT NULL,
"metadata" jsonb DEFAULT '{}'::jsonb NOT NULL,
"created_at" timestamp with time zone DEFAULT now() NOT NULL);
ALTER TABLE public."financial_audit_logs" ADD CONSTRAINT "financial_audit_logs_pkey" PRIMARY KEY (id);
CREATE TABLE public."joint_payment_attempts" ("id" uuid DEFAULT gen_random_uuid() NOT NULL,
"appointment_id" uuid NOT NULL,
"studio_id" uuid NOT NULL,
"request_key" uuid NOT NULL,
"service_line_id" uuid,
"amount_cents" integer NOT NULL,
"status" text NOT NULL,
"created_at" timestamp with time zone DEFAULT now() NOT NULL,
"updated_at" timestamp with time zone DEFAULT now() NOT NULL);
ALTER TABLE public."joint_payment_attempts" ADD CONSTRAINT "joint_payment_attempts_amount_cents_check" CHECK (amount_cents > 0);
ALTER TABLE public."joint_payment_attempts" ADD CONSTRAINT "joint_payment_attempts_status_check" CHECK (status = ANY (ARRAY['creating'::text, 'pending'::text, 'succeeded'::text, 'failed'::text, 'canceled'::text]));
ALTER TABLE public."joint_payment_attempts" ADD CONSTRAINT "joint_payment_attempts_pkey" PRIMARY KEY (id);
ALTER TABLE public."joint_payment_attempts" ADD CONSTRAINT "joint_payment_attempts_appointment_id_request_key_key" UNIQUE (appointment_id, request_key);
CREATE TABLE public."joint_service_payment_allocations" ("id" uuid DEFAULT gen_random_uuid() NOT NULL,
"appointment_id" uuid NOT NULL,
"service_line_id" uuid NOT NULL,
"cash_movement_id" uuid,
"attempt_id" uuid,
"amount_cents" integer NOT NULL,
"created_at" timestamp with time zone DEFAULT now() NOT NULL);
ALTER TABLE public."joint_service_payment_allocations" ADD CONSTRAINT "joint_service_payment_allocations_amount_cents_check" CHECK (amount_cents > 0);
ALTER TABLE public."joint_service_payment_allocations" ADD CONSTRAINT "joint_service_payment_allocations_check" CHECK ((cash_movement_id IS NULL) <> (attempt_id IS NULL));
ALTER TABLE public."joint_service_payment_allocations" ADD CONSTRAINT "joint_service_payment_allocations_pkey" PRIMARY KEY (id);
ALTER TABLE public."joint_service_payment_allocations" ADD CONSTRAINT "joint_service_payment_allocat_service_line_id_cash_movement_key" UNIQUE (service_line_id, cash_movement_id);
ALTER TABLE public."joint_service_payment_allocations" ADD CONSTRAINT "joint_service_payment_allocation_service_line_id_attempt_id_key" UNIQUE (service_line_id, attempt_id);
CREATE TABLE public."payment_intents" ("id" uuid DEFAULT gen_random_uuid() NOT NULL,
"studio_id" uuid NOT NULL,
"appointment_id" uuid,
"stripe_payment_intent_id" text,
"client_secret" text,
"amount_cents" integer NOT NULL,
"currency" text DEFAULT 'eur'::text NOT NULL,
"method" text NOT NULL,
"status" text DEFAULT 'requires_action'::text NOT NULL,
"multibanco_entity" text,
"multibanco_reference" text,
"hosted_voucher_url" text,
"expires_at" timestamp with time zone,
"created_at" timestamp with time zone DEFAULT now() NOT NULL,
"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
"booking_request_id" uuid,
"failure_reason" text,
"stripe_checkout_session_id" text,
"stripe_connect_account_id" text,
"stripe_charge_id" text,
"stripe_balance_transaction_id" text,
"gross_amount_cents" integer,
"stripe_fee_cents" integer,
"net_amount_cents" integer,
"available_on" timestamp with time zone,
"financial_details_status" text DEFAULT 'pending'::text NOT NULL,
"booking_reconciled_at" timestamp with time zone,
"booking_reconciliation_first_failed_at" timestamp with time zone,
"booking_reconciliation_error_code" text,
"joint_payment_attempt_id" uuid);
ALTER TABLE public."payment_intents" ADD CONSTRAINT "payment_intents_method_check" CHECK (method = ANY (ARRAY['mb_way'::text, 'card'::text, 'multibanco'::text]));
ALTER TABLE public."payment_intents" ADD CONSTRAINT "payment_intents_status_check" CHECK (status = ANY (ARRAY['requires_action'::text, 'processing'::text, 'succeeded'::text, 'failed'::text, 'expired'::text, 'canceled'::text]));
ALTER TABLE public."payment_intents" ADD CONSTRAINT "payment_intents_pkey" PRIMARY KEY (id);
ALTER TABLE public."payment_intents" ADD CONSTRAINT "payment_intents_stripe_payment_intent_id_key" UNIQUE (stripe_payment_intent_id);
CREATE TABLE public."clients" ("id" uuid DEFAULT gen_random_uuid() NOT NULL,
"studio_id" uuid NOT NULL,
"name" text NOT NULL,
"phone" text NOT NULL,
"email" text,
"notes" text,
"total_visits" integer DEFAULT 0 NOT NULL,
"total_spent" numeric(10,2) DEFAULT 0 NOT NULL,
"created_at" timestamp with time zone DEFAULT now() NOT NULL,
"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
"booking_status" text DEFAULT 'active'::text NOT NULL,
"suspended_until" date,
"block_reason" text,
"auth_user_id" uuid,
"avatar_url" text,
"date_of_birth" date,
"account_kind" text DEFAULT 'visitor'::text NOT NULL,
"contact_consent_at" timestamp with time zone,
"contact_consent_version" text,
"policy_accepted_at" timestamp with time zone,
"policy_version" text,
"notification_consent_at" timestamp with time zone,
"notification_consent_status" text,
"archived_at" timestamp with time zone);
ALTER TABLE public."clients" ADD CONSTRAINT "clients_account_kind_check" CHECK (account_kind = ANY (ARRAY['visitor'::text, 'account'::text]));
ALTER TABLE public."clients" ADD CONSTRAINT "clients_booking_status_check" CHECK (booking_status = ANY (ARRAY['active'::text, 'suspended'::text, 'blocked'::text]));
ALTER TABLE public."clients" ADD CONSTRAINT "clients_notification_consent_status_check" CHECK (notification_consent_status IS NULL OR (notification_consent_status = ANY (ARRAY['granted'::text, 'denied'::text, 'default'::text])));
ALTER TABLE public."clients" ADD CONSTRAINT "clients_pkey" PRIMARY KEY (id);
ALTER TABLE public."clients" ADD CONSTRAINT "clients_studio_id_phone_key" UNIQUE (studio_id, phone);
CREATE TABLE public."customer_referrals" ("id" uuid DEFAULT gen_random_uuid() NOT NULL,
"studio_id" uuid NOT NULL,
"referrer_client_id" uuid,
"referred_client_id" uuid,
"booking_request_id" uuid,
"appointment_id" uuid,
"referral_code" text NOT NULL,
"status" text DEFAULT 'pending_completion'::text NOT NULL,
"rejection_reason" text,
"referred_client_was_existing" boolean DEFAULT false NOT NULL,
"completed_at" timestamp with time zone,
"created_at" timestamp with time zone DEFAULT now() NOT NULL,
"updated_at" timestamp with time zone DEFAULT now() NOT NULL);
ALTER TABLE public."customer_referrals" ADD CONSTRAINT "customer_referrals_status_check" CHECK (status = ANY (ARRAY['pending_completion'::text, 'completed'::text, 'rejected'::text]));
ALTER TABLE public."customer_referrals" ADD CONSTRAINT "customer_referrals_pkey" PRIMARY KEY (id);
CREATE TABLE public."services" ("id" uuid DEFAULT gen_random_uuid() NOT NULL,
"studio_id" uuid NOT NULL,
"category_id" uuid,
"name" text NOT NULL,
"description" text,
"duration_min" integer NOT NULL,
"price" numeric(10,2) NOT NULL,
"is_recommended" boolean DEFAULT false NOT NULL,
"is_active" boolean DEFAULT true NOT NULL,
"media" jsonb DEFAULT '[]'::jsonb NOT NULL,
"sort_order" integer DEFAULT 0 NOT NULL,
"created_at" timestamp with time zone DEFAULT now() NOT NULL,
"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
"commission_percent" integer,
"deposit_recipient" text,
"deposit_professional_percent" integer);
ALTER TABLE public."services" ADD CONSTRAINT "services_commission_percent_range" CHECK (commission_percent IS NULL OR commission_percent >= 0 AND commission_percent <= 100);
ALTER TABLE public."services" ADD CONSTRAINT "services_deposit_professional_percent_range" CHECK (deposit_professional_percent IS NULL OR deposit_professional_percent >= 0 AND deposit_professional_percent <= 100);
ALTER TABLE public."services" ADD CONSTRAINT "services_deposit_recipient_valid" CHECK (deposit_recipient IS NULL OR (deposit_recipient = ANY (ARRAY['studio'::text, 'professional'::text, 'split'::text])));
ALTER TABLE public."services" ADD CONSTRAINT "services_duration_min_check" CHECK (duration_min >= 0);
ALTER TABLE public."services" ADD CONSTRAINT "services_price_check" CHECK (price >= 0::numeric);
ALTER TABLE public."services" ADD CONSTRAINT "services_pkey" PRIMARY KEY (id);
CREATE TABLE public."staff" ("id" uuid DEFAULT gen_random_uuid() NOT NULL,
"studio_id" uuid NOT NULL,
"user_id" uuid,
"name" text NOT NULL,
"role" text,
"bio" text,
"photo_url" text,
"rating" numeric(2,1),
"is_active" boolean DEFAULT true NOT NULL,
"sort_order" integer DEFAULT 0 NOT NULL,
"created_at" timestamp with time zone DEFAULT now() NOT NULL,
"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
"commission_percent" integer,
"deposit_recipient" text,
"deposit_professional_percent" integer,
"whatsapp" text,
"invite_token" text,
"invite_role" text,
"invite_status" text DEFAULT 'pending'::text,
"invite_expires_at" timestamp with time zone,
"invite_code" text,
"current_status" text DEFAULT 'available'::text NOT NULL,
"reviews_count" integer DEFAULT 0 NOT NULL);
ALTER TABLE public."staff" ADD CONSTRAINT "staff_commission_percent_range" CHECK (commission_percent IS NULL OR commission_percent >= 0 AND commission_percent <= 100);
ALTER TABLE public."staff" ADD CONSTRAINT "staff_current_status_check" CHECK (current_status = ANY (ARRAY['online'::text, 'available'::text, 'busy'::text, 'absent'::text]));
ALTER TABLE public."staff" ADD CONSTRAINT "staff_deposit_professional_percent_range" CHECK (deposit_professional_percent IS NULL OR deposit_professional_percent >= 0 AND deposit_professional_percent <= 100);
ALTER TABLE public."staff" ADD CONSTRAINT "staff_deposit_recipient_valid" CHECK (deposit_recipient IS NULL OR (deposit_recipient = ANY (ARRAY['studio'::text, 'professional'::text, 'split'::text])));
ALTER TABLE public."staff" ADD CONSTRAINT "staff_pkey" PRIMARY KEY (id);
ALTER TABLE public."staff" ADD CONSTRAINT "staff_invite_token_key" UNIQUE (invite_token);
CREATE TABLE public."staff_availability" ("id" uuid DEFAULT gen_random_uuid() NOT NULL,
"staff_id" uuid NOT NULL,
"studio_id" uuid NOT NULL,
"weekday" smallint NOT NULL,
"start_time" time without time zone NOT NULL,
"end_time" time without time zone NOT NULL);
ALTER TABLE public."staff_availability" ADD CONSTRAINT "staff_availability_check" CHECK (end_time > start_time);
ALTER TABLE public."staff_availability" ADD CONSTRAINT "staff_availability_weekday_check" CHECK (weekday >= 0 AND weekday <= 6);
ALTER TABLE public."staff_availability" ADD CONSTRAINT "staff_availability_pkey" PRIMARY KEY (id);
CREATE TABLE public."staff_services" ("staff_id" uuid NOT NULL,
"service_id" uuid NOT NULL);
ALTER TABLE public."staff_services" ADD CONSTRAINT "staff_services_pkey" PRIMARY KEY (staff_id, service_id);
CREATE TABLE public."staff_time_off" ("id" uuid DEFAULT gen_random_uuid() NOT NULL,
"staff_id" uuid NOT NULL,
"studio_id" uuid NOT NULL,
"starts_at" timestamp with time zone NOT NULL,
"ends_at" timestamp with time zone NOT NULL,
"reason" text);
ALTER TABLE public."staff_time_off" ADD CONSTRAINT "staff_time_off_check" CHECK (ends_at > starts_at);
ALTER TABLE public."staff_time_off" ADD CONSTRAINT "staff_time_off_pkey" PRIMARY KEY (id);
CREATE TABLE public."studios" ("id" uuid DEFAULT gen_random_uuid() NOT NULL,
"slug" text NOT NULL,
"name" text NOT NULL,
"tagline" text,
"description" text,
"hero_image_url" text,
"logo_url" text,
"brand_color" text,
"location" text,
"phone" text,
"email" text,
"whatsapp" text,
"instagram" text,
"timezone" text DEFAULT 'Europe/Lisbon'::text NOT NULL,
"currency" text DEFAULT 'EUR'::text NOT NULL,
"plan" subscription_plan DEFAULT 'trial'::subscription_plan NOT NULL,
"trial_ends_at" timestamp with time zone DEFAULT (now() + '14 days'::interval),
"is_active" boolean DEFAULT true NOT NULL,
"rating" numeric(2,1),
"reviews_count" integer DEFAULT 0 NOT NULL,
"created_at" timestamp with time zone DEFAULT now() NOT NULL,
"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
"onboarding_completed_at" timestamp with time zone,
"payment_policy" text DEFAULT 'pre_payment'::text NOT NULL,
"accepted_payment_methods" text[] DEFAULT ARRAY['mb_way'::text, 'card'::text] NOT NULL,
"deposit_percent" integer DEFAULT 25 NOT NULL,
"commission_percent" integer DEFAULT 50 NOT NULL,
"deposit_recipient" text DEFAULT 'studio'::text NOT NULL,
"deposit_professional_percent" integer DEFAULT 0 NOT NULL,
"stripe_customer_id" text,
"stripe_subscription_id" text,
"subscription_status" text DEFAULT 'trialing'::text NOT NULL,
"subscription_current_period_end" timestamp with time zone,
"subscription_cancel_at_period_end" boolean DEFAULT false NOT NULL,
"premium_access_until" timestamp with time zone,
"public_amenities" jsonb DEFAULT '{"wifi": true, "parking": {"type": "none", "available": false, "easy_access": false}, "comforts": {"tv": false, "other": "", "water": true, "coffee": false, "children": false, "accessibility": false, "air_conditioning": true}, "payments": {"card": false, "cash": true, "other": "", "mb_way": true, "multibanco": true}}'::jsonb NOT NULL,
"min_booking_notice_min" integer DEFAULT 30 NOT NULL,
"whatsapp_auto_send_enabled" boolean DEFAULT true NOT NULL,
"whatsapp_default_message" text,
"business_segment" text DEFAULT 'beauty'::text NOT NULL,
"hero_gallery_urls" jsonb DEFAULT '[]'::jsonb NOT NULL,
"cancellation_min_notice_hours" integer DEFAULT 24 NOT NULL,
"cancellation_after_deadline_policy" text DEFAULT 'non_refundable'::text NOT NULL,
"refund_requests_enabled" boolean DEFAULT true NOT NULL,
"cancellation_policy_text" text,
"legal_policy_version" text DEFAULT '2026-05-28'::text NOT NULL,
"trial_used_at" timestamp with time zone,
"studio_policy_settings" jsonb DEFAULT '{}'::jsonb NOT NULL,
"stripe_connect_account_id" text,
"stripe_connect_charges_enabled" boolean DEFAULT false NOT NULL,
"stripe_connect_payouts_enabled" boolean DEFAULT false NOT NULL,
"stripe_connect_onboarding_completed" boolean DEFAULT false NOT NULL,
"stripe_connect_status" text DEFAULT 'not_connected'::text NOT NULL,
"referral_code" text,
"owner_name" text,
"trial_claimed_at" timestamp with time zone DEFAULT now(),
"trial_identity_phone" text,
"trial_identity_studio_name" text,
"trial_identity_slug" text,
"trial_identity_ip_hash" text,
"trial_identity_device_fingerprint_hash" text,
"trial_identity_nif" text,
"trial_identity_stripe_account_id" text,
"trial_blocked_reason" text,
"staff_agenda_visibility" text DEFAULT 'private'::text NOT NULL,
"stripe_connect_mb_way_payments_enabled" boolean DEFAULT false NOT NULL,
"appointment_reminder_minutes" smallint DEFAULT 120 NOT NULL,
"attendance_grace_minutes" smallint DEFAULT 30 NOT NULL,
"booking_flow_mode" text DEFAULT 'online'::text NOT NULL,
"booking_request_professional_mode" text DEFAULT 'hidden'::text NOT NULL,
"plan_tier" text DEFAULT 'free'::text NOT NULL,
"agenda_view" text DEFAULT 'separada_por_profissional'::text NOT NULL);
ALTER TABLE public."studios" ADD CONSTRAINT "studios_accepted_payment_methods_no_multibanco" CHECK (NOT accepted_payment_methods @> ARRAY['multibanco'::text]);
ALTER TABLE public."studios" ADD CONSTRAINT "studios_agenda_view_check" CHECK (agenda_view = ANY (ARRAY['separada_por_profissional'::text, 'unificada'::text]));
ALTER TABLE public."studios" ADD CONSTRAINT "studios_appointment_reminder_minutes_range" CHECK (appointment_reminder_minutes >= 0 AND appointment_reminder_minutes <= 10080);
ALTER TABLE public."studios" ADD CONSTRAINT "studios_attendance_grace_minutes_range" CHECK (attendance_grace_minutes >= 0 AND attendance_grace_minutes <= 1440);
ALTER TABLE public."studios" ADD CONSTRAINT "studios_booking_flow_mode_check" CHECK (booking_flow_mode = ANY (ARRAY['online'::text, 'request'::text]));
ALTER TABLE public."studios" ADD CONSTRAINT "studios_booking_request_professional_mode_check" CHECK (booking_request_professional_mode = ANY (ARRAY['hidden'::text, 'showcase'::text, 'preference'::text]));
ALTER TABLE public."studios" ADD CONSTRAINT "studios_business_segment_check" CHECK (business_segment = ANY (ARRAY['beauty'::text, 'barbershop'::text, 'nail_studio'::text, 'clinic'::text, 'other'::text]));
ALTER TABLE public."studios" ADD CONSTRAINT "studios_commission_percent_range" CHECK (commission_percent >= 0 AND commission_percent <= 100);
ALTER TABLE public."studios" ADD CONSTRAINT "studios_deposit_percent_check" CHECK (deposit_percent >= 0 AND deposit_percent <= 100);
ALTER TABLE public."studios" ADD CONSTRAINT "studios_deposit_professional_percent_range" CHECK (deposit_professional_percent >= 0 AND deposit_professional_percent <= 100);
ALTER TABLE public."studios" ADD CONSTRAINT "studios_deposit_recipient_valid" CHECK (deposit_recipient = ANY (ARRAY['studio'::text, 'professional'::text, 'split'::text]));
ALTER TABLE public."studios" ADD CONSTRAINT "studios_min_booking_notice_min_range" CHECK (min_booking_notice_min >= 0 AND min_booking_notice_min <= 10080);
ALTER TABLE public."studios" ADD CONSTRAINT "studios_payment_policy_check" CHECK (payment_policy = ANY (ARRAY['pay_in_studio'::text, 'pre_payment'::text]));
ALTER TABLE public."studios" ADD CONSTRAINT "studios_plan_tier_valid" CHECK (plan_tier = ANY (ARRAY['free'::text, 'pro'::text, 'premium'::text]));
ALTER TABLE public."studios" ADD CONSTRAINT "studios_staff_agenda_visibility_check" CHECK (staff_agenda_visibility = ANY (ARRAY['private'::text, 'team_busy'::text, 'team_basic'::text]));
ALTER TABLE public."studios" ADD CONSTRAINT "studios_subscription_status_valid" CHECK (subscription_status = ANY (ARRAY['trialing'::text, 'active'::text, 'past_due'::text, 'canceled'::text, 'unpaid'::text, 'incomplete'::text, 'incomplete_expired'::text, 'paused'::text]));
ALTER TABLE public."studios" ADD CONSTRAINT "studios_pkey" PRIMARY KEY (id);
ALTER TABLE public."studios" ADD CONSTRAINT "studios_referral_code_key" UNIQUE (referral_code);
ALTER TABLE public."studios" ADD CONSTRAINT "studios_slug_key" UNIQUE (slug);
CREATE TABLE public."upsell_offers" ("id" uuid DEFAULT gen_random_uuid() NOT NULL,
"studio_id" uuid NOT NULL,
"trigger_service_id" uuid NOT NULL,
"offered_service_id" uuid NOT NULL,
"discounted_price" numeric(10,2) NOT NULL,
"description" text,
"is_active" boolean DEFAULT true NOT NULL,
"conversions_count" integer DEFAULT 0 NOT NULL,
"extra_revenue" numeric(10,2) DEFAULT 0 NOT NULL,
"created_at" timestamp with time zone DEFAULT now() NOT NULL,
"views_count" integer DEFAULT 0 NOT NULL,
"discount_type" text DEFAULT 'price'::text NOT NULL,
"discount_value" numeric(10,2),
"display_mode" text DEFAULT 'both'::text NOT NULL,
"duration_min" integer);
ALTER TABLE public."upsell_offers" ADD CONSTRAINT "upsell_offers_discount_type_check" CHECK (discount_type = ANY (ARRAY['price'::text, 'percent'::text, 'fixed'::text]));
ALTER TABLE public."upsell_offers" ADD CONSTRAINT "upsell_offers_display_mode_check" CHECK (display_mode = ANY (ARRAY['percent'::text, 'amount'::text, 'both'::text]));
ALTER TABLE public."upsell_offers" ADD CONSTRAINT "upsell_offers_duration_min_check" CHECK (duration_min IS NULL OR duration_min >= 0);
ALTER TABLE public."upsell_offers" ADD CONSTRAINT "upsell_offers_pkey" PRIMARY KEY (id);
ALTER TABLE public."upsell_offers" ADD CONSTRAINT "upsell_offers_trigger_service_id_offered_service_id_key" UNIQUE (trigger_service_id, offered_service_id);
CREATE TABLE public."user_roles" ("id" uuid DEFAULT gen_random_uuid() NOT NULL,
"user_id" uuid NOT NULL,
"studio_id" uuid,
"role" app_role NOT NULL,
"created_at" timestamp with time zone DEFAULT now() NOT NULL);
ALTER TABLE public."user_roles" ADD CONSTRAINT "user_roles_pkey" PRIMARY KEY (id);
ALTER TABLE public."user_roles" ADD CONSTRAINT "user_roles_user_id_studio_id_role_key" UNIQUE (user_id, studio_id, role);
ALTER TABLE public.clients ADD UNIQUE(id,studio_id);
ALTER TABLE public.staff ADD UNIQUE(id,studio_id);

