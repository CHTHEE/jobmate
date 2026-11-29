# Phase A–C isolated Shared-schema rehearsal

## Prepared artifacts

- `phase_abc_shared_rehearsal.ps1` targets only an explicitly named local Supabase PostgreSQL Docker container whose project slug ends in `-rehearsal` or `-isolated`. It requires a local Windows Docker named-pipe context, a completed baseline attestation, and a strict read-only baseline contract check before executing SQL.
- `phase_abc_shared_rehearsal_preflight.sql` verifies the reviewed baseline fingerprints and checks that Phase A–C objects are absent.
- `phase_a_status_read_postflight.sql` checks Status RPC ownership, SECURITY DEFINER, empty `search_path`, and authenticated-only execution.
- `phase_abc_shared_rehearsal_manifest.json` pins the exact four deployment patch paths and SHA-256 values. The runner refuses changed patch files.
- The runner executes the Phase B and Phase C security postflight SQL files and compares legacy Shift Evaluation row counts before and after.

These artifacts are prepared only. No clone was created, no backup was inspected, and no rehearsal SQL was executed.

## Baseline attestation

Copy `phase_abc_shared_rehearsal_attestation.template.json` to a separate operator-controlled JSON file. Fill it only after the reviewed Shared read-only preflight has been checked and an isolated database has been created from the corresponding reviewed schema baseline. The runner verifies the review status, references, timestamp, project slug and container name; the operator remains responsible for the truth of those attestations. Do not use a production URL, Shared project, or unverified database copy.

The runner does not require owner approvals or backup evidence to rehearse against an isolated clone. Those remain required release gates before Shared deployment.

## Rehearsal command

From the repository root, after setting up and confirming the isolated Supabase clone and completing the attestation:

```powershell
.\supabase\diagnostics\phase_abc_shared_rehearsal.ps1 `
  -ProjectSlug 'jobmate-shared-rehearsal' `
  -AttestationPath 'C:\path\to\phase_abc_shared_rehearsal_attestation.json' `
  -ConfirmTarget 'I CONFIRM ISOLATED REHEARSAL ONLY'
```

Expected target container name: `supabase_db_jobmate-shared-rehearsal`.

`[PASS]` for the final line means all four patches and the configured postflights completed on the isolated target and legacy Shift Evaluation row counts were unchanged. Any `[FAIL]`, nonzero process exit, timeout, or interrupted session means STOP. Each patch commits independently, so inspect the target state before any further action; never rerun automatically.

## Change impact review for module owners

**Work Assignment owner:** Phase A replaces the existing duplicate-shift guard after exact fingerprint checks; adds application-row locking and closure guards to assignment changes; adds cancellation audit columns and cancellation RPCs; blocks new reservations/assignments after closure; preserves idempotent lookup for existing requests. Review lock ordering, direct insert/update coverage, reservation races, cancellation semantics, and request history.

**Dispute owner:** Phase A adds a `BEFORE INSERT` trigger that locks the related Application so dispute submission and closure serialize. Review both application-linked and assignment-linked disputes, the blocking statuses, existing submission RPC behavior, and the expected winner in concurrent closure/submission.

Local concurrency results are not owner approval.

## Backup and restore evidence required before Shared deployment

- Identify the Shared backup/snapshot or point-in-time recovery window and record its timestamp/reference.
- Verify it covers the database objects and data affected by all four patches.
- Restore it to an isolated project and confirm application login and baseline schema/data checks work.
- Record the restore operator, duration, validation results, and recovery decision owner.
- Define the incident trigger and whether recovery means full restore or a reviewed forward-fix; Phase A–C may contain live closure/evaluation data after use, so dropping objects is not a safe generic rollback.
- Keep a pre-deployment snapshot and the exact SQL manifest with the release record.

No backup or restore evidence is included with these prepared artifacts.
