# Trust v1 and Dispute: Dashboard-only runtime verification

Status: prepared, unexecuted. This procedure uses the Supabase Dashboard SQL
Editor in an explicitly identified **separate isolated test project**. It uses
no Docker or Supabase CLI. Never paste the synthetic regressions into the
actively used JobMate project. Record the Dashboard project reference before
each submission; `current_database() = 'postgres'` does not identify a project.

## Required baseline before Step 1

A newly created empty Supabase project is insufficient. This repository does
not contain a complete, ordered schema bootstrap for the existing JobMate
database, and some later contracts were installed directly or reconciled.
Provision a separately reviewed, schema-only JobMate baseline in the isolated
project first. Do not copy real users or business rows. Do not replay every
timestamped migration blindly: there are overlapping candidates and duplicate
migration timestamps. Stop if a required object cannot be traced to reviewed
source and verified with the catalog diagnostics below.

The baseline must contain `auth.users` and its normal JobMate signup trigger;
`public.users`, role profiles, Companies, memberships and the ownership guard;
Jobs, Applications, Assignments, scheduling guards, Attendance, Attendance
Resolution and cancellation evidence; Disputes, status history, Admin permission
and `private.dispute_can_read`; notifications and their triggers; Evaluation
skill library, Phase A closure, Phase B application Evaluation and Phase C
Reputation; and the Cross-party released-evaluation helper and read RPCs.

Relevant reviewed source families are:

| Contract | Repository evidence to reconcile with installed schema |
| --- | --- |
| Auth, Company, Jobs, Applications, Assignments | Existing project baseline plus `supabase/migrations` and fixture trigger catalog output; there is no complete bootstrap here |
| Dispute lifecycle and evidence | `20261105000500_dispute_resolution.sql`, `20261105000600_dispute_integration.sql` |
| Shift scheduling and Attendance Resolution | `20261110000100_work_shift_schedule_enforcement_candidate.sql`, `20261114000100_attendance_resolution_candidate.sql`; require the reviewed installed definitions and grants |
| Phase A/B/C | `job_engagement_closure_production_candidate_phase_a.sql`, `soft_skill_evaluations_application_phase_b.sql`, `reputation_mvp_phase_c.sql` |
| Cross-party Reputation | `reputation_cross_party_read_candidate.sql`; Trust v1 requires its released-evaluation helper and both read RPCs |

`job_seeker_trust_score_preflight.sql` checks exact installed dependencies,
including normalized function-body fingerprints, result shape, ownership,
search path, effective EXECUTE, relevant constraints, triggers and RLS. The
Dispute preflight checks its own dependencies and target-name absence. A PASS
in either is catalog evidence, not an authenticated runtime result.

## SQL Editor sequence

Submit the **complete contents of one file per SQL Editor execution**, in the
same isolated project. Save the output and any error before continuing. Do not
paste `psql` commands such as `\set` into SQL Editor.

1. Confirm the isolated Dashboard project reference, PostgreSQL version and
   reviewed schema-only baseline externally. Run the relevant baseline
   read-only diagnostics, including
   `supabase/diagnostics/reputation_cross_party_read_postflight.sql` if the
   Cross-party candidate is already installed. Stop on missing or conflicting
   Phase A/B/C, Cross-party, Attendance Resolution, Dispute or scheduling
   contracts. Install only reviewed missing baseline objects in dependency
   order; no generic `db push` or all-migrations replay.
2. Run `supabase/diagnostics/job_seeker_trust_score_preflight.sql`. Expected:
   every automatic dependency, permission, integrity and collision check PASS;
   policy, default-privilege and environment items remain REVIEW until checked
   manually. Any FAIL or unexplained REVIEW is a stop. This SELECT is also
   suitable for the active development project **before installation**, but
   running it does not authorize a deployment there.
3. In the isolated project only, install
   `supabase/patches/job_seeker_trust_score_candidate.sql` as one complete
   transaction. It must finish with COMMIT. On an exception, stop and inspect
   the rolled-back state; do not rerun blindly.
4. Run `supabase/diagnostics/job_seeker_trust_score_postflight.sql`. Require
   target function/security PASS and unchanged dependency fingerprints. Then
   run `supabase/diagnostics/job_seeker_trust_score_test.sql` as one SQL Editor
   submission, after manually reviewing fixture triggers and transitive effects.
   Its own exception subtransaction rolls back synthetic rows. Save its notices
   and check that no synthetic data remains.
