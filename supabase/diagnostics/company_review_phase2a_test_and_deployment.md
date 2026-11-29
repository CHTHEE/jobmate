# Company Review Phase 2A: isolated test and deployment plan

Status: **prepared only**. Neither Phase 2A migration has been executed by this
review. The Phase 1 live metadata export was used for static comparison, not as
test evidence.

## Changes to test together

1. `20261105000100_company_review_conflict_of_interest.sql` filters the pending
   Company queue and rejects direct review calls when the Admin created or
   belongs to the Company. It leaves the two Logo Review RPCs unchanged.
2. `20261105000200_company_verification_read_permissions.sql` narrows
   `company_verification_requests_select` and
   `company_verification_files_select`. An active submitter may read their
   recorded request and exact recorded PDF path. An active Admin also needs
   `can_review_companies`, no creator relationship, and no membership. A PDF
   object without a matching request storage path is not readable through this
   policy. No tables, RPC signatures, roles, grants, status values, approval
   writes, or notification code are changed by the second migration.

Both migrations must be applied **in order** in a separate test project before
testing. The second migration checks that the first migration's queue and
decision guards exist. Stop on any preflight failure; inspect the actual schema
and code rather than removing the preflight.

## Separate Supabase Cloud Project setup (no Docker or local Supabase CLI)

This checkout lacks a complete schema bootstrap. A fresh Cloud Project cannot
run these two migrations alone. Obtain the team's **reviewed, schema-only**
baseline SQL for the existing JobMate application schema, including `public.users`,
`administrator_profiles`, `companies`, `company_memberships`,
`company_verification_requests`, `notifications`, the relevant triggers/RPCs,
and the project's Storage policies. Exclude Supabase-managed `auth` and
`storage` table definitions; the new project already has those schemas. The
baseline must be from source-controlled migrations or a schema-only export.
Review it for secrets before using it.
Do not export or import production rows, Auth users, passwords, PDF files,
service-role credentials, or production signing keys. Do not use a production
backup/branch that copies data. If a complete schema-only baseline is not
available, **stop before testing** and obtain one; rebuilding from the partial
files in this checkout would not be equivalent to the live schema.

