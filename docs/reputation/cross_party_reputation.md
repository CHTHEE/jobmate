# Cross-party Reputation MVP

Prepared Flutter integration and additive SQL; no database deployment or live
authorization verification has been performed for this change. The user supplied
a pre-deployment catalog result from the actively used development project:
182 automatic PASS, 0 FAIL and 13 REVIEW. This is not an isolated test project.
Local and Shared
Phase A/B/C deployment state must be checked separately. Education/Profile
migration results do not establish Reputation readiness. The authenticated Local
integration test remains deferred.

## Existing workflow integration

- Employer: open an existing Job's applicants, select **View applicant profile**,
  then read **Applicant reputation** in the same read-only dialog. The request
  carries only the selected `application_id`. Profile and Resume workflows remain
  separate; Reputation errors do not hide the loaded Profile.
- Job Seeker: open Job Details, select **View Company profile**, then read
  **Company reputation** in that existing dialog. It uses the selected Company ID
  and leaves the signed, approved-logo workflow intact.
- The self-facing Reputation page and these dialogs reuse
  `WorkerReputationSummary` and `CompanyReputationSummary`. No route or navigation
  convention changes. The shared summaries display Core ratings on a 1–5 scale,
  released evaluation counts, verified Shift counts for applicants, and Company
  criterion averages/sample counts. No 0–100 score or private comments appear.
- Loading and retry are scoped to Reputation. Missing RPCs, rejected access,
  malformed data and missing counts are errors rather than a fabricated empty
  history. Genuine empty history displays **No ratings yet**. Requests and
  responses are checked against the current account and selected identifier.

## RPC and visibility contracts

| New RPC | Authorized input and access | Returned projection |
| --- | --- | --- |
| `get_applicant_reputation_for_company_v1(uuid)` | Application ID; active Employer; `can_manage_company_jobs` for that Application's Company; active Job Seeker applicant derived from the Application | Application ID, Core average, published/rated Application counts, verified completed Shift count |
| `get_visible_company_reputation_v1(uuid)` | Company ID; active Job Seeker; verified Company; at least one matching Company row returned by the existing `list_published_jobs()` | Company ID/name, Core average, published/rated Application counts, criterion averages/sample counts |

The Company rule adds a currently visible Job requirement to the verified public
Company Profile contract. It serves the pre-application workflow and does not
permit inspection of a hidden Company merely by knowing its UUID. An otherwise
verified Company with no currently visible published Job returns unavailable
Reputation. Existing restriction/moderation/visibility rules remain authoritative
inside `list_published_jobs`; the new function does not reimplement them.

Applicant aggregates describe the applicant's released work history across
Applications, matching their existing self-facing Phase C summary; the selected
Application authorizes the read. No contributing Company identities, worker ID,
evaluation IDs, raw ratings, comments or certificate paths are returned.

Both new wrappers use one private release predicate,
`private.reputation_released_evaluations_v1(uuid,uuid,text)`. It enforces hired
Application/worker/Company consistency, Engagement closure, reciprocal submission
and exclusion of unresolved related Disputes. Core averages are calculated per
Application and then equally averaged across Applications. Multiple Shifts do
not multiply an evaluation. Verified work still counts eligible Shift rows.

The existing self RPC definitions stay unchanged. Their aggregation semantics are
retained in the additive projections and checked for equality in the regression.
The Flutter self page's existing Refresh/Retry callback was also corrected to
avoid returning a Future from `setState`; its read contract remains unchanged.

All three new functions are `postgres`-owned, `STABLE SECURITY DEFINER`, with an
empty `search_path`. Only `authenticated` may execute the two public wrappers.
`PUBLIC`, `anon` and `service_role` cannot execute them; API roles cannot execute
the private helper. No existing table/function grants, RLS policies, Storage,
legacy Shift Evaluation or historical records are changed.

## SQL pre-deployment static review

The review corrected these issues before any execution:

