# Company Internal Trust implementation package

Stage 1 Admin Activity and Stage 2 Company Internal Trust V1 Shadow are deployed.
The reported Stage 2 result is 17 PASS, 1 expected runtime REVIEW and 0 FAIL;
the 14 policy examples also produced their expected results.

The owner confirmed the V2 shadow deployment, automatic assessment and evidence
validity repair. The accepted shadow impact was two released evaluations with
zero exclusions. The owner reported the Stage 4 postflight as 18 PASS, 0 FAIL
and 1 runtime REVIEW.

## Deployed V1 reference policy

Company Internal Trust is provisional, private, and separate from Company
Reputation. The preserved V1 formula is:

`Company Trust = 0.50M + 0.50D`

- **M — Job Posting Compliance:** `100 * cleared / (cleared + restricted)`.
  The denominator contains only Jobs with a current terminal Admin moderation
  decision. Flagged or under-review Jobs are pending and do not independently
  reduce the score. At least one terminally reviewed Job is required.
- **D — Dispute Accountability:**
  `100 * (matured incidents - employer-fault incidents) / matured incidents`.
  Incidents are counted once, even when multiple reports are linked. A matured
  Incident requires terminal, correction-aware report classification, a
  structured non-inconclusive finding, and no pending Appeal. Employer fault
  and both-at-fault are adverse. At least one matured Incident is required.

Company verification is a prerequisite, not positive evidence. Both factors
must be available; weights are never redistributed. No history or an incomplete
factor returns an unavailable result rather than 100 or zero.

The V1 append-only assessment journal records the reviewed result, factors,
formula/evidence versions, a fingerprint, reviewer, reason, and time. Pending
evidence does not change the stored score. The read contract recomputes
assessment validity so a prior score is marked pending or invalidated when its
authoritative evidence changes.

## Evaluation eligibility

Stage D is a separate, atomic candidate. It applies only to released
Employer-to-Worker evaluations:

- latest valid available score below 50: excluded from Job Seeker aggregates;
- latest valid available score at least 50: eligible;
- never assessed, insufficient, or invalidated: legacy eligibility retained;
- pending reassessment: the previous valid score remains authoritative.

Original evaluation rows and published history remain unchanged. Company
Reputation is unchanged. Job Seeker Trust keeps its existing numerical weights;
only evaluation factor E consumes the shared eligible-evaluation helper.

## Stage 4 manual deployment and rollback

1. After separate policy and deployment approval, copy the complete
   `supabase/patches/company_trust_reputation_eligibility_candidate.sql` into
   the intended project's SQL Editor as `postgres`. For that approved run only,
   set `v_policy_approved` and `v_deployment_approved` to `true`. Execute the
   complete transaction. Leave the repository defaults `false`. Existing Trust
   baselines, automatic assessment and the evidence repair are already installed.
2. Run `supabase/diagnostics/company_trust_reputation_eligibility_postflight.sql`.
   Expect 18 `PASS`, 0 `FAIL` and 1 runtime `REVIEW`. Stop on any error,
   mismatch or uncertain commit. The candidate changes existing aggregate RPCs
   at commit, so clients running the old build can still show unfiltered skill
   averages until the matching client update is active.
3. Normal Flutter builds default to the deployed Stage 4 projections.
   `JOBMATE_COMPANY_TRUST_REPUTATION_ELIGIBILITY`, `ENABLE_ADMIN_SCORING` and
   `JOBMATE_COMPANY_INTERNAL_TRUST_V2` each accept a `false` override. Private
   Job Seeker Trust display keeps its existing Debug-only
   `ENABLE_JOB_SEEKER_TRUST_SCORE` switch. The Stage 4 SQL applies to Factor E
   independently of that display.

For an approved rollback of the completed Stage 4 deployment, coordinate
switching the Flutter Stage 4 flag to `false` with running
`supabase/patches/company_trust_reputation_eligibility_rollback.sql` as
`postgres`. Its transaction checks the installed Stage 4 fingerprints, restores
the four prior definitions, and removes the four Stage 4-only reads/helpers.
It preserves published evaluations, assessment history and automatic processing.
Stop if the installed contract has drifted or a later SQL dependency prevents
the rollback. The Flutter flag alone controls the extra client projections.

