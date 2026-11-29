# Existing Supabase Payment schema compatibility inspection

This is an inspection of the existing valuable database, not a database rebuild
or a migration runbook. No Local testing environment is required or proposed.
Do not apply Local-only compatibility patches to this target.

## Manual execution

1. Confirm the intended Supabase project in Dashboard. The database name and
   `postgres` role cannot establish project identity. Keep credentials private.
2. Open `payment_existing_schema_compatibility_readonly.sql`, copy its complete
   contents into a new SQL Editor query, and run only that SELECT/WITH script.
   Do not paste a candidate migration, correction patch or Local setup script.
3. Export the entire result, including the summary. The script returns one
   result table: `section`, `object_name`, `state`, `details`. If SQL Editor
   limits displayed results, export all rows; do not treat a clipped result as
   a complete inspection. Grants and column metadata can produce many rows.
4. Review failures and every relevant REVIEW before planning any changes.
   The script is not a GO decision and makes no changes to resolve failures.

Only PostgreSQL catalogs are read. There are no business-row reads, account
counts, calculator calls, permission setters, claims changes, DDL or DML.
Function bodies are hashed, not exported. Policy expressions, view/trigger/
constraint definitions and object names are metadata but may contain internal
implementation details; handle the export as project information.

## Required objects and source mapping

| Layer | Required objects / contracts |
|---|---|
| Identity and access | `auth.uid()`, users with role/status, companies/verification, company memberships and `can_manage_company_jobs(uuid)`; private-schema owner and client CREATE restrictions. |
| Job and Application workflow | Job Postings/salary terms, Applications, status history, notifications, resumes, company restrictions and Job moderation; submission, status, response, list/history and applicant-notification RPCs. |
| Work and Attendance | Assignments, Attendance, evidence/files, submission rounds/attempts, verification history/review requests, Assignment reservation/cancellation records; creation, check-in/out, evidence submission and review RPCs; schema-owned identity/schedule/audit triggers. Storage objects/buckets are catalog dependencies only. |
| Engagement Closure | Closures, closure requests/events; status, request, company response and closure-recording RPCs. A closed Engagement is required by settlement. |
| Lifecycle readers | Existing authorized Assignment list functions, then additive worker/company lifecycle wrappers. Optional v2 creation RPCs are reported separately. |
| Attendance Resolution | `work_attendance_resolutions`, authoritative resolver/reader/version helpers, immutable/original-preservation/Assignment guards and `private.effective_work_attendance`. |
| P03 Offer | Private immutable Offer versions/events; Application current/accepted Offer pointers, composite foreign keys and pointer guard; issuance, self-read and exact-version acceptance RPCs. |
| Settlement | Private settlement/event/demo-payment tables, audit guards, payable-bounds helper and list/propose/respond/record RPCs. Private tables must not be directly exposed. |

The script contains the explicit column/type/nullability manifests and exact
function signatures. It derives reference columns from the repository schema
export and candidate definitions, and separately reproduces the candidate's
literal preflight type checks. It is not evidence that this database matches
the old export. Installed foreign/check/unique constraints, indexes, policies,
grants and triggers are returned for review even if their names have changed.

## Interpreting states

| State family | Meaning and action |
|---|---|
| `PASS_*` / `PASS` | That limited metadata check matches. Base-type or FK mapping checks do not establish complete signature/security or constraint equivalence. |
| `FAIL_MISSING` / `FAIL_SIGNATURE_MISSING` | Required existing dependency is absent, or the exact signature is absent. Inspect overload rows before considering any replacement. |
| `FAIL_TYPE` / `FAIL_LITERAL_CANDIDATE_TYPE` | Base type differs, or the candidate's literal `format_type` expectation would reject the actual type modifier. Review source; do not alter existing columns automatically. |
| `FAIL_CANDIDATE_NULLABILITY` | Candidate-required nullability differs. No data is inspected to determine whether changing it is possible or safe. |
| Other `FAIL_*` | Stop deployment planning for the affected package until reviewed. No automatic remediation is authorized. |
| `PLANNED_ABSENT` | Additive Payment/Resolution object is absent. Expected before its installation; not a missing baseline prerequisite. |
| `REVIEW_EXISTING_TARGET` | An additive target already exists. First-install candidates must not overwrite it. Inspect the whole package for partial installation. |
| `OPTIONAL_ABSENT` | Optional versioned alternative is absent. Check which caller paths the app uses. |
| `REVIEW_VERSION_OR_DRIFT` | Fingerprint differs from that explicitly labelled repository stage. Resolution/P03 can legitimately change existing functions. Compare the same hash method and actual installed source before deciding. |
| `REVIEW_HARDENING_REQUIRED` | Effective direct client privileges remain on Applications/history. Review exact grant origins, inheritance, columns, RLS and caller compatibility before separately proposing hardening. |
| Other `REVIEW_*` | Metadata needs interpretation; never treat it as implicit PASS. No policy or grant should be removed just to satisfy a candidate. |

