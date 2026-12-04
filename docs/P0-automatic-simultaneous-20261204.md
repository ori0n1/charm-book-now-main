# P0 – automatic simultaneous occupancy (local candidate)

Verified production source: deployed source `f8e7909b067ff53762866a57cf41f97899afb1a3`; official metadata baseline `7b41cb8381bc722f9ec516780c2748b9791dc728`. No production traffic, database mutation or shared staging migration performed.

Existing public joint creation and payment confirmation already schedule each professional's normal service durations serially within that person's lane, while different staff lanes start concurrently. The defect reproduced in management availability: parent envelope only, so primary staff stayed falsely blocked and secondary staff appeared falsely free. It also missed secondary joint payment holds. Manual multi-service creation always used a global sequential cursor. This fix uses actual explicit line occupancy and active request/hold intervals for management availability and diagnostics; manual scheduling preserves sequential by default with an explicit simultaneous choice. 90/45/20 minutes on separate staff take 90 minutes overall; repeated staff sum only their own lane. No catalog combination configuration. Actual conflicts, time off and opening hours remain enforced. Existing explicit dependency offsets are preserved for legacy pure moves rather than inferred from staff identity. No customer-wide conflict rule introduced. When explicit intervals are edited independently they remain authoritative. No financial rules changed.

Migration adds nullable schedule_mode, records it for new operations and does not backfill historical appointments. Existing reservations are left intact. Read-only audit: 87 future confirmed, 14 multi-service, 3 positively linked to converted joint requests; the three already satisfy lane durations. Remaining records may be truly sequential; do not shorten or reconstruct them by inference. The corrected predicate releases falsely occupied slots without rewriting valid persisted intervals. Any ambiguous legacy segment changes require separate evidence/review.

## Local validation

From repository root, install project dependencies and the fixture runtime `npm install --no-save --package-lock=false @electric-sql/pglite@0.6.1` in a clean QA checkout. Then run:

```
node tests/p0-automatic-fixture/run.mjs
npm run typecheck
node --test tests/automatic-simultaneous-occupancy.test.mjs tests/attendance-availability.test.mjs tests/agenda-payment-summary.test.mjs tests/booking-payment-phone.test.mjs tests/account-booking-phone.test.mjs
```

Exact read-only production catalog metadata for 4 core tables (72 columns, 38 constraints, 20 of 31 triggers actually loaded), original active scheduling RPC bodies, pricing resolver and owner access helpers. Synthetic A/B-style staff and service rows only; no production data. Nine groups exercise baseline defects, all four corrected management discrepancies, legacy hold confirmation and idempotence, public/manual/walk-in and repeated staff, sequential, real conflict guard, whole/independent reschedule, staged dependencies, same customer separate staff, manual full edit. Supporting schema/auth/entitlements are fixture stubs, 11 unrelated side-effect triggers omitted. No true managed RLS, integrated browser entry-point QA, real Stripe/WhatsApp/lifecycle testing or full production-schema parity; owner protected/structural paths parsed but not comprehensively executed. A read-only schema-only dump on the notebook was attempted; Docker-dependent tool stalled and yielded no bytes. No readiness claim for production.

## Staging gate and rollback

Shared staging `qflwsdrgdkkcxjnbxmis` currently lacks baseline joint RPCs (create_public_joint_booking, confirm_paid_joint_booking, reschedule_joint_service, verified booking wrapper, request hold helpers); it also contains unrelated pending attribution work. Do not apply this migration directly there. Prefer isolated full-schema QA clone (schema only, no customer data; synthetic QA A/B identities), verify exact baseline migration ledger and dependency schema plus roles/RLS/triggers and then apply candidate migration exclusively in that clone, exercise public/admin/manual/walk-in/paid and unpaid edit/reschedule plus conflict and tenant/finance regression, validate release and rollback. Upgrading existing shared staging requires explicit approved reconciliation after snapshotting attribution state; a separate project avoids overwriting it. Cloudflare upload/version 0% traffic is still pending; the local source candidate is not a deployment.

