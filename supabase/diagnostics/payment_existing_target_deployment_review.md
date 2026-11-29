# Existing-target Payment package — READY FOR REVIEW / NOT READY TO EXECUTE

No SQL was executed and no database connection was made. No Local setup,
database recreation, test data, provider call or business-row backfill is part
of this package. The original candidates remain unchanged.

## Evidence and remaining release gates

The owner-supplied export contains 3,991 rows, including the summary:
387 PASS, 6 FAIL, 3,363 REVIEW and 234 PLANNED_ABSENT inspection rows.
The baseline has existing Attendance Resolution/lifecycle/evidence/closure
contracts. P03 and settlement additions are absent. PostgreSQL is 17.11.

The general diagnostic now expects the actual
`acknowledge_applicants_seen(uuid,uuid[])`. Its narrow companion is
`payment_acknowledge_applicants_seen_readonly.sql`. It checks repository-required
ownership, language, volatility, arguments/result, SECURITY DEFINER, empty
search_path, exact direct EXECUTE grantees/grant options and effective access.
It returns the actual normalized body hash, but assumes no installed hash.
The correct overload's full metadata was not in the original export. Require
PASS_CATALOG_CONTRACT and review its installed definition before release.

The original three target candidates have literal false approval/recovery gates immediately after
BEGIN and before any mutating operation. Stage 3 additionally has a false final
policy-approval gate. These flags are NOT target identity evidence. Do not
simply flip them to bypass missing review. Prepare an explicitly approved
executable revision only after all prerequisites are satisfied.

Owner decisions now recorded: confirmed absence contributes zero payable hours
without blocking other verified work; verified Assignments with nonpositive
effective overlap block settlement; all-zero payable work remains ineligible.
These policies are approved. They do not authorize Stage 3 execution or change
its original false release flags.

Local Supabase testing will not be used. The owner explicitly waives a new
backup/recovery procedure and accepts that post-COMMIT recovery cannot be
guaranteed. Backup/recovery is WAIVED, NOT VERIFIED; this is not a completed
backup or tested restore. No PostgreSQL runtime/JWT/concurrency PASS exists.

Outstanding before Stage 1: intended project/target compatibility confirmation,
narrow acknowledgement review, an operational window, and separate explicit
Stage 1 execution approval. Retain available before-state ACL evidence for
comparison; it is not a backup or a guaranteed recovery procedure.

The separate Stage 1 variant is
`supabase/patches/payment_existing_target_01_application_privilege_execution_review.sql`.
It records risk acceptance as true while leaving execution approval and target
review false. Its entire security/compatibility/mutation block is unchanged.
Use `payment_existing_target_stage1_execution_review.md` for the Stage 1-only
manual checklist. The original candidate and Stage 2/3 files are not unlocked.

## Separate stages (dependency order, not execution authorization)

All paths below are relative to the repository root.

| Stage | Candidate | Verification |
|---|---|---|
| 0, read only | `supabase/diagnostics/payment_acknowledge_applicants_seen_readonly.sql` | PASS_CATALOG_CONTRACT; review body/security and intended project. General compatibility diagnostic is a before-install inventory, not a postflight. |
| 1 | `supabase/patches/payment_existing_target_01_application_privilege_candidate.sql` | `supabase/diagnostics/payment_existing_target_01_application_privilege_postflight.sql` |
| 2, corrected review variant | `supabase/patches/payment_existing_target_02_compensation_offer_execution_review.sql` | `supabase/diagnostics/payment_existing_target_02_compensation_offer_postflight.sql` |
| 3 | `supabase/patches/payment_existing_target_03_settlement_candidate.sql` | `supabase/diagnostics/payment_existing_target_03_settlement_postflight.sql` |

No Attendance Lifecycle/Resolution/closure installation stage is needed. No
Local-only patch or post-install eligibility correction is a dependency.
Do not combine candidates into a single uncontrolled script. Each owns one
transaction, validates prerequisites, and is first-install-only where applicable.
For the owner's no-backup decision, use the separate Stage 1 execution-review
variant above after final approval instead of the original Stage 1 candidate;
never run both. The stage table retains the original package filenames.

### Stage 1: Application privilege hardening

- Prerequisites: postgres, PostgreSQL 17, the reviewed table grants from postgres
  to anon/authenticated, RLS enabled, no Application/history policies or user
  triggers, no unexpected PUBLIC/column grants, reviewed existing RPC security,
  acknowledgement metadata, and exact transition-function fingerprints.
- Change: revoke only direct table privileges from anon/authenticated on
  Applications and Application status history. No table rows, RLS, RPCs,
  notifications or company memberships change. service_role stays unchanged.
- Existing RPC replacements: none.
- Postflight: every anon/authenticated effective table/column privilege is
  false; no residual PUBLIC/inherited access. Compare service_role access and
  explicit grant origins with the approved before-state. This postflight is an
  inventory, so inspect its Boolean fields rather than expecting a PASS count.
