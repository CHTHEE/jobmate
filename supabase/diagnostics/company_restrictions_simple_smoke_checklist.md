# Simplified Company Restrictions — Local Smoke Checklist

Run only against the disposable local Supabase database. Do not point these
steps at Shared Supabase.

## Fixture requirements

Create three fresh synthetic accounts through the **Local Supabase** JobMate
signup flow, using these exact addresses:

- `phase3d-simple-admin@example.invalid`
- `phase3d-simple-employer@example.invalid`
- `phase3d-simple-seeker@example.invalid`

The signup flow must provision matching `public.users` rows. The test verifies
that the accounts are distinct and have no Company memberships, created
Companies, or Applications. It assigns their test roles and permissions inside
the test transaction, then creates the synthetic Company, Jobs, restriction
state, moderation events, and Applications itself.

The repository does not include the trusted baseline definition of
`auth.users`, `public.users`, or the Auth-to-profile provisioning trigger. For
that reason the SQL test does not fabricate Auth rows. These three Auth users
exist outside the SQL transaction; after testing, remove only these dedicated
synthetic users through **Local Supabase Studio → Authentication → Users** if
you need a completely clean local project. All business fixtures and profile
role/permission changes created or made by the SQL test roll back.

## Execution order

1. Run `company_restrictions_simple_preflight.sql`. Stop if the reviewed
   fingerprints, RPC security settings, existing Job Moderation policy, salary
   privileges, RLS state, or expected empty Phase 3D object checks differ.
2. Review and apply only `company_restrictions_simple_integration.sql` to the
   local database. Do not run the older `company_restriction_operation_integration.sql`.
3. Run `company_restrictions_simple_catalog_test.sql`; it must finish without
   an exception.
4. Run the test against the local Docker database from PowerShell (this command
   does not use the Supabase CLI and targets the named local container):

   ```powershell
   Get-Content -Raw .\supabase\diagnostics\company_restrictions_simple_test.sql |
     docker exec -i supabase_db_jobmate-phase3d-local psql -v ON_ERROR_STOP=1 -U postgres -d postgres
   ```

   It must print the success notice and finish with `ROLLBACK`. A missing
   Auth/profile fixture raises an explicit setup error before any business
   fixture is created. `ON_ERROR_STOP` makes psql return a failure code on an
   assertion error; disconnecting then rolls back the still-open transaction.
   Do not substitute an existing teammate or demo account.
5. Authenticate as the synthetic Employer and Job Seeker in the local app or a
   dedicated real-client check. Confirm a restricted Company’s published Job
   is absent from `list_published_jobs()` and direct REST SELECT for the Seeker,
   while the Employer can still read it. Confirm the Employer can close it,
   cannot create a Job or publish a Draft, and draft editing remains available.
   Confirm the Seeker’s restricted application fails and a normal application
   succeeds. Restore the Company and repeat the visibility/application checks.
6. Confirm existing Application history, Work Assignments, Attendance,
   Verification and Evidence remain accessible through their existing
   authorized workflows. This patch changes none of their tables, RPCs,
   triggers or policies.

## Expected behavior and limits

- The trigger protects Job INSERT and non-published-to-published transitions through
  both the Employer save RPC and direct table writes. It does not block existing
  Draft edits, existing Published Job edits, or closing a Published Job. It
  checks every transition from a non-published status to `published`; the
  existing closed-job validation still prevents reopening a closed Job after
  Company restoration.
- The restrictive SELECT policy hides restricted or untracked Company Jobs
  from ordinary authenticated readers. Existing authorized Company Employers
  and non-conflicted Admins with Job Moderation permission retain their access.
- Listing and application RPCs preserve Job Moderation checks and salary
  masking. The SQL test runs with owner privileges and does not prove REST/RLS
  behavior; authenticated-client checks are still required before deployment.
- No Attendance or Verification integration is introduced. Existing workflows
  are preserved by not changing their database objects; verify them with their
  current synthetic account tests after local application.
- The rollback refuses while any Company is restricted or lacks its restriction
  row, because removing enforcement in that state would silently reopen writes
  and public listing. Restore/repair those states before considering rollback.
