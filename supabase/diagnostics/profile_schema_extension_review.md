# Profile Schema Extension — Local Preparation

**Status:** Prepared only. No SQL was run and no Shared object or row was changed.

## Evidence inspected

Source of Shared schema facts: `C:\Users\LAPTOP\AppData\Local\Temp\jobmate-shared-export-20261109-180416\shared-schema.sql`, SHA-256 `ED137E70E568184D6CDCDE35A32F825E939F9AB27AE2B376ECB75338315F3486` (export timestamp shown by Windows: 2026-11-09 18:05).

- `public.companies`: `company_description`, `industry`, `logo_storage_path`, location, verification and contact fields already exist (dump around lines 7051–7076). Logo review/immutable upload behavior is in `supabase/migrations/20261103000100_profile_assets.sql` and `20261103000200_company_logo_approval.sql`.
- `public.job_seeker_profiles`: keyed by `user_id`, with legacy free-text `location_text`, `skills`, `preferred_categories`, `availability` (dump around 7305–7314); primary key and user cascade FK in dump around 7820 and 8570. Existing policy is select-own only (around 8930).
- `public.employer_profiles`: keyed by `user_id`; already contains legacy Company-like `company_name`, `company_description`, `industry`, `location`, latitude and longitude (dump around 7227–7240); primary key and cascade FK around 7775 and 8520. Existing policy is select-own only (around 8886).
- `public.personal_resumes`: stores resume file metadata and private bucket path, not Education or Work Experience (dump around 7331–7347). Existing profile-assets migration provides `list_personal_resumes(integer)`, `save_personal_resume(uuid,text,text)`, the private `jobmate-resumes` bucket and user-scoped immutable path convention.
- The Shared dump contains no existing normalized Skills, Certification, Education, Work Experience, Language, Availability, or Company Specialty tables. The checked-in Phase 1 Evaluation skill library is a separate assessment taxonomy and is not a profile-skill source.
- `public.users` owns identity, contact, role, status, verification and `profile_image_url` (dump around 7423–7438). Existing Profile UI reads this table and updates only its allowed own-profile fields. The route remains `/profile` through GoRouter (`lib/shared/navigation/app_routes.dart`, `lib/main.dart`).
- Company fields have an existing review flow (`submit_company_for_review_v2` and `review_company_request` in the dump); logo changes have a separate approval flow. The extension does not bypass either flow.
- Storage bucket rows are data, not schema, and are not represented in this schema-only export. The candidate refuses an existing `jobmate-profile-certificates` bucket so it cannot silently change its limits or visibility. Existing resume and logo bucket names/path patterns were confirmed from code and migrations.

No Shared database connection was used. The export is a snapshot, not proof of the current live schema. Bucket rows are Storage data, not schema, and therefore are not established by that export. The exact existing logo bucket contract is `jobmate-company-logos`, private, 2 MiB maximum and JPG/PNG/WebP, as used by the current Company upload/review code. Confirm its live Shared row with `supabase/diagnostics/company_logo_upload_inspection.sql`; rerun the read-only baseline check against an approved isolated clone before applying any candidate.

## Existing vs proposed

