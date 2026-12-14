# Profile visibility and People Search

Job Seekers and Employers can choose Private or Public in **My Account → Privacy & visibility**. Private is the database default, including for existing accounts without a saved preference. Public profiles can be discovered by signed-in active JobMate users. Administrator accounts and inactive accounts never appear.

Search results contain the profile ID, name, role, headline or job title, and an eligible avatar. A photo appears only when its path matches an owned object in JobMate's existing public avatar bucket. The app reconstructs that URL for its configured project. Changing a profile to Private does not revoke previously known public avatar URLs. Those URLs continue to follow the existing Storage visibility rules.

The dedicated profile includes the compact fields plus these role-specific fields.

| Role | Additional profile fields |
| --- | --- |
| Job Seeker | About Me, skill names and proficiency, education institution, qualification, field of study, dates and current status, work titles, employer names, dates and current status |
| Employer | About Me, department and professional experience |

The Public Profile RPC's published Job Seeker reputation fields are the core average and rated application count. It reuses the existing owner, applicant or Administrator summary when that RPC already authorizes the viewer. An Employer needs an application for that Job Seeker at a company the viewer can manage. An unrelated viewer sees the professional details with a reputation-unavailable message. Company reputation stays in company views.

Dedicated contact fields, resumes, certification documents, payment data, Internal Trust Scores, dispute or report records, and account security data are excluded. About Me and professional experience display the text the owner entered, so owners can review it before making their profile Public. Applicant and Admin workflows continue to use their existing access paths.

The inline search and compact dialog use the same debounced lookup, with up to 12 matches by name or headline. Reopening search fetches fresh results. Public profile pages check the current server projection every time they open. A result already rendered in another user's browser can remain visible until that search is refreshed, but opening the profile after it becomes Private returns no record.

## People Profile Visibility v1 release reference

The owner reports this visibility release is already deployed. The first-install procedure below records the original review sequence.

The live catalog confirmed that `storage.buckets.public` is Boolean, with SQL type `boolean`, internal type `bool` and `is_boolean = true`. The updated checks compare the column's type directly with `pg_catalog.bool`.

The `private` schema uses the default ACL, which resolves live to `{postgres=UC/postgres}`. The checks require `postgres` ownership, reject direct CREATE grants to other grantees, and test effective CREATE across roles, including privileges inherited through membership. The schema owner and trusted PostgreSQL superusers have administrative access. The API roles, including `authenticator`, must lack CREATE.

1. Run [the read-only catalog diagnostic](../supabase/diagnostics/people_profile_visibility_v1_readonly.sql) in the intended project. Expect 44 required `PASS` and six `ABSENT` results. The `storage.buckets.public` detail should show SQL type `boolean` and catalog type `bool`. Four additional checks describe the existing Reputation RPCs and company authorization helper. `OPTIONAL_UNAVAILABLE` means the affected viewer path omits the rating. Stop on any `FAIL` or unexpected installed object.
2. The v1 release artifact (`people_profile_visibility_v1_candidate.sql` is unavailable in this checkout) records the approved install. Its transaction requires `postgres`, reviewed `private` schema ownership, restricted CREATE access and absence of the target objects. In-transaction checks validate the installed functions, permissions, visibility table and index before COMMIT. Stop on any exception.
3. Repeat the diagnostic. Expect 50 required `PASS` plus the four optional Reputation dependency results. Stop on any required check that is missing or failing.
4. Verify with controlled accounts. An active Job Seeker or Employer starts Private and can save and reload either setting. A separate signed-in viewer can find and open the account only while it is Public. After switching it to Private, repeat the search and open the previous URL directly. An anonymous caller, an inactive profile and an Administrator profile must never be discoverable. Confirm that search returns only the compact fields and that the dedicated page keeps professional sections with empty-state copy and excludes sensitive fields.
5. Compare rated Job Seeker profiles with the existing owner, authorized applicant and authorized Admin summaries. Confirm that an unrelated viewer or an Admin without the existing capability sees the reputation-unavailable message. Verify that only eligible published ratings contribute and that an owner with no published evaluations sees “No ratings yet.”

The catalog checks cannot prove real-JWT authorization, cross-account refresh timing or Storage delivery. Until the required RPCs are available, the app keeps People Search and profile visibility unavailable.

## Public Profile portfolio

The profile opens on the authenticated workspace's Dashboard branch at the existing `/people/:userId` URL. The current viewer's navigation stays mounted. Back returns to the previous location when one exists and to the Dashboard on a direct link. Reopening a profile, including returning to a retained profile route, fetches its current authorization and visibility.