`p0-automatic-rollback-guarded.sql` restores original active functions, then removes additive objects only if there is no persisted schedule_mode. It intentionally aborts if any explicit mode exists. It is a review-only reverse migration, not an authorization to run. Once the new logic produces data, database rollback requires dedicated plan preserving booking semantics; worker rollback alone also needs compatibility verification. No rollback performed on any shared database.

## Native PostgreSQL extension of local QA (16:18 UTC)

Docker engine did not respond, so a pinned `embedded-postgres@17.6.0-beta.15` package supplied native PostgreSQL **17.6** in a local isolated cluster, listening only on loopback. The cluster is stopped at the end of the test. Package scripts were disabled during install; only its reviewed package-local symlink hydration script was run. Schema-only catalog reads captured 16 additional dependency tables (262 columns, 111 original constraints; 109 applied, excluding two foreign keys to out-of-scope cash sessions/service categories), in addition to 4 core tables (72 columns/38 constraints). No actual production rows, keys or credentials exported. All 13 scenario groups passed, including clean rollback and reapplication, protected paid edit with unchanged receipt row and €35 total, unpaid structural edit releasing the removed staff slot, and rollback guard aborting after explicit modes exist. The 32 triggers associated with the 16 additional tables are not loaded; auth/entitlement/lifecycle remain synthetic. This is native database verification, not managed Supabase/RLS parity.

To repeat in a clean Linux x64 QA checkout (ensure the dedicated local port 54632 is unused):

```
mkdir -p tmp/p0/native
npm install --prefix tmp/p0/native --no-audit --no-fund --ignore-scripts embedded-postgres@17.6.0-beta.15 @embedded-postgres/linux-x64@17.6.0-beta.15 @sparticuz/chromium@158.0.0
(cd tmp/p0/native/node_modules/@embedded-postgres/linux-x64 && node scripts/hydrate-symlinks.js)
node tests/p0-automatic-fixture/run-native.mjs
node_modules/.bin/esbuild tests/p0-automatic-fixture/native-visual.tsx --bundle --platform=browser --format=iife --outfile=tmp/p0/native-visual.js --define:process.env.NODE_ENV='"production"'
node tests/p0-automatic-fixture/native-visual.mjs
```

The component smoke requires the local candidate build in `dist/client/assets` (synthetic staging placeholders only). Real Chromium desktop 1280 and mobile 390 passed against synthetic rows actually emitted by native PostgreSQL: three cards start at the same vertical position, heights 150px/75px/33.328px corresponding to 90/45/20 mins, all marked joint; desktop click B selects correct service, mobile staff switch shows only B. External requests blocked. This exercises the actual timeline/helper components and CSS; not full authenticated admin or public routes.

Staging drift catalog comparison: 172 migrations in production versus 25 in shared staging (164 production IDs absent, 17 staging-specific including a baseline squash and attribution migration `20261203222406`). This is not a replay list. Crucial absent production chain `20261019180000`–`20261019200000` (joint service state, holds, availability, segment/parent guards, pricing, public creation, confirmation, paid dispatch, service actions, reschedule and payment guards); November 22–23 owner/manager manual fit migrations also absent. Catalog shows 67 relevant RPC signatures in production versus 37 in staging, 31 missing and 13 existing definitions differ. Current source only retains 29 baseline migration files. Blind replay could damage attribution and earlier staging-specific security migrations. Existing shared staging may be reused without extra compute costs only after scoped reconciliation approval, baseline schema/ACL/trigger diff and attribution preservation snapshot, and demonstrated reversible migration in an isolated local environment. No changes performed. Full QA gate remains authenticated QA A/B through actual public and admin routes, real managed schema and RLS roles, staging integration smoke, and exact Worker artifact/configuration comparison, before explicit upload approval and a separate traffic activation approval.
