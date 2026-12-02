# Workforce group chat

Messages has **Private** and **Groups** inboxes when `JOBMATE_WORKFORCE_GROUP_CHAT` is enabled. On Web and Android, an Employer can open Groups, choose **New group**, enter a name and select hired workers. **Manage group members** in the thread header shows the roster and supports adding or removing workers. Threads show sender names, support text and retain per-member unread counts and paginated history. New messages create generic in-app notifications.

Group creation requires the Employer to select at least one eligible hired worker. The signed-in active Employer must hold existing `owner` or `employer` authority for one unambiguous, verified company with an active operational restriction record. The group creator is its only manager. An eligible worker has an active Job Seeker account and at least one hired application for a `part_time` or `full_time` posting at that company. The database validates the selection atomically and limits it to 100 workers. An application marked hired may be historical. Use **Remove** in the group to end access, including for workers who leave the company. An existing group can have only its Employer after the last worker is removed.

The database assigns each membership period a start sequence and its own read cursor. Newly added or rejoining workers read messages sent from that sequence onward. Removal ends history, direct table, write and message feed access. Suspended accounts cannot access group content while suspended. Reactivation returns an active worker to the same period if their group membership still exists. When a group stays open, the client also rechecks access every 15 seconds and on resume/reconnect. Removal can stop new server events immediately, so the next successful authorized read is what clears previously loaded content from the open client. Text already displayed before revocation cannot be recalled from the recipient.

## Group information, settings, and timeline

The foundation, coordinated enhancement and follow-up are installed on hosted Supabase. The operator reported all eight enhancement and seven follow-up postflight checks passed, hosted cleanup returned `cleaned: 0`, and group PDF and image sending worked after attachment activation.

- The backend stores typed creation, addition, removal, and rejoining events atomically with the existing membership operations. It derives actor and worker names from database records. A separate event table shares the existing group sequence and membership-period read policy. The add event defines each new worker period's earliest visible item. Removed workers lose server access and earlier periods remain hidden after rejoining. Old groups gain no historical events. Ordinary messages still drive inbox previews, unread counts, read cursors, and notifications.
- Versioned picker and roster RPCs resolve the company from existing management authority and, for an existing group, its creator and current membership. The picker searches eligible worker names and same-company hired part-time or full-time job titles before paging. Each worker appears once with deduplicated jobs and an optional avatar. Existing members remain manageable when eligibility changes. Selection uses user ID, and removal uses membership-period ID.
- The avatar projection returns only an existing worker-owned object in the public `jobmate-avatars` bucket whose name matches the app's upload format. Flutter builds the URL for its own Supabase project. Missing, private, noncanonical, or unverifiable objects display initials. No profile, job-application, or Storage policy is broadened.
- Older clients keep their existing RPCs and message-only history. The updated client supports the original backend when the versioned endpoints are absent. An authorization denial is shown instead of falling back. The client uses the existing feature flags, and the original reviewed installation candidate remains unchanged.
- Current authorized members can open Group information from the conversation header. It shows the group name, description, photo or default icon, company, creator, creation date, member count, and status. The creator can change the name, description, and photo. The description is limited to 500 characters. Archived groups are available through the Groups inbox filter, which applies before pagination.
- Archive is group-wide and preserves membership periods, read history, photos, and settings. A separate server guard blocks new ordinary messages, additions, and removals on the existing RPCs, including calls from older clients. An already committed send can replay its original receipt. Read cursors can still advance. Settings changes and restore use the existing serialized group lock and current company and account authorization. An expected revision rejects stale writes, and an exact request replay returns the same confirmation. Renaming, description and photo updates or removals, archive, and restore append events only when state changes.
- Group photos accept JPG, PNG, or WebP up to 4 MB and 4096 × 4096 pixels in Flutter. Flutter decodes the image and submits a stripped PNG thumbnail up to 256 × 256 pixels. The server validates the PNG structure, chunk checksums, dimensions, and 320 KiB ceiling. The database stores one current image per group. Reads use authenticated conversation and photo UUIDs, with the same active membership and company checks as group information. A replaced or removed photo ID no longer resolves. This uses the existing Supabase database and avoids a public URL, a reusable signed lease, or a Storage upload that could outlive a failed mutation. The photo and receipts tables have RLS, no client table grants, and no Realtime publication. The SQL validation is structural, and Flutter decodes the resulting image for display.

