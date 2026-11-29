# Internal Job Seeker Trust Score engine

Prepared candidate only. No SQL was executed or deployed by the coding agent.
The current JobMate Supabase project is actively used for development. Synthetic
regressions must run only in a separately identified isolated test project after
review and explicit execution approval. Existing Flutter Reputation is unchanged.

## Formula and availability

The supplied Chapter 4.7.1 defines:

```text
JS = clamp(0.40E + 0.35C + 0.25A - 0.10D, 0, 100)
```

All factors use 0–100. The arithmetic helper rounds the final result to two
decimals. E=90, C=90, A=80, D=10 produces 86.50. Invalid supplied values are
rejected even when another factor is missing; any valid NULL factor yields NULL.
Weights are never redistributed and D is never silently replaced with zero.

E is implemented. C/A have numerical implementations and an adapter for actual
Assignment, original Attendance and reviewed Attendance Resolution records.
The user has adopted their rules as provisional FYP MVP v1 decisions. Main C/A
factor `score` values are available when authoritative evidence is complete;
otherwise they carry explicit insufficient-history, temporary-block or
unclassifiable-evidence states. D and the composite remain NULL because the
Dispute module lacks an integrated authorized final-finding workflow and verified
coverage. The separate D evidence candidate is prepared for Admin/Dispute owner
review; it is not installed. The main result retains
`formula_version=js-trust-v1-internal-partial`; its top-level state reflects
history, temporary evidence blocks, or the missing D contract.
No persisted score, trigger, public RPC or client score calculation is added.

## Four internal functions

| Function | Purpose | Security |
| --- | --- | --- |
| `private.job_seeker_trust_formula_v1(numeric,numeric,numeric,numeric)` | Validate, weight, clamp and round E/C/A/D. | IMMUTABLE, INVOKER |
| `private.job_seeker_ca_scores_v1(jsonb,timestamptz)` | Calculate provisional C/A from a strict canonical obligation array. | STABLE, INVOKER |
| `private.job_seeker_work_evidence_v1(uuid,timestamptz)` | Map actual work/original/resolution evidence to candidate C/A and aggregate evidence. | STABLE, DEFINER |
| `private.calculate_job_seeker_trust_score_v1(uuid)` | Calculate E and report factor availability for an active Job Seeker. | STABLE, DEFINER |

All four are postgres-owned, have empty search_path, and deny EXECUTE to PUBLIC,
anon, authenticated and service_role. No schema USAGE or table grants are added.
Clients cannot pass scores, choose another worker or supply a classification
clock. A future public/server integration needs separate authorization review.

The main calculator uses statement_timestamp(). The evidence helper's owner-only
finite clock supports deterministic isolated tests; it classifies current stored
states and is not historical state replay. It does not change production schedules.

## Evaluation E: unchanged

The engine reuses the reviewed released-evaluation helper: hired, consistent
Application identities, Engagement Closure, reciprocal submission, and exclusion
of Applications with unresolved related Disputes. Only observed Core ratings
contribute. Each Application has equal weight regardless of Assignment count.

An unrounded observed Core mean is computed within each eligible Application,
then those means are averaged equally. Normalize the unrounded overall mean:

```text
E = round(25 × (mean_application_core_rating - 1), 2)
```

Ratings 1/3/5 map to 0/50/100. This normalization is an explicit implementation
policy; the chapter does not prescribe it. One Application with at least one
observed Core rating provides mathematical availability, not statistical
reliability. An all-not-observed Application contributes no numeric rating.
Private comments and individual/unreleased ratings are not returned. The E
query and arithmetic helper remain unchanged by the C/A adapter extension.

## Installed Attendance evidence reconciled

The user's November 16 catalog export is recorded in
[the source evidence manifest](evidence/attendance_resolution_catalog_2026-11-16.json).
It is supplied catalog evidence, not a fresh connection or runtime verification.
The original Attendance migration remains absent from this checkout.

Confirmed Resolution columns include request_id, assignment_id, application_id,
company_id, worker_id, decision, reason, corrected_check_in_at,
corrected_check_out_at, original_attendance, original_assignment_status,
reviewed_version, resolved_by and resolved_at. Corrected timestamps are nullable
timestamptz; decision-specific CHECKs require the pair for corrected decisions and
NULL for confirmed absence. Assignment is unique and the request UUID is the PK.
The table is postgres-owned, RLS-enabled, with no direct API table/column grants.
Existing service_role access to original work_attendance is preserved.

The supplied reader/writer and guards establish these semantics:

- The resolver requires current Company authority, an eligible hired Assignment,
  expected-version validation, Application/Assignment locks, READ COMMITTED,
  elapsed scheduled end and no conflicting work/closure/dispute evidence.
- Confirmed absence requires an untouched scheduled Assignment with no original
  attendance activity. It leaves work unverified and cannot be edited/reopened.
