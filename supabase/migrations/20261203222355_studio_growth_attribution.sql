create table public.studio_growth_attribution (
  studio_id uuid primary key references public.studios(id) on delete cascade,
  utm_source text not null check (utm_source ~ '^[a-z0-9][a-z0-9._-]{0,79}$'),
  utm_campaign text not null check (utm_campaign ~ '^[a-z0-9][a-z0-9._-]{0,79}$'),
  utm_medium text check (utm_medium ~ '^[a-z0-9][a-z0-9._-]{0,79}$'),
  utm_content text check (utm_content ~ '^[a-z0-9][a-z0-9._-]{0,79}$'),
  recorded_at timestamptz not null default now()
);
alter table public.studio_growth_attribution enable row level security;
revoke all on public.studio_growth_attribution from public, anon, authenticated;
grant select, insert, delete on public.studio_growth_attribution to service_role;
comment on table public.studio_growth_attribution is 'First-party consented campaign labels for newly onboarded studios; server only; never use for authorization.';
create view public.studio_growth_funnel with (security_invoker=true) as
select a.utm_source, a.utm_campaign, a.utm_medium,
 count(*)::integer as studios_created,
 count(*) filter (where s.onboarding_completed_at is not null)::integer as activated,
 count(*) filter (where s.trial_claimed_at is not null)::integer as trial_started,
 count(*) filter (where s.trial_claimed_at is not null and s.trial_ends_at <= now())::integer as trial_ended,
 count(*) filter (where exists (
 select 1 from public.platform_billing_events b
 where b.studio_id = s.id and b.event_type in ('invoice.paid','invoice.payment_succeeded')
 and b.created_at >= a.recorded_at
 and b.payload #>> '{data,object,currency}' = 'eur'
 and case when (b.payload #>> '{data,object,amount_paid}') ~ '^[0-9]{1,12}$'
 then (b.payload #>> '{data,object,amount_paid}')::numeric > 0 else false end
 ))::integer as paid_studios
from public.studio_growth_attribution a join public.studios s on s.id=a.studio_id
group by a.utm_source, a.utm_campaign, a.utm_medium;
revoke all on public.studio_growth_funnel from public, anon, authenticated;
grant select on public.studio_growth_funnel to service_role;
