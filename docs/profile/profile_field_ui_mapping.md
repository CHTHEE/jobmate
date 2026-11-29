# JobMate Profile Field-to-UI Mapping

Audit date: 2026-11-14. This is a source-and-test audit, not a live Supabase
catalog query. The request states that the Profile extension and the two read
RPCs are installed in Shared; this checkout also contains Local-only base
patches and a Shared reconciliation candidate. Their presence in Git is not
independent evidence of the current remote definitions. Database execution,
live grants, current RLS/policy composition, Storage access and persisted
round-trips are therefore marked **NOT VERIFIED** unless explicitly covered by
the supplied runtime evidence.

## Status key

- **PASS**: source mapping and meaningful automated presentation/contract test
  exist. It does not imply a live backend authorization test.
- **PARTIAL**: code exists but an important display, database, integration or
  runtime property is missing/unverified.
- **MISSING**: intended behavior is absent from the inspected Flutter source.
- **MISMATCH**: checked-in SQL projection and Flutter expectation/data need do
  not match.
- **NOT VERIFIED**: repository evidence cannot establish the current deployed
  behavior.
- **NOT APPLICABLE**: system-owned, relationship, private or intentionally
  hidden from ordinary profile UI.

## Job Seeker account and profile

| Database field | Type / semantics from source | Flutter model / source | UI and access | Read/write path | Tests / status |
|---|---|---|---|---|---|
| `users.user_id` | UUID identity | `ProfilePage` current Auth user ID | Not shown as editable; passed as profile owner | Own-user query/update; extension repository rechecks current Auth ID | Context-switch widget coverage; live RLS NOT VERIFIED. NOT APPLICABLE |
| `users.name` | Existing account display name | `ProfilePage` `_nameController` / `_savedName` | Personal Profile editable for active account | Direct update filtered by `user_id`, then selected returned row | Account Profile tests are outside this focused profile-section matrix; live grant/RLS NOT VERIFIED. PARTIAL |
| `users.phone_num` | Nullable contact | `ProfilePage` `_phoneController` | Editable; blank normalized to null | Direct own-row update | Same caveat as name. PARTIAL |
| `users.email` | Auth identity email | `_email` from Auth user | Display-only | Supabase Auth; no profile table write | No direct field-specific test identified. PARTIAL |
| `users.profile_image_url` | Existing image URL | `ProfilePage._avatarUrl` | Profile photo shown/uploaded | Upload to `jobmate-avatars`, `getPublicUrl(path)`, direct own-row update | No actual Storage-policy test in Flutter. Bucket visibility and grants require diagnostic. NOT VERIFIED |
| `users.role`, `status`, `verification_status` | Authorization/system workflow state | `_role`, `_accountStatus`, `_verificationStatus` | Display only; active status gates edit | Read from own `users` row; no ordinary profile writes | UI status behavior is present; live authorization/RLS NOT VERIFIED. PARTIAL |
| `users.created_at`, `updated_at` | System timestamps | parsed to `_createdAt` / `_updatedAt` | Display-only metadata | Read/update result | Not user editable. PARTIAL |
| `job_seeker_profiles.headline` | `varchar(160)`, nullable | `about` row map | “About me” editor | `save_my_job_seeker_profile(p_headline,p_bio)`; own-profile table read | Edit/save/failure tests and SQL RPC parameter definition exist. Flutter tests use fake repository. PASS (client contract); backend runtime NOT VERIFIED |
| `job_seeker_profiles.bio` | `text`, nullable, max 4000 | `about` row map | “About me” editor | Same authorized RPC | Same evidence. PASS (client contract); backend runtime NOT VERIFIED |
| `job_seeker_profiles.skills` | Legacy free-text | Not mapped to structured list | Hidden from normalized Skills editor; preserved by narrow save RPC | Existing legacy value is not overwritten by the new save RPC | SQL regression asserts preservation. NOT APPLICABLE to structured editor |
| `job_seeker_profiles.availability` | Legacy free-text | Not mapped to weekly slot editor | Hidden from normalized availability | Preserved; new records use child table | SQL regression asserts preservation. NOT APPLICABLE |
| `job_seeker_profiles.location_text`, `preferred_categories` | Legacy fields | No corresponding control in extension sections | Not surfaced in these sections | No mapping inspected in this module | Whether product still intends these legacy fields is not established. NOT VERIFIED |

## Job Seeker structured records

All structured rows are keyed to `user_id`. The extension SQL defines owner-only
RLS for the Job Seeker CRUD tables, active Job Seeker role checks, row constraints
and update triggers. Flutter reads the current owner's rows and direct CRUD is
filtered by the requested `user_id`; repository methods recheck the current
session before and after network work. These are source facts, not current
Shared policy verification.