There is intentionally no automatic deployment-ready result. Review counts are
not counts of confirmed vulnerabilities. `service_role` access on existing
workflow tables is privileged access requiring review; new private Offer/
settlement/Resolution objects have stricter client-access contracts.

## Compatibility checklist

- [ ] Confirm PostgreSQL 17, intended project identity, required roles and schema
  ownership/access. `public` ownership is reported, not assumed to be postgres.
- [ ] Resolve missing baseline relations/functions. Verify columns, type
  modifiers and nullability against each candidate's actual preflight.
- [ ] Review PK/FK mappings, ON DELETE actions, deferrability and validated
  constraints. Verify unique Attendance per Assignment, unique Offer version/
  request/pointer keys, unique payment per Application and request uniqueness.
- [ ] Review all CHECK definitions for employment/salary periods, lifecycle
  states, money bounds, exact accepted pointers, resolution decisions and
  proposal/confirmation consistency. A renamed equivalent CHECK is not absent
  functionality merely because the reference constraint name differs.
- [ ] Review all effective table/column grants plus PUBLIC/inherited grants and
  grant options. Inspect RLS policies and trigger side effects. Preserve active
  workflows; do not revoke grants or remove policies as part of inspection.
- [ ] Check owner, language, volatility, SECURITY DEFINER/INVOKER, arguments,
  results, search_path and EXECUTE ACLs. Function metadata is not automatically
  approved. Source hashes cannot replace review of changed installed bodies.
- [ ] Check protected Attendance schema layout and required trigger definitions,
  effective original/corrected view and all enabled platform DDL event hooks.
- [ ] Review every existing additive name/overload and partial package. Do not
  rerun first-install candidates against existing targets.
- [ ] Resolve Hiring Membership markers: the current P03 candidate explicitly
  refuses them pending a coordinated acceptance contract.

## Source-level prerequisites and blockers

The dependency sequence is existing schema/Auth/work/evidence/closure contracts;
separately approved Application privilege hardening; P03; lifecycle wrappers;
Attendance Resolution; settlement. Existing compatible stages should be
verified, not rerun. This is a dependency map only; no deployment is authorized.

Two literal type-check risks are visible in repository source:

- P03 expects bare `numeric` using `format_type` for salary bounds, whereas the
  schema export has `numeric(12,2)`. Base types match but the current candidate
  can abort. The inspection surfaces this without recommending column changes.
- Settlement expects bare `character varying` for Job title using `format_type`,
  whereas the export has `character varying(200)`. P03 handles varying length
  through its base OID; settlement's current check does not.

The P03 preflight also expects Temporary/Hourly/Daily support even though the
initial settlement only supports Part-time/Hourly. Read current installed CHECK
definitions; do not borrow Local-only constraint/grant changes.

The existing Application hardening candidate expects a very specific grants,
policy and trigger baseline. A different but legitimate current schema needs
compatibility review, not weakened guards. Attendance Resolution requires exact
dependency/DDL-hook hashes and lifecycle readers. Its official preflight expects
service-role-only access on two evidence RPCs; Local used a distinct adapter.
This inspection reports actual ACLs and never assumes the adapter is appropriate.

The proposed absence/overlap/inactive-account correction remains release-blocked
pending final policy approval and installed-source review. It is not a required
executable step generated by this inspection. Shared has not been verified by
the agent; previous Local installations do not establish Shared compatibility.

## Limits that catalog SQL cannot resolve

No existing records are inspected. This cannot verify historical Application
eligibility, truthful absence provenance, existing incomplete shifts, evidence
file presence, Storage bucket settings, accepted salary correctness, or absence
of data conflicts. Attendance migration data-dependent guards therefore remain
unverified. Do not fabricate accepted terms for historical hired Applications.

Real JWT ownership/role checks, transactional rollback, concurrent mutations,
actual salary results, PostgREST schema cache behavior, UI persistence and
post-COMMIT recovery remain unverified. Backups/recovery and an approved,
data-preserving deployment procedure require separate evidence and approval.
No database reset or test-data reconstruction is proposed.
