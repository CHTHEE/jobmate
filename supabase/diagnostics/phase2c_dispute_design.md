# Phase 2C dispute implementation: design and blockers

The earlier live inventory covered all public relations and showed no dispute
table. It did not enumerate other application schemas or another deployment.
Run `phase2c_dispute_inventory.sql` only as a read-only check if needed; an
empty name search does not prove a differently named entity does not exist.
Ask the database and module owners to identify any existing dispute, complaint,
appeal, case or equivalent entity before creating a table.

The existing Admin preview dispute pages and `Phase4Store` remain demo-only.
Separate `/disputes` and `/admin-disputes` screens use the new RPC contract and
show an error until it is available. The prepared migration has not been run.
Its proposed lifecycle is open ->
investigating -> pending information -> investigating -> resolved/rejected;
an investigator may also resolve or reject from investigating. Information
requests and both outcomes require a reason. The database must enforce all
transitions and validate reason length independently.

## Prepared relationships

After checking for existing entities, the database owner can review a case
record linked to an existing application for recruitment disputes and an
existing `work_assignments.assignment_id` for work completion and payment
disputes. A case needs recorded parties, category, status and timestamps;
append-only events need actor, action, previous and next state, reason and
timestamp. Evidence records need a case, submitter and exact storage object
reference; any new bucket must remain private. Avoid copying work evidence or
granting broad administrator access to the existing work-evidence bucket.

The following must be agreed before defining those contracts:

* Which employer representatives are parties, how membership changes affect
  access, and which party receives notices when a company has multiple members.
* Whether suspended or deactivated parties may open cases, respond or submit
  evidence for existing obligations, and the data they may read.
* How case-scoped access to existing evidence is authorized and audited, and
  whether private dispute attachments need upload, scan, retention and deletion
  policies. Signed URLs already issued can remain usable until expiry.
* Which administrator permission grants investigation, who may grant it, and
  how to prohibit an administrator with a conflict of interest from acting.
* Payment team's unresolved-dispute contract, concurrency and idempotency;
  case resolution must not itself change payment or issue a refund.

Expected server boundaries: derive parties from verified existing relationships,
never caller-supplied party IDs; validate current authorization on every RPC;
authorize evidence against the exact case and path; lock a case for transitions;
write case event and notifications in the same transaction. Revoke client writes
to case, history and evidence metadata and use case-scoped RLS for any allowed
reads. Administrators need explicit permission and must not receive blanket
Storage access. Treat these as design requirements, not implemented protections.

## Required isolated tests

Use a disposable project and synthetic accounts and files. Test each party,
unrelated users, permitted and unpermitted admins, conflicted admins, suspended
parties under the agreed rules, anonymous access, forged IDs, concurrent and
invalid transitions, required reasons, immutable event history, and transactional
notifications. Exercise direct tables, RPCs, Storage downloads and signed URLs,
including an expired token and a token issued before suspension. Verify that no
application, assignment, attendance, verification, payment or evaluation record
is changed. Repeat the existing demo and Web/Android navigation regressions.

The prepared `20261105000500_dispute_resolution.sql` contains cases, immutable
history, a dedicated permission, scoped RPCs and transactional notifications.
It contains a fail-closed check for dispute-like relation names, which cannot
detect every possible differently named entity. `phase2c_authorization_test.sql`
is an unexecuted test-project script. The local pages are not proof of backend
integration. Do not deploy until the migration and authorization tests have
been reviewed and executed in a disposable project.

Phase 2C.1 is a separate `20261105000600_dispute_integration.sql` migration so
the original prepared migration remains unchanged. Its dependency order is:
schema baseline, Phase 2B User Management (`00300`), Phase 2C (`00500`), then
Phase 2C.1 (`00600`). Phase 2A is unrelated and must not be reapplied. Phase
2C.1 adds eligible related-record RPCs, paged dispute reads, the private
`jobmate-dispute-evidence` bucket, evidence metadata/history, exact-path Storage
policies and the Admin list v4 permission projection.

Evidence uses a prepare -> upload -> finalize flow. Finalization compares the
actual Storage MIME type and size with server-owned metadata. Signed URLs are
authorized through the same exact evidence row and case access, including Admin
permission and conflict checks. Pending uploads can remain after an interrupted
client and need a future privileged expiry cleanup job. File signatures receive
a basic client check and bucket MIME/size enforcement; malware scanning is not
implemented.

For isolated integration testing, create six synthetic Auth accounts and run
`phase2c1_synthetic_fixture_setup.sql` only in a disposable project. Then run
`phase2c1_real_client_test.mjs` with the disposable-project sentinel, project
URL/key, the six synthetic JWTs/IDs and printed application/assignment IDs. It
executes the complete workflow, Storage signed-URL authorization, notifications,
concurrency and a temporary suspension/reactivation. It creates test records and
must never point at production. The SQL fixture and HTTP test have not been run
by the coding agent because no isolated Supabase database is available here.
