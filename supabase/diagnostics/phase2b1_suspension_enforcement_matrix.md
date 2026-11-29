# Phase 2B.1 suspension enforcement matrix

This is a **static assessment**, not an authorization test. Evidence is the
project owner's Phase 2B.1 live metadata export, the earlier Phase 1 export,
and the checked-in SQL and Edge Function source. The database export does not
provide deployed Edge Function source, project API schema configuration, actual
session behavior, or the effects of an in-flight transaction. The Phase 2B and
2B.1 RPCs described below are prepared locally and were not present in the
provided live routine inventory. All local migrations remain unexecuted by this
agent.

The inventory covers all `public` and `private` routines plus public and
Storage policies. It lists other schemas with client USAGE but does not enumerate
their routines, exposed GraphQL operations, managed Storage routines, or the
project's configured API schemas. Confirm whether `graphql_public` or any other
schema is exposed and review those callable entry points before treating this as
a complete platform inventory. Private trigger functions in the export have no
client schema USAGE; they still execute through their associated triggers.

## Server-side authorization and storage

| Surface | Static classification and evidence | Follow-up |
| --- | --- | --- |
| `can_manage_company_jobs` | **Protected for a request that observes suspended status.** The live SECURITY DEFINER function checks `users.role = employer`, `users.status = active`, company membership and verified Company. | Test with a real previously issued JWT. Coordinate a locking policy for suspension racing a mutation. |
| `save_employer_job_posting`, `close_employer_job_posting`, `list_employer_job_postings`, job posting INSERT/UPDATE/DELETE policies | **Protected through helper above.** Direct writes are granted to authenticated but their RLS policies call the helper. | Run API and direct table tests; review other permissive policies before release. |
| `submit_job_application` | **Protected:** checks active Job Seeker before insertion. | Test an unexpired JWT issued before suspension and races. |
| `respond_to_job_application` including `accept_offer`, `decline_offer`, `withdraw` | **Protected:** checks applicant identity and active Job Seeker. | Test all actions. Coordinate whether a narrowly scoped withdrawal should remain available as an obligation. |
| `update_job_application_status`, `list_job_applicants`, `get_application_resume_url`, `list_application_history` employer branch | **Protected through `can_manage_company_jobs`**; applicant history branch also checks active Job Seeker. | `view-application-resume` Edge source is unavailable: do not assume it enforces the same rule. |
| `create_work_assignment`, `request_more_work_evidence`, `verify_work_assignment`, `list_company_work_assignments` | **Protected through `can_manage_company_jobs`.** | Assignment module owner should approve any limited employer access to ongoing obligations. |
| Suspended user as the *target* of employer actions | **Missing target-status check:** the inspected `create_work_assignment` checks the employer and a `hired` application, but does not check whether the worker is suspended; the employer application-status RPC also checks the acting employer, not the applicant's current status. | Coordinate with job/assignment owners on whether new offers or assignments to suspended people should be blocked while preserving existing obligations. |
| `check_in_work_assignment`, `check_out_work_assignment`, `submit_work_evidence`, `can_upload_work_evidence` | **Protected:** each checks active Job Seeker; upload Storage policy invokes the helper. | Work owner must decide how a worker can finish an already-started shift or provide required evidence during suspension. |
| `list_my_work_assignments` | **Protected but obligation access missing:** returns rows only for active Job Seekers. | The separate prepared `list_my_suspended_assignment_history` returns only the caller's small own-work summary. Obtain assignment owner review and run its isolated tests before deployment. It does not allow edits or attendance/evidence submission. |
| `can_view_work_evidence`, `list_work_evidence`, `can_read_work_evidence_file`, `work_evidence_authorized_read` | **No worker status check:** the assigned worker branch accepts the worker's UID even if suspended or deactivated. The Storage helper returns true for any matching assignment path without checking that the exact object is a recorded evidence item. This is existing read access, not proof that the policy was intentionally designed for suspension. | Assignment/Storage owners should decide the allowed statuses and whether registered evidence and own unsubmitted uploads should be accessible; preserve any approved obligation access. Employer branch uses the active-company helper. |
| `save_personal_resume`, `list_personal_resumes`, resume Storage upload/read | **Protected:** live RPCs and Storage policies check active Job Seeker. | Check permitted access to historical resume records with product owners. |
| `submit_company_for_review_v2`, original submission helper and company-logo submission | **Protected:** live code checks active status and submission trigger requires an active Employer; logo submission checks active Employer. | Existing Phase 2A review/read rules are separate from suspension. |
| `submit_verification_document`, verification/logo/avatar/resume uploads | **Protected:** live RPCs or Storage INSERT policies check active status, with appropriate role/path conditions. | Check any service-role upload/signing paths separately. |
| Admin invitation, permission, dashboard and Company Review functions shown in inventory | **Protected:** active Admin is checked; invite acceptance also checks active invitee. Service-role-only delivery/prepare RPCs check actor permissions but rely on the Edge Function to authenticate the supplied actor ID. | Obtain deployed `admin-invitations` source/config, including `send_invitation`; checked-in source implements only `check_access`. |
| `list_user_accounts`, `list_admin_accounts`, `list_admin_accounts_v2`, `get_admin_dashboard_summary`, `search_public_companies` | **Protected:** active Admin or active account is checked. | Phase 2B adds separate permission checks for sensitive user details/actions. |
| `list_my_notifications` overloads, `mark_my_notification_read`, `mark_notification_read` | **Protected:** active status required, so suspended users cannot use these notifications RPCs. | Prepared `get_my_account_restriction` exposes only the caller's reason. Other notices await reactivation; no email/push delivery is implemented. |
| `users` own SELECT and `verification_requests` / `verification_documents` own metadata SELECT | **Existing status-independent reads:** the own-account policy checks UID, and the verification-request owner branch has no status check. This is not an unrestricted write. | Confirm which own metadata should be available for suspended/deactivated users. `users` own SELECT is needed by the existing account gate. |
| `job_postings` SELECT | **Missing active-status condition for direct reads:** the live permissive policy allows `status = 'published'` for any authenticated user, including a suspended user with a valid token. The table-level SELECT grant also exposes the table's raw salary columns even if `salary_visible` is false. | Job owner must decide the intended public/read projection and coordinate a policy/grant fix; do not alter their module here. The separate `list_published_jobs` RPC checks active Job Seeker and masks hidden salary. |
| `jobmate-avatars` public bucket | **Public reads are status-independent** by bucket design; avatar upload policy checks active status. | Do not treat a public URL as revocable on suspension. Review public-avatar privacy with its owner. |
| `jobmate-company-logos`, company verification, personal verification and resume private buckets | **Existing checked SELECT/INSERT policies generally require active account**, subject to OR-combination with any future policies; Company verification owner/reviewer rules also depend on Phase 2A. | Already-issued signed URLs and caching need separate testing. Do not delete or rotate objects to test production. |
| `job_applications`, `application_status_history`, `personal_resumes` tables | **RLS enabled with no listed policies in the supplied live export:** current direct client access is default-denied despite broad anon/authenticated table grants. | Broad grants are a latent risk if permissive policies are later added; coordinate least-privilege cleanup with module owners. SECURITY DEFINER RPCs still need independent checks. |
| Work/attendance/evidence/history tables, notifications, admin invitations | **No anon/authenticated table grants in the supplied export.** Work data is accessed by RPC/Storage policy. | Recheck grants and all policies immediately before deployment. |
| `users.status`, admin permissions | **No authenticated/anon status UPDATE grant in the supplied column inventory.** Prepared Phase 2B RPC validates actor permission, target role, state transition, and now requires a reason for both actions; it writes audit and notification in one transaction. | Inventory all privileged RPCs, direct DB operators and service-role code before claiming every possible status change is audited. Database owners/service role are outside ordinary client RLS. |
| Public trigger functions (`protect_job_posting_ownership`, `set_job_posting_timestamps`, `validate_job_posting`) | **Executable grants are broad**, but these are trigger functions rather than ordinary business RPCs; they do not establish a suspended-user write path by themselves. | Owners can review grants separately. |

