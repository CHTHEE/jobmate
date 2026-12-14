# JobMate

JobMate is an AI-assisted recruitment and workforce management platform developed as a Final Year Project. It supports several employment types, with an emphasis on part-time and temporary work. The project was presented on 4 December 2026. Web and Android are the project assessment targets.

## Source Code Repository

- [Official JobMate repository](https://github.com/CHTHEE/jobmate)
- [Verified FYP submission baseline (`b870c6b`)](https://github.com/CHTHEE/jobmate/commit/b870c6b553e7b4383cb4b57c7271fcc7ea2bed09)

`JobMate_FYP_Source_Code.zip` and the verified GitHub baseline contain the same functional source. The supervisor ZIP is packaged for Web and Android assessment. The GitHub repository also retains other platform scaffolds and additional maintenance files. This README documents the verified baseline and the later documentation update.

## Project objectives

- Help job seekers find relevant opportunities by comparing skills and filtering published jobs by employment type, work arrangement and location.
- Give employers a consistent process for posting jobs, reviewing applicants, issuing offers and scheduling hired workers.
- Keep a record of attendance, work evidence, engagement closure, compensation decisions and disputes so participants and authorized administrators can review what happened.

## User roles

| Role | Main responsibilities |
| --- | --- |
| Job Seeker | Manage a profile and resume, discover and apply for jobs, respond to offers, communicate with employers, record attendance, submit evidence, and follow settlements and disputes. |
| Employer | Manage a company profile, post jobs after company verification, review applicants, issue offers, communicate with workers, schedule shifts, verify work, close engagements and record simulated settlements. |
| Administrator | Review companies and accounts, manage permissions and invitations, review reports and handle disputes through the operations workspace. Individual actions are subject to the account's permissions and the hosted contract. |

## System modules

| Module | Implemented capabilities |
| --- | --- |
| Authentication and profile management | Sign-in, role-based registration, email verification, password recovery, personal profiles and resumes, company onboarding and verification, and opt-in People Search. |
| Job Postings and Application Management | Draft, published and closed postings, applicant review and status history, worker application and withdrawal, and versioned compensation offers for eligible work. The posting form preserves the original description, keeps AI suggestions editable and requires employer review. |
| Job Discovery and AI Recommendations | Browse Jobs offers filters and sorting. Nearby Jobs provides a shared MapLibre map and list, place search and distance filtering. For You provides skill-match recommendations and optional server-side AI explanations. |
| Messages and Workforce Groups | Private application conversations and workforce groups, unread indicators, and basic private attachments. Group visibility follows the user's authorized membership period. |
| Shift Scheduling and Attendance | Employers schedule hired workers with a confirmed time and workplace. Workers can check in and out, with optional GPS capture. Scheduling reconciles uncertain submissions against server records. |
| Work Verification and Engagement Closure | Workers submit evidence, employers review shift-level evidence and attendance, and eligible engagements can be closed once work and blocking conditions are resolved. |
| Payment Handling | Eligible hourly engagements use accepted offer terms, verified work and closure to determine settlement eligibility. Employers propose an amount, workers respond, and employers record simulated payments with an optional bonus. |
| Evaluation, Reputation and Trust | Eligible parties submit reciprocal evaluations. Authorized views show released results and Reputation summaries. Internal Trust assessment is permission-scoped, with separate prepared policy changes documented in the backend notes. |
| Administration and Dispute Resolution | Administrative queues, verification, reporting, structured dispute outcomes and private text mediation. Application disputes and broader platform conduct reports follow separate workflows. |

## Technology and architecture

Flutter and Dart provide the Web and Android client. GoRouter manages navigation and role-specific workspaces. Supabase Auth manages sessions and email flows. PostgreSQL stores recruitment and workforce records. Supabase RPCs implement privileged reads and transactions, while Storage holds uploaded documents and evidence. Realtime supports messaging and selected refresh flows.

Supabase Edge Functions handle server-side integrations such as Gemini recommendation explanations, Geoapify place search, attachment checks and administrative invitations. MapLibre renders the nearby-jobs map. The posting editor also calls the hosted `format-job-description` contract. Its Edge Function implementation is absent from the submitted checkout.

## Project structure

| Path | Contents |
| --- | --- |
| `lib/` | Flutter app entry point, feature modules and shared navigation, theme and widgets |
| `assets/` | Bundled fonts, font licenses and asset documentation |
| `android/`, `web/` | Platform source and build settings |
| `supabase/` | Edge Functions, partial migrations, reviewed SQL candidates, diagnostics and backend tests |
| `test/` | Flutter unit, widget and integration-style tests with local fixtures |
| `tools/`, `docs/` | Selected offline checks, deployment references and technical notes |

## Installation and setup

1. Install the stable Flutter SDK and add its `bin` directory to your PATH. Flutter includes Dart. The project requires Dart `^3.13.5`. Install Chrome for Web. For Android, install Android Studio and the Android SDK and set up an emulator or USB device. [Flutter installation](https://docs.flutter.dev/install/manual) · [Android setup](https://docs.flutter.dev/platform-integration/android/setup)
2. From the extracted project root, check the development environment and install the locked dependencies.

   ```sh
   flutter doctor -v
   flutter pub get --enforce-lockfile
   ```

   On Windows, if dependency setup for Web or Android reports that plugins require symlink support, disable Windows and Linux desktop plugin setup for the current PowerShell session and rerun dependency setup.

   ```powershell
   $env:FLUTTER_WINDOWS = 'false'
   $env:FLUTTER_LINUX = 'false'
   flutter pub get --enforce-lockfile
   ```

3. Copy `.env.example` to `.env` (PowerShell: `Copy-Item .env.example .env`). Replace the placeholders with the existing team's Supabase Project URL and publishable client key.

   ```dotenv
   SUPABASE_URL=https://YOUR_PROJECT.supabase.co
   SUPABASE_PUBLISHABLE_KEY=YOUR_PUBLISHABLE_KEY
   ```

   Flutter bundles `.env` as an asset. Only public client configuration belongs in this file. To review signed-in workflows, obtain authorized accounts for the relevant roles from the project team. The hosted environment supplies the schema, Storage policies, RPCs, Auth settings and functions needed for end-to-end use. See the [backend inventory](docs/backend_submission.md) for setup boundaries and deployment status.

4. Start the Web or Android client.

   ```sh
   flutter run -d chrome --web-port=3000
   flutter devices
   flutter run -d ANDROID_DEVICE_ID
   ```

   Replace `ANDROID_DEVICE_ID` with an ID from `flutter devices`. Android Studio and Flutter generate machine-specific Android files and Flutter supplies the standard Gradle wrapper on the first build. The Chrome port follows the project's local email-link convention. Invitation links depend on the existing Supabase Auth redirect allowlist and the deployed sender's destination.

5. Run the Flutter checks and produce a Web release.

   ```sh
   flutter analyze
   flutter test
   flutter build web --release
   ```

   Web output is written to `build/web/`. If Windows Application Control blocks optional Flutter font subsetting, retry with `flutter build web --release --no-tree-shake-icons`. After copying `.env.example` to `.env`, the placeholder values suffice for offline Flutter tests and compilation. Use the actual public settings for hosted features.

## Security and data protection

Role and company checks guard restricted actions. PostgreSQL RLS and RPC checks protect scoped records, while private Storage policies and short-lived signed URLs govern file access. Attachment Edge Functions enforce supported types, sizes and file-content checks. Keep service credentials, signing keys and provider secrets in the authorized backend or deployment environment. Availability of a UI action depends on the server's authorization and current record state.

## Testing and verification

The Flutter suite covers startup, auth and routing, responsive layouts, recruitment and offer workflows, Nearby Jobs, chat, scheduling, attendance, closure and settlement. Repository and transport tests use local fixtures and mocked responses. See [verification results](docs/submission_verification.md) for the development and assessment checks. The [QA configuration guide](docs/qa_configuration.md) covers owner-approved debug runs.

## Known limitations

- Payment settlement records a simulation. It sends no money and provides no bank payout or live gateway processing.
- Basic chat attachment validation provides no antivirus protection. Automatic cleanup of abandoned uploads is deferred in the documented demo configuration.
- The engagement reservation recovery listing RPC is a prepared candidate with no deployment evidence in the submission baseline. The Manage Work recovery list depends on it.
- Hiring Membership is disabled by default and requires separate backend acceptance. Other optional capabilities depend on the deployed RPC, Storage and Edge Function contracts.
- The included SQL represents a partial backend history. A new Supabase project requires separately obtained and reviewed backend sources and configuration. Android and browser coverage is recorded in the verification notes.

## Project contributors

- Chern Hao
- Jiazheng23

Contributor names follow the project Git author records. See the [technical documentation index](docs/README.md) and [submission manifest](docs/submission_manifest.md).