| Area | Existing canonical data | Prepared addition / rule |
|---|---|---|
| Job Seeker basic profile | `users` for name/contact/avatar; `job_seeker_profiles` for older location/preferences/free-text skills/availability | Add `headline`, `bio`, nullable `updated_at`; secure own-profile RPC writes only these columns. Keep old free-text fields unchanged. New normalized Skills and weekly time slots are canonical for structured data; no automatic migration from ambiguous free text. |
| Job Seeker resume | `personal_resumes` and existing private upload/list/save RPCs | Keep resume as a separate document artifact. Do not copy its contents into Profile Education/Experience. |
| Job Seeker repeating profile data | None found in export | New Skills, Certifications, Education, Work Experiences, Languages, Availability tables. Owner/active Job Seeker RLS; Employer reads use the application-scoped RPC. Weekly Availability uses ISO weekdays (Monday=1), one `Asia/Kuala_Lumpur` timezone, half-open ranges and a GiST exclusion constraint; overnight/overlapping slots are rejected and adjacent slots are allowed. |
| Employer personal profile | `employer_profiles` contains Company-like legacy fields; company identity is `company_memberships` | Add `bio`, `job_title`, `department`, `professional_experience`, nullable `updated_at`. Secure RPC writes only new personal columns. Do not use or update duplicated legacy Company-like fields. |
| Company profile | `companies.company_description`, `industry`, `logo_storage_path`; owner relationship through `company_memberships` | Reuse existing fields, review RPCs and logo workflow. Add Company Specialties and Company Certifications. New writes require an active Employer and current membership; public reads are exposed only for verified Companies to active Job Seekers. |
| Certification evidence | No profile certificate tables/bucket found | New private `jobmate-profile-certificates` bucket (5 MiB, PDF/JPEG/PNG/WebP); secure RPC derives metadata from Storage. Read RPCs expose metadata but never document paths or document access. Metadata is labelled self-declared or Company-provided and not independently verified. |

## ERD

```mermaid
erDiagram
  USERS ||--o| JOB_SEEKER_PROFILES : "existing + headline/bio"
  USERS ||--o| EMPLOYER_PROFILES : "existing + personal fields"
  USERS ||--o{ PERSONAL_RESUMES : "existing resume files"
  USERS ||--o{ JOB_SEEKER_SKILLS : owns
  USERS ||--o{ JOB_SEEKER_CERTIFICATIONS : owns
  USERS ||--o{ JOB_SEEKER_EDUCATION : owns
  USERS ||--o{ JOB_SEEKER_WORK_EXPERIENCES : owns
  USERS ||--o{ JOB_SEEKER_LANGUAGES : owns
  USERS ||--o{ JOB_SEEKER_AVAILABILITY : owns
  JOB_APPLICATIONS }o--|| JOB_POSTINGS : scopes
  JOB_POSTINGS }o--|| COMPANIES : managed_by
  JOB_APPLICATIONS }o--|| USERS : applicant
  COMPANIES ||--o{ COMPANY_MEMBERSHIPS : "existing membership"
  USERS ||--o{ COMPANY_MEMBERSHIPS : "existing membership"
  COMPANIES ||--o{ COMPANY_SPECIALTIES : owns
  COMPANIES ||--o{ COMPANY_CERTIFICATIONS : owns
  JOB_SEEKER_CERTIFICATIONS }o..o| STORAGE_OBJECTS : "private attachment path"
  COMPANY_CERTIFICATIONS }o..o| STORAGE_OBJECTS : "private attachment path"
  COMPANIES {
    uuid company_id PK
    varchar company_name
    text company_description
    varchar industry
    text logo_storage_path
  }
  COMPANY_MEMBERSHIPS {
    uuid user_id PK,FK
    uuid company_id PK,FK
    text member_role
  }
  JOB_SEEKER_PROFILES {
    uuid user_id PK,FK
    varchar headline "new"
    text bio "new"
    text skills "legacy retained"
    text availability "legacy retained"
  }
  EMPLOYER_PROFILES {
    uuid user_id PK,FK
    text bio "new"
    varchar job_title "new"
    varchar department "new"
    text professional_experience "new"
    text company_description "legacy retained, not canonical"
  }
```

- `supabase/patches/profile_schema_extension_local.sql` — transactional, additive Local candidate. It refuses a mismatched baseline, object collisions, and a missing `btree_gist` or Company logo baseline. It does not backfill existing user data and is **not executed**.
- `supabase/diagnostics/profile_schema_extension_local_logo_bucket_setup.sql` — optional Local Docker-only setup for a missing `storage.buckets` row. It uses the existing Company logo bucket ID, requires a session confirmation GUC, creates only the private bucket row with the established upload limits, and refuses a conflicting existing configuration. It does not create or modify Storage policies or touch files. It is **not executed**.
- `supabase/diagnostics/profile_schema_extension_test.sql` — pure-SQL rollback-only test. It creates random synthetic Auth users, Companies, memberships, Jobs and an Application inside `BEGIN`; final `ROLLBACK` removes all fixtures and profile changes. It checks owner writes, availability overlap/adjacency/duplicate/day/timezone/overnight rules, application-scoped Employer access, unrelated/non-Employer and missing-Application denial, Job Seeker Company reads and unverified-Company denial, direct-table isolation, certificate metadata labels/path omission, RPC security, RLS and legacy text preservation. It is **not executed**.

