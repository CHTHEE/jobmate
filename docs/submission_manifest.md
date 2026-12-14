# Supervisor submission manifest

The Web and Android assessment package is generated from the Git publication working tree based on `a2df0819fc7ccc3d30bdb4fb9ed19a8c2d9bb4c0`. Source changes are pending review and publication. The archive copies the same Flutter feature code, dependency lockfile, Web and Android source, and selected Supabase implementations. The distribution metadata lists only the assessment targets.

| Retained | Purpose |
| --- | --- |
| `lib/`, `assets/`, `test/` | The Flutter app, assets and existing licenses, plus the complete Flutter test suite and its synthetic fixtures. |
| `android/`, `web/` and root configuration | Web and Android platform sources, dependency manifests, environment template, analyzer settings, and portable launch configuration. Flutter generates the Gradle wrapper and plugin files needed for a local build. |
| `supabase/functions/`, deployment source and tests | Checked-in Edge handlers and shared code, partial migrations, relevant candidates and rollback scripts, targeted diagnostics, and backend tests. The two place-search Dashboard bundles and rollback scripts match the originals recovered from a preserved stash. [Backend inventory](backend_submission.md) |
| Technical documentation and selected tools | Project README, feature and deployment guides, QA configuration, reproducible offline checks, and the verification record. |

| Excluded from the ZIP | Reason |
| --- | --- |
| Git metadata, histories and stashes | The supervisor package contains source only. Git history and local stashes remain in the development repository. |
| iOS, Linux, macOS and Windows scaffolds | The assessment targets Web and Android. Other platform sources remain in the maintained repository. |
| Build artifacts, caches, logs and machine-specific files | Builds, Flutter and Gradle caches, generated platform files, browser profiles, screenshots, and personal IDE settings regenerate locally. |
| Private files and hosted evidence | Local environment and QA settings, private hosted catalog CSVs, account-level evidence and credentials stay outside the archive. |
| Development-only history and tools | Historical reviews, duplicate guarded SQL copies, evidence-dependent preparation tools and legacy scanner tooling remain available in the repository when useful for maintenance or audit. The ZIP retains active application and backend checks. |

See the [verification record](submission_verification.md) for the checks from the development checkout and independently regenerated package.
