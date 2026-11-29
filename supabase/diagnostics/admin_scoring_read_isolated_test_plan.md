# Admin Scoring read: isolated-only authorization test plan

Do not run this plan against Active or Shared Supabase. Use real dedicated Auth
accounts in an explicitly identified isolated project and real PostgREST/JWT
sessions. Never use `service_role`, simulated JWT claims, or direct private
table reads for API authorization assertions.

## Required fixtures

- Active Administrator with `can_manage_user_accounts = true` only.
- Active Administrator with `can_manage_company_restrictions = true` only.
- Active Administrator with `can_view_internal_trust_scores = true` only.
- Active Administrator with none of the three permissions.
- Inactive Administrator, active Employer, active Job Seeker, and anonymous client.
- One Job Seeker with released reciprocal evaluations, one with no released
  evaluations, one with Trust v2 unavailable, and one with available Trust v2.
- One Company with released reciprocal evaluations and one with none.
- One Trust target whose dispute involves the Trust-reading Administrator's
  employer membership or was submitted by that Administrator, to prove conflict denial.

## Required cases

1. User-management Administrator can call
   `get_admin_job_seeker_reputation_v1(p_target_user_id)` for a Job Seeker and
   receives only the five declared fields. Employer target and unknown UUID fail.
2. Company-management Administrator can call
   `get_admin_company_reputation_v1(p_company_id)` for an existing Company and
   receives only the six declared aggregate fields. Unknown UUID fails.
3. Neither preceding permission grants Internal Trust access. Only the dedicated
   Trust-reader can call `get_admin_job_seeker_internal_trust_v2(p_target_user_id)`.
4. Employer, Job Seeker, inactive Administrator, anonymous client, and Admin
   without the relevant permission are denied for each endpoint.
5. Trust response contains exactly `target_user_id`, `contract_version`,
   `calculation_version`, `state`, `availability`, `trust_score`,
   `missing_factors`, `provisional`, and `certification_state`. Assert no
   factors, evidence, incident/report IDs, appeal data, comments, timestamps,
   or coverage fingerprints occur at any depth.
6. Available Trust score is numeric in `[0,100]`; unavailable score is JSON
   `null`, never zero. `provisional` is true and certification is
   `provisional_not_certified`.
7. Pending appeal, incomplete coverage, correction freshness, and inconclusive
   evidence keep the result unavailable according to the installed v2 helper.
8. The conflicted Trust reader is denied. A different authorized Trust reader
   may read the same target only if no conflict exists.
9. Released-Reputation tests prove unreleased/nonreciprocal evaluations and
   private comments are absent. Zero-history returns the established null/zero
   aggregate semantics rather than fabricated ratings.
10. Attempt direct `SELECT`/RPC access to the private Reputation/Trust helpers
    and the Trust permission-history table as `authenticated`; every attempt
    must fail. Confirm no synthetic records persist after fixture cleanup.

## Catalog gate

Run `admin_scoring_read_postflight.sql` first. A catalog PASS is necessary but
not evidence of JWT authorization or redaction. Record the isolated project ref
outside SQL before running fixtures.