The v1 profile RPC remains the source for name, professional details and any rating and rated-application count already authorized for the current viewer. If v2 has yet to be installed, the app falls back to v1 and its existing owner-only Reputation reads. The radar uses observed averages on the established 1–5 scale for Communication, Responsibility, Professionalism and comparable Adaptability and Teamwork scores when present. Three observed criteria are required. Missing scores stay unrated. The public page requests neither evaluation history nor Trust Score data.

### Professional Sharing companion

The privacy settings offer two independent Job Seeker opt-ins. Both are off when no preference exists, including for existing Public profiles. Only the active owner can change their preferences. Turning a profile Private stops public access and keeps the owner's saved choices for a future switch to Public. Turning an option off takes effect on the next server read. A profile already rendered on another device can retain the previously authorized display until it is reopened.

- **Show professional reputation** shares the overall evaluation rating, rated application count and observed radar averages with active signed-in JobMate users. The existing publication authority requires paired evaluations on a closed engagement with no active dispute. The Company Trust eligibility helper filters those published records. The overall rating is the mean of per-application observed core averages. Each radar axis is the mean of observed scores for that criterion. The projection can distinguish no eligible published ratings from an incomplete radar without exposing excluded-evaluation counts.
- **Show employment achievements** shares closed engagements and verified completed shifts. A hired application with a recorded engagement closure contributes one closed engagement. The deployed `(job_id, applicant_id)` uniqueness constraint and closure primary key make this equivalent to counting distinct job IDs for the worker. Closure requires at least one verified completed shift and lets remaining shifts end in audited cancellation or confirmed absence. It can record an engagement that ended early. The response key `completed_jobs` carries this closure count for compatibility. Verified shift totals follow the existing Worker Reputation contract, including ownership, company/job matching, completed and verified status, and active dispute exclusions.

The profile displays zero rated applications when the authorized count is zero. With no eligible published evaluations it shows “No ratings yet.” When eligible published evaluations exist but provide too few observed scores, it shows “Not enough evaluation data to display.” Both states omit the overall rating when no observed core rating exists.

Owners of a Public profile can see both aggregates. Existing owner, employer applicant and Admin authorization continues through the original v1 RPCs. Shared fields omit individual ratings, evaluator identities, comments, application details and Trust scores. The compact People Search response and Storage authorization are unchanged.

1. Run [the catalog diagnostic](../supabase/diagnostics/people_profile_professional_sharing_v1_readonly.sql) in the target project. The current file emits 35 baseline rows. This includes five routine checks, 28 column checks (including `public.evaluation_skill_library.label`), one combined auth/private-schema check, and one closure foreign-key check. Expect all 35 baseline rows `PASS`, four install objects `ABSENT` and one runtime `REVIEW`. A 34-row baseline summary needs to be reconciled against the named rows from this file before installation. The eligibility dependency accepts the reviewed Stage 4 and Company Trust event V3 contracts. Stop on any `FAIL`, unexpected installed object or profile/Reputation fingerprint drift.
2. After separate approval, set `v_deployment_approved` to `true` only in the manual execution copy of the candidate (`people_profile_professional_sharing_v1_candidate.sql` is unavailable in this checkout). Run the complete transaction as `postgres`. The new private table starts empty. The existing Profile Visibility and Reputation installations stay in place.
3. Run the diagnostic again. Expect all baseline and four install object checks `PASS`, with runtime `REVIEW` remaining.
4. Before rolling out the client, verify with controlled accounts. Open a previously Public Job Seeker profile from another active Job Seeker with both opt-ins off. Enable one setting at a time, compare the results with the owner's authorized Reputation and verified work records, and reopen the same URL after each setting is turned off. Verify no published rating, partial criteria, excluded or pending evaluations, owner-only preferences, cross-account rejection, and anonymous/inactive access. Make the profile Private and check both direct access and People Search. Confirm authorized Employer applicant and Admin Reputation flows still work. Review Share settings with an Employer account to confirm the Job Seeker controls are absent.

The v2 details read returns the permitted profile and both permitted aggregates in one request. The previous owner-only completed-jobs candidate (`people_profile_owner_completed_jobs_v1_candidate.sql` is unavailable in this checkout) is optional for the legacy v1 fallback. Professional Sharing needs no new client flag or owner-only SQL installation. The catalog diagnostic cannot verify authorization with real tokens or aggregate results against live data.
