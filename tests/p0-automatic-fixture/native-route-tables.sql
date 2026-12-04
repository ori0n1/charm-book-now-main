CREATE TABLE public.appointment_manual_whatsapp_opens("id" uuid DEFAULT gen_random_uuid() NOT NULL,
"studio_id" uuid NOT NULL,
"appointment_id" uuid NOT NULL,
"client_id" uuid NOT NULL,
"opened_by" uuid NOT NULL,
"opened_at" timestamp with time zone DEFAULT clock_timestamp() NOT NULL);
ALTER TABLE public.appointment_manual_whatsapp_opens ADD PRIMARY KEY(id);
CREATE TABLE public.profiles("id" uuid NOT NULL,
"full_name" text,
"avatar_url" text,
"phone" text,
"created_at" timestamp with time zone DEFAULT now() NOT NULL,
"updated_at" timestamp with time zone DEFAULT now() NOT NULL);
ALTER TABLE public.profiles ADD PRIMARY KEY(id);
CREATE TABLE public.refund_requests("id" uuid DEFAULT gen_random_uuid() NOT NULL,
"studio_id" uuid NOT NULL,
"appointment_id" uuid,
"booking_request_id" uuid,
"payment_intent_id" uuid,
"client_name" text,
"client_phone" text,
"client_email" text,
"reason" text NOT NULL,
"status" text DEFAULT 'pending'::text NOT NULL,
"decision_note" text,
"reviewed_at" timestamp with time zone,
"created_at" timestamp with time zone DEFAULT now() NOT NULL,
"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
"platform_processed_at" timestamp with time zone,
"platform_processed_by" uuid,
"stripe_refund_id" text,
"refund_method" text,
"admin_notes" text);
ALTER TABLE public.refund_requests ADD PRIMARY KEY(id);
CREATE TABLE public.whatsapp_message_logs("id" uuid DEFAULT gen_random_uuid() NOT NULL,
"studio_id" uuid NOT NULL,
"appointment_id" uuid,
"payment_intent_id" uuid,
"idempotency_key" text NOT NULL,
"provider" text DEFAULT 'twilio_whatsapp_sandbox'::text NOT NULL,
"recipient_phone" text,
"status" text NOT NULL,
"reason" text,
"provider_message_id" text,
"message" text,
"payload" jsonb DEFAULT '{}'::jsonb NOT NULL,
"created_at" timestamp with time zone DEFAULT now() NOT NULL,
"updated_at" timestamp with time zone DEFAULT now() NOT NULL);
ALTER TABLE public.whatsapp_message_logs ADD PRIMARY KEY(id);
ALTER TABLE public.refund_requests ADD FOREIGN KEY(payment_intent_id) REFERENCES public.payment_intents(id);

