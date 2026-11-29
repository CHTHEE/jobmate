# Bank Transfer and TNG payment simulation

The owner supplied the installed Stage 4 [read-only postflight](../supabase/diagnostics/payment_recipient_simulation_v1_postflight.sql) showing 43 PASS, 0 FAIL and 1 runtime REVIEW. The [simplified Stage 4 candidate](../supabase/patches/payment_recipient_simulation_v1_candidate.sql) is retained for reference.

## Storage and authorization

A private table stores one Bank Transfer and one Touch 'n Go eWallet recipient per Worker. Bank details consist of bank name, account holder and a 6–34 digit account number. TNG takes the registered name and an 8–15 digit mobile number with optional leading plus. Numbers are text and keep leading zeros. Validation checks local formatting only. No provider verifies the details.

An authenticated active Worker can read their masked summaries and save replacement details. The upsert overwrites the old complete identifier and gives the new data a new opaque method ID. The UI asks the Worker to re-enter the full number to update it. Both recipient listings are masked by a server-generated column. Employers can list only for an authorized, eligible, confirmed and unrecorded settlement. This demo has no full-identifier read operation.

Private tables use RLS, explicit ACLs and postgres-owned RPCs with protected search paths. The design relies on database access controls and adds no application-layer field encryption. Complete identifiers enter the save RPC and its private table. Use fictional identifiers for tests, keep request bodies and bind values out of logs and reporting, and avoid copying them into labels or diagnostics. Replacing details clears the old value from the current logical row. Database backups and old storage versions follow existing database retention. No new user or Application foreign key restricts deletion.

## Checkout and receipt

Open the checkout from an eligible Employer Settlement Details page. Select Bank Transfer or TNG, review the masked recipient and confirmed salary, and enter an optional bonus. Pay Now (Simulation) opens a focused root-level screen. The progress duration is approximately 30 seconds and can be injected in tests. Cancellation before dispatch returns to checkout. After dispatch, the UI waits for an authoritative RPC result and shows a saved receipt only after a confirmed result.

The recorder authorizes the Employer, then locks Application → Settlement → Method. The attempted proposal ID and confirmed base are exact. A concurrent profile replacement either waits or makes the old method selection stale. Stage 3 validates settlement eligibility, salary and bonus and retains its unique payment-per-Application and request-ID guarantees. The snapshot stores method type, recipient name, bank, mask and payment/proposal references in the same transaction. It remains intact after recipient updates. An exact retry uses the stored snapshot before reading current recipient details. The original Stage 3 recorder can still record without a method, so method selection is optional at the database level. Legacy receipts display **No payment method recorded**.

Both authorized settlement parties can reopen saved receipts. Retries in the active screen reuse the original request ID and reconcile against the settlement before dispatching again. A full app/browser reload discards the in-memory attempt. On reopening, the app reads the authoritative settlement and Stage 3 uniqueness prevents another payment from being stored even if an earlier request was still in flight.

## Activation and remaining verification

Run `flutter run` to use the simulation. It is enabled by default in Debug, Profile and Release and requires Payment Handling. Use `flutter run --dart-define=JOBMATE_PAYMENT_RECIPIENT_SIMULATION=false` to switch to the existing Stage 3 simulated recording flow. No real banking, TNG or Billplz transaction occurs.

The owner reported all 11 manual checks passed, covering Bank and TNG detail saves, both Employer selections, the dedicated processing page, the approximately 30-second animation, success only after recording, correct receipt amounts and method, receipt access after signing in again, duplicate prevention, and account-switch isolation. The runtime REVIEW remains unresolved. These checks do not establish exhaustive JWT authorization, concurrency or penetration-test coverage.

## Historical manual deployment sequence

1. Confirm the intended Shared project and Stage 1–3 deployment records. Confirm recovery arrangements and obtain separate approval for Stage 4 execution and target compatibility. Use the catalog-only postflight to review the baseline before installation. If Stage 4 is entirely absent, expect 24 baseline PASS, 19 new-object FAIL, and 1 runtime REVIEW. Stop on any baseline failure or unexpected Stage 4 object.
2. Start from the [execution-review copy](../supabase/patches/payment_recipient_simulation_v1_execution_review.sql). Both gates are false in the repository. After approval, set only the two approval declarations to true in a separate execution copy and run the full file in one Supabase SQL Editor submission as postgres. Stop on any error, timeout, or uncertain outcome. Inspect catalog state before considering a retry. A failed guard aborts the transaction; recovery after COMMIT is a separate operation.
3. Run the complete [read-only postflight](../supabase/diagnostics/payment_recipient_simulation_v1_postflight.sql). Expect 43 PASS, 0 FAIL and 1 REVIEW. Stop on any FAIL. Complete the runtime acceptance above before enabling the UI.
