# Payment FYP isolated verification plan

**Isolated database only. Do not run fixtures or mutating checks in Shared Supabase.**
No test in this plan has been executed.

## Prerequisites

Create a disposable Supabase/PostgreSQL project with the repository's reviewed
JobMate baseline. Install the Application privilege hardening, P03 Offer
candidate, and Attendance Resolution candidate, running each matching
postflight before continuing. Install the Payment Settlement candidate last and
run its read-only postflight. Provide dedicated active Employer and Job Seeker
accounts whose company membership, Application, Job, Assignments and attendance
are created only in this isolated project. Do not use real account data.

## Rollback-only cases

Run fixture mutations inside a transaction and finish with `ROLLBACK`, including
when an assertion raises. Record a sentinel before the test and verify its value
after rollback. Do not disable triggers. If the test runner cannot guarantee
rollback after an error, use a disposable database and destroy that database
after the run.

1. **Offer/acceptance:** issue an Offer as the authorized Employer; verify a
   second version supersedes the first, stale acceptance fails, exact current
   version acceptance succeeds, duplicate request replay is safe, wrong worker
   and wrong Employer are denied, and old hired Applications with no accepted
   P03 Offer remain absent from settlement results.
2. **Eligibility:** one Part-time/Hourly hired Application with exact accepted
   Offer, closed Engagement, completed verified Assignment and effective
   Attendance inside the schedule produces the expected seconds and integer-sen
   bounds. Test early/late attendance clipping, a partial Shift, no overlap,
   missing Attendance, unverified/incomplete Shift, identity mismatch,
   cancelled Shift with Attendance, unresolved Dispute, and changed Attendance.
   Ineligible cases must return a blocking reason and no calculated bounds.
3. **Breaks:** current checked-in Attendance contracts have no approved unpaid
   break source. Confirm no break is inferred or deducted and keep this behavior
   explicitly documented; do not invent break fixtures or columns.
4. **Proposal/confirmation:** Employer proposal below/above bounds fails; valid
   proposal persists and duplicate request replay does not add another event.
   Job Seeker can confirm the exact pending proposal once; wrong user, changed
   amount, stale proposal, opened Dispute or changed work evidence fails.
   Rejection persists, then Employer can submit a new proposal.
5. **Demo record:** payment record before confirmation fails. After confirmation,
   one optional bonus creates exactly one `demo_recorded` row with generated
   total. Duplicate request replay returns the same row; another request for
   that Application, wrong Employer, negative/oversized bonus or changed
   eligibility fails. No provider request or transfer is made.
6. **Privacy and grants:** anon, authenticated direct table access and
   service_role direct access to private settlement/event/payment tables are
   denied; authenticated RPC callers see only their own Job Seeker Applications
   or authorized Employer Applications. Verify unauthorized RPC calls fail.
7. **Atomicity:** force an error after each write stage in a disposable
   transaction; assert no proposal, event, confirmation or payment fragment
   remains. Confirm event/payment UPDATE, DELETE and TRUNCATE guards reject
   mutation.
8. **Restart persistence:** after committing only in the disposable project,
   sign out/in with the same dedicated accounts and reload Flutter. Verify Offer,
   acceptance, salary response and `demo_recorded` state persist. This is an
   isolated runtime check, not part of Shared acceptance.

## Result reporting

Record each case as PASS only after actual PostgreSQL execution. Run real-JWT
authorization checks with separate Supabase Auth sessions in this isolated
project; do not simulate a client by setting JWT claims as `postgres`. Keep
credentials and raw payment/attendance records out of logs. The catalog
postflight alone cannot establish RPC authorization, concurrency safety or
restart persistence.
