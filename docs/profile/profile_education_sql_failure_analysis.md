# Profile Education SQL Failure Analysis

**Status:** Coordinated static review and correction, 2026-11-14. No SQL was executed and no database was changed. PostgreSQL runtime validation remains outstanding.

## Evidence and root causes

The supplied database audit says PostgreSQL 17.11, the base Education columns and existing controls match, `is_current` and its CHECK are absent, Education has zero rows, the Applicant RPC still has MD5 `dd8d99b3098a4ba5799f6ccc0c0a8924`, and database owner/security settings match the reviewed contract. `current_database() = postgres` does not identify Local versus Shared; verify the Dashboard Project Ref before any SQL execution.

1. **Missing `is_current`:** a real schema difference. The checked-in base Profile Extension does not define the column and no historical migration adds it. The standalone Education delta is additive, uses `boolean NOT NULL DEFAULT false`, adds `CHECK (NOT is_current OR completed_on IS NULL)`, and does not update rows or infer status from a NULL completion date.
2. **Index/trigger preservation failure:** a confirmed assertion defect. PostgreSQL rendered the trigger target without optional `public.` qualification while the expected string required it. The corrected comparison normalizes only this relation qualifier and retains comparison of the complete trigger definition, enabled state and function. Index checks use catalog shape rather than relying on formatting alone.
3. **Current-study CHECK postflight failure:** the exact failed predicate remains unconfirmed. The previous postflight compared `pg_get_constraintdef` text exactly, which is formatting-sensitive. The target column and constraint were reported absent after the failed attempt, so the error does not prove which check failed or that DDL persisted. The corrected preflight/postflight check table identity, name, CHECK type, validation and exact referenced columns; the rollback-only regression exercises the truth table.
4. **SQL Editor audit syntax error:** the row-distribution expression had unnecessary scalar-subquery nesting around `query_to_xml`. It now calls `pg_catalog.query_to_xml(...)` directly inside `coalesce`, avoiding the reported CASE/END parenthesis error.

## Coordinated assertion review

- Schema delta: strict base column contract; target-object absence; expected original date CHECK identity/dependencies; original constraints; RLS; authenticated CRUD and absent anon CRUD; owner policy names/commands/roles; structurally validated Education ordering and primary-key indexes; enabled touch trigger. Failures include actual catalog details where useful.
- Schema regression: remains one rollback-only `DO` block with synthetic Auth users created through the existing signup trigger. It simulates the DDL in a subtransaction and tests legacy/default false, current true/null end date, completed false/date, rejects NULL flag, current with completion date, and completion before start. It checks authenticated owner access and cross-owner protections, and verifies original index/trigger identity without weakening the checks.
- Applicant RPC delta: requires the field contract and the named, validated CHECK with exact column dependencies; retains accepted original body fingerprints and verifies owner, PL/pgSQL, STABLE, SECURITY DEFINER, empty search_path, exact intended ACL and no anon/service_role execution. Its function change only adds Education `is_current` to the authorized JSON projection; existing authorization and certificate path privacy remain in source.
- Applicant RPC regression: reviewed the existing positive/negative authorization, JSON contract, current-study field, private certificate path exclusion and rollback sentinel. No change was justified in that file.
- Full environment audit: read-only; aggregate row counts only. It reports column, constraint/expression, index, trigger, policy/grant and RPC facts without exposing Education record data.

Catalog name/dependency checks alone do not prove a CHECK's complete boolean semantics. The regression supplies the behavioral evidence, but must execute successfully on PostgreSQL before deployment. Trigger/function body fingerprints are intentional drift guards and remain formatting/source sensitive where the contract requires exact reviewed source.

## Files changed

- `supabase/patches/profile_job_seeker_education_is_current_schema_delta.sql`
- `supabase/diagnostics/profile_job_seeker_education_is_current_schema_delta_test.sql`
- `supabase/patches/profile_applicant_education_current_read_delta.sql`
- `supabase/diagnostics/profile_education_full_environment_audit.sql`
- `docs/profile/profile_education_sql_failure_analysis.md`

No historical migration, Shared object, Flutter source, or production data was changed.

## Execution order after review

1. Confirm isolated Local Supabase Project Ref/identity; do not rely on database name.
2. Run the rollback-only Education schema regression before installation.
3. Apply the standalone Education schema delta once.
4. Run the read-only full Education environment audit as postflight.
5. Apply the Applicant Education read RPC delta only when its strict preconditions match.
6. Run the rollback-only Applicant RPC authorization regression.
7. Run final read-only RPC/security verification.

Do not rerun the original Profile Extension or combined certificate/reconciliation patches that also add `is_current`. No Shared deployment is authorized by this preparation.

## Verification status and remaining risk

The requested PostgreSQL 17.11 SQL Editor error was addressed by simplifying the XML expression. This shell has no `psql`, `pg_format`, Supabase CLI, Docker, Python executable, or available PostgreSQL parser/server, so parser/runtime execution was not possible. No SQL file has a claimed runtime PASS. Run the complete files, not selected fragments, against the explicitly identified isolated Local database first. Auth trigger transitive side effects and Dashboard transaction/session behavior still require runtime confirmation.
