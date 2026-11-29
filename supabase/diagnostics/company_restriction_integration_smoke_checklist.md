# Phase 3D Company Restriction Integration — Local Preparation

Status: prepared locally; no SQL was executed. The standalone patch is not in
the migration chain. Do not run it against the shared FYP database.

## Patch scope and live contracts

`company_restriction_operation_integration.sql` checks the exact live
fingerprints exported in `phase3d_live_review/01_rpc_contracts.csv` for these
eight functions:

| RPC | Expected normalized `prosrc` MD5 |
|---|---|
| `close_employer_job_posting(uuid,uuid)` | `78a808031f06c0667c342351aa842fd8` |
| `create_work_assignment_request(uuid,uuid,timestamptz,timestamptz,text)` | `083bab4da5478d0f00cee719cfc21620` |
| `create_work_assignment(uuid,timestamptz,timestamptz,text)` | `148153be3aa057a658a3074db1700e39` |
| `list_published_jobs()` | `03225bff9b2b34002b634753088b7f55` |
| `reserve_work_assignment_request(uuid,timestamptz,timestamptz,text)` | `b62dbee5b1bb14b1c3f11cca7827aba2` |
| `save_employer_job_posting(uuid,jsonb,uuid,text)` | `ac818f291a1d7851736fd4b48a6cf812` |
| `set_company_restriction(uuid,text,text)` | `4e3dbd33a8a3ade95f1a60a0bdd801bf` |
| `submit_job_application(uuid,uuid,text)` | `2f450529931f0b70f3a37f174a736169` |
| `update_job_application_status(uuid,text,text)` | `f9793b3e0ddbc884f96fd10434fb2426` |
| `respond_to_job_application(uuid,text)` | `67244f33cf37ee74e184590ff8ff0314` |

It changes no table columns, company restriction writer, Admin permissions,
job moderation state, salary grants, application history, existing assignments,
or attendance/evidence/verification logic. It replaces the listing and
application-submit bodies, adds five write guards (including application
status progression), and adds a restrictive Job Posting SELECT policy. It
does not edit the deployed close, save, assignment, or application status RPC
bodies; their writes pass through the table guards.

## Application status transition behavior

The local Employer UI permits `submitted -> shortlisted/rejected`,
`shortlisted -> interview/rejected`, and `interview -> offered/rejected`.
`respond_to_job_application` exposes `accept_offer`, `decline_offer`, and
`withdraw` to the applicant. The additional live export now confirms both RPC
definitions and fingerprints. They remain unchanged by the patch. A BEFORE
UPDATE OF status trigger blocks restricted or untracked companies from new
transitions into `shortlisted`, `interview`, or `offered`; rejection remains
allowed. Applicant acceptance, decline, and withdrawal remain allowed for
previously issued offers/applications. This trigger also protects future
privileged update paths; direct authenticated table updates remain blocked by
the existing RLS policy set. SQL and real-client tests cover these transitions.

The reviewed fingerprints are `f9793b3e0ddbc884f96fd10434fb2426` for
`update_job_application_status(uuid,text,text)` and
`67244f33cf37ee74e184590ff8ff0314` for `respond_to_job_application(uuid,text)`.
Preflight and rollback checks assert both bodies, owners, SECURITY DEFINER,
empty search paths, and the exported effective authenticated/anon EXECUTE
contract. The supplied status-RPC export does not include explicit ACL arrays,
so the checks intentionally do not assume those ACL entries.

## Business decisions requiring sign-off

- **Module 4 owner:** blocking all new assignments also blocks scheduling for a
  pre-existing `hired` application that has no assignment yet. Confirm this is
  acceptable, or define a narrowly scoped exception for such obligations.
- **Admin owner:** decide whether an Admin who belongs to a company must be
  denied restriction actions for that company. The deployed writer does not
  currently enforce that conflict rule; this patch leaves it unchanged.
