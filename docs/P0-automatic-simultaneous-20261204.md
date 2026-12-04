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
