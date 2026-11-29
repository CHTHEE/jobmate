# Settlement eligibility correction: isolated review plan

Status: proposed source only; NOT READY TO EXECUTE. No SQL/runtime test has run.
The correction has two literal false release blocks: final policy approval and
installed-baseline verification. Do not simply turn these on to force execution.

## Required evidence before making an executable release

1. Identify a separate disposable Local payment database; exclude Shared and
   the original Phase3D stack. Obtain installed definitions/security metadata
   for both target functions using the companion catalog-only diagnostic.
2. Compare installed source against repository-derived old hashes. Any mismatch
   blocks this patch; review the actual installed body and prepare its minimal
   delta rather than replacing its hash blindly. Preserve Local adjustments.
3. Review Attendance Resolution columns, validated unique assignment key/FKs,
   identity provenance, enabled immutability/original-preservation/Assignment
   guards, resolution writer, private effective view, and closure functions.
   Confirm no client direct table/column access, inherited privileges or RLS
   policies can create an absence audit. Privileged owner tampering cannot be
   disproved by this patch and must not be represented as audited provenance.
4. Confirm unchanged P03, settlement mutations, private tables, uniqueness and
   event guards using the existing postflight plus exact installed definitions.
5. Approve the proposed policies explicitly: genuine absence contributes zero;
   any verified nonpositive overlap blocks; all-zero work remains unavailable.
6. After that review, prepare an executable revision with exact dependency
   guards for the approved installed baseline. The current release-blocked
   draft is not that revision. Do not rerun the first-install candidate.

## Dependency order

For a fresh disposable baseline: approved schema/Auth/work/evidence/closure
contracts; necessary Local-only compatibility adjustments; Application privilege
hardening and postflight; P03 and postflight; lifecycle readers and inspection;
Attendance Resolution and postflight; settlement and postflight; approved
correction revision and its catalog checks. Each stage owns its transaction.
For already-installed Local, verify state and apply only the separately approved
correction. Shared requires its own catalog review and approval. No Local-only
ACL adapter should be transplanted into Shared.

The old settlement postflight intentionally expects original helper/list hashes.
After correction, only those two original hash rows should differ; use the new
state diagnostic for them and retain every other original security/table check.
Prepare a complete correction-aware postflight before any deployment approval.

## Regression scenarios (not executed)

Use synthetic identities and real Supabase Auth sessions only in the approved
disposable stack. Verify outcome, blocking reason, exact sen bounds, current
projection, event counts and unchanged originals after each scenario. Use
rollback/sentinels for database fixtures; persistent/reload tests require a
separate explicitly approved disposable commit. Do not disable triggers.

| Case | Required result |
|---|---|
| Active Employer and owning active Worker | Authorized reads; only own/managed Applications visible. |
| Suspended/inactive accounts, missing profile, Admin, anonymous and no JWT | Explicit denial; list role/profile cases raise 42501. Anonymous may be denied at EXECUTE boundary. |
| Verified Shift A, four hours, plus authoritative absence B | Closed Engagement produces exactly four hours; B is not verified or paid. At 2000–2500 sen/hour, bounds are 8000–10000 sen. |
| Only formally absent shifts | No verified payable work; NULL hours/bounds and specific blocking reason. Existing closure may reject first; do not bypass it to claim a normal workflow succeeds. |
| Wrong worker/company/Application on absence audit | Privilege/RPC/constraint denial through supported paths; inconsistent privileged fixture, if separately approved, blocks calculation. Do not disable audit guards. |
| Forged client INSERT/UPDATE or missing Attendance without audit | Direct write denied; missing Attendance never earns the exemption. |
| Positive verified A plus verified B with zero overlap | Entire calculation blocked with overlap-review reason; no partial salary bounds. |
| All verified shifts with zero overlap | Blocked, no zero-hour settlement or demo record. |
| Equal timestamps, attendance ending at scheduled start, starting at scheduled end, reversed timestamps | Each is denied upstream or blocks overlap; no silent omission. |
| Early arrival, late checkout, partial overlap | Use only scheduled/effective intersection; preserve originals. |
| Fractional-hour rounding | For 7 seconds at 1800–3600 sen/hour, bounds are 4–7 sen; displayed rounded hours must not drive calculation. |
| Positive hours at zero accepted hourly rate | Zero monetary bounds remain valid; distinguish zero salary from zero hours. |
| Unresolved Application/Assignment Dispute, including absent shift | Proposal/confirmation/new demo record blocked. Rejection remains permitted by existing contract. |
| Stale Offer ID/version or proposal UUID/amount | No mutation; preserve existing 40001/42501 contracts and audit counts. |
| Duplicate request, same payload/actor | Same recorded outcome, no duplicate events/payment. Changed actor/payload denied. |
| Two concurrent proposals, confirm versus reject, two demo records | Serialized Application-first behavior, one valid current decision/payment; no partial writes. Test with independent connections. |
| Concurrent Dispute/Attendance change versus settlement | No approval based on invalid effective evidence. Report any lock/snapshot gap; do not infer safety from same-module locks. |
| Forced failure during replacement or settlement writes | Whole transaction rolls back; previous function hashes/ACLs or business sentinel/events remain unchanged. |

## Static review record and limitations

The patch replaces only the payable-bounds helper and list RPC, retaining their
signatures and all other RPC bodies. It checks both old hashes/security contracts
before either replacement, then verifies new hashes and preservation of every
other pg_proc field (including owner, ACL, arguments, volatility and settings).
Unexpected metadata causes rollback. No GRANT/REVOKE, table DDL, row mutations,
or temporary specification relation is introduced.

Source hashes are not installed evidence. No PostgreSQL parser, installation,
RLS/JWT, concurrency, rollback or business-data tests have passed here. Without
verified Local installed definitions and final approval, execution stays blocked.
