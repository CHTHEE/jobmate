# Disposable local Payment Handling test stack

Status: procedure prepared only. No Docker command, database command, migration,
or candidate was executed by Codex. Keep `jobmate-phase3d-local` unchanged.

## Why the existing schema cannot be used as-is

The schema-only export is PostgreSQL 17.11 and contains no `COPY` or `INSERT`
sections. It includes the JobMate `public` and `private` schema, but also
Supabase-managed schemas, extension objects, and six Supabase DDL event
triggers. Do not restore the full `jobmate_phase3d_schema.sql` into a fresh
Supabase stack: that would collide with or replace bootstrap objects.

The disposable baseline must restore only JobMate `public`/`private` objects;
it must leave the new stack's `auth`, `storage`, `extensions`, roles and DDL
event triggers intact. After preparing the filtered schema, inspect it before
import. Stop if it still contains `COPY`, `INSERT INTO`, `CREATE EXTENSION`, an
unreviewed `CREATE EVENT TRIGGER`, or managed-schema DDL.

## Create a distinct named Supabase stack (manual; starts containers)

Run these commands in Windows PowerShell only when ready to create the separate
stack. They do not stop, reset or reuse the Phase 3D stack. The npm-invoked CLI
avoids relying on a globally installed Supabase CLI; Node.js 20+ is required.

```powershell
$testRoot = Join-Path $env:TEMP 'jobmate-payment-test-stack'
New-Item -ItemType Directory -Path $testRoot -Force | Out-Null
Push-Location $testRoot
$env:SUPABASE_EXPERIMENTAL_STACK = '1'
npx --yes supabase@2.121.0 init
```

Before starting, inspect `supabase/config.toml` and set `db.major_version = 17`.
Confirm `project_id` is unique and the experimental stack mode was recorded.
Then, as a separate explicit manual action:

```powershell
npx --yes supabase@2.121.0 start --stack payment-test
```

The CLI may print local keys. Keep its output private; never paste keys or
credentials into a report. Discover the new database container without
printing secrets:

```powershell
docker ps --format '{{.Names}}' | Select-String 'payment-test'
```

Set `$testDbContainer` to the single new database container name. Stop if the
result is ambiguous or identifies `supabase_db_jobmate-phase3d-local`. Before
any write, enforce that distinction:

```powershell
if ($testDbContainer -eq 'supabase_db_jobmate-phase3d-local') {
  throw 'Refusing to write to the Phase 3D source database.'
}
```

## Export a fresh schema-only application baseline

The checked-in `jobmate_phase3d_schema.sql` is the reviewed schema-only source,
but it is not a filtered restore script. If the running Phase 3D container is
the source of truth, produce a fresh public/private schema-only dump with this
read-only command; it does not dump user or business rows:

```powershell
$rawDump = Join-Path $testRoot 'jobmate-public-private-raw.sql'
$dumpLines = docker exec supabase_db_jobmate-phase3d-local pg_dump `
  -U postgres -d postgres --schema-only --schema=public --schema=private --no-owner
if ($LASTEXITCODE -ne 0) { throw 'Schema-only export failed.' }
[IO.File]::WriteAllText(
  $rawDump,
  (($dumpLines -join "`n") + "`n"),
  [Text.UTF8Encoding]::new($false)
)
```

Inspect before restoring:

```powershell
Select-String -Path $rawDump -Pattern '^(COPY |INSERT INTO |CREATE EXTENSION|CREATE EVENT TRIGGER|CREATE SCHEMA (auth|storage|extensions|vault))'
```

That command must return no rows before import. If it returns any line, stop;
do not try to strip or execute the dump. In particular, the checked-in full
schema export contains six Supabase event triggers and extension declarations,
so it is not itself safe to restore. Build a reviewed derived dump that contains
only JobMate `public`/`private` schema objects and no data, managed schema DDL,
extension DDL, or platform event triggers. Preserve the source dump unchanged.
Remove `CREATE SCHEMA public` only if the derived dump contains it, because the
fresh Supabase stack already owns `public`; retain `CREATE SCHEMA private` only
if that schema is absent on the new stack. Stop if producing this filtered
baseline would require guessing at object dependencies.

Before import, inspect the new stack's catalog for collisions with the
`public`/`private` objects in the derived dump. Do not use the full compatibility
diagnostic yet: its expected dependencies are absent on a blank stack. Import
only after confirming the derived dump contains no rows or managed DDL and its
object list has been reviewed. Copy the reviewed derived SQL into the new
database container and run it with `psql -X -v ON_ERROR_STOP=1 -U postgres -d
postgres`. Never run the restore command against the Phase 3D container. After
the schema import, run `payment_local_baseline_compatibility_readonly.sql` and
resolve every missing object or fingerprint/ACL mismatch before applying the
compatibility patch.

For every local SQL file, copy it to the verified disposable database container
and run the file explicitly. Example for the compatibility patch:

```powershell
$repoRoot = 'C:\Users\LAPTOP\jobmate'
$patchPath = Join-Path $repoRoot 'supabase\diagnostics\payment_local_baseline_compatibility_candidate.sql'
docker cp $patchPath "${testDbContainer}:/tmp/payment_local_compat.sql"
docker exec -e PGAPPNAME=jobmate-payment-test $testDbContainer `
  psql -X -v ON_ERROR_STOP=1 -U postgres -d postgres `
  -f /tmp/payment_local_compat.sql