| Finding | Correction |
| --- | --- |
| Company helper fingerprint compared normalized `prosrc` with a full-definition MD5 | Expected body hash is now `3deb532c0e68b28b3eb345cf3ee4776c`. `7c41597c243580062e49efd25af2f9f0` belongs to `pg_get_functiondef`, independently confirmed from the reviewed baseline manifest. |
| Table privilege checks could miss surviving column grants | Candidate, preflight and postflight also check effective `SELECT, INSERT, UPDATE, REFERENCES` column privileges. No grants are added. |
| Formatted return-type strings and incomplete metadata checks | Required argument names/types/modes are checked through catalogs. One-based `proallargtypes`/`proargmodes` arrays are used; zero-based `proargtypes` vectors are not compared to ordinary arrays. Language, volatility, routine kind and non-strict behavior are checked too. |
| Deferred uniqueness could permit temporary duplicate evaluation directions | Required PK/UNIQUE constraints must be validated and nondeferrable. The preflight also checks their supporting indexes are valid/ready. |
| Partial Phase A installation could pass the old presence-only check | Candidate/preflight now check lifecycle RPC security, trigger attachments and required projection columns. Installed unpinned bodies remain an explicit manual review gate. |
| Regression `RESET ROLE` could restore a different SQL Editor session role | Privileged fixture phases now restore `SET LOCAL ROLE postgres`; preflight verifies the session user's authority to select every simulated role. Post-sentinel role restoration is asserted. |

The two public read bodies and private aggregation/release body were not changed
by this review. Their source-derived postflight fingerprints remain unchanged.
Source review confirms server-derived applicant identity, current Company
management authorization, active Job Seeker/verified/visible Company reads,
aggregate-only responses, exact reciprocal directions, unresolved Dispute
exclusion and equal weighting per Application. Existing data, tables, RLS,
Storage and self/legacy RPC bodies are not rewritten.

