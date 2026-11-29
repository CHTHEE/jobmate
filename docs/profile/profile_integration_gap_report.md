# JobMate Profile Integration Gap Report

Audit date: 2026-11-14. Scope: current Flutter source, checked-in Profile SQL
source, available Profile tests and documentation. No Shared SQL was run and no
live API calls were made. The user supplied that Profile schema/read RPCs are
integrated in Shared, but this audit cannot independently confirm current live
catalog state or data persistence.

## Summary verdict

| Profile area | Verdict | Evidence-based summary |
|---|---|---|
| Company Profile | **PARTIAL** | Core Company information, membership context, review submission/resubmission, approved logo flow, specialties, certification metadata and verified public projection are connected in source. Widget tests cover specialty behavior and public projection presentation. Live authorized persistence, logo approval reads, private certificate upload/download, and complete core Company save/reopen behavior are not proven by those fake-backed tests. |
| Job Seeker Profile | **PARTIAL** | Personal fields, normalized Skills/Education/Experience/Languages/Availability/Certificates, account photo and Resume exist. Owner repository maps structured fields to the expected source schema and uses save RPCs for profile/certification. Current-study state is owner-editable and is now displayed by the Employer Applicant UI when supplied. A guarded SQL projection delta and rollback regression update are prepared but not installed or run. Actual Supabase persistence, Storage access and deployed policies are not established by widget fakes. |
| Employer Profile | **PARTIAL** | Four personal fields map to four DB columns and save via `save_my_employer_profile`; empty/edit/error/retry paths are tested with fakes. The table read and server RPC persistence/active-account authorization were not exercised against a database. |

No Profile area can be called completely integrated based on current evidence.

## Prioritized gaps

### P1 — Education current-study information is missing in the Applicant projection

- **Field:** `job_seeker_education.is_current`.
- **Expected:** an Employer viewing an authorized Application can distinguish
  an active course of study from a completed course using only returned fields.
- **Current:** owner repository selects the column and owner editor saves it; the checked-in applicant RPC JSON builders omit it. The Applicant UI now renders true/false and labels null/missing values as unavailable; it does not infer status from dates. The SQL delta and regression are prepared but not installed or run.
- **Root cause:** read RPC response contract does not project the column.
- **Affected source:** `supabase/patches/profile_schema_extension_local.sql`,
  `supabase/patches/profile_shared_reconciliation_candidate.sql`,
  `lib/features/applications/employer_applicant_profile.dart` (now consumes the field when returned).
- **Correction:** review and execute `supabase/patches/profile_applicant_education_current_read_delta.sql` only in an approved isolated database, then run `supabase/diagnostics/profile_missing_read_rpcs_test.sql`. The delta is guarded by reviewed pre-change RPC fingerprints and retains authorization, SECURITY DEFINER, STABLE, empty search_path, and authenticated-only EXECUTE. Shared deployment remains a separate approval.
- **Risk:** an Employer may interpret ongoing study as a completed qualification.
- **Priority:** P1.

### P1 — No genuine Flutter-to-Supabase persistence evidence

- Current Profile widget tests inject in-memory repositories. The Employer
  repository tests cover row parsing and RPC parameter-map generation, not HTTP
  execution against Supabase. Applicant/public Company tests likewise use fake
  repositories. SQL rollback regressions are present in the repository but
  were not executed in this audit.
- **Correction:** run the existing rollback-only Profile SQL regression and
  authenticated client integration tests in the verified Local project; cover
  real RPC signature/cache behavior, RLS, Storage upload/signed reads, and
  save/reload. Never use Shared user records for these tests.
- **Risk:** fake repositories can pass while grants, RLS, bucket policy
  composition, PostgREST schema cache or installed RPC definitions differ.
- **Priority:** P1 before declaring backend integration complete.

### P1 — Avatar bucket/access contract is not established by this checkout

- **Current code:** profile photo upload uses bucket `jobmate-avatars`, unique
  `<user_id>/<microseconds>.<jpg|png|webp>` path, `upsert:false`, public URL
  generation, then direct update of `users.profile_image_url`.
- **Evidence limitation:** no matching avatar bucket/policy installation
  contract was located in the inspected Profile SQL sources. A read-only
  diagnostic exists at `supabase/diagnostics/profile_avatar_storage_read_only.sql`.
- **Correction:** inspect bucket `public`, size/MIME rules, INSERT/SELECT
  policies, `users.profile_image_url` UPDATE grants/RLS and client fetch path
  in Local and current Shared. Confirm that the URL approach matches actual
  bucket visibility; do not change policies as part of this audit.