- A correction stores finite ordered corrected timestamps, validates check-in
  within start minus 60 minutes through scheduled end, and checkout no later than
  resolution time. It moves work to awaiting_verification; it does not verify it.
- Original attendance is preserved after either decision. Resolution rows cannot
  be updated or deleted. Assignment identity/schedule are protected; corrected
  work can subsequently be verified or disputed.
- The 24-hour checkout recovery cutoff is a lifecycle rule. It is separate from
  the proposed 15-minute punctuality grace.

The candidate fingerprints six relevant reader/writer/guard/version bodies and
checks ownership, settings, security and EXECUTE; it checks all 14 Resolution
column types/nullability, PK/unique keys, five FKs, three validated CHECKs and
three trigger attachments. The Assignment guard attachment was supplied in the
earlier same-project catalog output; the latest export confirms the other two.
The read-only preflight/postflight repeat these guards and report expected/actual
metadata. Whitespace-normalized CHECK comparisons intentionally fail on other
definition drift; stop and review a semantic equivalent rather than weakening a guard.

## Implemented source precedence

One Assignment is one obligation. Immediate unique Attendance/Resolution keys
prevent join multiplication. Job, Application, Company and worker identities must
agree. Disputes, cancellation audits and closures use EXISTS predicates.

An authoritative corrected pair replaces originals without fallback. Missing,
partial or invalid corrected data holds a candidate result. The adapter validates
stored resolution identities, allowed post-resolution work state, finite decision
time after scheduled end, and corrected bounds. Current resolver membership is
not rechecked to reinterpret a historical authorized decision. No free-text
reason or whole-row JSON formatting is used as a scoring signal.

Confirmed absence comes only from the validated immutable decision, never from
missing timestamps. The source contains no excusal/fault classification: treating
all such absence as C noncompletion remains a proposed policy, not proven worker
misconduct. Disputed obligations hold results even if a resolution exists.

Invalid source identity, schedule or matured resolution holds both candidate
factors with an explicit source state. Canonical validation errors also hold
results; unexpected SQL/permission errors propagate. No partial higher percentage
is published after dropping invalid obligations. Only aggregate counts and
candidate results leave the adapter; canonical rows, timestamps, actor IDs and
resolution reasons remain internal.

## Adopted provisional C/A policy: js-ca-mvp-v1-provisional

All outputs carry `policy_state=provisional_fyp_decision`. The main factor objects
expose numerical `score` when their source state is `candidate_available`;
`candidate_score`, `candidate_state` and source mapping remain for review.
The implementation state is
`numeric_original_and_resolution_adapter_implemented`.

| Rule | Implemented candidate policy |
| --- | --- |
| Maturity | Lifetime obligations with scheduled_end <= server classification time; future and ongoing work excluded. |
| C numerator | Completed, verified, identity-consistent Assignments without unresolved Disputes. |
| C denominator | Every matured non-neutral obligation, including confirmed absence and unresolved outcomes. |
| C percentage | round(100 × verified successes / matured obligations, 2). Confirmed absence is candidate noncompletion. |
| Overdue/incomplete | Keep in C denominator and hold C unavailable; never silently drop it. |
| Cancellation | An audit alone supplies no responsibility/timing classification. All actual cancellations remain unclassified and hold C/A. Explicit neutral classification exists only in the private DTO for a future reviewed mapping. |
| A eligibility | Valid effective original pair on verified completed work, or an authoritative corrected pair on corrected pending/completed work, without unresolved Disputes. |
| A percentage | round(100 × on-time eligible attended Shifts / eligible attended Shifts, 2). |
| Punctuality | Check-in <= scheduled start + 15 minutes, inclusively. Later arrivals score zero for this proposed binary measure. |
| Checkout | Finite checkout >= check-in, no future effective timestamps. Early checkout gets no separate invented penalty. |
| Absence | Excluded from A to avoid also deducting for the same nonattendance in both C and A. |
| Missing/partial attendance | Hold A; never infer absence or fall back from an incomplete correction. |
| Minimum evidence | One matured eligible C obligation / one eligible attended A Shift for mathematical availability. Zero yields insufficient_evidence, not zero. |
| History/precision | Lifetime history, no time decay; exact timestamp comparisons, numeric percentages rounded to two decimals. |

These rules are adopted for provisional FYP development, without a claim of
formal supervisor approval. The numerical minimum is one released rated
Application for E, one matured classified obligation for C and one eligible
attended Shift for A. A corrected record awaiting work verification can count
for A; it leaves C blocked until work is verified. Missing/partial timestamps,
unresolved Disputes and unclassified cancellations block rather than disappear.
Absence affects C and is excluded from A; it is not D.

Internal evidence states include candidate_available, insufficient_evidence,
unresolved_evidence, invalid_evidence and defensive invalid-source states. The
main calculator maps them to available, insufficient_history,
temporarily_blocked_evidence or unclassifiable_evidence.
The original Phase C verified-Shift/Application counters remain separate from
matured-obligation counts and preserve their existing behavior.

