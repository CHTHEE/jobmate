# Payment Stage 1: final manual execution review

Status: READY FOR FINAL REVIEW; NOT AUTHORIZED TO EXECUTE.
No SQL was executed or database connection made while preparing these files.
Stage 2 and Stage 3 remain on hold. Do not run the original and variant together.

## Recorded owner decisions

- Confirmed absence contributes zero payable hours without blocking other
  verified work.
- Verified Assignments with nonpositive effective overlap block settlement.
- All-zero payable work remains ineligible.
- Local Supabase testing will not be used.
- A new backup/recovery procedure is explicitly waived. The owner accepts that
  post-COMMIT recovery cannot be guaranteed. This is NOT verified recovery,
  a completed backup, or a successful restore test.

The settlement decisions concern Stage 3; Stage 1 does not calculate salaries.

## Remaining release requirements

Confirm the intended existing Supabase project and target compatibility, review
the narrow acknowledgement diagnostic below, and obtain explicit final approval
for Stage 1's two-table privilege change under the recorded waiver.
This preparation request does not authorize deployment.

The execution-review variant deliberately retains:

- `v_deployment_approved := false`;
- `v_target_compatibility_reviewed := false`;
- `v_no_backup_risk_accepted := true` (acceptance only, never recovery evidence).

Only after those reviews and separate execution approval may the first two
values be changed to true in the approved execution copy. Do not alter the
`DO $candidate$` block, hashes, ACL expectations, timeouts or transaction.
Executing the current unchanged review file must stop at its release gate.

## Manual SQL Editor sequence

All paths are relative to `C:\Users\LAPTOP\jobmate`.

1. In the intended project's Dashboard SQL Editor, run only the complete
   read-only `supabase/diagnostics/payment_acknowledge_applicants_seen_readonly.sql`.
   Require `PASS_CATALOG_CONTRACT` and review its installed definition and hash.
   Any FAIL, missing function, unexpected definition or uncertain project stops
   release. This checks the correct `uuid,uuid[]` overload; no business RPC runs.
2. Run the complete read-only
   `supabase/diagnostics/payment_existing_target_01_application_privilege_postflight.sql`
   as a before-state inventory. Save its output for comparison. Before deployment,
   the reviewed baseline has eight direct privileges from postgres to each of
   anon/authenticated on both tables, with no grant options or PUBLIC/column
   grants. The candidate performs the exact compatibility checks; drift must be
   reviewed rather than bypassed. The inventory contains no business records.
3. After separate approval and the release-gate update described above, execute
   the complete approved copy of
   `supabase/patches/payment_existing_target_01_application_privilege_execution_review.sql`
   as postgres, from `BEGIN` through `COMMIT`, in one SQL Editor execution.
   Clear any text selection first. Expect successful completion, no exception,
   and no business-result rows. This is Stage 1 only.
4. Immediately run the complete read-only
   `supabase/diagnostics/payment_existing_target_01_application_privilege_postflight.sql`
   again and compare it with the before-state output.

## Expected postflight and stop conditions

This postflight is a metadata inventory, not a PASS/FAIL counter. Require:

- Both relations are PRESENT; table privileges SELECT, INSERT, UPDATE, DELETE,
  TRUNCATE, REFERENCES, TRIGGER and MAINTAIN are all false for anon/authenticated
  (four role/table rows, eight Booleans each).
- All SELECT/INSERT/UPDATE/REFERENCES column privileges are false for those roles.
- No explicit table grants remain for anon, authenticated or PUBLIC.
- service_role effective privileges and explicit grants match the before-state;
  postgres ownership access remains. RLS stays enabled and unchanged.

Stop immediately on any SQL error, timeout, absent/uncertain completion,
unexpected privilege, missing relation or unexplained before/after difference.
Do not proceed to Stage 2 or Stage 3, relax guards, or automatically retry.

An exception inside the intact transaction is intended to roll back that stage,
including revokes already attempted. This behavior has not been runtime tested
here. If SQL Editor reports an open failed transaction, end it with ROLLBACK
before further work. After an uncertain outcome, use the read-only inventory:
all reviewed old grants suggests unchanged state; all expected new grants
suggests committed state; mixed/unexpected state requires investigation. A
grant snapshot alone cannot prove every unrelated database object unchanged.
Do not rerun a successfully committed Stage 1: its old-ACL guard should reject it.

## Scope and residual risk

The variant preserves the entire original candidate block byte-for-byte. It
revokes only direct anon/authenticated table privileges on
`public.job_applications` and `public.application_status_history`. It contains
no INSERT, UPDATE, DELETE, TRUNCATE, backfill or business-row query. Existing
business records, RLS, function bodies, RPC EXECUTE grants and service_role grants
are not changed. Source-level Flutter compatibility was previously reviewed as
SAFE; persistence, real-JWT authorization and concurrency remain unverified.

After a successful COMMIT, ROLLBACK cannot undo this deployment. Restoring broad
client grants can reopen the exposure and requires separate review; no automatic
reversal is provided. With the accepted waiver, a reliable restoration path is
not established. Lock contention and undiscovered external direct-table clients
remain risks even though the inspected Flutter consumers use RPCs.
