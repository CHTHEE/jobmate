# Isolated database scenarios: shift scheduling candidate

**NOT EXECUTED. No shared Supabase execution is authorized.**

Use a disposable PostgreSQL 17.11 database restored from a reviewed matching
schema, with only synthetic identities/companies/Hired applications and the
actual deployed auth/closure/attendance dependencies. Do not invent simplified
authorization functions to make checks pass. The catalog export is evidence, not
a complete restorable database backup. Validate candidate baseline assertions
against that environment; do not bypass a failed assertion.

Use real non-superuser sessions with production-equivalent JWT/auth context for
authorization cases, and independently controlled sessions for races. Merely
running as postgres with a user claim does not verify effective API permissions.
Choose dates relative to the isolated database clock; future fixture dates must
remain future while the case runs. Record SQLSTATE, returned IDs, rows/claims/
request links, ACL/owner fingerprints and rollback outcomes. Capture lock wait
events and deadlock diagnostics. Do not persist private credentials in evidence.

| Case | Operation | Required outcome |
| --- | --- | --- |
| 1 | Apply candidate on matching isolated schema | Complete transaction succeeds; baseline ACLs/owners/RLS and untouched functions unchanged; only four function bodies, two new helpers and two new triggers differ. |
| 2 | Deliberately change a baseline body, ACL, lifecycle trigger or overlap constraint before applying | Candidate aborts atomically; no partial helper/trigger installation. Revert the isolated experiment only. |
| 3 | New reservation and assignment with a future same-MYT-day 09:00–17:00 interval | One reservation, one shift and matching durable claim. |
| 4 | Start before database clock, or at the validation clock boundary | Reject with 22023; no new assignment/claim/link. Test both RPC paths and normal owner/service INSERT. |
| 5 | NULL/infinite timestamps, equal/reversed end | Reject; no writes survive. Existing input validation may reject before the shared helper. |
| 6 | 00:30–23:59 MYT on one future day, spanning two UTC dates | Accept: UTC date equality must not be required. |
| 7 | 23:00–00:00 MYT next day, sharing a UTC date | Reject, including end exactly at midnight. |
| 8 | 22:00–02:00 next MYT day or multiple days | Reject. Two independently confirmed future daily shifts for the same application succeed if non-overlapping. |
| 9 | Duplicate reservation with identical original payload after start/after candidate installation, including historical overnight request | Return original request ID before new validation; no extra row. Existing Hired/current authorization remains required by reservation. |
| 10 | Same request identity with changed location, application or schedule | Existing payload immutability rejects; no new link or shift. |
| 11 | Completed request replay after start/closure, including historical overnight shift | Authorized replay returns original assignment ID before new validation; no INSERT/notification/event duplication. Existing current access checks still apply. |
| 12 | Historical lookup as original authorized actor; foreign actor/company and anonymous lookup | Existing result for authorized actor; unauthorized requests denied; absent lookup remains nullable rather than evidence permitting retry. |
| 13 | Reservation made future; wait until start before creating its assignment | Creation rejects; committed reservation remains unlinked until explicitly cancelled via existing RPC; no silent reset. |
| 14 | Session A holds application lock. Session B starts new reserve/legacy/request-create whose start expires while waiting. Release A | B rejects after acquiring lock; no past shift or stray claim commits. |
| 15 | Cross-application same-worker insertion causes GiST wait or a deliberate isolated FK/unique lock delays INSERT until after start | If competing write commits, preserve exclusion rejection. If it rolls back and insertion resumes after start, final AFTER/RPC check rejects with complete statement rollback. A BEFORE-only check would miss this case. |
| 16 | Delay creation-request link UPDATE with an isolated test-only wait until start expires | Final outer RPC check rejects and rolls back assignment plus link. No false success from the earlier assignment AFTER check. Test-only hooks belong solely in the disposable database. |
| 17 | Concurrent identical request creation/replay | Same assignment ID for authorized completed replay, one shift/claim; no duplicates. Distinguish duplicate shift rejection for independent legacy requests. |
| 18 | Concurrent different overlapping shifts for one worker, including different applications | Existing immediate GiST exclusion permits at most one conflicting shift. Adjacent `[)` intervals remain non-overlapping. |
| 19 | Closure obtains application lock first and commits closure on eligible fixture; creation/reservation waits | New scheduling rejects closed engagement after wait. Completed replay/lookup continue under original authorization. |
| 20 | New assignment/reservation obtains application lock first; closure waits | After creation commits, closure re-reads and rejects unfinished shift/unresolved reservation. If creation rolls back, closure re-evaluates actual remaining state. |
| 21 | Worker requests closure while employer schedules, and company responds close/decline concurrently | Preserve original request/closure policy and app-before-request order. A pending closure request alone is not a newly invented scheduling prohibition. |
| 22 | Cancel reservation versus create concurrently | Serialize on application then request. Exactly one terminal result: linked assignment or audited cancellation. Cancelled tuple cannot create a shift via legacy/direct INSERT either. |
| 23 | Audited scheduled-shift cancellation; cancelled shift reopen attempt | Existing cancellation audit checks remain; cancellation works without future validation, reopening remains rejected. |
| 24 | Normal service/owner schedule UPDATE or application relink | Effective new schedule must be future and same-day; original old/new closed-engagement guards remain; duplicate claims and overlap still enforced. Prelock old/new applications in UUID order before UPDATE to respect existing lock protocol. |
| 25 | Lifecycle-only updates on historical overnight/past assignments | Existing read, check-in/out where otherwise eligible, evidence, verification and audited cancellation paths retain behavior; no new calendar/future rejection on status-only UPDATE. No-op schedule checks retain original BEFORE guard semantics. |
| 26 | READ COMMITTED versus REPEATABLE READ/SERIALIZABLE with stale closure snapshot | New scheduling only succeeds at READ COMMITTED. Other isolation levels reject, including direct table writes. Historical replay and lookup do not invoke the helper. Confirm production-equivalent PostgREST settings. |
| 27 | Anonymous, inactive, foreign-company, unverified-company, non-Hired and ordinary-worker-membership actors | No access expansion; original auth/eligibility checks remain authoritative. Private helpers cannot be called by anon/authenticated/service_role, even though trusted triggers execute. |
| 28 | Lose successful reservation response before request ID arrives | Preserve no-blind-retry behavior. Authorized support locates exact immutable request; recover linked result or explicitly cancel unfulfilled request under existing authorization/locks. Prove cancellation racing in-flight create is safe. |
| 29 | Candidate rollback on unchanged candidate; rollback after helper/body/trigger drift | First restores exact four original bodies and removes only candidate helpers/triggers with all data/ACLs intact. Second aborts rather than overwriting drift. Rollback restores permissive old scheduling, so requires explicit operational approval. |
| 30 | Supported service scheduling and cancellation/closure RPCs in parallel; multi-application/multi-row batches | Check for introduced lock cycles; retain documented prelock protocol. Capture any pre-existing assignment-row/application inversion separately. Do not claim universal deadlock freedom from one successful run. |
| 31 | Foreign-company authenticated caller attempts to decline a known synthetic closure request | Investigate the exported decline-branch authorization omission separately with the closure owner. Expected secure behavior is denial; this scheduling candidate preserves that function and must not be credited with fixing it. |

No fixture rows, migrations, tests or candidates have been run by this task.
Successful static artifact checks do not replace these database cases or authorize
live deployment. Trigger-disabled/replication-mode bypass by trusted database
administrators is outside normal write-path enforcement and must not be advertised
as protected by ordinary triggers.