- **Product/privacy owner:** decide whether the current restriction reason may
  be sent to every company member. The deployed writer includes it in those
  notifications; this patch leaves it unchanged.

## Files and execution order for a disposable project

1. Confirm the isolated project's reference in the Dashboard and create only
   synthetic Auth users, companies, jobs and applications.
2. Run `company_restriction_integration_preflight.sql`. Stop if any fingerprint,
   owner/security/grant value, RLS policy, trigger, or table privilege differs.
   It verifies both application-status RPC fingerprints and their auth contract.
   Run `company_restriction_null_config_guard_test.sql` in a disposable
   session to confirm a SECURITY DEFINER function with NULL `proconfig` fails
   the NULL-safe assertion; the test creates only a temporary function and
   rolls back.
3. Review `company_restriction_operation_integration.sql` in full. Apply only to
   a disposable project as `postgres`; the transaction checks its expected
   pre-state and rolls back on failure.
4. Run `company_restriction_integration_catalog_test.sql`.
5. Run `company_restriction_integration_test.sql` in the same disposable
   project. It is transaction/rollback based, but exercises database writes
   and notifications inside that transaction.
6. Run the real authenticated-client harness below. It is mutating and leaves
   synthetic application status transitions, reservation, closed-job, history,
   and notification records.
7. Re-run the preflight and catalog assertions, then compare all unaffected
   RPCs, policies, table privileges, Moderation and Salary contracts.
8. Confirm the tests for status progression, permitted rejection, and applicant
   responses to pre-existing offers. These are now included in the SQL test
   and real-client harness; execute them only in a disposable project.
9. Exercise rollback refusal cases in disposable clones as described below;
   do not mutate the main test database just to test rollback safety.

Rollback is deliberately fail-closed. First freeze the restriction writer in a
disposable project with
`REVOKE EXECUTE ON FUNCTION public.set_company_restriction(uuid,text,text) FROM anon, authenticated, service_role;`
and verify that anon/authenticated/service_role cannot execute it. Keep it
revoked until an equivalent restriction-enforcement patch is installed and
verified. The rollback then refuses if any company is restricted or lacks a
state row, if either patched RPC or any Phase 3D helper/trigger/policy has
drifted, or if the expected post-patch fingerprints do not match. It restores
the prior listing and submission RPCs and removes only the unchanged Phase 3D
objects. Application status changes, append-only history, notifications,
closed jobs, and reservations are not reversed.

Negative rollback checks belong in disposable database clones: (a) leave one
synthetic company restricted and confirm rollback raises before changing any
object; (b) change one patched RPC body after applying the patch and confirm
rollback raises on its fingerprint. In either case verify the patch triggers,
policy and restriction state remain intact. If a restricted company exists or
an object drifted, do not run rollback. Emergency response is to preserve the
restriction state and all enforcement triggers/policies, temporarily revoke
EXECUTE only from a compromised RPC if necessary, and repair/reinstall a
reviewed protected function body before reopening that RPC. Do not drop guards
as an emergency shortcut.

## Synthetic fixture requirements

Create these through the disposable project's normal Auth/admin setup; do not
insert fabricated Auth rows or use real users:

- Active Admin with `can_manage_company_restrictions`.
- Active verified Employer who can manage the restricted company.
- Active Job Seeker who has not applied to the restricted open-application job.
- A second active company/job that remains unrestricted and published.
- One unrestricted published Job with `salary_visible=false` and no prior row
  exposure to this test. The same Seeker must be able to list it with the
  salary values masked.
- Four published jobs owned by the restricted company: listing, direct-close,
  RPC-close and edit/delete tests. None should be Job Moderation restricted.
- One Hired application for the restricted company with no existing assignment.
- For the same synthetic Seeker, separate restricted-company applications in
  `submitted` (two rows), `shortlisted`, `interview`, and `offered` (three rows)
  states. The offered rows are used for accept, decline, and withdraw checks.