- Risks: lock contention and undiscovered direct-table client consumers. Obtain
  separate privilege-change approval; broad RLS bypass must not be inferred
  merely from the pre-existing grants.

### Stage 2: P03 immutable Offers

- The owner reports Stage 1 core privilege verification complete. This satisfies
  the client-privilege prerequisite based on supplied evidence, not a new database
  inspection. The Stage 2 variant retains both administrative approval gates as
  false and records the owner's backup/recovery waiver separately, not as PASS.
  No Stage 2 execution is authorized by this source correction.
- Use the corrected review variant in the table above, not the preserved original
  `payment_existing_target_02_compensation_offer_candidate.sql`. The original
  remains byte-for-byte unchanged as the pre-correction baseline. The shared
  Stage 2 postflight now expects the corrected variant's function bodies.
- Prerequisites: Stage 1 postflight, unchanged reviewed transition/helper hashes,
  private-schema ownership/CREATE restrictions, approved constraints and absent
  P03 target tables/functions/pointers/guard; no Hiring Membership marker.
- Target adjustment: recognize `numeric(12,2)` exactly for salary bounds through
  type OID plus format_type. No ALTER TYPE or salary precision/scale change.
- Change: add Offer/event tables and nullable current/accepted Application
  pointers, keys and audit guards. Existing pointers are not fabricated; all
  historical Applications retain NULL values for the new columns.
- Existing RPC replacements: only
  `update_job_application_status(uuid,text,text)` and
  `respond_to_job_application(uuid,text)`. Their reviewed old normalized hashes
  remain `f9793b3e0ddbc884f96fd10434fb2426` and
  `67244f33cf37ee74e184590ff8ff0314`. These two legacy replacement bodies are
  unchanged from the original P03 candidate and preserve history/notifications and legacy bypass
  protection. Existing installed baseline, not an assumed migration version,
  determines compatibility.
- The issuance retry and current-Offer read now wrap their `is_current` and
  `is_accepted` equality expressions in `IS TRUE`. Nullable pointers therefore
  produce Boolean false rather than JSON null; exact identity matches still
  produce true. Authorization, eligibility and acceptance logic are unchanged.
- Corrected normalized body MD5s (CRLF and CR converted to LF, no trimming):
  issuance `ffbc87b29ee071bde42e1bf37afa8fde` ->
  `2a119861c990dc17da9ddb6b5d11f152`; current-Offer read
  `aaeb8f1174e60a83047d43ae8ef3af65` ->
  `615d6465402ab9d836e163e1b9bec60b`. These are candidate-body hashes, not
  claims about installed functions. Both are also checked before COMMIT.
- Postflight: expect 15 PASS / 0 FAIL: six public function/helper rows, one
  membership compatibility row, two private tables, one pointer row and five
  trigger rows. There are no business-row reads. Catalog PASS alone does not
  verify JSON response behavior or runtime authorization.
- After correction review, confirm the intended target and obtain separate
  Stage 2 execution approval before changing its two false gates in an approved
  execution copy. Keep waiver acceptance distinct from those gates. Run the
  complete approved variant as postgres in one SQL Editor execution, then the
  target Stage 2 postflight; stop on any error, timeout, FAIL or uncertain outcome.
  Never rerun committed Stage 1, bypass a hash mismatch, or proceed to Stage 3.
  Coordinate the existing Debug-only P03 UI flag after backend verification;
  flag-disabled clients cannot issue or accept new versioned Offers via legacy RPCs.
- Subsequent owner-supplied evidence: Stage 2 is installed and its postflight
  returned 15 PASS / 0 FAIL. The owner reports installed issuance/read hashes
  `2a119861c990dc17da9ddb6b5d11f152` and
  `615d6465402ab9d836e163e1b9bec60b`. No database connection was made to
  independently repeat these checks. The Stage 2 source files remain unchanged.
- Risks: ALTER TABLE/index/FK locks and scans on existing Applications. Existing
  rows are not updated by the script, but catalog DDL is not operationally free.
  Coordinate Flutter feature flags only after backend verification.

### Stage 3: correction-aware settlement first installation

- Compatibility review status: READY FOR REVIEW / NOT READY TO EXECUTE.
  Stage 3 execution is not authorized. All three existing release flags remain
  false, including the policy acknowledgement flag; the business policies below
  are approved, but this review does not unlock any gate. Backup/recovery remains
  waived, not verified. Any future execution variant must distinguish that
  accepted waiver from actual recovery readiness and target/execution approval.
