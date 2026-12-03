# Employer offer snapshot candidate

The candidate adds one read-only endpoint for employer View Offer. The two private hosted exports were reviewed in place and stay outside the repository. Eight fingerprints were verified against the exported definitions after restoring catalog line endings. The installer also pins the two visibility helper fingerprints supplied after manual review. All ten checks cover the definition, owner, volatility, security definer flag, search path, and exact execution grants without grant options.

The operator confirmed the Shared Supabase installation and supplied installed definition MD5 `49eefd93cb4fc7317c5dc1841895114a`. All seven hosted permission checks passed. The employer and worker saw matching compensation, and exact-version acceptance moved the application to Hired and notified the employer. The installation steps below are a release reference for this deployment.

## Storage and authorization

The hosted offer table uses an application-scoped unique pair of application ID and offer ID. Both current and accepted pointers are nullable UUIDs with validated composite foreign keys to that pair. The accepted pointer has a check tying it to the current pointer. The offer and event tables have RLS, owner-only access and no policies. The original guard functions prohibit offer mutation and protect the application pointers. The installer verifies source column types and nullability, pointer constraints, and the enabled guard trigger links.

The endpoint derives identity from auth.uid() and checks the actual posting's company with the same job-management helper used by list_job_applicants. That helper checks an active employer account, owner or employer membership, and company verification. Both of the hosted posting SELECT visibility predicates also apply. One handles company restrictions and the other handles job moderation. The installer verifies the restrictive SELECT policy bindings and that the predicates execute as security definers with their own search paths, which keeps the helper's effective execution context consistent with calls from the policies. The endpoint does not add a requirement that a company have an active restriction row or that the posting be free of all moderation restrictions. A managing employer can read issued terms while recruitment is restricted if the existing read predicates permit that employer to see the posting. Issuance, revision, and response mutations stay with the existing RPCs.

The lookup reads the selected application's current offer using both keys. It never reads advertised salary. Salary bounds are stored as nullable bigint in MYR sen and serialized as decimal strings with SQL nulls preserved. The response shape stays compatible with the existing Flutter parser. The response contains only the actual status and, for an outstanding versioned offer, the six existing compensation fields. Legacy offers and decided statuses return null compensation. Unauthorized callers and unknown or ineligible applications share a generic denial.

## Dashboard procedure after approval

1. Run the [read-only preflight](../supabase/diagnostics/employer_offer_snapshot_preflight.sql) as the database owner in the intended Supabase SQL Editor. Confirm all ten reviewed fingerprints and security settings against the installer. Check the trigger links and the two restrictive posting SELECT policy bindings.
2. Review the [guarded installer](../supabase/candidates/employer_offer_snapshot_install_candidate.sql). In an approved copy, uncomment its existing SET LOCAL approval line immediately after BEGIN, then run the entire transaction as postgres. No schema mapping or fingerprint substitution is needed. The candidate aborts on reviewed schema, privilege, function or predicate drift. It creates a single function and reloads the PostgREST schema cache.
3. Run the [read-only postflight](../supabase/diagnostics/employer_offer_snapshot_postflight.sql). Confirm the new identity and grants, compare all ten dependency fingerprints and security settings with preflight, and save the installed definition fingerprint for rollback.
4. Run the [read-only role checks](../supabase/tests/employer_offer_snapshot_readonly.sql) with approved QA fixtures. Include authorized and unrelated employers, a job seeker, suspended and unverified accounts, permission denial under each applicable posting read predicate, authorized historical reads that those predicates allow, a legacy offer, and revised and decided offers. Compare exact sen, period, version and issue date with the issued snapshot. The script simulates claims under the authenticated role. Also verify owner, foreign employer, seeker and anonymous cases through the real API before release.
5. In Chrome and on an Android device, verify the dialog and revision flow against those approved fixtures. Check that a posting salary edit leaves the sent terms intact and that acceptance, decline, and withdrawal preserve the existing outcomes.

For an approved rollback, enter the saved fingerprint and enable the approval switch in [the guarded rollback](../supabase/candidates/employer_offer_snapshot_rollback_candidate.sql). Run the whole transaction as postgres. It removes the one matching function without cascade and reloads the PostgREST schema cache. Earlier clients and installations without the endpoint retain the status-only fallback.

## Disposable regression

The [fixture runner](../supabase/tests/run_employer_offer_snapshot_fixture.mjs) consumes the private exports through stdin and uses the existing PGlite package in memory. It reconstructs the nine exported table shapes and constraints and runs the eight original catalog definitions. The two visibility helpers use fixture doubles because their bodies were outside the function export. The runner first checks that the original installer rejects the fixture fingerprints. It then replaces only those two digests in an in-memory copy, verifies that changing either helper's body, owner, security mode, volatility, search path or grants aborts installation, and tests successful installation and rollback. The fixture verifies delegation to each predicate. Signed-in acceptance verifies the actual hosted policy outcomes.

With the private exports available locally, run from the repo in PowerShell:

```powershell
$env:WORKFORCE_PGLITE_PACKAGE = '<existing PGlite package directory>'
$OutputEncoding = [Text.UTF8Encoding]::new($false)
@{
  schema = @(Import-Csv -LiteralPath '<private hosted schema CSV path>')
  functions = @(Import-Csv -LiteralPath '<private hosted functions CSV path>')
} | ConvertTo-Json -Depth 8 -Compress | node supabase/tests/run_employer_offer_snapshot_fixture.mjs
```

No hosted SQL was executed during preparation.
