# JobMate Profile Integration Audit — Test Results

Audit date: 2026-11-14.

## Scope and evidence limits

This report describes source and Flutter tests in the current checkout. No
database SQL was executed, no Shared Supabase connection was made, and no
authenticated live Storage/RPC request was performed. Fake repositories verify
widget state and serialization-facing values, not PostgreSQL persistence,
authorization, RLS, Storage policies or PostgREST schema cache behavior.

The request states the Profile extension and two read RPCs were integrated into
Shared. Current live definitions were not queried by this audit. Checked-in SQL
contains Local-only candidates and reconciliation artifacts, so it cannot alone
prove the exact current Shared installation.

## Existing test coverage inspected

| Test file | Existing coverage from source | Evidence class |
|---|---|---|
| `test/job_seeker_profile_sections_test.dart` | Empty/loading/retry, owner context change, read-only controls, about save/failure, skill create/update/delete, language create, availability timezone/overlap/adjacency/different weekday, certificate self-declared labeling, multiple Education/Experience, current-study flag (added in this audit) | Widget tests with in-memory repository; client presentation only |
| `test/employer_profile_sections_test.dart` | Four fields display/edit/save/refresh, empty profile, failed save retains input, authorization error, missing extension/retry, duplicate submit prevention, `/profile` route | Widget tests with in-memory repository |
| `test/employer_profile_repository_test.dart` | Employer row mapping, empty-row mapping, exact save RPC parameter keys/normalization | Pure Dart contract/model tests; does not execute Supabase HTTP/RPC |
| `test/company_profile_sections_test.dart` | Empty state/company scoping, specialty create/edit/duplicate/delete, save failure input retention, zero-row and permission failures, context change, certification metadata/date and unverified labels, metadata deletion, verified Company projection and location, no private document path display | Widget tests with fake repositories |
| `test/employer_applicant_profile_test.dart` | Application ID use through repository interface, profile sections and empty states, loading/retry, unauthorized response, no mutation controls, no private paths, Education true/false/null/missing current-study states | Widget tests with fake repository |
| `supabase/diagnostics/profile_schema_extension_test.sql` | Rollback-only fixtures for base extension behavior, authorization, Storage RLS assertions, overlap/date rules, data preservation and security metadata | Present, but **NOT RUN in this audit** |
| `supabase/diagnostics/profile_missing_read_rpcs_test.sql` | Rollback-only read RPC authorization/projection/privacy checks | Present, but **NOT RUN in this audit** |
| `supabase/diagnostics/profile_shared_reconciliation_test.sql` | Rollback-only reconciliation regression | Present, but **NOT RUN in this audit** |

## Tests added or extended for Education projection

- Modified `test/job_seeker_profile_sections_test.dart` to verify that an
  Education row's `is_current` switch can be changed and that the saved fake
  record and displayed owner UI reflect “Currently studying.”
- Extended `test/employer_applicant_profile_test.dart` to cover true, false,
  null and missing response values while retaining the read-only and
  private-document-path assertions.
- Extended `supabase/diagnostics/profile_missing_read_rpcs_test.sql` with
  synthetic current and completed Education rows, exact JSON field checks,
  and the existing authorization/privacy assertions. This SQL test was not
  executed.
- Prepared `supabase/patches/profile_applicant_education_current_read_delta.sql`.
  It changes only the applicant RPC projection; it was not executed or deployed.

## Execution results

These results are from actual command execution; source inspection is not a
substitute for the SQL/runtime checks listed separately.

| Command | Result |
|---|---|
| `dart format lib/features/applications/employer_applicant_profile.dart test/employer_applicant_profile_test.dart` | PASS — 2 files checked, 0 changed |
| `flutter analyze --no-pub` | PASS — no issues found |
| `flutter test --no-pub test/employer_applicant_profile_test.dart test/job_seeker_profile_sections_test.dart test/company_profile_sections_test.dart` | PASS — 31 tests, exit code 0 |
| `flutter test --no-pub` | PASS — 1,467 tests, exit code 0 |
| `supabase/diagnostics/profile_missing_read_rpcs_test.sql` against PostgreSQL 17 / approved Local Supabase | NOT RUN — PostgreSQL/Docker/Supabase CLI is unavailable in this execution environment |
| Authenticated Local Supabase RPC/Storage tests | NOT RUN |
| Shared read-only catalog verification | NOT RUN |

The targeted and full Flutter test runs include the Education current-study
test added in this audit. The analyzer completed without findings.

## Coverage conclusions

- **Field-to-UI source mapping:** reviewed for account, Job Seeker, Employer and
  Company profile fields; detailed row-level mapping is in
  `docs/profile/profile_field_ui_mapping.md`.
- **Flutter RPC parameter mapping:** Employer pure test checks the map; source
  inspection found checked-in parameter names aligned for the other calls.
  Actual HTTP payloads were not observed.
- **Flutter UI state:** substantial fake-backed widget coverage exists for the
  specified sections and error states.
- **Data persistence and authorization:** NOT VERIFIED by Flutter fakes.
- **Storage private/public behavior:** NOT VERIFIED by Flutter tests or live
  database output in this audit.
- **Current-study Employer applicant display:** Flutter presentation and fake
  response cases PASS. The checked-in RPC definitions still omit
  `is_current`; a guarded delta and rollback SQL regression are prepared but
  NOT RUN/NOT DEPLOYED.
- **Malformed response and all DB constraint errors:** incomplete coverage;
  see the prioritized gaps report.

## Remaining backend checks

1. Run `profile_schema_extension_test.sql`,
   `profile_missing_read_rpcs_test.sql`, and the applicable reconciliation
   rollback regression against the approved Local Supabase DB, recording each
   exit code and PASS sentinel.
2. Use authenticated clients to save and reload profile fields and structured
   rows for Job Seeker and Employer identities; verify another account cannot
   mutate them.
3. Test real certificate uploads, attachment metadata save, signed read, owner
   denial, Company member access, and metadata deletion while the object remains
   private and inaccessible without metadata authorization.
4. Inspect `jobmate-avatars` bucket visibility, limits, MIME types, Storage
   policies, and `users.profile_image_url` effective grants/RLS. The checked-in
   diagnostic is `supabase/diagnostics/profile_avatar_storage_read_only.sql`.
5. Review/apply the guarded applicant Education projection delta only in an
   approved isolated database, then run the rollback-only read RPC regression
   and verify the resulting Shared definition separately before deployment.