### Enhancement deployment

1. In the existing JobMate Supabase Dashboard SQL Editor, run only the [read-only enhancement preflight](../supabase/diagnostics/workforce_group_chat_enhancement_preflight.sql). Return all five metadata rows. Confirm the installed routines match the original release, the group, membership, and message tables have no competing user triggers, the workforce message table is published, and the enhancement objects are absent. Bucket metadata governs the existing worker avatars. The disposable runner can print a reference baseline with `--print-preflight`.
2. After separate approval of the hosted target and exact candidate hash, paste the complete [enhancement candidate](../supabase/candidates/workforce_group_chat_enhancement.sql) as `postgres`. Add `SET LOCAL jobmate.workforce_chat_enhancement_reviewed = 'yes';` immediately after `BEGIN;` and run the entire transaction once. Its lock timeout is five seconds. The original installation candidate stays installed and need not run again.
3. Run the [read-only enhancement postflight](../supabase/diagnostics/workforce_group_chat_enhancement_postflight.sql) and require all eight checks to pass. Compare catalogs. Expect three new tables for events, photos, and settings receipts, group settings columns, the event policy and publication entry, membership and archive triggers, versioned RPCs, and revised group inbox and creation internals. The original creation request still replays after a rename. Legacy signatures and recruitment chat are unaffected. If the new signatures are temporarily missing from PostgREST, wait for schema discovery and retry.
4. Use explicitly approved existing controlled accounts for live acceptance. With separate member and creator sessions, check settings, private photo reads before and after removal, authorized restore, the archive filter, and sending and roster rejection on the legacy endpoints. Check that stale concurrent edits fail and committed retries return their original confirmation. Verify membership and settings events in order, old-period denial, and ordinary unread and notifications. Check worker search by name and title, one selectable row for multiple jobs, and avatar fallback. Run the Chrome and Android launches below with experimental hiring membership disabled. The local SQL fixture uses simulated subjects on one connection. Hosted JWT, Realtime delivery, racing sessions, and existing Storage avatars and attachments still require live verification. Group photos use authenticated RPCs rather than Storage.
5. If containment is required, roll the enhanced application back to the prior foundation-compatible build and obtain approval for [enhancement containment](../supabase/candidates/workforce_group_chat_enhancement_disable.sql). Add `SET LOCAL jobmate.workforce_chat_enhancement_disable_reviewed = 'yes';` immediately after `BEGIN;` and run the complete transaction as `postgres`. This revokes the seven versioned RPCs, stops creating membership events, detaches event Realtime, and leaves every settings row, photo, and event intact. The three archive write guards remain enabled so archived groups stay read-only. Verify legacy inbox and active-group messaging, and that the archived group's send and roster guards still reject writes. Use a separately approved restoration transaction to re-enable the three membership event triggers, restore the candidate's grants, and reattach the event table.

## Follow-up for the installed enhancement

The Flutter photo fix replaces the Web-only failure at encoded `ImageDescriptor.width` and `height` with a header dimension check followed by bounded platform decoding and PNG encoding. It keeps the installed SQL validator, permissions, revision checks and 320 KiB output limit. The group header shows a gear when the server confirms creator management authority. Archived threads remove editing and transfer actions, and preserve authorized history and file downloads.

The follow-up adds an invitation on each worker membership insert, including an initial selection, addition, or re-addition. The database and existing notification UI handle it as an ordinary notification record with a separate type. The payload avoids persisting group names, company names, or actor names after membership can be revoked. Workers open Messages for current details. Membership retries do not insert another period or notification, and notifications never increment the chat unread counters.

The inbox and thread header retrieve the current saved photo through the same authorized RPCs as group details. Recent images can be reused across tab changes within the same workspace account, group and membership period. Visible settings events refresh the photo, and mounted inbox rows recheck photo IDs on ordinary chat refresh. Confirmed denial clears the avatar together with conversation access. The workspace bell and open notification views share one 15-second foreground refresh of the existing feed. The bell indicates unread notifications within the latest 50 rows, separately from Messages.