| Table / columns | Flutter representation and UI | Save/read/delete path | Automated coverage / status |
|---|---|---|---|
| `job_seeker_skills`: `skill_id`, `user_id`, `skill_name varchar(100)`, nullable `proficiency` (`beginner/intermediate/advanced/expert`), timestamps | Skills card, name and proficiency editor | Direct SELECT/INSERT/UPDATE/DELETE through `SupabaseJobSeekerProfileRepository`; unique normalized name index in SQL | Add/edit/remove and empty-state widget tests; fake repository. PASS source coverage; DB runtime NOT VERIFIED |
| `job_seeker_education`: `education_id`, `institution varchar(200)`, nullable `qualification`, `field_of_study`, `started_on`, `completed_on`, `description`, `is_current boolean NOT NULL DEFAULT false`, timestamps | Job Seeker editor; Employer applicant view displays current/not-current/unavailable status from the authorized projection; owner switch suppresses completion date | Direct owner CRUD; constraints require date order and current rows to have no completion date | Current flag/edit display regression added in this audit; fake repository only. PASS source mapping; DB runtime NOT VERIFIED |
| `job_seeker_work_experiences`: `experience_id`, `employer_name`, `job_title`, nullable `location`, dates, `is_current`, description, timestamps | Work Experience editor and cards | Direct owner CRUD; DB rejects `is_current` with nonnull end date and reversed date range | Multiple records and UI coverage; fake repository. PASS source mapping; DB runtime NOT VERIFIED |
| `job_seeker_languages`: `language_id`, `language_name`, required proficiency (`beginner/intermediate/advanced/fluent/native`), timestamps | Languages editor | Direct owner CRUD; case/trim normalized uniqueness in SQL | Add language test; fake repository. PARTIAL (limited field-level validation/save coverage) |
| `job_seeker_availability`: `slot_id`, `iso_weekday` 1–7, `start_time`, `end_time`, fixed `Asia/Kuala_Lumpur`, timestamps | Weekly slot editor; weekday/time displayed | Direct owner CRUD; client overlap precheck plus GiST `[)` exclusion in SQL; equal/earlier end and overnight rejected; adjacency allowed | Unit tests for overlap/adjacent/different weekday; UI stores Malaysia timezone; SQL regression includes DB constraint checks. Flutter fake tests do not verify concurrency or deployed constraint. PARTIAL |
| `job_seeker_certifications`: `certification_id`, name, issuer, dates, `document_storage_path`, MIME/size, timestamps | Certification metadata labeled self-declared/unverified; owner may view private attachment | `save_job_seeker_certification(p_certification_id,p_name,p_issuer,p_issued_on,p_expires_on,p_storage_path)`; delete RPC `delete_my_job_seeker_certification(p_certification_id)`; upload private object and signed URL | Metadata/unverified label and private-path omission on Employer JSON tested; actual upload/download/RLS not exercised in widget tests. PARTIAL |
| `personal_resumes` (existing) | Separate Resume page/flow, not profile Education/Experience | Existing `save_personal_resume` / `list_personal_resumes`, private `jobmate-resumes` bucket | Not reimplemented in Profile sections; resume tests exist elsewhere. Not part of Profile extension editor. PARTIAL for this audit; preserve separate contract |

## Employer personal profile

| Database field | Type / semantics | Flutter model / UI | Read/write path | Tests / status |
|---|---|---|---|---|
| `employer_profiles.bio` | Nullable text, max 4000 | `EmployerProfileData.bio`, Profile page Employer section | own-row `SELECT`; `save_my_employer_profile(p_bio,...)` derives caller using `auth.uid()` | row map, parameter map, edit/save/refresh, failure, authorization and missing-extension tests. PASS client contract; backend runtime NOT VERIFIED |
| `employer_profiles.job_title` | Nullable varchar(120) | `jobTitle` | same | Same tests. PASS client contract |
| `employer_profiles.department` | Nullable varchar(120) | `department` | same | Same tests. PASS client contract |
| `employer_profiles.professional_experience` | Nullable text, max 4000 | `professionalExperience` | same | Same tests. PASS client contract |
| Legacy Employer fields `company_name`, `company_description`, `industry`, `location`, coordinates | Existing Company-like duplicated fields | Intentionally not used for the new personal Employer section | Save RPC changes only the four personal extension fields | SQL source narrows update columns; legacy preservation is in SQL regression. NOT APPLICABLE |
| `company_memberships` | User-to-Company relationship and member role | Company context / membership selector outside Employer personal form | Existing membership/profile context flow; never copied into personal fields | Profile context tests exist separately; current live membership rules NOT VERIFIED. NOT APPLICABLE to the four personal edits |

## Company profile