- Only the two P03 dependency expectations changed: issuance
  `ffbc87b29ee071bde42e1bf37afa8fde` ->
  `2a119861c990dc17da9ddb6b5d11f152`; current-Offer read
  `aaeb8f1174e60a83047d43ae8ef3af65` ->
  `615d6465402ab9d836e163e1b9bec60b`. These now match the owner-reported
  installed Stage 2 evidence. Every other SQL byte, including all function bodies,
  release gates, baseline/security checks and transaction boundaries, is preserved.
- Prerequisites: Stage 2 postflight; the already-installed Attendance, evidence,
  closure and effective view; absent settlement targets; separate execution approval.
- Target adjustment: expect `character varying(200)` for Job title. No column
  modification. Original salary calculation, caps, Offer identities, proposal
  versions, request IDs, locking and public RPC signatures are preserved.
- Approved policies: explicitly deny missing/inactive/unsupported roles;
  authoritative, identity-consistent confirmed absence contributes zero without
  masquerading as verified work; every completed verified payable shift needs
  positive overlap; all-zero work remains blocked. Missing Attendance without
  a formal audit remains blocked. Existing unresolved Dispute checks remain.
- Change: new private settlement/event/demo-payment tables and functions only.
  No existing operational RPC is replaced. No post-install correction is run.
- Twenty-one preserved dependency hashes/security records are copied from the
  actual export, not invented. The effective view hash is calculated from its
  exported pg_get_viewdef(...,true) text. Guard equality can be sensitive to
  session search_path/deparser output; retain the exported public/extensions
  visibility. A mismatch requires review, never a blind hash update.
- The audit table must remain private, RLS-enabled and uniquely Assignment-keyed,
  with installed immutability/original/Assignment guards. These checks protect
  absence provenance; privileged owner tampering cannot be disproved by them.
- Postflight: original settlement table/audit/function checks with the two new
  helper/list hashes; 21 preserved dependency PASS rows and one preserved-view
  PASS. The existing runtime authorization row remains REVIEW. No table, audit
  or runtime REVIEW is converted into PASS by a matching source hash.
- Expected postflight: 34 PASS / 0 FAIL / 1 REVIEW (five Settlement function
  checks, three private-table checks, four audit-trigger checks, 21 preserved
  Attendance/closure/evidence checks, one view check and one runtime REVIEW).
  The postflight contains neither obsolete P03 hash; its expectations are
  unchanged because no Stage 3 function body changed.
- SQL/Flutter review: list output fields match the strict
  `ApplicationPaymentSummary` keys and nullable fields; all four public RPC
  parameter sets match `SupabaseApplicationPaymentSource`. Mutation responses
  contain identity/amount/status fields, not nullable JSON Boolean flags. The
  sole LATERAL join invokes the payable-bounds function, not a catalog relation.
  No Stage 1-style invalid LATERAL table reference or schema-qualified conditional
  expression was identified. These are static findings, not PostgreSQL parser,
  PostgREST, persistence or concurrency PASS results.
- Risks: table/FK DDL locks, active evidence/Dispute races, real JWT behavior,
  query execution and business calculation remain runtime-unverified. Do not
  infer runtime safety from preserved same-module locks alone.

## Failure, partial installation and recovery

Stop on every exception, missing result, FAIL or unexplained mismatch. Do not
proceed to the next stage. Do not rerun prior committed stages. Failed statements
within the candidate transaction cannot authorize continuing to COMMIT; verify
the actual catalog state after any uncertain SQL Editor outcome.

Use exact function hashes plus object presence, pointer columns, grants and
postflights to distinguish unchanged, committed and unexpected partial states.
Between-stage partial installation is possible because stages commit separately.
The original before-install diagnostic expects absent additions/old function
baselines and must not be used as a universal post-install success test.

Before COMMIT, errors should roll back that stage; this has NOT been executed
or verified here. After COMMIT there is no general ROLLBACK. Stage 1 reversal
would restore broad exposure and requires exact before-state review. Stage 2
cannot safely remove pointers/functions/tables after new Offers or acceptances.
Stage 3 cannot discard recorded proposals/confirmations/payments/audit history.
Never downgrade legacy RPCs while versioned records exist: that can reopen the
bypass the candidate prevents. Recovery may require a separately reviewed
forward patch or validated restore; no destructive undo script is supplied.

## Static versus runtime verification

Static checks should verify original files unchanged, exact approved type-check
deltas, unchanged P03/mutation function bodies, corrected helper/list hashes,
postflight alignment, dependency coverage, one outer transaction per candidate,
false release gates, no Local adjustments and no business-row DML outside
future user-invoked function definitions. Run git diff --check.
For the separate Stage 1 variant, check false execution/target-review gates and
true explicit risk acceptance; do not interpret that true value as recovery PASS.

The existing correction regression plan lists authorization, formal absence,
overlap/rounding, replay, concurrency and rollback cases; none were executed.
It is not authorization to create synthetic records in this valuable database.
No Local test setup, data reset or record reconstruction is part of the plan.