- **Risk:** upload may be denied, or a private bucket's public URL may not be
  readable; old objects are not cleaned up when a new avatar is uploaded.
- **Priority:** P1.

### P2 — Profile completeness and validation are mostly widget-tested through fakes

- Structured CRUD tables include DB constraints (lengths, uniqueness, date
  order, current/end-date rule, timezone and availability no-overlap). Flutter
  validates parts of these rules, but tests do not comprehensively cover every
  field's minimum/maximum, malformed backend row, unique conflict, and server
  constraint error display.
- Certification upload bytes/path/MIME are source-validated; test suite does
  not prove the underlying Storage object metadata or signed access path.
- Company core fields use existing review submission rather than the separate
  profile section repository; available section tests do not prove the complete
  submit → refresh → reopen mapping for each Company field.
- **Correction:** augment targeted UI tests only for identified uncovered
  behavior and use an isolated authenticated DB integration harness for real
  constraints. Do not duplicate tests that already cover the same fake flow.
- **Priority:** P2.

### P2 — Authenticated user profile writes depend on existing baseline policies

- `ProfilePage` updates `users.name`, `phone_num`, `profile_image_url` directly
  on the caller's row. New Job Seeker and Employer extension saves use
  SECURITY DEFINER RPCs, while structured Job Seeker/Company specialty actions
  use direct table operations governed by RLS.
- Checked-in Profile extension SQL does not establish the entire base `users`
  policy/grant contract. Existing evidence says the Profile tests inspect
  boundaries, but current live effective permissions are not available here.
- **Correction:** verify exact current table grants and RLS policies in Local
  and Shared read-only diagnostics; preserve existing policy design. Do not
  apply blanket grants to make UI calls work.
- **Priority:** P2.

## Mapping and contract findings

- No incorrect extension RPC name or parameter name was found in inspected
  call sites:
  `save_my_job_seeker_profile(p_headline,p_bio)`,
  `save_my_employer_profile(p_bio,p_job_title,p_department,p_professional_experience)`,
  Job Seeker/Company certification save RPCs, delete RPCs, and both read RPCs
  match their checked-in definitions.
- Job Seeker repository section/table mappings match source table names:
  `experience` maps to `job_seeker_work_experiences`; other mappings use their
  corresponding `job_seeker_*` tables.
- Weekly availability serializes ISO weekday, local time strings, and the
  explicit `Asia/Kuala_Lumpur` timezone; UI precheck allows adjacency and
  database exclusion is authoritative.
- Certification file metadata and private Storage objects are separate. The
  Employer and public Company JSON projections expose attachment presence, not
  private document paths. Company/Job Seeker metadata deletion RPCs leave the
  object in Storage; that object remains private, though this creates an orphan
  requiring retention cleanup outside this UI workflow.
- Company certifications are displayed as Company-provided/self-submitted and
  not independently verified. The Company logo editor submits a change request
  and uses the existing approval flow; the profile feature does not directly
  promote an uploaded proposal to the current logo.
- Existing legacy free-text Job Seeker fields and Employer's duplicated
  Company-like profile fields are not mapped into new structured editors and
  are preserved by narrow save RPCs.

## Intentionally omitted fields

Internal primary/foreign keys, timestamps as editable inputs, membership role
as personal data, Company review internals, private Storage paths and signed
URLs, Auth credentials, and self-declared certification status as Reputation
are intentionally not ordinary profile-editable fields. Existing resume data
remains in its own Resume workflow.

## Next steps in dependency order

1. Resolve/review applicant Education `is_current` JSON contract with the
   Profile SQL owner; do not ship a Flutter-only interpretation.
2. Execute the checked-in rollback-only Profile SQL tests on the approved Local
   database and collect results. Confirm current Shared state separately with
   read-only diagnostics; no historical dump is sufficient.
3. Verify Local avatar and certificate bucket/policy behavior with authenticated
   clients, then confirm exact Shared policy compatibility before any release.
4. Add missing automated cases only after comparing them with the current tests;
   keep fake UI tests labeled as presentation/client behavior.
5. Run real authenticated save → reload checks for each role and owner-scoped
   CRUD section; include unauthorized cross-owner/Company, account-switch, and
   stale-row cases.
6. Re-run `flutter analyze`, targeted Profile tests and full test suite after
   any approved follow-up change. This audit did not change production Flutter
   code or database objects.
