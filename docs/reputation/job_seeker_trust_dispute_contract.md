# Dispute final findings and Job Seeker Trust D

The existing `public.disputes` and `public.dispute_status_history` remain the
case lifecycle and audit source. The candidate fingerprint-guards and replaces
`public.act_on_dispute` without changing its signature. Investigation,
information requests and party responses retain their existing history and
notification behavior. Direct `resolve` and `reject` calls are refused unless
structured finalization supplied a private one-use authorization in the same
transaction. Status alone never establishes fault.

The earlier [D evidence candidate](../../supabase/patches/job_seeker_trust_dispute_evidence_candidate.sql)
is **superseded and deliberately fails preflight**. It grouped all reports with
the same Assignment, which could merge distinct incidents. Do not deploy it.

The replacement [incident, finding and appeal candidate](../../supabase/patches/dispute_incident_finding_appeal_candidate.sql)
creates protected incident IDs and explicit Admin-audited report links. Several
reports may link to one incident, while one Assignment may have several incident
IDs. Reports retain their original description, reporter, evidence and status in
the existing tables. A report can be moved to a different incident before a
final finding; moving a decided report is blocked pending an approved correction
workflow. The dependent correction candidate adds that two-Admin, audited
exception without changing the original finding rows. Link changes are audited.

The new finalization RPC calls the guarded `act_on_dispute` in the same
transaction, then records a structured report decision. Its original
three-argument signature remains as a resolved-case wrapper. An explicit
four-argument overload accepts `resolve` or `reject`; rejection accepts only
`no_violation` or `inconclusive`, so it never implies worker misconduct. Outcomes are
`job_seeker_at_fault`, `employer_at_fault`, `both_at_fault`, `no_violation`,
`resolved_by_agreement` and `inconclusive`. An incident's first final decision
creates an append-only finding. A later report on the same incident must have
the same outcome or be reviewed as a separate incident. `both_at_fault`
preserves independent responsibility for each party. Existing terminal cases
without a structured finding remain unclassified. An authorized Admin must
explicitly link each historical report to an incident and call
`classify_historical_dispute_finding_v1` with a reviewed outcome and reason.
That appends report/finding evidence while preserving the original status and
status history. No outcome is inferred from `resolved` or `rejected`.

Parties can request an appeal through their existing case access. A different,
currently authorized Admin reviews it as upheld, overturned or replaced.
The review appends a new effective finding and preserves the original. Pending
appeals block Trust D. An overturned worker-fault outcome becomes
`no_violation` and stops contributing. Direct client table writes are denied;
RPCs are `SECURITY DEFINER` with empty search paths and explicit grants.

The internal v2 Trust entry reuses v1 E/C/A and formula functions. It counts
distinct effective worker-fault incidents and uses the provisional policy:

```text
D = round(min(100, 100 * worker-fault incidents / eligible matured obligations), 2)
```

D requires a positive, available C denominator, no open/unclassified or
inconclusive cases, no pending appeal, and an explicit Admin coverage
attestation. Each attestation stores a deterministic fingerprint of current
links, compatible report decisions, latest findings, appeals and immutable link
events. A new report, finding revision, completed appeal review or relink
invalidates old coverage until an authorized Admin renews it. The dependent
correction candidate recognizes only its exact approved moved-report mapping as
compatible classification. Zero confirmed worker incidents yields D=0 only
with genuinely current coverage.
The versioned v2 composite is returned only when E, C, A and D are all valid.
Both helpers remain private and owner-only; Visible Reputation is unchanged.
The penalty policy is provisional FYP development policy, not supervisor
approval.

The [mediation candidate](../../supabase/patches/dispute_mediation_candidate.sql)
adds private case-linked group, participant, message and audit storage. Existing
Chat is Application-scoped, so its one-conversation-per-Application and
two-party authorization cannot represent an Admin-led group. Mediation RPCs
recheck current case authority and membership. This version supports text,
pagination, participant removal and archive. Attachment reuse, Realtime and
notification delivery are deferred. Additional mediators are blocked until a
subject-aware conflict check is reviewed.

## Review and deployment order

1. Review the dependent [finalized-incident correction candidate](../../supabase/patches/dispute_finalized_incident_correction_candidate.sql)
   and its [append-only contract](dispute_finalized_incident_correction_spec.md).
   Review historical-case coverage and the provisional denominator with the
   Dispute and Trust owners. The correction is prepared, not executed.
2. In an identified isolated test project, run the existing internal Trust
   candidate's own preflight, candidate and postflight first. The Dispute
   candidate requires its installed owner-only functions.
3. Run this module's [read-only preflight](../../supabase/diagnostics/dispute_integration_preflight.sql),
   review the installed dependency bodies, then install the incident/finding/
   appeal candidate followed by mediation and then the dependent correction
   candidate. Run the [read-only Dispute postflight](../../supabase/diagnostics/dispute_integration_postflight.sql)
   and [correction postflight](../../supabase/diagnostics/dispute_finalized_incident_correction_postflight.sql)
   afterward. Stop on FAIL or unreviewed drift.
4. Run the isolated [permission smoke test](../../supabase/diagnostics/dispute_integration_isolated_test.sql)
   and [synthetic fixture regression](../../supabase/diagnostics/dispute_integration_fixture_test.sql)
   only after reviewing Auth, Company, Assignment, Dispute and notification
   trigger side effects. Both are prepared but unexecuted. Keep these fixtures
   out of the active project.
5. Review backup/recovery, migration fingerprints and the intended active
   project identity before any separately approved active-project deployment.

None of the new SQL has been executed. Its catalog checks do not prove runtime
authorization or correct Trust arithmetic. Existing Admin/Dispute and Chat
objects are not changed by these candidates.
