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
2. The [v1 release artifact](../supabase/patches/people_profile_visibility_v1_candidate.sql) records the approved install. Its transaction requires `postgres`, reviewed `private` schema ownership, restricted CREATE access and absence of the target objects. In-transaction checks validate the installed functions, permissions, visibility table and index before COMMIT. Stop on any exception.
3. Repeat the diagnostic. Expect 50 required `PASS` plus the four optional Reputation dependency results. Stop on any required check that is missing or failing.
4. Verify with controlled accounts. An active Job Seeker or Employer starts Private and can save and reload either setting. A separate signed-in viewer can find and open the account only while it is Public. After switching it to Private, repeat the search and open the previous URL directly. An anonymous caller, an inactive profile and an Administrator profile must never be discoverable. Confirm that search returns only the compact fields and that the dedicated page keeps professional sections with empty-state copy and excludes sensitive fields.
5. Compare rated Job Seeker profiles with the existing owner, authorized applicant and authorized Admin summaries. Confirm that an unrelated viewer or an Admin without the existing capability sees the reputation-unavailable message. Verify that only eligible published ratings contribute and that an owner with no published evaluations sees “No ratings yet.”

The catalog checks cannot prove real-JWT authorization, cross-account refresh timing or Storage delivery. Until the required RPCs are available, the app keeps People Search and profile visibility unavailable.

## Public Profile portfolio

The profile opens on the authenticated workspace's Dashboard branch at the existing `/people/:userId` URL. The current viewer's navigation stays mounted. Back returns to the previous location when one exists and to the Dashboard on a direct link. Reopening a profile, including returning to a retained profile route, fetches its current authorization and visibility.

The existing profile RPC remains the source for name, professional details and any rating and rated-application count already authorized for the current viewer. The owner can also see their verified completed shifts from `get_my_worker_reputation()` and a radar from `get_my_worker_reputation_breakdown_v1()` when the deployed Company Trust-aware breakdown is enabled. The radar uses observed averages on the established 1–5 scale for Communication, Responsibility, Professionalism and comparable Adaptability and Teamwork scores when present. Three observed criteria are required. Missing scores stay unrated. The public page never retrieves evaluation history or Trust Score data.

Owner-only figures require the profile ID to match the signed-in user. Other viewers retain the original disclosure, including any rating already authorized by the profile RPC. Showing radar dimensions or employment totals to other viewers would require a separate disclosure and consent review. The existing opt-in copy accurately describes the third-party scope.

### Owner completed-job totals candidate

The deployed Public Profile and Reputation RPCs supply no completed-job total for this page. The [owner-only companion candidate](../supabase/patches/people_profile_owner_completed_jobs_v1_candidate.sql) counts distinct job postings linked to a hired application and an authoritative engagement closure. Counting closure-backed job IDs prevents duplication across applications and shifts. The RPC returns one count to the active Job Seeker who owns the requested Public profile.

1. Run the [read-only companion diagnostic](../supabase/diagnostics/people_profile_owner_completed_jobs_v1_readonly.sql) and expect six `PASS` and one `ABSENT`.
2. After separate approval, enable the approval Boolean only in the manual execution copy and apply the full candidate as `postgres`.
3. Run the diagnostic again and expect seven `PASS`. Check that the owner gets one count per completed job, active or cancelled work contributes zero jobs, and another account and a Private profile are denied.
4. Enable the optional owner statistic using `--dart-define=JOBMATE_PUBLIC_PROFILE_OWNER_JOB_TOTALS=true` once the live checks pass. The default build omits this statistic and does not call the companion RPC.
