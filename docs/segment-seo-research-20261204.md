# Bellza · aquisiçāo orgânica de proprietários, 4 dezembro 2026

Candidate local-only from official base `550deeb`; separate from technical SEO repair candidate `138b7da`. No deployment, no DNS, no SQL, no customer writes, no paid campaigns.

## Evidence and scope

The Search Console snapshot supplied to this task contains 37 clicks and 623 impressions in 28 days, with 36 associated to studio pages and zero homepage clicks. Aggregate CTR (~5.94%) is not a SaaS acquisition KPI: a consumer finding an individual studio is a different intent from a salon owner evaluating management software. Maintain public studio indexing and avoid redirecting those pages; measure the three new buyer-oriented landing paths separately.

Evidence is directional only. Search results in Portuguese Portugal on 04/12 showed competing vendor landing pages dedicated to salon owners, barbers and aesthetic professionals. No paid keyword-volume data was available, so no monthly volume, ranking guarantee or competitor conversion claim is asserted.

## Queries and competitor observations

| Buyer-intent candidate | Primary route | Evidence (vendor's own published pages, checked today) | Bellza content decision |
| --- | --- | --- | --- |
| software de gestão para salões de beleza; software de marcações para cabeleireiros; agenda online para salão | /software-saloes-beleza | Glowy describes online bookings for salon businesses: https://glowy.pt/ ; Punctual explicitly frames the audience as hairdressers: https://punctual.pt/pt/gestao-de-marcacoes/cabeleireiros | Emphasise services of different durations, specialities by staff, direct reservations and starting with a few core services. |
| software para barbearias; agenda online para barbeiros; software de marcações para barbearias | /software-barbearias | Milu: https://www.milu.pt/barbearias ; Reserv: https://reserv.pt/barbearias/ ; AgendaBarber: https://www.agenda-barber.pt/ | Emphasise distinct services, schedules by barber, existing in-person and manually accepted reservations, direct link to regular clients. |
| software de marcações para centros de estética; agenda online para esteticistas; software de gestão para estúdio de estética | /software-estetica | Privie: https://privie.pt/ ; Activitly: https://activitly.modulardigital.pt/agenda-online-estetica | Emphasise protection of treatment time and service durations, optional deposit, WhatsApp allowance and follow-up; explicitly not software clínico / medical records. |

These are proposed search clusters, not reported search volumes. Do not target consumer intent such as "barbearia perto de mim", "marcação cabeleireiro Braga", treatment prices, or local appointment directories. Do not invent city landing pages, imitate competitor copy or claim unsupported superiority. Local studio pages already serve consumer discovery.

## Candidate deliverables

- Three substantive, original PT-PT pages using the existing Bellza header, footer, real agenda demo with fictitious-demo caption, and local styling. Visible practical workflows, distinct FAQs, relevant plan boundaries and 14-day free trial CTA.
- Titles, descriptions, self-canonicals, Open Graph, Twitter and BreadcrumbList/WebPage JSON-LD. No fake reviews, ratings, claims or fabricated traffic.
- Visible links from homepage and blog index; reciprocal links from relevant existing articles back to the new segment pages; all three paths included in sitemap while preserving 10 existing editorial articles and eligible studio rows.
- Shared pricing source `PRICING_PLANS` (Free €0, Pro €12.99, Premium €24.99 monthly at evaluation date). No copied competitor pricing or false urgency.
- No lead-tracking changes, no checkout calls, no new dependencies. Candidate can be merged after technical repair safely reconciles the sitemap edits and current official base.

## Editorial backlog, not published

1. "Como escolher um software de marcações para o seu salão" — practical buyer checklist: direct reservations, staff availability, service duration setup, transparent plan limits, deposit/reminder terms, test and export process. Link to salon/estética/barbearia pages. Avoid generic brand ranking without verifiable feature-by-feature primary sources.
2. "Como organizar a agenda de uma barbearia com vários barbeiros" — concrete workflow and manual bookings; backlink to /software-barbearias.
3. "Como definir a duração das sessões num estúdio de estética" — preparation/cleaning, settings, postponements; backlink to /software-estetica. No medical claims.
4. Rework the ten articles' locale consistency where necessary in a separate scoped change; these new pages were authored in PT-PT while some existing article titles retain Brazilian Portuguese. Avoid changing historic slugs without an approved redirect plan.

## Measurement and publishing gate

- Do not publish until Silas approves the exact reconciled candidate and official production baseline has been reconfirmed. Technical SEO candidate `138b7da` has overlapping sitemap scope: merge deliberately, re-run its tests and all segment tests. Never blindly overwrite that candidate.
- After publication, verify the three routes, canonical and HTTP indexability under real production policy, crawlable internal links, and sitemap contents. Submit sitemap via verified Search Console capability only after publication authorization; don't promise indexing.
- Compare 28-day page-level Search Console impressions, nonbrand buyer queries, click-through rate and landing paths. Separate consumer studio pages, homepage, editorial URLs, and buyer segment URLs. Record missing data as unknown.
- If attribution is approved, measure trial registrations and later paying active studios by segment without counting clicks as leads or signups as paying customers. No changes to analytics consent, production account data or financial operations in this candidate.
