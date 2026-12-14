# Backend inventory and setup boundaries

The Flutter app requires the existing hosted JobMate Supabase environment. Use its Project URL and publishable client key with authorized accounts. The maintained repository includes SQL, Edge Functions, and deployment references. The supervisor ZIP contains the sources needed for assessment. It does not provision the hosted Auth users, Storage contents, proprietary provider credentials or complete deployment history.

## Retained source

| Path | Role and status |
| --- | --- |
| `supabase/functions/` | All checked-in Edge Function sources and shared modules. Includes administration invitations, Gemini recommendation explanations, place search, private and workforce attachment handlers, and historical scanner-based Chat and Billplz Sandbox integrations. The legacy payment/webhook handlers fail closed pending durable adapters. The current payment simulation uses Supabase RPCs. |
| `supabase/migrations/` | Partial versioned SQL for Auth/registration fixes, profile assets and company policies, admin and company reads, attendance and evidence workflows, assignment idempotency and workplace coordinates, location quotas, and application notifications. Candidate files retain their original names and guards. The directory contains duplicate migration version `20261105000300` and assumes pre-existing objects. |
| `supabase/candidates/`, `supabase/patches/` | Versioned offer, private and workforce chat, mediation, trust, profile compatibility, payment eligibility and reservation recovery source where available. File names alone do not establish deployment. Some files are implementation references or rollback scripts. |
| `supabase/dashboard/`, `supabase/rollback/` | The two place-search Dashboard bundles and quota rollback scripts match the original files from the preserved development stash. Canonical Edge sources remain under `supabase/functions/`. The restored read-only inspections under `supabase/inspections/` document the expected catalog. Recovery of the files establishes provenance, while the offline tests check compatibility. |
| `supabase/diagnostics/`, `supabase/inspections/`, `supabase/tests/` | Selected catalog and postflight checks, authorization and workflow tests, and synthetic fixture source. Some runner scripts can create/delete synthetic records when explicitly enabled. Consult the corresponding procedure before using any runner. |
| `jobmate_phase3d_schema.sql` | Historical schema-only SQL reference with function bodies, constraints, triggers and policies. The file contains Supabase-managed schema definitions and reflects an earlier snapshot. |
| `docs/membership_c3/` | Held Hiring Membership SQL, release blockers and isolated test procedures. The Flutter flag defaults off. |

## Deployment evidence and gaps

- The team's release notes report versioned Employer offers, persisted simulated settlement, private and workforce group chat, and structured dispute finalization with text mediation in the hosted environment. Workplace/attendance features rely on the environment's installed scheduling, verification and evidence contracts. These notes describe prior operator checks. Submission verification did not query the hosted catalog. [Employer offers](employer_offer_snapshot_release.md) · [Workforce chat](workforce_group_chat.md) · [Workplace coordinates](work_assignment_workplace_coordinates_review.md)
- `list_pending_work_assignment_reservations(uuid)` has a guarded candidate. `a2df0819` added the client and read-only diagnostic. Repository documentation places installation behind separate approval and records no hosted execution. The existing cancellation and closure contracts are separate. [Reservation recovery](engagement_reservation_recovery.md)
- Admin workflows, professional profile sharing and Trust policy revisions have mixed deployment status. Consult the affected feature notes and the project owner before treating a candidate as active. [Profile sharing](people_profile_visibility_v1.md) · [Company Internal Trust](company_internal_trust_implementation.md) · [Dispute system records](dispute_system_records_v1.md)
- The client calls the hosted `format-job-description` function, whose source and exact server configuration are unavailable here. Gemini credentials belong in Edge Function secrets. The existing project's SMTP/Auth settings, approved redirect destinations and provider configuration must be supplied by its administrator for hosted features.
- The temporary job-posting employment-type constraint is retained as a [SQL reference](../supabase/candidates/allow_temporary_job_postings_reference.sql) outside the migrations directory. The original local migration remains ignored. The test under `supabase/tests/job_postings_employment_type.sql` checks an already installed constraint in an approved isolated environment.
- A fresh database requires the baseline schema and dependencies from the project owner, reconciled migration versions, and environment-specific Auth, grants, RLS, Storage and Edge Function setup. The package prepared no database backup, migration plan execution or hosted changes.

## Existing project setup

1. Obtain approved access and the client configuration from the project owner. Copy only the two public values to Flutter's `.env`.
2. For invitation email links on a local run, have the project administrator verify the existing sender destination and the exact `http://localhost:3000` callback in Supabase Authentication URL Configuration. Email-code registration and recovery use the in-app entry screens.
3. Review feature-specific deployment notes with the owner before applying any SQL or configuring server secrets. The submission requires no Supabase Dashboard changes to run against the already configured environment.