The regression requires Supabase Auth tables and a Local database administrator. It contains only SQL statements and may be run as one complete script in the Local SQL Editor or through psql. Do not paste it into Shared. If Local is missing the logo bucket, first run the optional setup through the explicitly named Docker container; the setup itself refuses to run without the session confirmation. Then inspect `storage.buckets` and Company-logo Storage policies before installing the Profile candidate. Exact Windows PowerShell commands:

```powershell
Get-Content -Raw 'supabase/patches/profile_schema_extension_local.sql' | docker exec -i supabase_db_jobmate-phase3d-local psql -X -v ON_ERROR_STOP=1 -U postgres -d postgres
if ($LASTEXITCODE -ne 0) { throw 'Profile patch failed; stop and inspect.' }
Get-Content -Raw 'supabase/diagnostics/profile_schema_extension_test.sql' | docker exec -i supabase_db_jobmate-phase3d-local psql -X -v ON_ERROR_STOP=1 -U postgres -d postgres
if ($LASTEXITCODE -ne 0) { throw 'Profile regression failed; stop and inspect.' }
```

## Security and regression plan

1. Validate the candidate against an isolated current Local schema; the Shared schema export is dated 2026-11-09 and may be stale.
2. Verify new table RLS, least-privilege grants, and `postgres` ownership, `SECURITY DEFINER`, empty `search_path`, authenticated-only execution and anon/PUBLIC denial for the six profile RPCs.
3. Use real authenticated clients to verify only an Employer currently managing the Company of an existing Application can call `get_applicant_profile_for_company(uuid)`. Test unrelated/former members, non-Employer callers and missing Applications.
4. Verify only active Job Seekers can call `get_public_company_profile_v1(uuid)`, unverified Companies are unavailable, only the current approved Company logo is readable, and no certificate document path or download access is exposed.
5. The SQL test checks metadata and policy catalog contracts but does not upload actual Storage objects; run real-client Storage tests for private certificate denial and approved logo retrieval.
6. Test date ordering, duplicate Skill/Language/Specialty rejection, adjacent/different-day Availability, overlap exclusion (including concurrent inserts), fixed `Asia/Kuala_Lumpur`, and overnight rejection.
7. Confirm legacy free-text profile values, resume rows/RPCs, Company description/industry/logo and Company review behavior remain unchanged.
8. Test account/Company deletion in a disposable database. Relational records cascade; Storage objects do not. A privileged retention cleanup is required if certificate rows/accounts can be hard-deleted.

The regression is not a substitute for real-JWT and Storage integration tests. No SQL execution, Shared deployment, schema clone, or Flutter UI integration is claimed.

## Flutter work required afterward

- Add typed profile models/gateways for normalized Job Seeker and Employer records; use the four save RPCs plus `get_applicant_profile_for_company(uuid)` and `get_public_company_profile_v1(uuid)`.
- Extend Profile/Edit Profile UI for headline/about, Employer personal fields, structured Skills/Certificates/Education/Experience/Languages/weekly Availability, and Company Specialty/Certification management.
- Keep `ResumePage` separate. Certificate documents remain private; metadata is labelled self-declared or Company-provided and not independently verified.
- Continue using `company_memberships` for Employer affiliation and preserve existing Company review/logo approval flows.

## Remaining gates

- Confirm that the current live `can_manage_company_jobs(uuid)` implementation still requires an active Employer with owner/employer membership in a verified Company.
- Run the SQL patch and rollback regression on an isolated Local schema, then perform real-client authorization and Storage tests. Docker/psql was unavailable during source preparation; none of these checks is claimed as passed.
- Decide and implement a privileged Storage retention cleanup before enabling hard deletion of certificate rows/accounts.