The creator's roster and hired-worker picker use compact cards with independent expansion for additional positions. Workers can view the existing group information and member count. The roster and hiring projection remain creator-only.

### Notification discovery and conversation switching

The global bell and Notifications page serve more than Chat. The repository lists and marks records across all types. The checked-in schema and migrations show producers for application submission and status changes, hiring responses, company and logo reviews, account actions, company restrictions, disputes, job moderation and user reports. The separate new-applicant receipt feed drives the employer's posting indicator. Attendance, work verification and evaluations use their own reads and workflows in the inspected sources. The payment Edge code delegates verification to its store and the payment design calls for notifications. This review did not establish that the hosted payment RPCs write to this inbox.

Messages has a separate discovery indicator for recently observed new or changed membership periods. The authenticated worker workspace starts the shared group inbox scan and retains it even when the navigation drawer is closed. The first successful inbox read establishes the in-memory baseline. The existing invitation feed prompts another scan, and the authorized inbox supplies the group and period IDs for the Messages and Groups dots and the group's **New** label. A successful foreground open clears that period's discovery indicator. Message counts still come from their existing chat cursors. Invitations received before the initial baseline or while signed out remain discoverable through Notifications. The invitation record has no group or membership ID, so the bell retains it without attempting to match or mark historical records.

On Web, switching between open conversations from the split inbox reuses the detail page and preserves the inbox filter. The existing exit guard runs first. The new thread still loads through its own live authorization and history reads. Android keeps its focused route and Back behavior.

Group attachments reuse the existing binary chunk protocol, client recovery, and basic structural validator for JPEG, PNG, PDF, DOCX and XLSX up to 5 MiB. A separate private bucket and RPC family bind uploads to the sender, group, membership period and most recent archive event. A reservation expires after an hour. Service-only validation binds the assembled object to the reserved SHA-256, exact size and allowed type. Quarantine objects stay unreadable. A validated commit calls the original group sender, producing one ordinary message and its original notification fanout. The archive lock prevents committing after archive, and a subsequent restore cannot reuse a reservation from before that archive. A previously leased HTTP transfer may leave an inaccessible object for cleanup.

The installed chat policies continue to control membership. Group file reads also require the committed message to be visible in the current period. The client uses fresh 60-second signed URLs for image previews and explicit downloads, and clears group preview and pending state on confirmed denial or period change. On Web, the shared Private and Groups download action uses an attachment link in the current page. Save prompts follow browser settings. Signed URLs already issued can work until they expire, and already delivered bytes cannot be recalled. Basic content validation has no antivirus or malware-scanning guarantee.

### Follow-up installation record

1. Run the [read-only follow-up preflight](../supabase/diagnostics/workforce_group_chat_followup_preflight.sql) in the existing JobMate SQL Editor. Compare the dependency digests and trigger definitions with `node supabase/tests/run_workforce_group_chat_followup.mjs --print-preflight` in the disposable environment. Confirm the new bucket/table are absent, Storage has RLS and the listed columns, and notifications accept `workforce_chat_invitation`. Preserve the foundation and enhancement installation scripts.
2. After approval, paste [the follow-up SQL](../supabase/candidates/workforce_group_chat_followup.sql) into SQL Editor as `postgres`, insert `SET LOCAL jobmate.workforce_chat_followup_reviewed = 'yes';` immediately after `BEGIN;`, and execute the complete transaction once. The lock timeout is five seconds. Invitations start at this commit. Attachment writes default off. Run the [follow-up postflight](../supabase/diagnostics/workforce_group_chat_followup_postflight.sql) and verify all seven rows.

### Remaining hosted release checks

