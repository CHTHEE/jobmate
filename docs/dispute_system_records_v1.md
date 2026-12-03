# Administrator dispute system records

The existing Admin Dispute Details dialog has a **System records** tab. It
loads the first relevant section when opened and requests other sections on
expansion. A case modal keeps a section response while the tab is active.
Reopening the tab requests fresh records. The existing case and session
checks clear the view on account changes or loss of access.

| Section | Source and scope |
| --- | --- |
| Job and application | Current title, employment type, application status and submission date from the linked application and job. Company and worker come from that verified relationship. |
| Accepted compensation offer | The immutable accepted offer tied to that application and its worker acceptance event. |
| Attendance and verification | An assignment-level case shows that shift alone, including recorded times, corrections, cancellation and up to ten recent verification events. An application-level work or payment case shows totals for the verified application and up to eight shifts per page, ordered by scheduled start and assignment ID. Expand a row for detail already in the page response. Completed shifts use the recorded completion status. Verified shifts also require verified status and a verification timestamp. Confirmed absences come from attendance resolutions. |
| Engagement closure | The linked application's closure, recorded reason, date and closing actor. A closure may include resolved absences or cancelled shifts. |
| Salary and payment | Payment cases label saved bounds and payable hours as a snapshot that requires a separate current eligibility check. Without a snapshot, the read calls the existing calculator and displays its blocking reason if the calculation is withheld. Worker confirmation and a recorded simulation appear separately. The receipt exposes a valid server-stored mask and limited method metadata. |
| Related conversation | Ordinary application chat has an application link and participant-only read permissions. The Admin tab links to evidence for messages submitted by a party. Reading ordinary private messages would require a separate disclosure rule and access audit. |
| Dispute mediation | The shortcut opens the existing Investigation & resolution tab and its case-specific mediation controls. Existing membership, authorization and synchronization still apply. |

The API accepts a dispute ID, section and optional zero-based shift page, which
defaults to zero. Additional pages apply to application-level attendance.
Totals cover all matching shifts when each page is read. The case predicate
requires an active Administrator with dispute permission or Superadmin
authority. It excludes the case worker, submitter, company creator and
company members. The RPC applies these checks on every read and rejects
conflicting application links or attendance resolution identities, including
outside the requested page. It derives the application, worker, company and
job scope on the server. The projection omits
coordinates, full payment identifiers and private chat. Existing
investigation notes remain the place to record conclusions and relevant
references. The new reads have no dedicated per-record audit ledger.

## Manual review and installation

1. Run the [read-only catalog diagnostic](../supabase/diagnostics/dispute_system_records_v1_readonly.sql)
   against the intended target. Expect **105 baseline PASS, one ABSENT and one
   REVIEW**. This refinement uses the same 105 dependencies confirmed in the
   live preflight. Stop on a failure or an unexpected installed object. Compare any
   fingerprint mismatch against the installed authorization, effective
   attendance or Temporary Hourly payment contract before revising the patch.
2. After separate deployment approval, set `v_deployment_approved` to
   `true` in a manual copy of the [candidate](../supabase/patches/dispute_system_records_v1_candidate.sql).
   Run the whole transaction as `postgres`. It adds one authenticated-only
   RPC. The repository gate defaults to `false`.
3. Repeat the diagnostic. Expect **106 PASS and one REVIEW**. The installed
   signature is `get_admin_dispute_system_records_v1(uuid,text,integer)`,
   with normalized body MD5 `0f27a02d38b65261017456769a0a8361`.
4. Verify with approved existing records and accounts. Compare a work case
   with its disputed shift, a payment case with its accepted offer and salary
   snapshot, and the receipt with the existing masked simulator receipt. For
   an application-level payment case, compare totals across pages and check
   that unrelated shifts are excluded even when they involve the same worker.
   Check zero shifts, denied access, and saved figures with no current
   eligibility decision. A
   participant, a delegated Admin without dispute access and a conflicted
   Admin should be denied. Confirm a work case cannot retrieve the payment
   section directly, ordinary private chat stays unavailable, and the
   existing mediation shortcut follows its participant rules.

The catalog test checks dependencies and RPC installation. Real JWT
authorization, case-link consistency and aggregate equivalence still require
runtime verification.

The earlier broader Dispute run reported 16 failures that also reproduced on
the pre-change source. This refinement uses focused tests for the changed
records and payment presentation.
