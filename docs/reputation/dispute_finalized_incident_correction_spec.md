# Finalized incident correction contract (prepared, unexecuted)

The prepared incident candidate prevents moving a report after its incident has
a finding. The mediation candidate also prevents relinking a report from an
incident with a mediation group. These guards are intentional. Neither candidate
originally contained a safe exception for correcting a mistakenly merged,
finalized incident. The dependent
[correction candidate](../../supabase/patches/dispute_finalized_incident_correction_candidate.sql)
now supplies the authorized exception. It is prepared and has not been run in
PostgreSQL. Do not bypass the guards with direct table writes.

## Required additive correction

Install the separately reviewed correction candidate after the incident and
mediation candidates. It creates an append-only proposal and approval journal. The
proposal identifies the original Dispute, source incident, exact source report
set and revision, old effective outcome, proposed outcome for the new incident,
proposed outcome for any remaining source reports, reason and proposing Admin.
The new incident ID is generated only upon approval. An approval
records a different authorized Admin, timestamp and reason. Denial is recorded
without changing links or findings. `PUBLIC`, `anon`, `authenticated` and
`service_role` receive no direct journal/table write privileges.

The approval RPC runs in one transaction and uses the existing
`private.dispute_can_read(dispute_id,true)` check for **every** report in the
source incident and for the moved report. Both Admins must be active and have
`can_manage_disputes`; neither may be a conflicted party. Lock the source
incident and its reports before deciding; recheck the proposed source link,
latest findings, pending appeals and mediation state after locks. Require no
pending appeal and no prior correction for this proposal. Reject identity
mismatches: category, Application or Assignment, worker and Company must match.

Approval creates a new incident ID for the moved report. It appends the approval
record and a link event, changes only the current link row, and appends a new
finding event for the new incident. If other reports remain in the source,
append a source finding revision with an explicit reviewed outcome and reason,
even if its outcome is unchanged. Never update or delete the original complaint,
report decision, finding, appeal or mediation messages. The original finding's
`dispute_id` remains a historical anchor and must not be interpreted as the
current incident link.

The existing mediation relink trigger may permit this one approved correction
only when it consumes a matching private one-use authorization created by the
approval RPC. The durable approval remains append-only; the transient authorization
must be gone before the RPC returns. No session setting, historical approval row,
or API-supplied bypass is sufficient. The old group and messages
remain attached to the source incident. The moved report must not receive that
group through its new link; a new mediation group requires a separate authorized
creation. If the moved report was the group's original anchor, the approval
records both anchor IDs and atomically reanchors the existing group to a
remaining source report; messages and participant events are untouched. The
party-facing correction read RPC exposes a minimal correction reason
and old/new incident IDs to affected parties without exposing another report's
private evidence.

Trust D counts distinct **current** incident IDs and the latest effective
finding for each. An empty source incident contributes zero; a remaining source
and the new incident contribute according to their separate findings. An
approved correction changes the effective classification/link/finding
fingerprint and invalidates coverage until a fresh Admin attestation. Only the
approved source-to-new incident mapping makes the preserved report decision
compatible with the moved report. The evidence JSON should include the correction ID
and effective incident revision so a changed penalty can be explained. The
existing E/C/A calculation and Visible Reputation remain unchanged.

## Isolated regression acceptance

Test a two-report, one-incident finalized case; reject an unauthorized or
conflicted proposer/reviewer; reject self-approval, stale proposal and pending
appeal; approve a split into two incident IDs on one Assignment; verify all
original reports/findings and message history remain; verify current case access
and no cross-group message access; verify D coverage becomes unavailable after
approval; reattest and verify one fault is counted once per new effective
incident. Run only in a separately identified isolated project with a
rollback-only fixture. The [isolated fixture regression](../../supabase/diagnostics/dispute_integration_fixture_test.sql)
now contains the correction assertions, but it has not been executed. Runtime
authorization and exact catalog behavior remain deployment blockers.
