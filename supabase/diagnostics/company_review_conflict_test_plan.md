# Company review conflict-of-interest regression plan

Run these cases in a disposable Supabase test project or restored database
snapshot after applying `20261105000100_company_review_conflict_of_interest.sql`.
Do not run approval/rejection calls in the production project: those calls
change request status and create notifications.

## Isolated setup on Windows

This checkout does not contain a complete baseline schema or
`supabase/config.toml`. Do not run `supabase db reset` in this checkout.
The machine used for this review has no `docker`, `supabase`, or `psql`
command available, so no database tests have run here.

1. Install and start Docker Desktop, install Node.js 20 or newer, and follow
   the [Supabase CLI setup guide](https://supabase.com/docs/guides/local-development/cli/getting-started).
2. Create a **separate** folder outside this repository for the test stack.
   In PowerShell, run the following from its parent directory, substituting
   your chosen folder name:

   ```powershell
   New-Item -ItemType Directory jobmate-coi-lab
   Set-Location jobmate-coi-lab
   npm init -y
   npm install supabase --save-dev
   npx supabase init
   npx supabase login
   npx supabase link --project-ref YOUR_EXISTING_PROJECT_REF
   npx supabase db dump --remote --schema public,private -f supabase/migrations/00000000000000_live_baseline.sql
   npx supabase start
   ```

   `db dump --remote` reads the existing schema; it does not export application
   rows. Do **not** use `db pull`, which may offer to write remote migration
   history. Do not use `db push --remote` or `db reset --remote`.
3. Copy the reviewed migration to this isolated folder, then rebuild the
   **local** database from its two migration files:

   ```powershell
   Copy-Item 'C:\Users\LAPTOP\jobmate\supabase\migrations\20261105000100_company_review_conflict_of_interest.sql' '.\supabase\migrations\'
   npx supabase db reset
   npx supabase status
   ```

   Check that the printed API/Studio URLs use `localhost`. A `db reset`
   without `--remote` targets this isolated local stack. If the baseline
   dump or fingerprint preflight fails, stop and compare it with the Phase 1
   export. Do not remove the preflight to force the migration through.
4. Inspect local `public` tables, RPC definitions, RLS policies and grants
   against the Phase 1 export. The dump may omit managed `auth` and
   `storage` objects; the local stack supplies those schemas, but their
   project-specific policies and buckets need to be recreated **locally**.
   Create a private local `jobmate-company-verification` bucket with a 5 MiB
   PDF limit. Add the live `company_verification_files_select` Storage
   policy from the Phase 1 export in **local** Studio. Do not copy production
   PDF files or user data.
5. Create fake accounts through **local Auth** only. Give each a distinct
   test-only email. Check that each has a `public.users` row; if the remote
   Auth trigger was not included in the dump, create the corresponding rows
   in local Studio using those Auth user IDs. In local Studio, assign the
   planned `administrator` / `employer` roles, active status, and
   `can_review_companies` values. Create fake Companies, memberships and
   pending requests with unique test IDs. Upload a small dummy PDF under
   `<owner-user-id>/<request-id>/document.pdf` in the local private bucket.
6. Run the tests below through authenticated local clients, not the
   privileged SQL Editor, because `auth.uid()` must represent each actor.
   Confirm the client URL points to `localhost` before every test. The
   SQL Editor is useful only for inspecting fixture/result rows afterward.

The local stack setup is documented in the
[Supabase local development guide](https://supabase.com/docs/guides/local-development).

## Fixtures

- Two active administrators with `can_review_companies = true`.
- One active administrator with `can_review_companies = false`.
- One active non-administrator.
- A pending Company verification request for an unrelated Company.
- A pending request for a Company whose `created_by` is the reviewer.
- A pending request for a Company with the reviewer in
  `company_memberships`, even when another person created it.
- Pending logo change requests for the same three Company relationships.

Use real authenticated sessions for each actor so `auth.uid()` reflects the
caller. Record request/company status, `reviewed_by`, `reviewed_at`,
`review_comment`, and notification count before and after each call.

| Case | Call | Expected result |
| --- | --- | --- |
| Authorized unrelated reviewer | List, then approve a pending Company request | Listed; RPC returns `verified`; request and Company become verified; reviewer, timestamp and one Owner notification are recorded. |
| Authorized unrelated reviewer rejects | Reject with a nonempty reason | RPC returns `rejected`; request and Company become rejected; reason, reviewer, timestamp and one Owner notification are recorded. |
| Company creator | List, then call approval and rejection by request ID | Not listed; both direct RPC calls fail; status, review fields and notification count stay unchanged. |
| Company member | List, then call approval and rejection by request ID | Not listed; both direct RPC calls fail; status, review fields and notification count stay unchanged. |
| Admin without review permission | List, then call review RPC | Both calls fail; no state changes. |
| Non-admin | List, then call review RPC | Both calls fail; no state changes. |
| Repeated review | Review a request already approved or rejected | RPC fails as no longer pending; original review fields and notification count remain unchanged. |
| Logo review regression | List and review unrelated, creator-owned, and member Companies | Unrelated request remains reviewable; creator/member requests stay hidden and direct review remains blocked. Existing logo validation, history and notification behavior remain intact. |
| Direct table writes | As ordinary authenticated users, attempt to change request/Company status through table APIs | Denied; only authorized RPC decisions can change those statuses. |
| Existing document access | As Owner, unrelated reviewer, conflicted reviewer and non-reviewer, request a signed URL for the dummy PDF | Record current behavior before a read-policy change. The conflicted reviewer can currently mint a URL through reviewer privileges; Owner access must continue to work after a separate read-policy fix. |
| Signed URL lifetime | Mint a short-lived URL, then change the actor's permission locally | A URL already minted remains usable until its expiry; a new URL request must follow the updated policy. |

Also verify the queue's pagination after filtering: `p_limit` and `p_offset`
apply to eligible pending requests in submission order. Verify rejection
without a reason still fails and comments over 2000 characters still fail.

The Phase 1 export supplied by the project owner shows the four deployed RPC
definitions match the checked-in baseline. The migration still stops if any
body changes between inspection and application. If that happens, inspect the
new deployed definition and adapt the migration rather than removing the check.