Local PostgreSQL, Docker, Supabase and Flutter runtime verification were skipped
by owner decision. The postflight cannot establish JWT authorization, rollback
execution, concurrent evidence changes or 49.99/50.00/50.01 behaviour.

## V2 evidence contract

V2 preserves `0.50M + 0.50D`. Assessments remain provisional. Stage 4 uses V2
assessment validity to determine Job Seeker Reputation eligibility.

### Moderation compliance (M)

The deterministic review population is every Company Job whose current posting
status is `published` or `closed`. Drafts have never entered the review
population. Closed historical Jobs remain in it, preventing closure from
removing evidence. The authoritative fingerprint records population membership
and moderation evidence, but not the interchangeable `published`/`closed`
label, so closing a reviewed Job cannot invalidate or erase that evidence.

- `population = distinct published or closed Company Jobs`
- `reviewed = population Jobs with a current terminal cleared/restricted decision`
- `restricted = reviewed Jobs whose current terminal decision is restricted`
- `M = 100 * (reviewed - restricted) / reviewed`
- `coverage = 100 * reviewed / population`
- Availability requires at least 1 terminal reviewed Job and at least 80%
  terminal coverage.
- A flagged/under-review Job is pending and triggers reassessment; it is
  never counted as cleared.
- A Job without moderation state is unreviewed, not cleared or restricted.

Example: 5 sampled Jobs, 4 terminally reviewed, 3 cleared and 1 restricted has
80% coverage and `M = 75`.

### Dispute accountability (D)

An Engagement is the distinct Application recorded in
`job_engagement_closures` and joined through its Job to the Company. A current
Company-level coverage attestation is mandatory. Its fingerprint includes the
complete matured-Engagement set and all current Company report links, report
decisions, effective findings, revisions, and Appeals. A new engagement or any
evidence change invalidates the attestation.

- `matured = distinct closed Company Applications`
- `faulted = matured Engagements with at least one final employer_at_fault or both_at_fault finding`
- `D = 100 * (matured - faulted) / matured`
- Each Engagement is counted once regardless of linked reports or Incidents.
- Availability requires at least 3 matured Engagements and a matching explicit
  coverage attestation.
- An unresolved Incident, incomplete classification, pending Appeal,
  inconclusive finding, identity mismatch, or case that cannot be safely mapped
  to one matured Engagement makes D unavailable. It is not silently omitted.
- `no_violation`, `resolved_by_agreement`, and `job_seeker_at_fault` are not
  employer fault. `both_at_fault` remains adverse.

Example: 4 covered matured Engagements with one employer-fault Engagement gives
`D = 75`. Combined with the moderation example, Company Trust is
`0.50(75) + 0.50(75) = 75.00`. Three or more fully covered Engagements with no
confirmed fault can give `D = 100`; merely having no reported Dispute cannot.

## V2 freshness and V1 separation

V1 and V2 use different tables, formula versions, evidence versions, functions,
and public read/assessment RPCs. V1 rows are never interpreted as V2 rows.

The V2 read contract recalculates state from current evidence. Automatic
assessment consumes the existing evidence-change queue and records qualifying
snapshots. Manual reassessment is an authorized Superadmin fallback. A new
terminal moderation decision, matured Engagement, or final
Dispute finding that still contains the prior evidence marks the prior score
`reassessment_pending`.
Flagged or under-review moderation and incomplete/pending Dispute evidence also
marks compatible prior evidence pending. A changed moderation outcome,
correction revision/outcome, removed evidence or pending Appeal that no longer
contains the stored final finding invalidates the score. If an Appeal completes
and the authoritative evidence exactly returns to the recorded fingerprint, the
assessment can read as valid again. Restoration changes moderation status and
timestamp, so the old assessment cannot remain valid without review.

This dynamic check prevents stale scores from remaining silently authoritative,
but appeal/correction races and real-JWT behavior remain runtime REVIEW items.