No PostgreSQL parser/server was available for this review. Lexical balance,
source fingerprints, statement scope and catalog semantics were checked; this is
not a PostgreSQL syntax/runtime PASS. Relevant PostgreSQL 17 references:
[privilege checks](https://www.postgresql.org/docs/17/functions-info.html),
[routine metadata](https://www.postgresql.org/docs/17/catalog-pg-proc.html),
[SET ROLE](https://www.postgresql.org/docs/17/sql-set-role.html), and
[exception rollback](https://www.postgresql.org/docs/17/plpgsql-control-structures.html#PLPGSQL-ERROR-TRAPPING).

## Active development deployment and separate isolated verification

The actual Step 1 target is the existing, actively used JobMate development
project. Record its Dashboard URL/project ref, reviewer and deployment window.
Do not label it isolated. An isolated project is required for the synthetic
regression, not for every additive deployment. Neither the database name nor
the `postgres` role identifies the project. The agent has not executed SQL.

The current Step 2 recommendation is **NO-GO pending the focused installed
dependency review, project-ref confirmation, recovery readiness and manual
deployment approval**. Missing isolated runtime testing is a recorded assurance
gap, not proof of a candidate defect or an automatic ban on additive deployment.
Supabase CLI, Docker integration and restore rehearsal remain intentionally
unperformed; do not report any of them as passed.

The candidate remains unchanged. Its only persistent changes are three new
functions (two public read endpoints and one private helper), their ownership
and ACLs. It does not replace existing functions or write business rows, tables,
indexes, policies or Storage objects. All creation, explicit privilege restriction
and security assertions occur in one transaction before COMMIT. Schema reload is
notified after those assertions. The supplied public default ACL grants to anon,
authenticated and service_role are narrowed explicitly; unexpected effective or
explicit EXECUTE grants abort the transaction.

### Disposition of the 13 original REVIEW entries

| Original REVIEW | Current conclusion | Deployment versus fixture scope |
| --- | --- | --- |
| Explicit project identity/isolation | Active-development classification confirmed by user; exact Dashboard ref/recovery readiness still must be recorded. | Deployment record; isolation only for fixtures. |
| Existing constraint definitions | Supplied validated constraints match the fixture's distinct memberships, Job/Application uniqueness and disjoint Shifts. | Resolved static review. |
| Fixture-trigger bodies/transitive effects | Direct bodies reviewed; installed schedule validator and Attendance writer helpers still need definition review. | Primarily isolated fixture execution; no synthetic writes here. |
| Function default privileges | Supplied grants are safely restricted by explicit REVOKEs and pre-COMMIT ACL assertions. | Resolved; no global-default modification. |
| private.record_job_engagement_closure | Supplied body preserves Company authority and requires verified work; confirmed_absent writer trust is not established. | Existing lifecycle trust dependency remains unverified. |
| cancel_scheduled_work_assignment | Supplied body checks authority, untouched state and audit-before-cancellation. | Resolved. |
| cancel_work_assignment_request | Supplied body checks authority, locks and terminal request state. | Resolved. |
| close_job_engagement | Supplies authenticated identity to the protected private recorder. | Body resolved; recorder dependency above remains. |
| get_my_job_engagement_closure_status | Matches supplied closure eligibility, including confirmed_absent. | Same Attendance evidence; collect once. |
| list_company_engagement_closure_requests | Every row is scoped by current Company management authority. | Resolved. |
| list_published_jobs | Supplied body matches reviewed active-worker/restriction/moderation visibility. Installed moderation table integrity/ACLs still need confirmation. | Direct dependency of new Company read. |
| request_job_engagement_closure | Assigned applicant, hired Application, bounded reason and audit checks confirmed. | Resolved. |
| respond_job_engagement_closure_request | Installed authorization check precedes both close and decline; historical flaw already fixed. | Resolved; do not reapply the old correction. |

### Only the remaining dependency evidence

Run `supabase/diagnostics/reputation_cross_party_dependency_closure.sql` as one
complete SQL Editor submission. This is a single catalog-only SELECT suitable
for the active project. It reads no business rows and invokes no business RPCs.
Do not repeat the full Phase A/B/C preflight just to collect these missing facts.

- **Attendance:** this checkout contains no definition of
  `work_attendance_resolutions`, its writers or decision-immutability contract.
  The supplied guards protect Assignment identity/original attendance, but do
  not prove who can create or change a decision. The diagnostic returns columns,
  constraints, RLS/grants/policies, attached triggers and discovered routines.
  Review current Company authority, Assignment identity, confirmed-absent
  validation, locking, direct writes and immutable decisions. Follow any helper
  calls not included. Source-text discovery is not a completeness proof.
- **Moderation:** compare against
  `20261106000300_admin_job_moderation.sql`: state PK/FKs, allowed status CHECK,
  required columns/default, RLS and no direct API-role table/column access.
  The diagnostic includes the state-write RPC and authorization helpers. It
  preserves historical service_role function grants rather than assuming they
  were revoked. The Company's verified status is independently enforced by the
  new wrapper; existing published-Job visibility remains authoritative.
- **Scheduling:** the test previously inserted 25-29-day-old Shifts. It now
  captures one Malaysia-local anchor and inserts five one-hour future slots on
  days 8-12, with READ COMMITTED required before fixture writes. Known closure
  and evaluation contracts check verified completion state, not a past scheduled
  end. Privileged synthetic completion is not real Attendance verification.
  Confirm the installed validator/evolved guards before isolated execution.

The diagnostic deliberately retains REVIEW rows for unapproved Attendance
definitions and CHECK/policy semantics. Missing/wrong required objects produce
FAIL; source differences require review. Neither zero FAIL nor matching catalog
fingerprints alone establishes runtime authorization.

### Recovery preparation before any manual deployment

1. In the identified project's Dashboard, inspect Database > Backups. Record an
   available backup/recovery point, timestamp, retention and operator; confirm
   the accepted potential data-loss interval. Do not assume the account has
   daily backups or PITR. If no usable recovery method exists, obtain an
   administrator-managed backup or postpone deployment. No CLI installation is
   prescribed here. Catalog/CSV exports are not full backups.
2. Preserve the supplied preflight result, focused diagnostic result, reviewed
   candidate bytes/hash and deployment approval. The candidate snapshots the
   existing critical function definitions/ACLs inside its transaction as an
   additional preservation guard, not as a backup.
3. Prepare an incident response scoped to the three new functions. After a
   committed installation, first stop new endpoint use or revoke authenticated
   execution of the two wrappers under a separate approved recovery action.
   If withdrawal is needed, verify their exact installed definitions and callers,
   then remove the two wrappers followed by the private helper using RESTRICT,
   never CASCADE. Do not assume catalog dependencies detect callers inside
   string-bodied functions. No recovery SQL is executed or bundled for automatic
   execution. A full database restore is a last resort because it can lose
   unrelated active-project work.

Backup availability depends on the project plan. Database backups exclude
Storage file contents; this candidate does not change files. See
[Supabase backup and recovery documentation](https://supabase.com/docs/guides/platform/backups)
and [PostgreSQL dependency tracking](https://www.postgresql.org/docs/17/ddl-depend.html).
Restore rehearsal remains unperformed and its recovery risk must be accepted
explicitly rather than reported as verified.

The reviewed Phase A, Status read, Phase B and Phase C installations, legacy
Evaluation library and baseline authorization/Job visibility contracts must
already exist. The Flutter dialogs additionally require the existing approved
Applicant/Public Company Profile read RPCs. Check those separately before UI
acceptance; this SQL candidate does not install Profile functionality.

For each step, paste the COMPLETE named file and execute it as one submission.
Do not execute a selection or split a file between SQL Editor tabs. The files
contain no psql commands and require no external database tool.

| Step | File | Expected result | Stop conditions |
| --- | --- | --- | --- |
| 1. Existing preflight + focused closure | Preserve the supplied result; run only `supabase/diagnostics/reputation_cross_party_dependency_closure.sql` for remaining facts. | Resolve deployment-scope compatibility/security reviews; record exact project identity, recovery readiness and approval. | Missing/incompatible moderation or unsafe/unreviewed Attendance decision trust; unapproved source drift; no recovery readiness. Fixture-only isolation/scheduling findings are separate. |
| 2. Candidate | `supabase/patches/reputation_cross_party_read_candidate.sql` | No SQL error; final `COMMIT` completes. SQL Editor may display `Success. No rows returned`. Exactly three new functions are installed. | Any error, timeout, prerequisite mismatch or collision. No automatic retry/replacement. A failed transaction must be rolled back in its own session; do not assume a different SQL Editor request shares it. Confirm state read-only before any retry. |
| 3. Read-only postflight | `supabase/diagnostics/reputation_cross_party_read_postflight.sql` | Every returned row is `PASS`: new body/shape/security/ACL checks, baseline functions, immediate uniqueness, protected tables/columns, visibility contract and legacy presence. | Any `FAIL` or SQL error. Candidate is already committed at this point; do not rerun it or continue to fixtures. Investigate the exact row. |
| 4. DEFERRED isolated regression | `supabase/diagnostics/reputation_cross_party_read_test.sql` | Only in a separately identified isolated project with the same reviewed schema: complete DO, success notice and rollback assertions. | Never run in the active development project, even though rollback-only. Do not rerun the candidate, disable triggers or broaden grants to satisfy fixtures. |

The preflight intentionally reports `REVIEW` for facts it cannot certify:

- Explicit target identity/recovery readiness; fixture isolation is separate.
- Unpinned Phase A and published-job function bodies: compare with the approved
  implementations and trace called authorization/visibility dependencies.
- Existing constraints and fixture-trigger function bodies: inspect lifecycle
  validation, normal Auth provisioning, Company owner roles, webhook calls,
  sequence usage and transitive external/nontransactional operations.
- Default function ACLs: unexpected default grantees cause the candidate's
  pre-commit security assertion to abort; review them without changing grants
  merely to make installation pass.
- An absent `company_restrictions` table is optional for the fixture itself, but
  its absence is incompatible if the installed published-job RPC depends on it.

Source-only fingerprint changes require reconciliation before execution. The
candidate stops on evolved Phase B/C or Company authorization bodies, rather
than assuming equivalent behavior from presence or a successful Education
migration. The preflight is for PRE-installation only; rerunning it after a
successful installation reports intentional target-name collisions. Use the
postflight for the installed state.

In a future isolated project, the regression must run AFTER the candidate and
successful postflight because it invokes the newly installed RPCs. It creates
synthetic Auth/business rows in
one exception subtransaction, uses the normal Auth signup trigger, distinct
Employer memberships and published Job validation, and simulates authenticated,
anonymous and service-role calls. A success sentinel deliberately rolls back
the fixture writes. Unexpected errors abort and roll back the DO statement.
Local UUID/array variables survive for post-rollback assertions. The candidate's
committed function definitions remain installed after the regression.

Expected regression notice:

```text
PASS: cross-party Reputation authorization, reciprocal privacy, dispute exclusion, per-Application averages, multi-Shift counts and self-RPC parity; all synthetic database changes rolled back.
```

The direct side-effect token check is not a proof of transitive safety.
PostgreSQL rollback cannot undo external requests, sequence increments or
other nontransactional operations. Do not run the regression until those
target-specific paths have been reviewed. Never run its fixture writes in the
active development project. Successful catalog checks alone do not authorize or prove runtime
authorization; authenticated acceptance remains a later approved step.

Read-only postflight in the active project can establish installed signatures,
body hashes, owner/SECURITY DEFINER/STABLE/search_path, effective EXECUTE grants,
unchanged pinned baseline definitions and protected table grants. It does not
call the new RPCs or prove role-scoped results, reciprocal privacy, dispute
exclusion or numerical correctness on live data. Keep duplicate/unauthorized
submission, cross-Company denial, anon/service-role denial, account-state denial,
unpublished feedback, disputed history, empty history, equal Application
weighting, multi-Shift counts, self-RPC parity and rollback cleanup tests deferred
until isolated execution is available. No runtime PASS is claimed.

The prior prerequisite order, when genuinely not installed, is Phase A → Status
RPC → Phase B → Phase C. The new candidate follows that chain and does not install
any prerequisite itself. No new SQL belongs in `supabase db push` for this task.

## Automated Flutter verification

Run from the repository root (no SQL execution):

```powershell
flutter analyze --no-pub lib/features/phase4/reputation_gateway.dart lib/features/phase4/reputation_page.dart lib/features/phase4/reputation_summary.dart lib/features/phase4/cross_party_reputation_content.dart lib/features/applications/employer_applicant_profile.dart lib/features/company/company_profile_sections.dart test/cross_party_reputation_gateway_test.dart test/cross_party_reputation_content_test.dart test/employer_applicant_profile_test.dart test/company_profile_sections_test.dart test/reputation_page_test.dart
flutter test --no-pub test/cross_party_reputation_gateway_test.dart test/cross_party_reputation_content_test.dart test/reputation_page_test.dart test/employer_applicant_profile_test.dart test/company_profile_sections_test.dart test/soft_skill_evaluation_page_test.dart
```

The preceding Flutter implementation verification completed with 46 passing tests and zero failures;
targeted analysis reported no issues. Tests cover exact RPC names and IDs,
malformed responses, session changes, aggregate/empty states, loading/Retry,
stale results, denied/missing RPCs, existing self presentation, and Profile dialog
integration, including 390 px and 1440 px summary layouts. Gateway transport tests
use only a synthetic loopback HTTP server.
No real Supabase request, SQL parser/runtime verification, Android E2E or Shared
acceptance is implied.
This SQL-only pre-deployment review did not rerun Flutter tests or change Flutter.

## Exact file inventory

Created:

- `lib/features/phase4/reputation_summary.dart`
- `lib/features/phase4/cross_party_reputation_content.dart`
- `test/cross_party_reputation_gateway_test.dart`
- `test/cross_party_reputation_content_test.dart`
- `supabase/patches/reputation_cross_party_read_candidate.sql`
- `supabase/diagnostics/reputation_cross_party_read_test.sql`
- `supabase/diagnostics/reputation_cross_party_read_postflight.sql`
- `supabase/diagnostics/reputation_cross_party_read_preflight.sql` (added during SQL review)
- `docs/reputation/cross_party_reputation.md`

Updated, preserving unrelated existing edits:

- `lib/features/phase4/reputation_gateway.dart`
- `lib/features/phase4/reputation_page.dart`
- `lib/features/applications/employer_applicant_profile.dart`
- `lib/features/company/company_profile_sections.dart`
- `test/reputation_page_test.dart`
- `test/employer_applicant_profile_test.dart`
- `test/company_profile_sections_test.dart`
- `README.md`

Existing package declarations/lockfile, routes, SQL migrations, Phase A/B/C
patches and the deferred authenticated Local integration test were not changed
by this implementation. Existing unrelated uncommitted work remains in place.

## Remaining scope

Pending: reviewed SQL installation and PostgreSQL authorization regression;
authenticated acceptance of both views; current Local/Shared deployment evidence.
The full Trust Score formulas, Payment Reliability, attendance/punctuality scores,
confirmed Dispute penalties, administrator recalculation and AI Recommendation
integration remain separate phases.
