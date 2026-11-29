# Phase 2B User Management: test and integration plan

The migration and tests are prepared locally. No database migration or SQL
authorization test has been run. The existing Phase 2A migrations are separate.

## Account actions and permission

`can_manage_user_accounts` is a new, default-false administrator permission.
Only an active administrator with `can_manage_admin_permissions` can grant it
to or revoke it from a different active administrator. Permission changes are
recorded in `admin_account_action_audit`. The ordinary permission editor keeps
using its existing RPCs; a new version of the list RPC includes this flag.

An active administrator holding the new permission can view details and history
and suspend an active Job Seeker or Employer, or reactivate a suspended one.
Both actions require a reason. The RPC rejects self-actions, Administrator targets,
deactivated accounts and stale transitions. It locks the actor and target in
stable order and checks the permission under lock. Status, audit entry and user
notification are written in one transaction. Clients receive no direct audit
table privileges and must not receive UPDATE on `users.status` or the new
permission. The migration preflight refuses those column privileges. The new
audit table also revokes direct service-role privileges; the checked RPCs write
as their definer. Its update/delete and truncate triggers and restrictive
foreign keys preserve entries against ordinary changes; authorized database
owners can still administer the database and its triggers.
Account deletion/retention policy must be agreed before introducing deletion:
these foreign keys deliberately prevent deleting referenced users.
The audit starts with actions recorded after this migration; older suspensions
may have no recorded reason to display.

All new permissions start false. An active Superadmin can assign the permission
to any different active administrator; that target need not be a Superadmin.
If there is only one administrator account, first provision a second one using
the existing authorized invitation flow, then assign it this permission. If that
flow is unavailable, coordinate a separately approved, audited bootstrap with
the project owner. There is no automatic or self-grant in this migration.

## Actual suspension effects and release dependencies

| Area | Prepared behavior and remaining work |
| --- | --- |
| Authentication and sessions | Supabase Auth can still issue a session, and existing JWTs are not revoked by changing `users.status`. The home account gate shows a suspended notice and the latest recorded reason, with retry and sign-out. Direct routes and pages already open may bypass that home gate. Require a server-side review of every exposed RPC, RLS policy and service-role operation before claiming platform-wide suspension; client navigation is not an authorization boundary. |
| New job postings | No posting code was changed. Existing posting RPCs/policies use `can_manage_company_jobs`; verify its deployed definition and all direct paths reject suspended users in the isolated project. Do not assume a UI gate alone blocks posting. |
| Job applications | The inspected live `submit_job_application` checks for an active Job Seeker. Test direct RPC calls and all other application transitions with a suspended session; other application operations need their own checks. Existing applications are not deleted or changed by suspension. |
| Existing assignments and attendance | The migration does not change assignments, attendance or history. The inspected live work RPCs include active-account checks on several paths; verify each required check-in, evidence and employer review operation before deployment. Existing `Module2Gate` requires active status for the demo work routes. A safe, narrowly scoped way to fulfil outstanding obligations has not been implemented. |
| Payments | Existing payment records are not altered. Durable payment integration and authorization are not complete in this checkout; any future payment access must preserve obligations and use explicit party-scoped server checks. |
| Disputes | Current dispute screens are demo-only and do not provide durable dispute access. A real, case-scoped read/respond path for suspended parties is an integration dependency. Do not grant blanket active-account access to solve it. |
| Notifications | The action inserts a notification transactionally. Existing notification RPCs require an active account, so a suspended user cannot read it there until reactivation. The home gate can show the suspension reason through an own-account RPC; no email or push delivery is added. |

**Release gate:** do not deploy the account action feature as a complete
suspension system until the module owners agree the obligation and appeal
flows, server authorization is reviewed, and those flows are tested. No auth
ban, session invalidation or changes to job, attendance, chat, payment or
dispute business logic are included here.

## Isolated setup

Use a separate Supabase Cloud Project or local stack populated with a reviewed
schema-only baseline. This repository is not a complete bootstrap. Follow the
separate project setup in `company_review_phase2a_test_and_deployment.md`, but
apply the reviewed Phase 2B migration in the test project only. The Phase 2A
migrations need not be changed or executed to prepare Phase 2B. Do not copy
production rows, credentials, Auth accounts, or documents.

Create six synthetic Auth accounts and matching `public.users` rows:

1. Active Superadmin with `can_manage_admin_permissions = true`.
2. Different active Admin with `can_manage_user_accounts = true`.
3. Different active Admin without `can_manage_user_accounts`.
4. Active Job Seeker.
5. Active Employer.
6. Deactivated Job Seeker.

For this isolated fixture setup only, a test database owner may set those
synthetic role/status/permission values directly. Use emails ending in
`@example.invalid` and copy the synthetic UUIDs into the six settings at the
top of `phase2b_authorization_test.sql`. If the test Auth service rejects that
domain, use a test-only domain under your control and deliberately adjust the
script's fixture-domain guard. Check the Dashboard project reference before
running anything. Run the script in the isolated SQL Editor as a role able to
`SET ROLE` to `anon` and `authenticated`. It sets JWT subjects, tests as those
roles, inspects results as the privileged test operator and ends with
`ROLLBACK`. If any statement fails, explicitly roll back before retrying.

## Authorization and regression matrix

The executable SQL script covers anonymous and ordinary users, an Admin
without the permission, an authorized manager, both target roles, self-action,
Administrator targets, missing reason, deactivated state, direct table access,
audit/history, notification counts, and Superadmin grant/revoke. All expected
results remain unverified until it is run. Also test through real signed-in
client sessions and two concurrent database sessions:

- Race two suspension requests for one active target: exactly one succeeds,
  one status change, one audit entry and one notification result.
- Race permission revocation against an account action: after revocation
  commits, subsequent actions fail. Confirm locks serialize the two operations.
- Reject blank or over-2000-character reasons for either action, invalid actions,
  stale reactivation, and changes to Administrator accounts. Confirm no
  audit/notification/status changes on every denied request.
- Confirm history pagination, reason text, actor and timestamps; verify
  ordinary clients cannot SELECT/INSERT/UPDATE/DELETE the audit table or update
  the new permission or `users.status` directly. Inspect whether any other
  privileged RPC can modify those fields without equivalent checks.
- Test account switching while a details request/action is in flight, error and
  retry handling, unsaved reason cancellation, direct URL, Web sidebar, Android
  Back, narrow layouts, and reloading saved state after an uncertain response.
- Confirm the existing admin permission controls still work before and after
  applying the migration, and that an Admin without the new permission may use
  only the existing read-only directory. Test the old preview URL redirect.
- Confirm status changes do not alter Company memberships, application,
  assignment, attendance, payment or dispute records. Verify permitted limited
  obligation and appeal flows only after their server contracts exist.

## Deployment and rollback

After isolated SQL, client, concurrency and cross-module acceptance, compare
the live schema and grants again and have a designated operator apply the
reviewed migration using the team's migration workflow. The earlier Phase 2A
files are also unapplied; a general migration push may apply every pending file
in order. Inspect the migration history and coordinate the exact deployment
set with the team before running such a command. Record the migration
and bootstrap approval separately. Do not modify Phase 2A files. Verify the
new permission is default false and the old RPC signatures/grants still work.

If a problem occurs after deployment, stop new account actions by revoking
EXECUTE on the new action/permission RPCs through an approved emergency
migration. Preserve the audit and notification records and existing status
values; do not drop the table or blindly reactivate users. Correct the issue
with a tested forward migration, document any case-specific status repair, and
restore EXECUTE only after authorization checks pass.
