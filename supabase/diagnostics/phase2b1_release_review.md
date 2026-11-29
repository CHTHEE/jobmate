# Phase 2B.1 release review

Evidence: the project owner's read-only live inventory and the subsequent
Phase 2A fingerprint query, the repository, and static review. No database
authorization, concurrency, Storage, or JWT test has been executed by the agent.
The owners below identify the responsible module because individual teammate
names are not established in this checkout.

## Phase 2A reconciliation

On 2026-11-05, the supplied live fingerprint result showed:

| Object | Live evidence | Comparison |
| --- | --- | --- |
| `public.list_company_review_requests(integer,integer)` | Normalized body MD5 `7c0f103425d6a0987d687e90bb30536e` | Exactly matches the prepared Phase 2A decision migration body. |
| `public.review_company_request(uuid,text,text)` | Normalized body MD5 `ffadc745c3544dcb49710ed3416f7d34` | Exactly matches the prepared Phase 2A decision migration body. |
| Both functions | SECURITY DEFINER, empty search path; authenticated execute true and anon false | Matches the prepared function settings and inspected grants. |
| `public.company_verification_requests_select` | Active submitter branch and active permitted reviewer branch excluding creators and members | The live policy expression matches the prepared read-policy logic. |
| `storage.objects.company_verification_files_select` | Exact request storage path, active submitter or nonconflicted permitted reviewer | The live policy expression matches the prepared read-policy logic. |

The functions and policies show **both sets of fixes present in the queried
database**. The SQL Editor reported `42P01` for
`supabase_migrations.schema_migrations`, so migration history is unavailable in
that database. This does not establish whether the files ran through another
workflow, the history was stored elsewhere, or definitions were applied
manually. Ask the project owner to inspect deployment records and confirm the
project/database before reconciling history. Do not run a migration repair or
reapply either file based solely on the fingerprint. In particular, the first
file's preflight expects the older baseline and will reject the present bodies.
The fingerprint does not substitute for behavior tests or prove absence of
other permissive policies.

## Integration decisions and minimal fixes

### A. Hidden salary through direct job posting SELECT

- **Affected:** `public.job_postings` authenticated table SELECT grant and
  `job_postings_select` policy (`status = 'published' OR
  can_manage_company_jobs(company_id)`). `public.list_published_jobs()` masks
  salary, but direct SELECT is a separate access path.
- **Cause:** RLS filters rows; the table-level SELECT grant still exposes raw
  `salary_min`, `salary_max`, and `salary_period` of published rows even when
  `salary_visible = false`, including to a suspended authenticated user.
- **Minimal proposal:** Job/DB owner should remove direct client SELECT access
  to the sensitive columns and expose the existing masked public projection;
  keep full salary in the existing authorized employer RPC. PostgreSQL
  table-level SELECT overrides a column-level revoke, so inspect consumers and
  replace the table grant with suitable column grants or a reviewed projection.
  Merely adding an active-status predicate to the current policy does not hide
  salary from active Job Seekers. Preserve direct queries actually needed by
  other clients and verify GraphQL/exposed views.
- **Agreement:** Which job fields and published listings may suspended users
  read, and which employer roles can see private salary?
- **Responsible:** Job Posting maintainer and database/RLS owner.
- **Regression:** Active seeker and suspended user cannot read hidden amounts
  via REST/GraphQL/direct SQL; visible salary and published search work; owning
  employer retains its complete listing; unrelated employer cannot read it;
  posting create/edit/close and all filters remain functional.

### B. Work Evidence access without a registered item

- **Affected:** `public.can_read_work_evidence_file(text)`,
  `storage.objects.work_evidence_authorized_read`, and the related
  `public.can_view_work_evidence` / `public.list_work_evidence` worker branch.
- **Cause:** The Storage helper returns true for the assignment's worker based
  on the assignment path alone, with no matching `work_evidence.storage_path`
  or account-status check. The worker metadata helper also does not check
  status. This permits own-worker reads while suspended or deactivated and
  can include an unregistered object under that assignment path.
- **Minimal proposal:** Work/Storage owners should require an exact recorded
  evidence path for submitted evidence, with an explicit separate narrow rule
  only if workers must preview their own unsubmitted uploads. Define allowed
  worker statuses explicitly. Keep employer access dependent on the authorized
  company helper and registered evidence; never infer access from a filename
  alone. Review existing signed URLs and CDN behavior separately.
