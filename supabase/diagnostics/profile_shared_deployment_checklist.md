# Profile Module — Shared Deployment Checklist

**Status: NO-GO pending current Shared results and release approval.** This is a manual deployment package, not authorization to deploy. No Shared SQL has been run.

## Artifacts and order

Run the complete contents of each file, in this exact order, from the Shared Supabase SQL Editor after the gates below pass:

1. `supabase/patches/profile_schema_extension_local.sql` — base additive schema, policies, private certificate bucket and profile RPCs.
2. `supabase/patches/profile_job_seeker_certification_delete_local_delta.sql` — Job Seeker certificate metadata delete RPC and Education `is_current` column/constraint.
3. `supabase/patches/profile_company_certification_delete_local_delta.sql` — Company certificate metadata delete RPC.

These filenames and source comments say **Local-only**. Do not run them in Shared unchanged. First produce and review a production deployment candidate from these exact sources, resolving the Local-only guard/comments, checking the current Shared baseline and confirming privilege behavior. Do not edit or execute migration history with `supabase db push`.

## Source review findings

- All three files have explicit `BEGIN; ... COMMIT;` wrappers. PostgreSQL DDL and the certificate-bucket row insert are transactional; an error before `COMMIT` aborts that file's changes. `NOTIFY pgrst` takes effect on commit. Execute one file per SQL Editor run; on any error, stop, inspect transaction status and catalog state, and do not blindly rerun.
- The base patch adds nullable columns to existing Job Seeker and Employer profiles, with no data backfill. It creates new profile tables and indexes, and uses FK cascades for future parent deletion. Existing legacy free-text fields remain. It does not update Company rows or existing logo pointers, nor change job, application, attendance, evaluation, reputation, payment or dispute records.
- It changes grants/RLS on existing `job_seeker_profiles` and `employer_profiles`: authenticated receives SELECT only, while profile extension writes use the dedicated RPCs. Verify existing consumers do not depend on direct authenticated INSERT/UPDATE/DELETE before deployment. The inspected current Flutter profile code reads those tables and calls the new save RPCs; that does not prove there are no other clients.
- The base patch requires `btree_gist`, baseline Profile/Company/Job/Application/Resume tables and columns, primary/unique user keys on both legacy profile tables, `can_manage_company_jobs(uuid)`, and the existing private `jobmate-company-logos` bucket with exact 2 MiB JPG/PNG/WebP settings. It creates a separate private `jobmate-profile-certificates` bucket capped at 5 MiB and PDF/JPEG/PNG/WebP.
- Applicant profile reads derive Company through Application → Job and call the live `can_manage_company_jobs(company_id)`. The Shared helper source/security and current membership semantics must be verified; this checkout does not contain the authoritative definition. Require active Employer/current authorized membership and verify any membership status/revocation fields are enforced by that helper.
- Company certifications/specialties are scoped to current active Employer memberships whose role is owner/employer. Company-facing public profile is restricted to active Job Seekers and verified Companies. Company logo bytes use the existing bucket and approval pointer; the added SELECT policy allows only active Job Seekers to read the current verified logo path. Do not modify the existing logo bucket, upload policy or approval workflow.
- Certificate document access is separate from metadata. Storage objects are private, record-scoped and metadata-backed for reads; metadata delete RPCs deliberately retain the physical object, after which the metadata-backed read policy no longer authorizes it. No cleanup of private Storage objects is included.
- Profile RPCs are `SECURITY DEFINER` with empty `search_path`, owner `postgres`, and revoke PUBLIC/anon before granting authenticated. The Job Seeker delete delta also revokes service_role; the Company delete delta does not explicitly revoke service_role. This is not anon/PUBLIC exposure, but compare effective ACLs against project default privileges and decide whether service_role execution is intentionally retained before approval.
- Phase A–C objects are not directly referenced by the Profile SQL. Their current existence is informational, not a prerequisite. Preserve any existing objects and confirm their catalog state before/after.

## Before deployment — required evidence