- One pre-existing application for the Seeker on a restricted-company job, for
  historical reads.
- One pre-existing Work Assignment for the restricted company, with no pending
  attendance/verification action required by this test; it is read-only here.
- Both companies must initially have an `active` company restriction row.

Set the listed IDs/JWTs in the current PowerShell process only. Never put the
JWTs or key in source control, command history, screenshots or shared logs:

```powershell
$env:JOBMATE_TEST_TARGET = 'YES_DISPOSABLE_PROJECT'
$env:TEST_SUPABASE_PROJECT_REF = '<disposable-project-ref>'
$env:TEST_SUPABASE_URL = 'https://<disposable-project-ref>.supabase.co'
$env:TEST_SUPABASE_PUBLISHABLE_KEY = '<publishable-or-anon-key>'
$env:TEST_ADMIN_ID = '<synthetic-admin-uuid>'
$env:TEST_ADMIN_JWT = '<synthetic-admin-access-jwt>'
$env:TEST_EMPLOYER_ID = '<synthetic-employer-uuid>'
$env:TEST_EMPLOYER_JWT = '<synthetic-employer-access-jwt>'
$env:TEST_SEEKER_ID = '<synthetic-seeker-uuid>'
$env:TEST_SEEKER_JWT = '<synthetic-seeker-access-jwt>'
$env:TEST_RESTRICTED_COMPANY_ID = '<synthetic-company-uuid>'
$env:TEST_OTHER_COMPANY_ID = '<different-synthetic-company-uuid>'
$env:TEST_RESTRICTED_LIST_JOB_ID = '<synthetic-published-job-uuid>'
$env:TEST_RESTRICTED_DIRECT_CLOSE_JOB_ID = '<synthetic-published-job-uuid>'
$env:TEST_RESTRICTED_RPC_CLOSE_JOB_ID = '<synthetic-published-job-uuid>'
$env:TEST_RESTRICTED_EDIT_JOB_ID = '<synthetic-published-job-uuid>'
$env:TEST_RESTRICTED_OPEN_APPLICATION_JOB_ID = '<synthetic-published-job-without-this-seeker-application>'
$env:TEST_UNRESTRICTED_JOB_ID = '<synthetic-published-job-uuid>'
$env:TEST_UNRESTRICTED_HIDDEN_SALARY_JOB_ID = '<synthetic-published-hidden-salary-job-uuid>'
$env:TEST_RESTRICTED_HIRED_APPLICATION_ID = '<synthetic-hired-application-without-assignment>'
$env:TEST_RESTRICTED_SUBMITTED_PROGRESS_APPLICATION_ID = '<synthetic-submitted-application>'
$env:TEST_RESTRICTED_SUBMITTED_REJECT_APPLICATION_ID = '<different-synthetic-submitted-application>'
$env:TEST_RESTRICTED_SHORTLISTED_APPLICATION_ID = '<synthetic-shortlisted-application>'
$env:TEST_RESTRICTED_INTERVIEW_APPLICATION_ID = '<synthetic-interview-application>'
$env:TEST_RESTRICTED_OFFERED_ACCEPT_APPLICATION_ID = '<synthetic-offered-application>'
$env:TEST_RESTRICTED_OFFERED_DECLINE_APPLICATION_ID = '<different-synthetic-offered-application>'
$env:TEST_RESTRICTED_OFFERED_WITHDRAW_APPLICATION_ID = '<third-synthetic-offered-application>'
$env:TEST_EXISTING_RESTRICTED_ASSIGNMENT_ID = '<synthetic-existing-assignment-uuid>'
$env:TEST_EXISTING_RESTRICTED_APPLICATION_ID = '<synthetic-existing-application-uuid>'
$env:TEST_EXISTING_RESTRICTED_APPLICATION_JOB_ID = '<its-synthetic-job-uuid>'
node --check supabase/diagnostics/company_restriction_integration_real_client_test.mjs
node supabase/diagnostics/company_restriction_integration_real_client_test.mjs
```

