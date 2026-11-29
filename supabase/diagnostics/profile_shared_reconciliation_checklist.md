# Shared Profile Schema Reconciliation — Manual Review Checklist

**Status: NO-GO.** This is a production candidate only. No SQL was executed on Shared. The current Shared output supplied for this task is partial; the full read-only compatibility results below remain required.

## Reconciliation decision

Do **not** run `profile_schema_extension_local.sql` or either Local delta again. Shared already has the extension tables, most columns, core save RPCs, buckets, and policies. The known minimal differences are:

- Add `job_seeker_education.is_current boolean NOT NULL DEFAULT false` and its check that current education has no completion date.
- Add the two certificate metadata deletion RPCs.
- Add the applicant-scoped Employer profile and verified Company profile read RPCs.
- Recreate only the two diagnosed certificate upload policies with Storage path references qualified as `objects.name`.

Why the extension is already present is not proven by the available evidence. The checked-in base candidate says Local-only/not executed, while the current Shared report says its objects exist. This suggests a separate prior installation/source, but deployment logs, exact installed version, and migration provenance were not provided. Do not infer that all present objects match the current candidate.

## Confirmed Storage upload defect

The checked-in base patch uses unqualified `name` inside nested `SELECT ... FROM public.users u` predicates in both `profile_certificates_upload` and its restrictive guard. PostgreSQL resolves that name to `u.name`, not the outer `storage.objects.name`. The Shared preflight output supplied reports the normalized form `storage.foldername((u.name)::text)`. Therefore the company folder comparison is against the Employer's display name, not the Company UUID path; legitimate Company certificate uploads are rejected. The same binding error also affects the Job Seeker branch. The restrictive guard independently enforces the same false check, so fixing only the permissive policy would still deny uploads.

The candidate qualifies every path/filename check as `objects.name`, keeps both upload policies, retains their existing permissive/restrictive modes, and preserves active user role, membership role, path depth, UUID directory, allowed filenames, and bucket restrictions. Its preflight refuses to replace either policy unless the live definition matches the specifically reported bad binding and expected policy shape.

## Required sequence

### 1. Inspect live Shared, read only

Run `supabase/diagnostics/profile_shared_reconciliation_preflight.sql` in the Shared SQL Editor. Save the whole output, selected project identity, and timestamp.

Stop unless all known-present objects, baseline columns, indexes, triggers, constraints, grants, RLS and policies match their reviewed contracts. In particular:

- Confirm the eight child tables and legacy profile columns exist.
- Confirm their unique indexes, availability exclusion constraint, update triggers and RLS/grants. The candidate refuses to recreate these base objects.
- Confirm all existing save RPC definitions/owners/security settings and the live `can_manage_company_jobs(uuid)` definition. Review its actual behavior for active Employer, current owner/employer membership, verified Company, and any membership status/revocation fields. Candidate preflight also refuses a helper body without the expected membership/active/verified checks.
- Confirm the two upload policies are exactly the diagnosed faulty versions and only those policies need repair. Check the certificate read/guard/no-update/no-delete policies and the approved-logo policy before proceeding.
- Review every Storage INSERT/ALL policy that can apply to `authenticated`, including inherited role policies. PostgreSQL permissive policies combine with OR. The candidate stops if another applicable permissive policy could admit this certificate bucket without the corrected owner/membership checks.
- Inspect whether `company_memberships.membership_status` exists. If it does, verify existing Company profile RLS, certificate read policies, `save_company_certification`, and `can_manage_company_jobs` all enforce `membership_status='active'`. The candidate stops if those pre-existing authorization paths do not reflect lifecycle status. Its replacement upload policies and new Company-delete RPC require active status when that column exists, while preserving row-based membership behavior for legacy schemas without it.
- Confirm both buckets are private and have exact configuration. Do not change or recreate either bucket.
- Confirm the four missing RPCs, `is_current` column, and its constraint are absent. If any are already present, inspect and reconcile them separately; do not execute this candidate.
- Review every reported effective function grant. The new RPCs explicitly revoke from PUBLIC, anon, and service_role, then grant authenticated. Existing Profile RPCs are left untouched; unexpected existing grants block deployment until reviewed.

