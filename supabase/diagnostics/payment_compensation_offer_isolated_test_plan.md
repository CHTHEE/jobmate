# P03 Immutable Compensation Offer — Isolated Runtime Test Plan

Status: prepared only. No PostgreSQL execution or Shared Supabase access was
performed for this plan. Run only after a representative disposable baseline is
available and the Application privilege hardening candidate has been installed
and verified there.

## Required baseline (must be supplied, not reconstructed)

- PostgreSQL/Supabase Auth roles and `auth.uid()` behavior.
- `public.users`, `public.companies`, `public.company_memberships`,
  `public.job_postings`, `public.job_applications`,
  `public.application_status_history`, and `public.notifications` with the
  reviewed columns, constraints, defaults, policies, grants, and existing
  functions.
- `public.can_manage_company_jobs(uuid)` with the reviewed active Employer,
  Company membership and Company verification checks. The owner-provided live
  catalog confirms normalized `prosrc` MD5
  `3deb532c0e68b28b3eb345cf3ee4776c`; the candidate and postflight now require
  it. The older `7c415...` value refers to a different fingerprint form and is
  not the normalized `prosrc` baseline.
- Exact installed `update_job_application_status(uuid,text,text)` and
  `respond_to_job_application(uuid,text)` bodies matching the reviewed
  fingerprints in the candidate.
- `job_applications` and `application_status_history` RLS enabled, no client
  direct write/table or column grants, and no unreviewed row triggers.
- Employment/salary-period constraints that permit the approved
  Part-time/Temporary and Hourly/Daily combinations. The owner-provided live
  catalog confirms `job_postings_employment_type_check` permits
  `part_time`, `temporary`, `full_time`, `internship`, and `contract`, while
  `job_postings_salary_period_check` permits `hourly`, `daily`, and `monthly`.
  The older checked-in catalog snapshot is stale on `temporary`; retain the
  owner-confirmed constraints in the disposable baseline.
- Existing application-list, history, applicant-list, and notification RPCs
  and their relevant caller contracts. Do not fabricate missing functions.

If any required object is missing or differs, stop and update the baseline from
its authoritative migration/source owner before running this plan.

## Hiring Membership integration gate

This package does not yet have an approved integrated acceptance RPC or an
authoritative membership lifecycle contract. The C3 candidate is explicitly a
draft with unresolved release blockers, so the following are acceptance-test
requirements only; do not turn them into executable SQL fixtures or infer that
the candidate's proposed lifecycle is approved:

- Exact current Offer ID/version acceptance creates the agreed Membership and
  server-only acceptance receipt in the same transaction as Hired, Offer
  acceptance event, status history, and notification.
- A versioned Offer cannot be accepted by either legacy Application-ID-only
  path; a legacy historical Offer without a P03 snapshot retains only its
  approved legacy behavior and remains non-payable.
- Existing active membership preserves role and creation history. Existing
  inactive/revoked membership is denied without reactivation. Missing membership
  follows only the separately approved creation rule.
- Repeated acceptance produces no duplicate membership, receipt, history,
  notification, or Offer event. A forced membership/history/notification
  failure rolls back every write.
- Unauthorized, inactive, wrong-applicant, missing-ID/version, stale Offer,
  superseded Offer, and cross-Application requests fail without side effects.
- Concurrent acceptance and Offer supersession use one documented lock order
  and produce exactly one terminal result. Exercise through real JWT/PostgREST
  sessions in the disposable Supabase project.

Do not run these cases until one reviewed SQL candidate implements the combined
contract and its exact signature, ACL, membership schema, and history/notification
dependencies are included in the disposable baseline.

## Local schema-only prerequisite gap

This checkout has incremental Supabase migrations, not a complete schema
bootstrap. The P03 baseline cannot be recreated from these migrations alone;
in particular, they do not establish the core `public.users`, `companies`,
`company_memberships`, `job_postings`, `job_applications`,
`application_status_history`, or `notifications` tables with their authoritative
columns, constraints, defaults, grants, policies, triggers, and functions. The
existing `supabase/tests/new_applicant_notification_foundation.sql` is a narrow
test fixture, not a production schema baseline. Obtain an approved schema-only
baseline from its source owner before configuring an isolated database. Do not
reconstruct it from live records, guessed columns, or this candidate.

## Isolated test cases

Run each mutation inside a transaction with dedicated synthetic identities and
roll it back. Use actual Supabase Auth/JWT semantics for authorization cases;
database-role switching alone is not a JWT test.

1. Install candidate once; check function signatures/return types, owner,
   `SECURITY DEFINER`, empty `search_path`, EXECUTE ACLs, RLS, constraints,
   indexes and immutable triggers.
2. Employer A with authorized company membership issues an Hourly Part-time
   Offer. Verify one immutable version, current pointer, `offered` status, one
   status-history event, one applicant notification and one `issued` event.
3. Repeat the exact same `request_id`; verify same Offer ID/version and no
   additional event, history row or notification. Replay that request after a
   later version and verify it does not restore a stale pointer.
4. Issue a second version while the first remains unaccepted; verify the first
   stays unchanged, has one `superseded` event, and the second alone is current.
5. Attempt acceptance with the previous Offer ID/version; it must fail without
   changing status, pointers, history, notifications or events.
6. Accept the current exact Offer as its owning active Job Seeker. Verify
   `hired`, accepted/current pointer equality, one `accepted` event, one history
   row and one Employer notification. Repeating acceptance must fail safely and
   add no duplicate effects.
7. Try wrong actor, inactive Job Seeker, Employer, anonymous, other Company's
   Employer, wrong Application, wrong Offer ID and wrong version; assert denial
   and no writes.
8. Use Daily Temporary terms and verify the same workflow and cents snapshot.
   Try Monthly, Full-time, missing salary bounds, negative values, >2-decimal
   precision, inverted range and integer overflow; issuance must fail closed.
9. Call legacy Employer `update_job_application_status(...,'offered',...)` for
   supported jobs; assert denial. Call legacy Worker `respond_to_job_application`
   `accept_offer` for an Application with a versioned Offer; assert denial.
   Verify unrelated shortlist/interview/reject, decline and withdrawal paths
   retain their prior results and notifications.
10. Accept an existing/historical Offer with no versioned pointer through its
    supported legacy path; verify it remains without accepted P03 terms and is
    therefore not payment eligible. Do not backfill historical records.
11. Decline/withdraw a versioned Offer; verify append-only event and existing
    status-history/notification behavior. Ensure the Offer row cannot be
    changed/deleted and events cannot be changed/deleted/truncated.
12. Force an error after the Application update (for example, an isolated test
    trigger that rejects the history insert); verify the transaction leaves no
    Offer, event, pointer, status, history or notification partial write.
13. Exercise concurrent Employer issuance with distinct and identical request
    IDs plus concurrent Worker acceptance; verify application-row locking,
    unique constraints and exact single-current/single-accepted outcomes.
14. Verify anon/authenticated have no direct Application/history writes and
    cannot directly read private Offer tables; their authenticated RPC calls
    work only for authorized actors. Confirm service-role direct table/function
    access remains unchanged from the reviewed prerequisite baseline.

## Do not infer from UI tests

Mocked Flutter tests can validate JSON parsing, request names/arguments, retry
idempotency and that the UI submits the displayed Offer version. They cannot
verify PostgreSQL locking, transaction rollback, RLS, grants, trigger behavior,
JWT authorization, or compatibility with deployed list/history/notification
functions.