| Database field | Type / semantics from source | Flutter UI / source | Read/write path | Tests / status |
|---|---|---|---|---|
| `companies.company_id` | UUID key | Create Company page selected Company context; not an editable field | Read via current membership context | Context routing covered elsewhere; live policy NOT VERIFIED. NOT APPLICABLE |
| `companies.company_name` | Existing required name | Company information card; create/resubmit form | Load via selected Company; `submit_company_for_review_v2(p_company_name,...)` on submission/resubmission | Read/save request source; profile section tests do not exercise core form persistence. PARTIAL |
| `companies.company_description` | Existing text | Display and create/resubmit form | Same review submission RPC/workflow | Not exercised by `company_profile_sections_test.dart`; Company workflow tests may cover some request flow. PARTIAL |
| `companies.industry`, `location` | Existing nullable display values | Display and create/resubmit form; Public Company dialog includes both | Read from selected Company; submitted through review RPC; public read RPC projection | Public dialog fake test checks Industry and Location. Core persistence is not live verified. PARTIAL |
| `companies.registration_number`, `established_year`, `website_url`, `contact_email`, `contact_phone` | Existing Company data | Company information card / submission form | `submit_company_for_review_v2` request parameters | Source uses corresponding `p_*` names; no Profile section repository test for complete re-open persistence. PARTIAL |
| `companies.verification_status` | Review-controlled, not user-set | Status chips and verification instructions | Existing review workflow; no Profile RPC writes it | No bypass found in inspected form. Live workflow NOT VERIFIED. NOT APPLICABLE as user-editable field |
| `companies.logo_storage_path` | Approved current-logo pointer; private bucket in source | Company profile hero and logo editor | `jobmate-company-logos`; uploads proposed path then `submit_company_logo_change`; approval/review controls pointer. Public Company profile uses signed logo URL through approved projection | No Company-logo approval bypass found; fake dialog logo URL test does not verify Storage RLS. PARTIAL |
| `company_specialties.specialty_id`, `company_id`, `specialty` | Company-owned repeated rows; name length/unique rule in SQL | Add/edit/delete specialties | Direct table CRUD scoped by `company_id`; code verifies selected insert/update/delete returned a row and surfaces stale/permission errors | Widget tests cover add/edit/duplicate/delete and zero-row/permission failures. PASS source and fake behavior; RLS runtime NOT VERIFIED |
| `company_certifications` metadata and document fields | Company-owned certification metadata and private document metadata | Add/edit/delete; document open action | Save `save_company_certification(p_company_id,p_certification_id,p_name,p_issuer,p_issued_on,p_expires_on,p_storage_path)`; delete `delete_company_certification_v1(p_company_id,p_certification_id)`; private bucket signed URL | Widget tests cover metadata/date/unverified label and metadata deletion; no real upload or signed download. PARTIAL |
| `company_memberships.member_role` | Existing authorization relationship | Company selector and edit controls enabled only for owner/employer; membership role shown | Existing Company membership reads; SQL helper/RLS/RPC reauthorizes on write | UI tests partly cover context; full current backend contract NOT VERIFIED |

## Read-only profile projections

| RPC contract | Fields returned and UI use | Security from checked-in source | Coverage / status |
|---|---|---|---|
| `get_applicant_profile_for_company(p_application_id uuid)` | Application ID plus profile headline/bio, skills, education, work experience, languages, weekly availability, certifications | Derives applicant and Company from Application → Job; calls `can_manage_company_jobs(company_id)`; active Job Seeker check; no client-supplied user/Company IDs; certificates return `document_attached`, not path | Applicant dialog tests exercise selected application, content, empty/error/retry and unauthorized response through fake repository; SQL rollback regression checks real DB contract in source. Runtime RPC not run in this audit. PARTIAL |
| `get_public_company_profile_v1(p_company_id uuid)` | Verified Company name/description/industry/location/logo pointer, specialties and certification metadata | Active Job Seeker check; verified Company filter; excludes certificate paths; logo obtained through authorized signed URL flow | Company dialog test checks visible profile and private-path non-disclosure with fake repository. PARTIAL |

**Confirmed source mismatch:** Education `is_current` exists in the owner table and the Job Seeker UI. It is omitted from the checked-in applicant RPC projection. The Employer Applicant UI now renders the field only when supplied, showing an explicit unavailable state for null/missing values without inferring from dates. A guarded, versioned SQL delta and rollback-only regression update are prepared but have not been executed or deployed; current live data and authorization remain unverified.

## Explicitly excluded from ordinary profile UI

Private document paths, signed URLs, Auth IDs/secrets, administrative audit data,
Company review internals, raw verification documents, database ownership fields,
and self-declared certifications presented as verified reputation are not
ordinary profile fields. Their omission is intentional. `document_attached` is
a boolean projection; it does not grant an Employer or Job Seeker access to
another account's certificate document.
