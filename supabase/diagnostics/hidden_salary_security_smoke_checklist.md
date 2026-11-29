# Phase 3C.5 — Hidden Salary Security Smoke Checklist

Prepared procedure only. The coding agent did not connect to or change Supabase.
The grant patch is not in the migration chain and must not be bundled with
Phase 2F or Module 4 migrations.

## Before any SQL change

1. Confirm the exact project reference in the Supabase Dashboard. Do not use
   production. Create or select a disposable test project where possible.
2. Use synthetic Auth users only: an active Job Seeker, an active Employer who
   owns one test Company, and a different synthetic Company/Employer for the
   foreign-job denial case. Prepare published synthetic jobs with both visible
   and hidden salaries. Use no real applicants, jobs, assignments, or tokens.
3. Export a recoverable database backup (data and schema), and separately save
   the current `job_postings` relation/column ACL output and the relevant RPC
   definitions/grants. A schema-only export is not a complete backup.
4. Run `hidden_salary_security_preflight.sql` read-only. The standalone patch
   intentionally stops unless the inspected baseline is exactly compatible:
   26 columns; RLS and both expected SELECT policies; one direct, non-grantable
   `postgres` table SELECT grant to `authenticated`; no column ACLs; no
   `PUBLIC`/`anon` SELECT; no inherited roles for `anon` or `authenticated`;
   and the four expected RPC fingerprints/security attributes. Stop on any
   mismatch. Do not edit the patch's guards to force it through.
5. Review the routine inventory and any dependent views for salary output.
   The patch blocks direct base-table reads; it cannot mask an unrelated
   SECURITY DEFINER RPC or view that returns hidden salary.

## Apply and verify (only after separate approval)

1. Apply only `supabase/patches/hidden_salary_column_privileges.sql` as
   `postgres` in the approved test project. Do not run Phase 2F again. The
   transaction changes SELECT grants only and reloads the PostgREST schema
   cache. It does not replace RPCs, alter writes, or change RLS policies.
2. Run `supabase/diagnostics/hidden_salary_security_catalog_test.sql`. It must
   complete without exception. It checks no table-wide API SELECT, no API
   salary-column SELECT, retained authenticated access to other columns, RLS,
   and unchanged listing/employer/application RPC bodies.
3. Run the real-client checks with synthetic tokens and IDs only. In PowerShell
   set these environment variables for the current session (never place JWTs
   or keys in source control):

   ```powershell
   $env:JOBMATE_TEST_TARGET = 'YES_SHARED_DEV_READ_ONLY' # or YES_DISPOSABLE_PROJECT
   $env:TEST_SUPABASE_PROJECT_REF = '<project-ref>'
   $env:TEST_SUPABASE_URL = 'https://<project-ref>.supabase.co'
   $env:TEST_SUPABASE_PUBLISHABLE_KEY = '<publishable-or-anon-key>'
   $env:TEST_SEEKER_ID = '<synthetic-user-uuid>'
   $env:TEST_SEEKER_JWT = '<synthetic-seeker-access-jwt>'
   $env:TEST_EMPLOYER_ID = '<synthetic-employer-uuid>'
   $env:TEST_EMPLOYER_JWT = '<synthetic-employer-access-jwt>'
   $env:TEST_EMPLOYER_COMPANY_ID = '<owned-company-uuid>'
   $env:TEST_OTHER_COMPANY_ID = '<different-company-uuid>'
   $env:TEST_OWN_HIDDEN_SALARY_JOB_ID = '<owned-published-hidden-salary-job-uuid>'
   $env:TEST_OTHER_HIDDEN_SALARY_JOB_ID = '<other-published-hidden-salary-job-uuid>'
   $env:TEST_VISIBLE_SALARY_JOB_ID = '<published-visible-salary-job-uuid>'
   $env:TEST_HIDDEN_JOB_APPLICATION_ID = '<existing-synthetic-application-uuid>'
   node supabase/diagnostics/hidden_salary_security_real_client_test.mjs
   ```

   The harness is read-only. It checks that real authenticated JWTs can read
   safe listing fields; the Job Seeker RPC masks hidden salary; direct REST
   salary-column requests fail with PostgreSQL `42501`; application RPCs retain
   party access without exposing the hidden salary to the applicant; assignment
   history RPCs still return authorized non-salary projections; the Employer
   sees its own full salary through `list_employer_job_postings`; another
   Company's salary is not returned; and anonymous access returns no salary row.
4. Re-run the read-only preflight and compare RPC fingerprints, relation ACLs,
   column ACLs, and policies. Confirm INSERT/UPDATE/DELETE grants did not
   change. Capture query results, project reference, operator, date/time and
   patch file hash in the shared database change log.
5. Separately smoke-test normal Employer create, edit, publish and close; normal
   Job Seeker application submission; and Admin Restrict/Restore on synthetic
   jobs through existing UI/RPC paths. These are not all automated by the new
   read-only harness. Use the existing Job Moderation regression scripts only
   in a disposable project: the real-client moderation integration harness
   creates an application, history row and notification and does not clean
   them up. Do not run that mutating test on shared demo data.

## Pass/fail and stop criteria

- **Pass:** catalog assertions succeed; all five real-client groups print
  `PASS`; visible salary remains visible only in the supported listing; hidden
  salary is absent from Job Seeker listing and direct REST; Employer's own RPC
  returns its complete row; cross-company Employer RPC does not return rows;
  and manual synthetic workflows still work.
- **Fail / stop:** patch preflight raises; any direct salary request returns
  values; a listing RPC exposes hidden values; an Employer loses its own salary
  or accesses another Company's salary; any write or moderation workflow breaks;
  or a function/view outside the reviewed contract returns hidden salary.
- If patch rollback is needed, inspect the grant state and run
  `supabase/patches/hidden_salary_column_privileges_rollback.sql` only if its
  exact ACL guard passes. It restores the original authenticated table SELECT
  grant under the preflight's assumptions, re-opening the known exposure.
  Re-run the preflight afterward and record the recovery.

## Scope limits

The patch does not alter employer/application/work-assignment RPCs. The checked
Flutter code has no direct `job_postings` SELECT: Job Seekers use
`list_published_jobs`, and Employers use `list_employer_job_postings`.
Application and Work Assignment functions remain server-authorized. However,
full definitions of every live routine/view are not in this checkout, so a
review of all SECURITY DEFINER outputs and live function ownership remains a
deployment gate. Hidden salary semantics for an applicant or assigned worker
also require the Job Posting and Work Assignment owners' agreement.