The live export shows Company Review RPC definitions and two SELECT policies
already contain the prepared Phase 2A conflict checks. This differs from the
earlier statement that Phase 2A was not deployed. Treat it as **observed
definitions**, not proof of migration-history state. The original Phase 2A
decision migration's baseline fingerprint preflight will not accept an already
modified definition. Reconcile with the project owner and migration history;
do not rerun either file blindly.

## Edge Functions and client sessions

| Function | Checked-in evidence | Status |
| --- | --- | --- |
| `admin-invitations` | Local `check_access` authenticates and reads the caller's current role/status. Local source rejects `send_invitation`, while the client calls it. | Deployed code/configuration for all actions needs review. |
| `payment-handling` | Local entry reads current `users.role/status`; `paymentHttp` requires active actor. No durable payment service is wired, so business actions fail closed. | Coordinate an authorized suspended-party history projection with Payment owner. Local code is not proof of the deployed version. |
| `payment-webhook` | Local callback has no end-user status and returns non-2xx until a durable service is wired. | A trusted verified gateway callback must remain able to settle existing obligations independently of a suspended user's session. Coordinate signature and idempotency checks. |
| `format-job-description`, `view-application-resume` | Client invokes these; deployed server source is absent from this checkout. | Owners must inspect JWT validation, live status, membership, service-role use and response scope. |