1. Run `supabase/diagnostics/profile_shared_preflight.sql` against the intended Shared project. Save the full unedited result and date/project identity.
2. Every required baseline relation/column and required RPC must be present. All base extension relations/columns/functions/policies/triggers and the profile certificate bucket must be absent. Any present collision is a STOP condition; inspect and reuse or prepare a separately reviewed reconciliation patch. Do not drop/replace objects.
3. Confirm `jobmate-company-logos` is private (`public=false`), named consistently, 2 MiB, exactly JPG/PNG/WebP. Confirm existing logo approval/immutable upload policies remain installed. Do not run `profile_schema_extension_local_logo_bucket_setup.sql` in Shared.
4. Review live `can_manage_company_jobs(uuid)` definition, owner, `SECURITY DEFINER`, fixed search path, EXECUTE grants and authorization for active Employer/current Company owner/employer membership. Confirm the membership status/revocation model and former-member denial. Confirm Applicant authorization uses current `job_applications`/`job_postings` identities.
5. Review Shared RLS policies and effective grants for baseline tables. In particular, determine if another client or Edge Function directly writes legacy profile tables; the extension intentionally removes authenticated direct-write grants there.
6. Verify `btree_gist` is installed and the existing profile primary/unique keys meet the patch preflight. Compare actual constraints and RPC fingerprints with reviewed Shared contracts, not the historical Nov 9 dump.
7. Check certificate bucket absence and all named object collisions. A bucket with the expected name is still a collision: do not adopt/change it without inspecting its files, policies, MIME/size and ownership.
8. Complete isolated-current-schema rehearsal with synthetic accounts and actual authenticated clients, including RLS and Storage object access; obtain Profile, Company Logo, Job/Application owners' approval where their integration is exercised.
9. Verify an actual Shared backup exists, restore procedure is documented, and a restore rehearsal is acceptable. This package does not assert that a backup exists.
10. Save pre-deployment outputs for legacy profile columns, `personal_resumes`, Company description/industry/logo pointer, Company logo approval objects/policies, and Phase A–C relations. Use a reviewed method to compare relevant records; catalog checks alone cannot prove data preservation.

## Per-stage execution and verification

For each step: select the verified Shared project in the SQL Editor, open only the specified candidate, visually confirm the project identity, execute the entire file once, and save the complete output. If the editor reports any error, stop immediately. Do not proceed to the next patch or retry until catalog state is reviewed; transaction wrappers should roll back uncommitted DDL, but confirm that in the actual session.

### Stage 1 — Base extension

- Execute the production-reviewed equivalent of `profile_schema_extension_local.sql`.
- Inspect object creation, grants, RLS and trigger catalogs using `profile_shared_postflight.sql`.
- Confirm 8 new relations, extension columns on both legacy profiles, update triggers, all listed policies, RPCs owned by postgres with SECURITY DEFINER and `search_path=''`, anon/PUBLIC EXECUTE false, and authenticated EXECUTE true.
- Confirm certificate bucket is private, 5 MiB, exact MIME allowlist. Confirm Company logo bucket settings and logo approval policies are unchanged.
- Run the base rollback-only regression against an isolated clone (not Shared); then run real-JWT Storage tests there. Do not run fixture regression against live Shared.

### Stage 2 — Job Seeker delete delta

- Execute the reviewed equivalent of `profile_job_seeker_certification_delete_local_delta.sql` only after Stage 1 is verified.
- Confirm `job_seeker_education.is_current boolean NOT NULL DEFAULT false`, the check that current education has no completion date, and delete RPC owner/security/search path/grants.
- Verify metadata deletion does not delete the private object, and Storage read is denied after metadata is removed, using synthetic data in the isolated clone.

### Stage 3 — Company delete delta

- Execute the reviewed equivalent of `profile_company_certification_delete_local_delta.sql` only after Stage 1 is verified.
- Confirm Company delete RPC owner/security/search path/grants and current Employer membership check.
- Verify owner deletion succeeds, unrelated/former member deletion fails, metadata is gone, and the private Storage object remains but is no longer readable, using synthetic data in the isolated clone.

After Stage 3, run `supabase/diagnostics/profile_shared_postflight.sql` and compare with the saved preflight. Recheck legacy Shift-Based Evaluation and Phase A–C object fingerprints where applicable. Do not infer data preservation from an unchanged row count alone.

## Stop conditions / recovery

- Stop for any missing prerequisite, unexpected object/column/policy/bucket, mismatched logo configuration, unknown `can_manage_company_jobs` body/security, unapproved effective grant, role/membership semantic mismatch, SQL error, failed security test, or unavailable verified backup/restore evidence.
- Do not run `DROP`, reset a database, disable RLS, alter logo policies, change Shared data or automatically rerun a file. If a stage errors, save the error and query whether its transaction committed; inspect resulting catalogs against the relevant stage. Prepare a narrowly scoped reviewed recovery script only after identifying exact committed objects.
- Rollback after a committed stage is not provided by these additive patches. If reversal is needed, stop feature use and follow a separately reviewed recovery plan using the verified backup or a narrowly scoped compensating change. Do not delete certificate objects or historical data as “cleanup.”

## GO / NO-GO

**Current verdict: NO-GO.** Current Shared preflight results were not supplied for this task and the historical Nov 9 dump is not current proof. In addition, the reviewed files are explicitly Local-only and need production-reviewed candidates. Change to a deployment GO only after current Shared preflight, isolated rehearsal, authorization/Storage tests, module-owner review, production candidate review, and backup/restore readiness all have recorded evidence.