- **Agreement:** May suspended workers read submitted evidence or their own
  draft upload for an unresolved shift? Should deactivated accounts retain any
  such access? How long may existing signed URLs remain valid?
- **Responsible:** Work Assignment/Evidence maintainer and Storage/RLS owner.
- **Regression:** Own registered file succeeds for each approved status;
  unrelated worker, unrelated employer and unregistered path fail; authorized
  employer can read submitted evidence; draft/upload and resubmission flows
  continue as agreed; test old signed URLs and new URL creation separately.

### C. New offers or assignments to suspended people

- **Affected:** `public.update_job_application_status(uuid,text,text)` and
  `public.create_work_assignment(uuid,timestamptz,timestamptz,text)`.
- **Cause:** Both validate the acting employer via `can_manage_company_jobs`;
  neither checks the target applicant/worker's current `users.status` before
  creating an offer or assignment. The applicant's own acceptance RPC does
  check active status.
- **Minimal proposal:** Application owner should check the target is active
  before the transition to `offered`; Assignment owner should do so before
  insertion. Take an appropriate lock on the target user while validating so a
  concurrent suspension cannot race the write, after agreeing a consistent
  cross-module lock order. Keep existing records unchanged.
- **Agreement:** Are shortlist/interview, rejection, withdrawal and an already
  agreed shift permitted while suspended? How should the employer be told?
- **Responsible:** Applications maintainer, Work Assignment maintainer and DB
  owner for lock order.
- **Regression:** Active applicant offer/acceptance and active worker creation
  work; suspended or deactivated target cannot receive a new offer/assignment;
  existing offers/assignments are preserved; test both orderings of a concurrent
  suspension with each write, plus duplicate/retry behavior and notifications.

### D. Existing assignment access for suspended people

- **Affected:** Existing `public.list_my_work_assignments()` filters for active
  Job Seekers; `list_company_work_assignments()` uses the active-employer helper.
  Locally prepared `public.list_my_suspended_assignment_history(integer,integer)`
  in `20261105000400_suspended_worker_assignment_history.sql` is a separate,
  read-only, own-worker projection and has not been deployed or database-tested.
- **Cause:** The existing work functions have no limited suspended-user read
  projection; the normal module gate requires active status.
- **Minimal proposal:** Assignment owner should review the prepared projection,
  paging, returned statuses and authorization, then test it before integration.
  It does not grant check-in/out, evidence submission, employer history, payment
  history or dispute access. The separate suspended account page displays it.
- **Agreement:** Which current/past assignments and details are necessary,
  whether suspended employers need a company-scoped projection, and which
  actions are needed to complete an ongoing shift or dispute.
- **Responsible:** Work Assignment maintainer with Admin UI and DB owners.
- **Regression:** Suspended worker sees only their own current/past assignments
  across pages; another worker's rows and direct table reads are denied; active
  users retain existing paths; missing RPC has recoverable UI; no evidence or
  assignment is changed by reading. Test employer obligations separately once
  approved.

## Phase 2B review

The prepared `set_user_account_status` checks an authenticated active Admin
with `can_manage_user_accounts`, rejects self and all Administrator targets,
and allows only active→suspended or suspended→active for Job Seekers and
Employers. Both transitions require a nonblank, at-most-2000-character reason.
The update, audit insert and notification insert share one transaction. The
user IDs are locked in a stable order; the permission row is locked before the
authorization check. Concurrent duplicate calls through this RPC serialize and
the later one should fail its status check. A concurrent revocation using the
prepared permission RPC uses compatible user-then-profile lock ordering. These
are static conclusions pending two-connection tests. Other module functions
that read status without a shared lock can still race suspension.

The new permission defaults false. An active Superadmin with
`can_manage_admin_permissions` may grant/revoke it only for a different active
Admin; the target can be an ordinary Admin. With one administrator account,
use the existing authorized invitation flow to create another first. If that
flow is unavailable, the project owner must define an approved, audited
bootstrap; there is no automatic self-grant.

`service_role` loses direct access **only to the new
`admin_account_action_audit` table**; the SECURITY DEFINER RPCs that insert or
read it are created by the same migration owner as the table. The live inventory
contained no such table, and no checked-in Edge Function refers to it, so no
existing checked-in operation is known to depend on those direct grants.
Nevertheless, deployed Edge Functions or future service-role audit collectors
may need a reviewed read path, and the migration now fails if the role retains
inherited table privileges. Test the actual migration owner, function EXECUTE
grants, service-role callers, and any audit collection integration in isolation.
Do not grant write/truncate merely to make a smoke test pass. An owner can
alter or disable triggers, so the audit is server-controlled, not tamper-proof.
Its foreign keys also block deletion of referenced users until retention policy
is agreed. Other privileged code or database operators could update
`users.status` outside this RPC; it is not yet proven that every such change is
reasoned, audited and notified.