`users.status` is read by the protected RPCs at request time, rather than taken
from a potentially stale JWT claim. Supabase access tokens may remain valid
until expiration after sign-out. A signed Storage URL is a separate bearer
credential and can remain usable until expiry after status changes. Browser/CDN
caching can also affect observed downloads. See [Supabase sign-out behavior](https://supabase.com/docs/guides/auth/signout)
and [Storage signing keys](https://supabase.com/docs/guides/storage/security/signing-keys).

Simple status checks in several live functions do not lock the user row. A
mutation that checks `active` before another transaction commits a suspension
may still commit afterward. Agree on the required linearization point and lock
ordering with owners before changing job/attendance RPCs; the Phase 2B action
locks the target user row, but a concurrent RPC must cooperate for that lock to
serialize its status check.

## Bootstrap and outstanding obligations

- The new `can_manage_user_accounts` defaults false. A different active
  Superadmin with `can_manage_admin_permissions` must call
  `set_admin_user_management_permission` for a different active administrator;
  the target need not be a Superadmin and cannot self-grant. The action writes
  a permission audit entry. If only one administrator account exists, provision
  another via the authorized invitation flow before assigning it the permission.
  If that is unavailable, coordinate an approved, audited bootstrap with the
  project owner; do not silently update a production row.
- The new read-only assignment RPC accepts no user ID and returns only the
  suspended Job Seeker's own assignment identifier, job/company names,
  schedule, and statuses. It excludes evidence, other workers and mutation
  operations. The accompanying suspended account page uses it. Employer
  history and outstanding-shift actions need assignment-owner authorization.
- Payment history and disputes have no confirmed durable contracts here.
  Appeals likewise have no existing server workflow in the supplied inventory.
  Define party-scoped read/respond APIs and durable retention with the relevant
  owners; do not fabricate records or provide blanket RLS bypasses.
- No migration changes existing assignment, evidence, payment, or dispute rows.

## Proposed isolated tests

`phase2b_authorization_test.sql`, `phase2b1_assignment_access_test.sql` and
`phase2b1_suspension_enforcement_test.sql` require a separate synthetic test
project and end with rollback. They have **not** been executed. SQL impersonation
sets `auth.uid()` but does not validate JWT signatures or expiry. Prepare
synthetic Auth accounts, a verified Company, published job, offered application,
two workers' assignments, and private test objects; never copy production data.
Run only after reviewing and applying the relevant migrations in that test project.

For a real-token test, in the isolated project sign in as each active synthetic
actor and retain its access token privately. Confirm an allowed baseline call,
then suspend the actor through the authorized RPC in a separate session. Using
the **same still-unexpired token**, call posting save/close/direct table writes,
application submit/accept, attendance/evidence mutation, Storage upload and the
three relevant Edge Functions. Expect each prohibited operation to fail or
affect zero rows, with no status/history/notification/record changes. Confirm
the new worker-history and own reason calls succeed only for that user. Check
another worker cannot obtain those rows, and test direct evidence access as
currently implemented separately. Wait for an intentionally short-lived test
token to expire without refreshing it and confirm API authentication rejects
it. Never paste JWTs, signed URLs or test credentials into logs or chat.

Run two-session races for suspension versus each critical mutation, permission
revocation versus moderation, duplicate requests, and the documented existing
signed URL lifetime. Record whether the mutation began before suspension
committed; an ordinary role-impersonation test does not establish concurrency
or token behavior. Test Web and Android status-page navigation, pagination,
retry, account switching and sign-out. No live database test or infrastructure
change is authorized by this plan.