Phase A–C relations/functions are informational only. The Profile reconciliation does not reference or modify Evaluation/Reputation tables or logic.

### 2. Rehearse against an isolated current-schema clone

Do not treat an empty Supabase project or a renamed Local project as a valid rehearsal. Use an isolated schema-only clone with the current Shared definitions, no real user/application data, and synthetic accounts only. The existing Docker CLI is unavailable in the present execution environment, so no Local rehearsal ran here.

In that isolated SQL Editor, execute in order:

1. `supabase/patches/profile_shared_reconciliation_candidate.sql`
2. `supabase/diagnostics/profile_shared_reconciliation_test.sql`
3. `supabase/diagnostics/profile_shared_reconciliation_postflight.sql`

The regression creates random synthetic Auth, User, Company, Job, Application, certificate metadata and Storage rows inside one transaction, exercises authenticated Storage INSERT RLS, RPC authorization, Education validation and metadata deletion, then ends with `ROLLBACK`. Do not run this fixture test on live Shared.

### 3. Manual Shared deployment (only after all approvals)

After current Shared preflight, isolated rehearsal, real authenticated Storage API tests, owner review, and verified backup/restore readiness:

1. In the SQL Editor, select the intended Shared project and verify its identity.
2. Open and execute the entire reviewed `profile_shared_reconciliation_candidate.sql` once.
3. If it errors, stop. The transaction should roll back all changes in this candidate; verify catalog state before any retry.
4. Run `profile_shared_reconciliation_postflight.sql` and save all results.
5. Run synthetic regression only on the isolated clone, never Shared. Complete authenticated real-client upload/read tests on an approved test environment before enabling the UI against Shared.

The original three Local SQL files are not the deployment sequence for this state. No `supabase db push` or migration-history edit is part of this procedure.

## Security behavior represented by the candidate

- Job Seeker certificate deletion requires the authenticated active Job Seeker to own the row. Company certificate deletion requires an authenticated active Employer with current `owner`/`employer` membership for the specified Company; when the optional membership status field exists, it must also be active.
- Both delete RPCs remove metadata only. They never delete Storage objects. The existing metadata-backed read policies must stop returning the orphan after metadata removal, while the physical object remains private.
- Applicant reads derive applicant and Company from the specified Application → Job relationship and delegate current Company authorization to `can_manage_company_jobs`; they do not accept user or Company IDs from the client. They return certification attachment presence, not document paths or file metadata.
- Public Company reads require an active Job Seeker and `verification_status='verified'`; returned Company certification metadata does not include document paths.
- New RPCs are postgres-owned `SECURITY DEFINER`, use empty `search_path`, revoke PUBLIC/anon/service_role, and grant EXECUTE only to authenticated. Existing base RPCs are inspected but not replaced.
- The certificate Storage read/guard/update/delete policies and Company Logo approval/read policies are not replaced by this candidate. Only the two upload policies are recreated, preserving permissive/restrictive pairing.

## Stop and recovery rules

- Stop on any baseline mismatch, missing required index/trigger/policy, conflicting object, changed bucket, unknown Company authorization semantics, policy definition not matching the diagnosed defect, unexpected execute grant, SQL error, failed assertion, or unavailable backup/restore evidence.
- The candidate is one transaction. If the SQL Editor reports failure, save the exact error and inspect the four RPC signatures, column/constraint, and two policies before proceeding. Do not retry blindly.
- After a successful commit, there is no automatic down script. Recovery requires a reviewed targeted compensating change or verified restore procedure; do not drop user data, buckets, or the existing extension.

## Evidence still missing

- Full current Shared reconciliation preflight output, including definitions and ACLs.
- Confirmation of exact membership active/revocation semantics and approved `can_manage_company_jobs` behavior.
- Isolated current-schema rehearsal and real authenticated Storage upload/read results.
- Verified Shared backup and tested restore evidence.
- Owner approval for Company membership authorization and existing Company Logo/Storage policy interaction.
- Postflight results after any approved deployment.
