# Engagement reservation recovery

The closure read and write check the application for requests with no linked
assignment and no cancellation. The shift counts in Manage Work are calculated
from assignments, so they can all be resolved while a reservation still blocks
closure. The reviewed contract has no reservation expiry. After the scheduled
start, an unfinalized request cannot create a new shift under schedule validation
and remains a blocker until audited cancellation. The scheduled end is not a
separate closure requirement. Normal employer closure checks verified work,
every remaining shift outcome, pending reservations and disputes directly.
It does not require a worker closure request.

The two-step client can leave a committed reservation when finalization fails,
is interrupted, or loses a race to an overlapping shift. Both reviewed
finalizers link the inserted assignment in the same transaction. Identical
replay for the same representative and original payload returns the same linked
assignment. A different representative can hold a separate reservation for the
same slot. Client reconciliation for a two-step write requires the request UUID.
An absent lookup is inconclusive. New coordinate-aware submissions use the
existing atomic RPC when available. Its failed transaction rolls back any
reservation it inserted. After an uncertain response the client can confirm the
saved exact shift through a complete authorized read, without writing again.
Clients that use the older split contract can still leave reservations.

## Hosted diagnosis and approval

1. With explicit authorization, run the [read-only diagnostic](../supabase/diagnostics/engagement_reservation_closure_readonly.sql)
   on the existing JobMate project. Confirm the application UUID for Event
   Operations Crew on 4 December 2026, 9:30–9:45 AM MYT. If several applications
   match, rerun with the confirmed UUID. Keep the output private.
2. Compare the authorization, reservation, finalization, cancellation and
   closure function definitions with the reviewed sources. Inspect every pending
   request for the application. A shift in the same slot is evidence of a
   possible competing request. The actor and request history still need review.
   If there are no pending rows, refresh the UI and compare the deployed closure
   function before drawing a conclusion. Escalate mismatched company IDs or
   contradictory links for separate review.
3. After separate deployment approval, review and install the [listing candidate](../supabase/patches/work_assignment_reservation_recovery_candidate.sql)
   as the existing owner. The approval constant defaults to false. The function
   exposes up to 50 current pending reservations for one hired application. It
   uses the same company-management authorization as cancellation. It grants
   no table access and changes no live reservation or closure record.
4. In Manage Work, open the application and select **Review pending
   reservations**. For a reservation confirmed abandoned, the authorized employer
   selects the row and gives a cancellation reason. The existing mutation takes
   the application and reservation locks and refuses cancellation if the shift
   has already been created. Reopening the list after cancellation shows any
   remaining requests. A future reservation the employer still intends to use
   must be finalized with its original payload by the original representative
   through the existing scheduling contract. Once the refreshed server status
   reports eligible, the employer can use **Close Engagement** directly.

Use synthetic accounts and fixtures for hosted or isolated runtime checks after
separate approval. Cover eligible direct closure without a worker request,
blocking with a past pending reservation, successful authorized cancellation,
concurrent finalization versus cancellation, duplicate replay, a second unresolved
shift, and denial for another company, the worker and signed-out callers. Check an
unrelated application under the same posting for reservation isolation. For
rollback, the owner can separately approve dropping only
`public.list_pending_work_assignment_reservations(uuid)`. The app handles the
missing read endpoint and the existing closure and cancellation contracts remain.

The reported engagement has not been inspected or changed. No record correction
is proposed without the diagnostic evidence.