## Isolated executable tests

Use a separate disposable Supabase Cloud Project with a reviewed **schema-only**
baseline; the repository does not provide a complete bootstrap. Do not restore
production data, Auth accounts, documents, tokens, or signing keys. Apply the
reviewed Phase 2B files only in that test project after checking the baseline;
do not push the whole repository's migration chain blindly. The supplied live
metadata lacks the Phase 2B RPCs/audit table, so use the prepared versions in
the isolated project. Coordinate the assignment projection before applying it.

Create eight distinct synthetic Auth users in the **test project** first:
Superadmin, User Management Admin, Admin without permission, Job Seeker,
Employer, deactivated Job Seeker, other worker, and an additional active
worker. Use unique `@example.invalid` addresses and test-only passwords. The
existing signup trigger requires a nonempty `name` in user metadata; use the
test project's signup flow with `name` and `requested_role` metadata or a
Dashboard/Auth Admin flow that sets that metadata. Confirm those test accounts
without delivering email, or disable email confirmation only in the disposable
project. If the test Auth service rejects `example.invalid`, coordinate a
test-only domain and explicitly adjust the guards in the fixture/test scripts
and JWT harness; never substitute production identities.

Review [`phase2b_synthetic_fixture_setup.sql`](phase2b_synthetic_fixture_setup.sql),
replace its eight zero UUIDs with the newly created test Auth IDs, and run it
**only in that test project's SQL Editor**. The script verifies distinct
synthetic email addresses and lack of existing Company/work data, initializes
the test roles and permissions, and creates a verified synthetic Company, two
published test jobs, an offered application, hired applications and three
completed assignment records. It uses direct privileged changes solely to
seed fixtures in the disposable project and **commits**. It prints synthetic
IDs to copy into the test scripts and JWT harness. If a baseline constraint or
trigger differs, stop and adapt the fixture with its module owner; do not weaken
the baseline or point the script at production. Independently confirm the test
project reference, because the email guard cannot prove project isolation.

Create a small dummy PDF at
`<seeker UUID>/<synthetic resume UUID>/document.pdf` in the test project's
private `jobmate-resumes` bucket. Use the synthetic active account or the test
Dashboard and keep the object path for the JWT harness. No production documents
or credentials are needed.

Then run the following scripts in the test project:

1. [`phase2b_authorization_test.sql`](phase2b_authorization_test.sql): manager
   and unauthorized actors; both target roles; reasons; reactivation and bad
   transitions; audit fields; notifications; permission grant/revoke; direct
   audit/status access. It ends in ROLLBACK.
2. [`phase2b1_suspension_enforcement_test.sql`](phase2b1_suspension_enforcement_test.sql):
   direct posting/application RPC and table denials for synthetic suspended
   users. It ends in ROLLBACK.
3. [`phase2b1_assignment_access_test.sql`](phase2b1_assignment_access_test.sql):
   scoped worker history, pagination, other-user denial and direct table denial.
   It ends in ROLLBACK.
4. [`phase2b_service_role_review.sql`](phase2b_service_role_review.sql): read-only
   metadata for audit-table privileges, function owners, SECURITY DEFINER
   settings and `service_role` EXECUTE. Compare it with the trusted backend's
   real integration requirements rather than assuming a particular grant.

Each SQL script starts with zero UUID placeholders that must be replaced with
distinct synthetic test IDs and validates a synthetic email suffix. Run them as
a test DB operator able to `SET ROLE` to `anon`, `authenticated` and, for the
first script, `service_role`. Role impersonation is useful for RLS but does not
validate a JWT or reproduce the Storage HTTP service.

Run `phase2b_authorization_test.sql` first, while the seeded seeker and employer
are active; its status changes roll back. Then run the JWT harness below while
both are still active. After its prompted suspension and JWT-expiry checks,
those two actors remain suspended. To run `phase2b1_assignment_access_test.sql`,
also suspend the synthetic other worker using the authorized test Admin and a
test reason; the additional worker stays active. The suspended seeker and
employer plus the seeded Company/job/application satisfy the fixtures for
`phase2b1_suspension_enforcement_test.sql`. Each test script rolls back its own
changes; the fixture setup and prompted Admin actions are committed only in the
disposable test project.

