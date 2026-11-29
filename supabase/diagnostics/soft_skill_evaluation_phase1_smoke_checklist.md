# Soft Skill Evaluation Phase 1 — Local Smoke Checklist

Run only against disposable Local Supabase or an isolated project. Do not use
Shared Supabase for the rollback-only functional test.

## Prerequisites

- The local database has the reviewed JobMate baseline and Module 4 Work
  Assignment/Verification objects.
- Create three dedicated Auth users through local signup:
  `soft-skill-employer@example.invalid`,
  `soft-skill-seeker@example.invalid`, and
  `soft-skill-unrelated@example.invalid`.
- Their `public.users` profiles must be active, with Employer, Job Seeker, and
  any active role respectively.
- Through the normal JobMate workflows, create an assignment by the synthetic
  Employer for the synthetic Job Seeker, record the required attendance and
  evidence, and verify it. It must be `completed`, `verified`, and have a
  non-null `verified_at`; neither direction may already have an evaluation.

The patch treats `work_assignments.created_by` as the Employer participant and
`worker_id` as the Job Seeker participant. Confirm with the Module 4 owner that
the creator is the intended evaluating Employer identity; the local schema
records assignment creator, not a separate shift supervisor.

## Local execution sequence

1. Review the SQL patch and its preflight. It creates only the evaluation skill
   library, evaluation and rating tables, and three RPCs; it does not alter
   Module 4, Payment, or Dispute objects.
2. Apply `supabase/patches/soft_skill_evaluations_phase1.sql` once to the
   disposable local database. It is a standalone candidate patch, not an active
   migration and not for the shared project.
3. Run the rollback-only SQL test from PowerShell:

   ```powershell
   Get-Content -Raw .\supabase\diagnostics\soft_skill_evaluation_phase1_test.sql |
     docker exec -i supabase_db_jobmate-phase3d-local psql -v ON_ERROR_STOP=1 -U postgres -d postgres
   ```

   Expect the success notice and final `ROLLBACK`. The SQL test changes a
   synthetic assignment inside its transaction to assert rejection before
   verification, then restores the row before further assertions; rollback
   leaves that assignment unchanged.
4. Run the focused Flutter test and analyzer from the repository root:

   ```powershell
   flutter test --no-pub test\soft_skill_evaluation_page_test.dart
   flutter analyze lib\features\evaluations lib\main.dart lib\shared\navigation\app_routes.dart lib\shared\navigation\workspace_destinations.dart
   ```

5. Sign in locally as the synthetic Employer and Job Seeker. Confirm their
   Evaluations navigation opens the respective lists, each sees the same
   eligible assignment in the appropriate direction, an evaluation is marked
   Already evaluated after submission, and a received review remains hidden
   until that account also submits. Check that Not Observed is displayed as such
   and excluded from the Core average/count.

## Expected scope and limits

- Candidate eligibility and submission authorization are enforced by the RPCs,
  not by hiding buttons. Direct table grants are revoked; the client uses only
  authenticated RPCs.
- Recommendations are generic because the current Job Posting schema has no
  controlled Job Category. `department` is not treated as a category.
- Blind visibility is implemented as “release after both parties submit”; no
  deadline release is implemented.
- Evaluation disputes and company/worker reputation aggregates are not wired
  in Phase 1. The current dispute contract has no evaluation target, and no
  Trust Score formula is introduced.
- This checklist does not establish that the local patch or Flutter tests have
  passed. Record actual command results when run. Never infer Shared Supabase
  deployment from local results.