1. In SQL Editor, run [the read-only release diagnostic](../supabase/diagnostics/workforce_group_chat_release_diagnostics.sql), replacing the two `NULL::uuid` inputs with the controlled group and affected worker UUIDs. Return the single `evidence` value. Invitation rows deliberately omit group identity, so the count near the latest join is time correlation. The output also checks whether invitations fit in the first 50 rows consumed by Flutter and reports the deployed trigger, routine metadata and attachment release state.
2. After approval, open **Edge Functions → workforce-chat-attachments → Code**. Replace `index.ts` with [the reviewed entrypoint](../supabase/functions/workforce-chat-attachments/index.ts). For the existing flat Dashboard bundle, change its two imports to `./validate.mjs` and `./protocol.mjs`. Keep both dependency files present and keep JWT verification enabled. Retain the configured Web origin and existing dedicated cleanup secret. Deploy that function from the Dashboard.
3. Keep the database release false during verification. Repeat the approved direct PowerShell HTTPS request using **POST**, the query parameter `op=cleanup`, body `{}`, the project's legacy service-role JWT in the Authorization bearer and apikey headers, and the existing `x-cleanup-secret`. Expect HTTP 200 and `{"cleaned":0}` or another nonnegative count. Cleanup can delete expired quarantine chunks and uncommitted files. An authorized run with no eligible rows checks the claim only.
4. If cleanup fails, check **Logs** for `workforce_cleanup` and share only the failed stage and any upstream HTTP status. A gateway 401 can occur before the function logs anything. `request_check` checks the bearer format and the dedicated cleanup secret. `claim` uses only the caller's bearer for privilege and the runtime anon key for API routing. PostgREST verifies the JWT and enforces the existing service-role-only claim grant before Storage deletion can start. The caller's bearer also authorizes `complete`. Use approved operator credentials only. [Existing manual cleanup procedure](chat_basic_activation.md#3-hourly-cleanup-using-existing-supabase-only)
5. Once cleanup and invitation evidence pass, obtain separate activation approval. Confirm `WORKFORCE_CHAT_ATTACHMENTS_ENABLED=true`, then enable attachment writes in SQL Editor with the statement below. Both Flutter workforce flags now default true. Keep Hiring Membership false and private attachments at their normal setting. Both server controls being enabled allows authorized use of the RPC and Edge API before an updated client is distributed.

```sql
UPDATE workforce_chat_private.attachment_release SET enabled=true WHERE singleton;
```

Setting the Edge transfer flag false pauses new Edge uploads and validation while leaving authorized cleanup available. Separately approved full follow-up containment uses [the containment candidate](../supabase/candidates/workforce_group_chat_followup_disable.sql) as `postgres` with `SET LOCAL jobmate.workforce_chat_followup_disable_reviewed = 'yes';` immediately after `BEGIN;`. It also pauses database attachment writes and invitations while preserving messages, prior notifications, files, archive enforcement, and historical authorized downloads. Use the read-capable Flutter client and continue approved manual cleanup.

### Follow-up acceptance

Local verification passed Flutter analyze and formatting, plus 121 focused tests with default flags and two Groups-only skips, and 123 tests with Groups and group attachments enabled. All three disposable SQL runners and 29 offline Edge and validator tests passed. The new SQL fixture checks lease contention and archive interleavings using one database connection. The automated Chrome test stalled before the image test ran. Repeat photo picking and upload on the actual Chrome build, and verify hosted JWT, Storage, Realtime and simultaneous-session behavior before release.

For the stabilization build with the current defaults, 122 focused Flutter tests, 32 offline Edge and validator tests, and all three disposable SQL runners passed. The single full Flutter run had 2,310 passes and one failure in an account-switch test fixture that mounted Chat at the home route. After giving the fixture distinct Chat and home routes, all 13 attachment draft tests passed. The Web and Android release builds succeeded. Hosted verification of the revised Flutter client and Edge cleanup remains pending.

```powershell
flutter run -d chrome --dart-define=JOBMATE_WORKFORCE_GROUP_CHAT=true --dart-define=JOBMATE_WORKFORCE_CHAT_ATTACHMENTS=true --dart-define=JOBMATE_HIRING_MEMBERSHIP=false
flutter run -d YOUR_ANDROID_DEVICE_ID --dart-define=JOBMATE_WORKFORCE_GROUP_CHAT=true --dart-define=JOBMATE_WORKFORCE_CHAT_ATTACHMENTS=true --dart-define=JOBMATE_HIRING_MEMBERSHIP=false
```

- Chrome with separate controlled creator and worker sessions. Reload and reopen to check the saved photo in the inbox, header and group details. Update or remove it and confirm it changes for both accounts. Confirm one invitation on create, add and re-add in Notifications before opening Messages, with no chat unread increment.
- After activation, send a captioned group attachment and an attachment-only message. Verify that retry produces one message and an authorized member can open it. Verify an archived group refuses a new upload and a removed or rejoined worker cannot get a fresh link to a file from the prior period.
- Android with the same approved scope. Check the persisted photo, picking and opening images and documents, attachment-only sending, archive and Back behavior, and one private attachment smoke test.

## Hosted catalog review

The 2 December 2026 hosted export was reviewed across all nine sections. PostgreSQL reports 17.11. The export SHA-256 is `A55D4192200F44D4342BF758AF907A45F4A1E436E5C727795CC48EA0D5FE9298`. Keep the catalog export outside the repository. [Exact read-only preflight](../supabase/diagnostics/workforce_group_chat_preflight.sql)

- The deployed `can_manage_company_jobs(uuid)` requires active Employer status, an `owner` or `employer` membership and a verified company. This matches the recipient-side authority used by the candidate. The deployed membership table is keyed by `user_id` and has no `membership_status` column. The candidate supports that schema.
- `company_restrictions.company_id` is unique, `active` is the default, and the company insert trigger initializes the row. The operator counted two companies, two restriction rows and zero missing rows. Existing restricted companies remain ineligible even when they have a row.
- The `job_applications` and `job_postings` foreign keys, status and employment type checks support the `hired`, `part_time` and `full_time` predicates. Both deployed application transitions lock the application row. The candidate locks the eligible application, posting and user before assigning membership.
- `notifications.notification_type` is unconstrained text. The notification table has a foreign key and no application-level insert trigger in the export. `list_my_notifications(integer,integer)` and `mark_notification_read(uuid)` are caller-scoped and return the fields and Boolean result the client and harness expect.
- The workforce namespace and RPCs are absent. The existing `supabase_realtime` publication has INSERT enabled and explicitly lists the two private chat tables. Existing private chat, attachment metadata, and Storage policy definitions are outside the candidate's modifications. New foreign keys add referential checks for physical deletion of group-linked users or companies. Account suspension and company restriction continue to apply.

## Installation and verification

1. With separate approval for the hosted JobMate project and exact candidate, open **SQL Editor → New query** as `postgres`. Paste only the [guarded candidate](../supabase/candidates/workforce_group_chat.sql). Insert `SET LOCAL jobmate.workforce_chat_reviewed = 'yes';` immediately after `BEGIN;` and execute the full transaction as one batch. A five-second lock timeout rolls back the batch on conflicting locks. Keep the Flutter flag off. Authorized direct RPC access opens at commit, so use a quiet, staffed window with the approved containment procedure available.
2. Run [the read-only postflight](../supabase/diagnostics/workforce_group_chat_postflight.sql) and require all nine checks to pass. Capture the [preflight query](../supabase/diagnostics/workforce_group_chat_preflight.sql) again in the same window and compare the pre-existing definitions, grants, policies and publication entries. Expected additions are the workforce schema, group relations and routines, their foreign-key checks and the group message publication entry.
3. Use the existing controlled JobMate accounts for this release's manual acceptance. Exercise both roles, Web direct URLs, refresh and browser Back, Android system Back and keyboard, and removal with an already-open thread. Use a non-sensitive sample attachment. Keep normal-use builds on the existing configuration until acceptance passes. The optional synthetic harness below is outside this release's acceptance procedure.
4. Complete full Flutter regression and produce or verify the enabled Web and Android builds from the reviewed source. Release those builds after acceptance. Request Git integration approval before staging, committing, pushing or merging.

If postflight passes and PostgREST reports `PGRST202`, confirm the RPC signature and wait for schema discovery. For a confirmed stale cache, the approved operator can run `NOTIFY pgrst, 'reload schema';` on the deployment target and retry. The group RPCs are in the existing `public` schema. Keep `workforce_chat_private` out of the exposed API schemas. [Supabase schema cache refresh](https://supabase.com/kb/troubleshooting/refresh-postgrest-schema)

### Flutter launch and build

Run from the JobMate root with the intended environment's public `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY` in `.env`. The feature switches are compile-time Dart defines. These commands keep the experimental hiring membership path off.

```powershell
flutter devices
flutter run -d chrome --dart-define=JOBMATE_WORKFORCE_GROUP_CHAT=true --dart-define=JOBMATE_HIRING_MEMBERSHIP=false
flutter run -d '<android-device-id>' --dart-define=JOBMATE_WORKFORCE_GROUP_CHAT=true --dart-define=JOBMATE_HIRING_MEMBERSHIP=false
flutter analyze
flutter test
flutter test --dart-define=JOBMATE_WORKFORCE_GROUP_CHAT=true --dart-define=JOBMATE_HIRING_MEMBERSHIP=false
flutter build web --release --dart-define=JOBMATE_WORKFORCE_GROUP_CHAT=true --dart-define=JOBMATE_HIRING_MEMBERSHIP=false
flutter build apk --release --dart-define=JOBMATE_WORKFORCE_GROUP_CHAT=true --dart-define=JOBMATE_HIRING_MEMBERSHIP=false
```

Replace `<android-device-id>` with the actual ID. Web output is in `build/web/`. The APK at `build/app/outputs/flutter-apk/app-release.apk` is suitable for internal testing. The repository's current Android release build type uses debug signing. For Play distribution, complete the team's release signing setup, then run `flutter build appbundle --release --dart-define=JOBMATE_WORKFORCE_GROUP_CHAT=true --dart-define=JOBMATE_HIRING_MEMBERSHIP=false` and use the signed artifact. Signing material stays outside the repository.

The stabilization release builds on Windows used the default-enabled workforce flags with Hiring Membership explicitly disabled.

```powershell
flutter build web --release --no-pub --no-tree-shake-icons --output=build/workforce-chat-stabilization-web --dart-define=JOBMATE_HIRING_MEMBERSHIP=false
flutter build apk --release --no-pub --dart-define=JOBMATE_HIRING_MEMBERSHIP=false
```

### Hosted synthetic verification

1. Choose a fresh 12-character lowercase alphanumeric run ID. In **Authentication → Users**, after explicit approval create four fresh, email-confirmed accounts using `workforceqa-<run-id>-owner@example.invalid`, `...-part@example.invalid`, `...-full@example.invalid`, and `...-foreign@example.invalid`. Use the dashboard's direct creation path with auto-confirm and strong temporary passwords. Record only their exact Auth UUIDs. No invitations or real email addresses are needed.
2. In **SQL Editor** as `postgres`, paste the [guarded fixture SQL](../supabase/tests/workforce_group_chat_hosted_fixtures.sql). Set these three local values immediately after its `BEGIN;` and run the complete transaction only with explicit approval:

   ```sql
   SET LOCAL jobmate.workforce_chat_fixture_reviewed = 'yes';
   SET LOCAL jobmate.workforce_chat_fixture_run = '<12-character-run-id>';
   SET LOCAL jobmate.workforce_chat_fixture_ids = '{"owner":"<uuid>","part":"<uuid>","full":"<uuid>","foreign":"<uuid>"}';
   ```

   The transaction checks exact reserved emails, fresh confirmed Auth identities, active JobMate profiles and absence of prior business links before writing. It provisions two labelled synthetic companies, three closed postings and three hired applications using the installed constraints and triggers. It sets server-controlled run markers on the four accounts. The JobMate profiles must already exist. If a guard fails, leave the SQL rolled back and check which fixture is missing or ineligible. Record the two synthetic company UUIDs from the notice.
3. Open fresh Auth sessions for those accounts after provisioning and obtain their short-lived **access tokens**. Build a private JSON file outside the repository with these fields. Keep the file local and out of logs and shared exports. This step uses the public client key and the approved fixture credentials. [Supabase access tokens](https://supabase.com/docs/guides/auth/jwts)

   ```json
   {
     "projectRef": "<approved-project-ref>",
     "runId": "<12-character-run-id>",
     "companyId": "<synthetic-company-A-uuid>",
     "foreignCompanyId": "<synthetic-company-B-uuid>",
     "actors": {
       "owner": {"id": "<uuid>", "accessToken": "<token>"},
       "part": {"id": "<uuid>", "accessToken": "<token>"},
       "full": {"id": "<uuid>", "accessToken": "<token>"},
       "foreign": {"id": "<uuid>", "accessToken": "<token>"}
     }
   }
   ```

   To collect fresh tokens directly into the manifest, replace the placeholders below and run only after the four synthetic sign-ins are approved. The public key comes from JobMate's `.env`. Passwords are prompted securely and the JWTs are written only to the private manifest path.

   ```powershell
   $projectRef = '<approved-project-ref>'
   $runId = '<12-character-run-id>'
   $companyId = '<synthetic-company-A-uuid>'
   $foreignCompanyId = '<synthetic-company-B-uuid>'
   $ids = @{ owner = '<uuid>'; part = '<uuid>'; full = '<uuid>'; foreign = '<uuid>' }
   $out = Read-Host 'Absolute path for the private manifest outside the repository'
   if ($projectRef -cnotmatch '^[a-z0-9]{20}$' -or $runId -cnotmatch '^[a-z0-9]{12}$') { throw 'Invalid project or run ID' }
   $origin = "https://$projectRef.supabase.co"
   $config = node --input-type=module -e "import fs from 'node:fs'; import { readClientConfig } from './supabase/tests/workforce_group_chat_hosted_safety.mjs'; process.stdout.write(JSON.stringify(readClientConfig(fs.readFileSync('.env', 'utf8'))));" | ConvertFrom-Json
   if ($config.url.TrimEnd('/') -cne $origin -or -not $config.apiKey) { throw 'The project must match JobMate client configuration' }
   if (-not [IO.Path]::IsPathRooted($out)) { throw 'Use an absolute manifest path' }
   $out = [IO.Path]::GetFullPath($out)
   $repoPrefix = (Get-Location).Path.TrimEnd('\') + '\'
   if ($out.StartsWith($repoPrefix, [StringComparison]::OrdinalIgnoreCase) -or (Test-Path -LiteralPath $out)) { throw 'Use a new file outside the repository' }
   $actors = @{}
   foreach ($label in @('owner','part','full','foreign')) {
     $email = "workforceqa-$runId-$label@example.invalid"
     $password = Read-Host "Temporary password for $label" -AsSecureString
     $credential = [pscredential]::new($email, $password)
     $session = Invoke-RestMethod -Method Post -Uri "$origin/auth/v1/token?grant_type=password" `
       -MaximumRedirection 0 -Headers @{ apikey = $config.apiKey } -ContentType 'application/json' `
       -Body (@{ email = $email; password = $credential.GetNetworkCredential().Password } | ConvertTo-Json -Compress)
     if ($session.user.id -cne $ids[$label] -or $session.user.app_metadata.workforce_chat_qa_run -cne $runId) { throw 'Unexpected synthetic session identity' }
     $actors[$label] = @{ id = $ids[$label]; accessToken = $session.access_token }
   }
   @{ projectRef = $projectRef; runId = $runId; companyId = $companyId; foreignCompanyId = $foreignCompanyId; actors = $actors } |
     ConvertTo-Json -Depth 5 -Compress | Set-Content -LiteralPath $out -Encoding utf8
   Remove-Variable password,credential,session,actors
   ```

4. Use the same hosted project configured by JobMate's existing `.env`. Run the harness from the JobMate root after explicit approval for this hosted run:

   ```powershell
   $env:WORKFORCE_CHAT_TEST_URL = 'https://<approved-project-ref>.supabase.co'
   $env:WORKFORCE_CHAT_TEST_APPROVAL = 'approved:<approved-project-ref>:<12-character-run-id>'
   $env:WORKFORCE_CHAT_TEST_FIXTURES = Read-Host 'Absolute path to the private fixture JSON'
   node supabase/tests/workforce_group_chat_supabase.mjs
   ```

   The harness validates the exact project and synthetic Auth identities before writes. It requires exactly the two approved hires in the picker and confirms the new group has only the expected roster. It then checks cross-company denial, concurrent replay, scoped REST, per-member unread counts, notification list and mark-read, removal, rejoin, and filtered and unfiltered Realtime access. Return only pass/fail and the synthetic run and group ID. An interrupted run may have created durable QA rows, so inspect the labelled run before attempting another.
5. Exercise suspended-worker, restricted-company and Employer-authority loss using only the approved fixture scope. Because Company Owner rows cannot be removed by the installed owner-protection trigger, use an approved synthetic account suspension or company restriction for revocation testing. After the smoke test, follow the agreed retirement procedure for synthetic identities and rows. The harness provisions no Auth accounts itself, runs no administrative mutations and does not delete data. The shared project will contain labelled QA records and normal trigger activity for the two synthetic companies. The verified fixture company may appear in company discovery during the test window. The postings stay closed.

### Local verification evidence

- The coordinated settings build passed Flutter analyze, formatting, and diff checks. The focused Flutter suite passed 138 tests with default flags and two Groups-only skips, and 140 tests with Groups enabled and experimental hiring membership disabled. Both disposable SQL runners passed, including stale-revision rejection, creation replay after rename, photo validation and revocation, archive write guards, atomic rollback, and containment. The SQL fixtures do not simulate simultaneous database connections.
- Initial loads and explicit retries use standard loading feedback. Realtime, resume and the 15-second group authorization check reconcile in the background once content or an empty state is authorized. Confirmed denial removes protected rows and history immediately.
- The team reported hosted installation, all nine postflight checks, a clean catalog comparison, and manual Chrome checks with existing controlled JobMate accounts. Those checks covered group creation, eligible workers, messaging in both directions, names and timestamps, unread state, removal from an open thread, and history isolation and delivery after rejoining. The Employer retained earlier history. The automated hosted synthetic harness was not run. The revised UI and real keyboard/IME behavior still require manual acceptance.
- Private and Groups share desktop keyboard shortcuts and use separate numeric unread badges. Badge totals scan authorized conversation pages up to the visible `99+` threshold. The existing group inbox RPC supplies preview text, while sender names come from message history. The inbox prefixes a sender when the currently open thread has the same message sequence and membership period. Other previews show server text alone.
- Member removal confirmation stays inside the roster dialog. Cancellation restores the roster. Successful additions and removals return to the open thread with a confirmation. Errors keep the selection or removal prompt available for retry.
- The focused Flutter tests use a mocked controller and backend. The disabled and enabled paths cover private-chat regression, group layout, membership changes, and denial handling.
- The existing PGlite runner validates guarded SQL, role-based database access, replay, rollback and containment. It now checks the fixture provisioning guard using local stand-ins for Supabase Auth and the reviewed legacy membership shape. No local PostgreSQL installation or Supabase stack is required.
- The Node safety tests validate project and run pinning, privileged-key rejection, token binding and the server-side identity attestation check. They make no network calls.

### Disablement and recovery

- Before rollout, a candidate error rolls back the installation transaction. Verify the preflight still matches the baseline.
- For client rollback, rebuild with `--dart-define=JOBMATE_WORKFORCE_GROUP_CHAT=false`. This hides Groups and stops group traffic from updated Flutter clients.
- For server-side containment, use the [guarded disable SQL](../supabase/candidates/workforce_group_chat_disable.sql). After approval, paste it into the target SQL Editor, insert `SET LOCAL jobmate.workforce_chat_disable_reviewed = 'yes';` immediately after `BEGIN;` and execute the complete transaction. It revokes group RPCs and group message read access, detaches the group feed, and preserves group data. Check fresh and already-open client sessions after containment. After resolving the issue and obtaining approval, restore `GRANT SELECT ON public.workforce_chat_messages TO authenticated`, the candidate's public nine-RPC `GRANT EXECUTE` block, and `ALTER PUBLICATION supabase_realtime ADD TABLE public.workforce_chat_messages` together in a reviewed transaction. Then repeat postflight and authenticated verification. The install script is for first installation.
- Group messages are append-only through the feature. Detach the group table from Realtime before any separately approved physical deletion of messages. Supabase Postgres Changes applies RLS to INSERT and UPDATE delivery. Its DELETE handling can expose primary keys without the same policy check.
