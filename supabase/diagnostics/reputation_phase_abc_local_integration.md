# Phase A/B/C authenticated Local integration test

## What it checks

`test/reputation_phase_abc_local_integration_test.dart` uses real Auth sign-ins
and the existing Flutter gateways. It checks an eligible Employer closing a
synthetic Hired Application; an ineligible Application failing closure; current
Company authorization; Employer-to-Worker evaluation; hidden feedback before the
reciprocal submission; Job Seeker-to-Company evaluation; duplicate and outsider
denials; authenticated Assignment history; insufficient-data summaries; and
the final Worker and Company Reputation aggregates. It also checks that the
legacy Shift-Based Evaluation RPCs still exist before fixture setup.

Before reciprocity, the recipient can receive a history row whose feedback is
masked by the existing RPC. The test asserts `both_parties_submitted=false`,
null comment/average, zero visible Core ratings and an empty ratings array; it
does not require the history row itself to be absent.

The test changes no feature screen, business RPC, migration or production
schema. It does not run Attendance, evidence upload or verification flows; a
completed+verified Assignment is inserted only as a synthetic fixture, as in
the existing rollback-only Phase A/B/C SQL regressions.

## Target and readiness requirements

The test is skipped by default. The only supported execution path is
`run_reputation_phase_abc_local_integration.ps1`. It requires:

- A separately configured Supabase Local project directory outside this repo.
- A fresh `project_id` exactly matching
  `jobmate-phaseabc-XXXXXXXX-isolated` (eight lowercase letters/digits).
- A running PostgreSQL container named `supabase_db_<project_id>` under a local
  Windows Docker named-pipe context.
- A loopback `API_URL` from `supabase status --output env`.
- An already installed, reviewed Local Phase A, Status RPC, Phase B and Phase C
  schema. The runner does not apply patches or migrations.
- The read-only readiness gate
  `reputation_phase_abc_local_readiness.sql` must pass. It pins the Phase A/B/C
  candidate function bodies and required baseline RPCs, and checks function
  owners/security/search paths/grants, RLS, evaluation uniqueness, skills and
  trigger relation/function/timing/event contracts. A changed or missing
  object stops before any fixture write.

`current_database() = 'postgres'` is not used as environment proof. Isolation is
established from the project config, exact container identity, local Docker
endpoint and loopback API. The checked-in repo has no `supabase/config.toml`,
and the environment in which these files were prepared had no Docker or
Supabase CLI, so the existing Local schema and Shared-vs-Local identity were not
verified here. An empty Supabase project is not a valid baseline. Prepare the
isolated project from a reviewed schema-only Local baseline and manually install
the reviewed Phase A, Status RPC, Phase B and Phase C candidates before running
the command. Do not restore real Auth users, passwords, or application data.

## Fixture and cleanup model

The runner generates three unique synthetic `@example.invalid` users with
random passwords in process memory through that project's local Auth Admin
endpoint. It verifies the existing Auth provisioning trigger created active
Employer/Job Seeker profiles; it does not insert into `auth.users` or
`public.users` itself. The SQL setup creates one verified synthetic Company,
two published synthetic Jobs through the existing Employer Job RPC, two Hired
Applications, and one completed+verified plus one scheduled Assignment.
No legacy Shift-Based Evaluation rows or RPCs are changed.

These fixture rows, the successful closure audit, and both evaluations commit
because real authenticated clients must read them across requests. The audit
records are immutable, so row-level cleanup is not safe. The runner therefore
requires explicit confirmation that the *entire target Local project's data
volumes will be destroyed*, then calls `supabase stop --no-backup` in `finally`
after any fixture write begins, including test failure. It never does this to
the repo's Local project or a nonconforming slug. A forced process kill, machine
shutdown, or Docker failure can prevent `finally`; if that happens, do not
reuse the project. Verify its exact slug and destroy its dedicated Local
volumes manually before creating a new isolated project. The runner never
automatically retries a patch or test.

## Run sequence

1. Create/restore a separate Local database from a reviewed **schema-only**
   Local baseline; verify the project ID and container name. Do not use Shared
   credentials or a Shared URL.
2. Manually install the reviewed SQL in this order only if that isolated target
   does not already contain the approved contracts:
   `job_engagement_closure_production_candidate_phase_a.sql`,
   `job_engagement_closure_status_read.sql`,
   `soft_skill_evaluations_application_phase_b.sql`,
   `reputation_mvp_phase_c.sql`.
   The runner itself never performs this step.
3. From the repository root, provide the separate project directory and the
   exact destructive-target confirmation:

   ```powershell
   .\supabase\diagnostics\run_reputation_phase_abc_local_integration.ps1 `
     -ProjectDirectory 'C:\path\to\separate\supabase-project' `
     -ConfirmTarget 'I CONFIRM THIS DISPOSABLE LOCAL DATABASE WILL BE DESTROYED'
   ```

4. `[PASS]` for the readiness line and a zero process exit mean the authenticated
   test completed and the dedicated project volumes were removed. `[FAIL]`, a
   nonzero exit, interruption, or `[CLEANUP FAIL]` means stop; inspect the
   printed stage and do not retry automatically. `[CLEANUP FAIL]` means the
   Local test data may still exist and must be removed from that exact disposable
   project before reuse.

Do not run `supabase db push`. Do not set the test gate manually and invoke
`flutter test` directly; the runner is responsible for verifying the isolated
project, providing ephemeral credentials and cleaning up. Running the Flutter
test without the runner's gate skips the integration body and is not a result.

## Current status

Prepared only. No Local SQL, Auth request, test fixture or authenticated
integration test was executed during preparation. Docker and Supabase CLI are
unavailable in the preparation environment; no Shared endpoint was contacted.
The current Local installation, its function fingerprints, and the disposable
cleanup command remain unverified until the operator runs the preflight/runner
in the isolated environment.
