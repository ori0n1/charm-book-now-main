-- Read-only preflight before any approved P0 release; run against official production only after reconfirming target.
WITH expected(signature,expected_hash) AS (VALUES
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
)
SELECT signature,expected_hash,md5(pg_get_functiondef(to_regprocedure(signature))) AS actual_hash,
       md5(pg_get_functiondef(to_regprocedure(signature))) IS NOT DISTINCT FROM expected_hash AS matches
FROM expected ORDER BY signature;