## Dispute D and composite

The [D adjudication contract](job_seeker_trust_dispute_contract.md) records the
new protected incident, finding, appeal and mediation candidates. The earlier
Assignment-keyed D candidate is superseded and fails preflight deliberately.
Resolved/rejected case status and free-text history do not establish worker
fault, a unique incident or complete coverage. D stays NULL even if no rows
exist in the existing v1 calculator. The new candidate adds an owner-only v2
calculator that requires final findings and coverage attestation. It has not
run or been deployed; the v1 calculator remains unchanged.

The full composite remains NULL because the formula requires D. Factor states
distinguish insufficient_history (below mathematical minimum),
temporarily_blocked_evidence (unresolved work/case),
unclassifiable_evidence (invalid source), and available. D reports
missing_authoritative_contract. The top-level state favors insufficient history,
then temporary blocks, then the missing D contract. Existing E behavior and
formula weights are unchanged.

## Files and manual sequence

| File | Scope |
| --- | --- |
| [Candidate](../../supabase/patches/job_seeker_trust_score_candidate.sql) | Add only four internal functions, transactionally; reject existing target names. |
| [Preflight](../../supabase/diagnostics/job_seeker_trust_score_preflight.sql) | One catalog SELECT before installation, including source compatibility/security guards. |
| [Postflight](../../supabase/diagnostics/job_seeker_trust_score_postflight.sql) | One catalog SELECT after commit, exact new-function fingerprints and existing dependencies. |
| [Isolated regression](../../supabase/diagnostics/job_seeker_trust_score_test.sql) | Single DO, local synthetic IDs, exception/subtransaction rollback sentinel; no temp tables or cleanup DELETEs. |
| [Attendance source diagnostic](../../supabase/diagnostics/job_seeker_trust_attendance_contract.sql) | Original focused collection used for the supplied evidence; no need to collect the same facts again. |
| [Dispute incident and appeal candidate](../../supabase/patches/dispute_incident_finding_appeal_candidate.sql) | Explicit Admin-linked incidents, structured findings, appeals and owner-only v2 Trust calculation; undeployed. |
| [Dispute mediation candidate](../../supabase/patches/dispute_mediation_candidate.sql) | Case-linked text group with current participant authorization; undeployed. |

Record the active target project ref and backup/recovery readiness externally.
After review, collect the current read-only preflight; stop on FAIL, collisions
or unreviewed drift. Policy REVIEWs identify provisional FYP decisions, not
supervisor approval or a runtime PASS. Only
after separate approval may the complete candidate be manually installed in the
SQL Editor. It creates no tables, data, grants to API roles or business triggers.
Then run the read-only postflight. Catalog PASS cannot establish data correctness
or real-role authorization behavior.

An isolated project is required for synthetic regression, not for every additive
deployment. Review all fixture triggers/transitive external effects and approve
execution first. The regression rolls back on success using its sentinel and on
any assertion failure through statement/subtransaction atomicity. Token scanning
cannot prove absence of transitive external effects, which SQL rollback cannot undo.
Never run these fixtures in the active project.

## Test preparation and remaining verification

Prepared assertions cover formula bounds/NULL/precision, cold start, equal
Application E, reciprocal release, not-observed data, multiple Assignments,
unresolved/finalized Disputes, original/corrected attendance, confirmed absence,
partial data, C=100/intermediate/0, A=100/50/0, the inclusive grace boundary and
one microsecond after it, overdue/cancelled holds, duplicate IDs and owner-only
access. Existing Phase C/cross-party behavior and definitions remain checked.

The database mapping fixture starts with two privileged synthetic verified future
Shifts (candidate C=100/A=50 at a controlled future clock). A stored correction
changes A to 100 while preserving raw attendance; an absence changes C to 66.67
without lowering A. A further corrected Shift awaiting verification holds C
while A remains 100. Immutable audit/original mutations must be denied. At the
main calculator's real clock all these future Shifts remain excluded.

These are constraint-valid synthetic end states, not a test that the real
resolution writer accepted future evidence or that its expected-version,
concurrency, membership and lifecycle authorization work end to end. Those
real-RPC tests remain deferred until an approved isolated matured-work setup is
available. Source fixtures cannot substitute for such tests.

Static validation results are recorded in the task report. No PostgreSQL parser,
diagnostic, migration, regression or authenticated integration execution has
been performed. Static lexical checks and independent arithmetic models are not
PostgreSQL runtime PASS. Flutter checks were not rerun for this SQL/docs-only
extension. Earlier Flutter analysis was blocked by missing cached dependencies;
no dependency or Flutter source was changed for this task.

The smallest remaining work for a full score is the reviewed D final-finding,
incident-identity and coverage contract plus an approved penalty rate; then
isolated PostgreSQL and real-role/concurrency verification before deployment. Public exposure, persistence, Employer Trust,
Payment and UI are separate tasks.