### Executable real-JWT and Storage test

[`phase2b1_real_jwt_test.mjs`](phase2b1_real_jwt_test.mjs) uses Node.js 18+
and built-in `fetch`; it has no package dependency. It requires a disposable
Cloud Project, a publishable (or legacy anon) key, and real synthetic user JWTs
issued while both test actors are active. It validates the Cloud project URL,
synthetic `@example.invalid` Auth emails, actor identities, pre-suspension
status, a verified test Company, an offered application, two different workers'
assignments in that Company, a published job with **non-null hidden salary**,
and an existing own resume PDF. The history RPC must also be installed in the
test project. The script never prints JWTs, signed URLs, response bodies or user
IDs. Do not use a service-role key.

Set these process environment variables in a private shell; values must refer
only to that test project:

```text
JOBMATE_ISOLATED_TEST=YES_DISPOSABLE_PROJECT
TEST_SUPABASE_PROJECT_REF=<test project ref>
TEST_SUPABASE_URL=https://<test project ref>.supabase.co
TEST_SUPABASE_PUBLISHABLE_KEY=<test publishable or anon key>
TEST_SEEKER_ID=<active synthetic job seeker UUID>
TEST_EMPLOYER_ID=<active synthetic employer UUID>
TEST_SEEKER_JWT=<test seeker's current access token>
TEST_EMPLOYER_JWT=<test employer's current access token>
TEST_COMPANY_ID=<verified test company created by the employer>
TEST_JOB_ID=<that employer's published job UUID with hidden, non-null salary>
TEST_OFFER_APPLICATION_ID=<seeker's offered application for that job>
TEST_OWN_ASSIGNMENT_ID=<seeker's assignment in that company>
TEST_OTHER_ASSIGNMENT_ID=<different worker's assignment in that company>
TEST_RESUME_PATH=<seeker UUID>/<resume UUID>/document.pdf
```

Load the JWTs into the shell without echoing them or writing them to the repo;
use short-lived synthetic credentials only. Run from the repository root:

```powershell
node supabase/diagnostics/phase2b1_real_jwt_test.mjs
```

After the baseline, the script prompts you to suspend both **synthetic** actors
through an authorized Admin session in that test project. Press Enter only
after both transactions commit. It checks the same still-valid tokens against
direct RPCs and table writes, signed URL creation, authenticated PDF download,
Storage upload, own assignment history, and hidden salary. The known hidden
salary check is expected to fail until the job owner fixes it. The harness also
asks the live worker-evidence helper about a random unregistered path under the
worker's own assignment. It expects denial under the proposed registered-only
rule; it will fail against the inspected helper and must be adapted if the
work owner explicitly approves own draft access. A vulnerable
endpoint could modify a synthetic application/job or create a synthetic object;
inspect the disposable project afterward. The script never deletes or
reactivates records. After the printed JWT expiry time, press Enter to verify
that the **same** tokens are rejected; do not refresh them. Clear the shell's
`TEST_*` token variables afterward. Signed URLs minted earlier and CDN caches
need the separate lifetime regression in the matrix.

The project-ref guard and synthetic email checks reduce accidents but cannot
prove a project is disposable. The operator must independently confirm the
project ref. Denial/error status alone cannot prove a fixture was valid; the
script performs active baselines and rechecks Auth, and the operator should
inspect final synthetic state and error classification. No live test is
authorized by this document.

### Concurrent test preparation

In two separate test-project connections, use the same synthetic target and
different authorized Admin sessions. Begin a transaction in connection A,
call the suspension RPC and leave it uncommitted. In B, attempt the same
suspension. Confirm B waits; commit A, then B must report the stale status and
create no second audit entry or notification. Reactivate the synthetic user
through the authorized RPC with a reason after the test. Separately coordinate
barrier-based tests for suspension racing target offers, assignment creation,
job posts and applications with their owners; some live operations do not lock
the user row. These tests intentionally commit synthetic data and must not run
against production.

## Readiness

**Not ready for production deployment.** Migration provenance remains
unreconciled; the two Phase 2B migrations, SQL tests, real-JWT/Storage harness,
service-role impact and races have not been executed against an isolated
database. Salary/evidence/target-status decisions and obligation access require
module-owner agreement. Confirm actual migration history and deployed Edge
source, then run the isolated tests before planning a coordinated release.