5. Run `supabase/diagnostics/dispute_integration_preflight.sql`; resolve all
   FAILs and inspect every REVIEW function definition. Require the four Trust
   v1 internal helpers, original Dispute lifecycle and an absent superseded D
   schema. Then install
   `supabase/patches/dispute_incident_finding_appeal_candidate.sql` as one
   transaction, followed by `supabase/patches/dispute_mediation_candidate.sql`
   as a second transaction. Then install the dependent
   `supabase/patches/dispute_finalized_incident_correction_candidate.sql` as a
   third transaction. Stop if any candidate fails; do not proceed on a partial
   sequence.
6. Run `supabase/diagnostics/dispute_integration_postflight.sql` and
   `supabase/diagnostics/dispute_finalized_incident_correction_postflight.sql`. Require
   protected tables, function ownership, search paths, RLS and EXECUTE checks
   PASS. Compare the original Dispute and Reputation definitions against the
   saved preflight output.
   Confirm the historical-terminal REVIEW count separately. Classify each such
   report only through `link_dispute_incident_v1` followed by
   `classify_historical_dispute_finding_v1`; never infer an outcome from status.
7. Run `supabase/diagnostics/dispute_integration_isolated_test.sql` (explicit
   BEGIN/ROLLBACK) and then
   `supabase/diagnostics/dispute_integration_fixture_test.sql` (one DO statement
   with an exception subtransaction). Review all fixture triggers and
   nontransactional side effects before Step 7. Stop on any error; a notice is
   not a substitute for checking the complete SQL Editor result.

The old `job_seeker_trust_dispute_evidence_candidate.sql` and its diagnostics
are **excluded** from this sequence. Its preflight deliberately raises an
exception because Assignment-keyed grouping conflicts with distinct incidents.

The installed Flutter Admin page still sends terminal `resolve` and `reject`
actions to the legacy lifecycle RPC without a structured outcome. The guarded
candidate intentionally rejects those two calls. Do not deploy it to an app
environment until that client contract is replaced or terminal actions are
otherwise operationally withheld. Investigation and information-request flows
remain compatible.

## Test coverage and limits

The prepared scripts check catalog signatures and effective grants; formula
E/C/A/D arithmetic and unavailable states; Admin decisions and conflict checks;
explicit grouping versus two incidents on one Assignment; appeal reversal;
coverage attestation; mediation membership, messages and privacy; and unchanged
Reputation contracts. The isolated Dispute fixture uses future Shifts because
the installed schedule validator rejects past starts. Its D=0 and confirmed
fault tests combine real incident evidence with the pure rate helper, while its
v2 test correctly expects no score from future-only work.

An **end-to-end numerical v2 composite from a legitimately matured synthetic
Assignment is not available immediately** in a newly provisioned test project.
Do not disable scheduling triggers, rewrite timestamps or mock server time to
force it. Retain an isolated synthetic Assignment created through the approved
future schedule, wait until it matures, complete and verify it through normal
authorized contracts, obtain reciprocal released Evaluation and Attendance
evidence, finalize and attest any incident, then test the internal owner-only
v2 result there. A rollback-only single-statement fixture cannot span that
elapsed time. Until this occurs, the pure formula test proves arithmetic only,
and no full E/C/A/D runtime PASS may be claimed.

At that later point, replace the single `NULL::uuid` in
`supabase/diagnostics/dispute_matured_composite_isolated_check.sql` with the
isolated synthetic worker UUID and submit it in the same project's SQL Editor
as `postgres`. It compares v1 E/C/A with v2, the authoritative incident count
and denominator with D, and the full composite with the internal formula.
`REVIEW` before a UUID is supplied is expected; only an actual PASS after
legitimate maturity supports an end-to-end calculation claim.

The [finalized-incident correction contract](dispute_finalized_incident_correction_spec.md)
now has a dependent SQL candidate and isolated fixture assertions, both
unexecuted. Keep the prepared Dispute candidates out of the active project until
historical-case coverage handling, isolated runtime checks and an active-project
recovery plan are reviewed.