```

Use the same `docker cp` then `docker exec ... psql -f` pattern for each
candidate and its postflight, changing only the local file/container path. Keep
`PGAPPNAME=jobmate-payment-test` on the compatibility patch connection because
its guard checks `application_name`. The application name is a connection
setting, not a credential. Confirm the container variable before every write;
never paste CLI keys, database passwords, or JWTs into logs or reports.

After the baseline has been imported and the read-only diagnostic has no
unresolved rows, execute only one file at a time in this order. Candidate files
modify the disposable database; each postflight/inspection is catalog-only or
read-only and must complete before continuing:

| Step | File | Effect / gate |
|---|---|---|
| 1 | `supabase/diagnostics/payment_local_baseline_compatibility_candidate.sql` | Local-only compatibility transaction; requires the named application setting. Then rerun `payment_local_baseline_compatibility_readonly.sql`. |
| 2 | `supabase/patches/payment_application_client_privilege_hardening_candidate.sql` | Revokes reviewed direct client table privileges on Applications/history. Then run `supabase/diagnostics/payment_application_client_privilege_postflight.sql`. |
| 3 | `supabase/patches/payment_compensation_offer_v1_candidate.sql` | Installs immutable versioned Offers and exact-version acceptance. Then run `supabase/diagnostics/payment_compensation_offer_postflight.sql`. |
| 4 | `supabase/diagnostics/module4_attendance_lifecycle_read_candidate.sql` | Adds the two lifecycle list wrappers only. Then run `supabase/diagnostics/module4_attendance_lifecycle_read_inspection.sql`. |
| 5 | Generated local-only `20261114000100_attendance_resolution_local_test_only.sql` | Installs Attendance Resolution; generate from the reviewed migration using `prepare_payment_local_attendance_candidate.ps1`. Then run `supabase/diagnostics/module4_attendance_resolution_post_deployment.sql`. |
| 6 | `supabase/patches/payment_fyp_settlement_v1_candidate.sql` | Installs persisted salary proposal/confirmation and `demo_recorded`. Then run `supabase/diagnostics/payment_fyp_settlement_v1_postflight.sql`. |

Do not use the official Attendance Resolution migration for this local test
baseline: its reviewed preflight expects service-role-only access on
`submit_work_evidence` and `verify_work_assignment`, while the current Flutter
QA/submission flow uses authenticated calls to those actor-validating RPCs. The
generated local copy adjusts only those two preflight ACL expectations and
preserves current authenticated behavior. It is not a Shared deployment file.
Stop on any failed or ambiguous result; do not continue to a later step.

## Compatibility and installation order in the disposable stack

1. After schema-only import, run the read-only local baseline diagnostic.
   Confirm the listed Attendance dependencies, exact fingerprints and ACLs.
   Stop on any missing object or mismatch. In particular, verify the
   `list_*_work_assignments()` fingerprints before installing lifecycle readers.
2. Apply
   `payment_local_baseline_compatibility_candidate.sql` to the disposable DB
   only, with the connection `application_name` set to `jobmate-payment-test`.
   It adds the existing reviewed `temporary` Job Posting value and revokes only
   anon EXECUTE on the nine auth-guarded Attendance RPCs. It preserves
   authenticated and service_role access and changes no function body.
3. Apply Application Client Privilege Hardening, then run its postflight.
4. Apply P03 Versioned Offer, then run its postflight.
5. Apply `module4_attendance_lifecycle_read_candidate.sql`, then run
   `module4_attendance_lifecycle_read_inspection.sql`.
6. Run `prepare_payment_local_attendance_candidate.ps1`. Review its manifest,
   then apply only the generated
   `20261114000100_attendance_resolution_local_test_only.sql`. This local copy
   changes just two preflight ACL expectations to retain the authenticated
   `submit_work_evidence` and `verify_work_assignment` calls used by Flutter.
   It changes no grants, function definitions or authorization behavior. Do
   not use this generated copy for Shared deployment.
7. Run the Attendance Resolution postflight.
8. Apply Payment FYP Settlement, then run its postflight.
9. Run isolated rollback-only SQL regressions, then real JWT/PostgREST checks
   using synthetic accounts created only in this disposable stack.

Stop on any failed/uncertain preflight or postflight. The official Attendance
candidate's ACL guard is intentionally left unchanged; the local generator
creates a separate test-only copy because this app's authenticated calls are
part of the test contract.

## Focused Part-time Hourly FYP flow

Use only synthetic local Auth accounts and records. Through the existing UI and
RPCs, create a Job and Application, issue/accept the exact Offer version,
create a Work Assignment, perform check-in/out, submit evidence, and have the
authorized Employer verify it. Close the Engagement through the existing
closure workflow. The Payment page should then read the effective verified
Attendance, calculate bounds, persist an Employer proposal, persist the
Job Seeker's exact confirmation, and allow the Employer to record
`demo_recorded`. Sign out/in as each party and reload to verify persistence.
Do not insert completed Attendance or verification rows directly. No Billplz
request is involved.

Return to the project root when finished:

```powershell
Pop-Location
```