1. In the [Supabase Dashboard](https://supabase.com/dashboard), create a new
   Project with a visibly different name, for example `jobmate-phase2a-test`.
   Record its project ref and URL. Keep its database password outside the repo.
2. In that project's SQL Editor, run the reviewed baseline DDL. Verify the
   four Company Review RPC bodies, the two existing SELECT policies, table
   grants, and private `jobmate-company-verification` bucket match the Phase 1
   inspection export. Create the bucket in this **test** project's Storage UI
   if the schema-only baseline did not include bucket configuration: private,
   PDF only, 5 MiB. Do not create a second copy of any existing table/bucket.
3. In the **test** project's SQL Editor only, apply the two reviewed migration
   files in timestamp order. Keep each file's `begin`/`commit` intact. Inspect
   the resulting `pg_policies` rows, function settings and grants after each.
   Dashboard SQL Editor changes do not enter CLI migration history, so record
   the exact applied filenames and hashes in the test log. Do not link this
   test project to the production CLI migration history.
4. In the **test** project's Authentication UI, create synthetic accounts with
   test-only email addresses. Use separate browser profiles or sessions to
   sign in as each actor. The test project's publishable key may be used in a
   throwaway client; never use its service-role key in client code. Check the
   project URL before every client request.
5. In the **test** SQL Editor, create only synthetic public user/profile,
   Company, membership, request, and notification fixtures, using the Auth
   IDs just created. Respect all checks and triggers. Use distinct pending
   requests for approval and rejection and for each denied actor. Upload small
   dummy PDFs through the test Storage UI/client at
   `<synthetic-submitter-id>/<synthetic-request-id>/document.pdf`; set each
   request's `storage_path` to that exact object name. Also upload one dummy
   orphan PDF for the unrecorded-path denial case. Create synthetic Logo Review
   fixtures separately for regression testing.
6. Execute authorization tests through signed-in client calls to the **test**
   project so `auth.uid()` represents the actor. Do not use the privileged SQL
   Editor as the authorization test client: it can bypass RLS. Use SQL Editor
   only to inspect fixture/result rows, statuses, `reviewed_by`, timestamps,
   comments, logo history, and notification counts before/after each test.
7. Destroy the test project or remove only its synthetic fixtures when done.
   Retain the test log without credentials or signed URLs.

For private buckets, `createSignedUrl` requires an object SELECT policy and
creates a time-limited link. Test both URL creation and a subsequent download.
Already issued URLs can remain valid until expiry after a permission change;
use short expiries and do not paste URLs in logs.

## Authorization test matrix

All entries below are **expected**, not passed. Run against distinct synthetic
pending requests so one successful decision does not affect another case.
For each denied write, confirm request/Company status, review fields, and
notification count did not change. Directly SELECT request rows through the
authenticated database client; use the authenticated Storage API to test PDF
access and signed URL creation for the exact path. The default client need
not expose `storage.objects` as a PostgREST table. Zero request rows and a
Storage denial are the expected results; do not rely on the Admin UI hiding a
button.

| Actor and target | Queue / direct request SELECT | Recorded PDF SELECT / signed URL | Direct approve or reject RPC |
| --- | --- | --- | --- |
| Active unrelated Admin with review permission | Pending request visible | Allowed; URL downloads dummy PDF | Allowed; approval or rejection updates request and Company, review fields, and creates exactly one Owner notification |
| Active Admin who created Company | Hidden through reviewer path | Denied through reviewer path | Denied for both decisions, even with known request ID |
| Active Admin who belongs to Company | Hidden through reviewer path | Denied through reviewer path | Denied for both decisions, even with known request ID |
| Active Admin without review permission | Hidden | Denied | Denied |
| Active non-admin unrelated to Company | Hidden | Denied | Denied |
| Active Company Owner who submitted request | Own history readable | Exact own recorded PDF allowed | Denied unless independently authorized as a nonconflicted Admin (the same Company's Owner is conflicted) |
| Active user with matching folder but no recorded request | No request | Orphan PDF denied | No pending request to decide |

Also execute these regressions:

- Reject with a nonempty reason and approve without one; confirm statuses remain
  `pending`, `verified`, `rejected`, comment/timestamp behavior, and one Owner
  notification per successful decision. Empty rejection reason and repeat
  decision must fail without extra notifications.
- Call `list_company_review_requests` and `review_company_request` directly as
  every actor, including with a known conflicted request ID. These
  `SECURITY DEFINER` RPCs bypass request RLS; test their own guards explicitly.
- Test direct table UPDATE of request/Company statuses as non-admin and
  conflicted Admin; existing grants/RLS should deny it.
- Test unrelated Admin Logo Review list, approve/reject, logo history, and
  notifications. Creator/member Logo Review requests must stay hidden and
  direct Logo Review decisions denied. Confirm the Logo Storage bucket remains
  readable as before; the new migration does not touch it.
- Remove an Admin's review permission in the test project. Confirm new request
  reads and signed URL creation fail. Test a previously minted short-lived URL
  separately until expiry; policy changes do not retract it immediately.
- Confirm an active submitter can still read a verified/rejected historical
  request and its recorded PDF. Confirm an object with a path different from
  any request's `storage_path` is denied even when its folder begins with the
  actor's user ID.

## Review and safe deployment

Before production deployment, record a maintenance window and a schema backup.
Compare production function bodies/policies/grants with the Phase 1 export
again. Ensure no new permissive `SELECT`/`ALL` policy on
`public.company_verification_requests` or `storage.objects` opens the same
rows or bucket through an OR path. Confirm the private bucket has not become
public. Review any Edge Function/service-role path that signs Company PDFs; a
service-role signer bypasses these RLS policies and needs its own equivalent
authorization check.

Run the full matrix in the isolated Cloud Project first. For production, a
designated operator should apply the two files in order using the team's
approved migration workflow, with their hashes and migration history recorded.
Do not apply a second file after a failed first file. Immediately verify
policy definitions, RPC grants/settings, owner reads, unrelated reviewer reads,
conflicted denials, decision notifications, and Logo Review. The Flutter Admin
gateway currently requests 60-second signed URLs.

If deployment fails, stop and investigate; each file is transactional, so an
error before `commit` rolls that file back. If a committed policy causes an
unexpected access failure, prefer a **forward correction** based on the
captured pre-deployment policy definitions and test it in the Cloud Project.
Temporarily disabling Company Review entry points is safer than reverting to
the known broad reviewer read policy. Restoring the old decision or read policy
would reopen the documented conflict-of-interest gap. Previously signed URLs
may remain valid until their short expiry; emergency invalidation requires the
Storage signing-key/CDN procedure and should be handled by project operators.

## Remaining scope and evidence

- Static review shows the first migration covers the two Company decision RPCs;
  existing Logo Review RPCs already contain creator/member checks. The second
  migration changes no `SECURITY DEFINER` RPC and requires the first one's
  guards. Actual bypass resistance remains **untested** until client tests run.
- `get_admin_dashboard_summary()` still counts all pending Company requests,
  including conflicts. It exposes a count but no PDF/path. Decide separately
  whether the card should say "all pending" or count only eligible requests.
- Existing broader `companies` and Company Logo read policies are outside this
  focused verification-document migration. Do not infer that the migration
  restricts those separate data surfaces.
- A signed URL minted before the permission change remains valid until expiry;
  a new signed URL must pass the updated Storage SELECT policy.