The harness authenticates the supplied synthetic tokens, confirms the Company
starts active, creates a reservation, applies restriction through the Admin
RPC, tests public and direct REST reads/writes plus RPCs, closes two synthetic
jobs, verifies restricted progression denial, permitted rejection, applicant
responses to prior offers, historical application/assignment reads, and restores the
Company in a `finally` path. It prints test names/status only; it does not log
JWTs, API keys, response bodies, or credentials. It is deliberately refused
unless `JOBMATE_TEST_TARGET` equals `YES_DISPOSABLE_PROJECT`.

## Concurrency test plan

Use two independent authenticated database/API sessions, plus an Admin session.
The guards acquire `companies FOR SHARE`, then `company_restrictions FOR SHARE`;
the live restriction writer acquires those same rows `FOR UPDATE` in that
order (after locking the Admin user row).

1. Session A starts a new allowed job/application/assignment mutation and
   pauses after acquiring the company shared lock. Session B restricts that
   company. B must wait; A may commit, then B commits. No operation that starts
   after B commits may pass the restriction guard.
2. Reverse the order: B commits the restriction first; A must fail closed.
3. Run two simultaneous reserve/create calls and verify the existing
   duplicate-shift guard remains intact and no deadlock occurs.
4. Verify a restricted Job cannot transfer to another Company; status-only
   published-to-closed updates (direct and RPC) remain possible, and a combined
   close-plus-field edit is rejected despite timestamp triggers.
5. Race an employer `submitted -> shortlisted` / `interview -> offered` update
   against Admin restriction. Whichever obtains the company row lock first
   serializes: progression commits before restriction, or fails after it.
   Rejection and applicant `accept_offer`/`decline_offer`/`withdraw` remain
   independently usable on their valid existing statuses.
6. Repeat with a missing restriction row in a transaction; new operations and
   public visibility must fail closed. Do not delete that row outside a
   disposable rollback test.

The patch does not acquire application/job locks from the restriction writer.
Current reservation/assignment paths may lock application/job rows before the
company row; this does not form a cycle with the writer, which locks no
application/job rows. Keep this ordering documented if either owner changes
those functions.

## Compatibility impact matrix

| Module path | Expected effect | Preserved behavior / check |
|---|---|---|
| Job Posting create/publish/edit/delete | Denied when restriction is restricted or missing | Employer reads retained; only status-only published-to-closed allowed |
| Public Job Seeker listing / direct REST read | Restricted or untracked company's jobs hidden | Existing Job Moderation filter and Salary masking retained |
| New application submission | Denied for restricted or untracked company | Existing applications/history stay accessible to parties |
| Application transitions | Employer progression to shortlisted/interview/offered denied; rejection remains allowed | Applicant accept/decline/withdraw remains allowed for valid existing states; RPC bodies unchanged |
| Assignment reservation/create | New requests/assignments denied | Idempotent retrieval of already-created assignments remains; existing attendance/evidence/verification RPCs untouched |
| Job Moderation | Unchanged | Existing moderation restrictive policy remains composed with the new read policy |
| Hidden Salary | Unchanged grants | No table-wide SELECT or salary-column SELECT is restored |

## Verdict

- **Ready for local implementation:** yes; the standalone partial patch, exact
  preflight, targeted rollback, SQL test, real-client harness and checklist are
  prepared.
- **Ready for isolated testing:** yes, subject to fixture setup and review of
  the proposed Module 4 behavior. Application transition cases are included;
  none of the SQL or authenticated-client assertions has yet been executed.
- **Ready for shared Supabase deployment:** no. Do not deploy until the two
  RPC contracts and transition behavior pass isolated tests; obtain Module 4,
  Admin-conflict and notification-reason approvals; then run all regression
  and concurrency tests in isolation.
