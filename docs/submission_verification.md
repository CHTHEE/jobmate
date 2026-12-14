# Submission verification

Verified on 14 December 2026 using Flutter 3.50.1 and Dart 3.14.0 on Windows. The publication working tree was based on `a2df0819fc7ccc3d30bdb4fb9ed19a8c2d9bb4c0`. The isolated supervisor package used the same application code and dependency lockfile.

| Check | Development checkout | Supervisor package |
| --- | --- | --- |
| Locked dependency resolution | Passed with `flutter pub get --enforce-lockfile`. Pub reported 28 newer versions outside the lockfile constraints. | Passed with the same lockfile. |
| Flutter analysis | Passed with no issues. | Passed with no issues. |
| Flutter full test suite | 2,414 passed. | 2,414 passed. |
| Controlled QA configuration | 41 focused Chat and Work Evidence tests passed with explicitly configured synthetic IDs and local mocks. | The full suite passed with the synthetic defaults. |
| Offline Node checks | 144 passed, including the historical Chat checksum and mock-scanner tests. | 117 passed. Historical tests that require private approval copies or scanner tooling are outside the archive. |
| Dart formatting | Both changed Dart files passed. The repository-wide dry run identified nine pre-existing differences. Their Git contents match the baseline. | The same changed Dart files are included. |
| Web release | Windows Application Control blocked Flutter's optional font subsetting. The retry with `--no-tree-shake-icons` passed. | Release built with `--no-tree-shake-icons`. |
| Android debug APK | Built successfully with dependency and toolchain warnings. | Built successfully with dependency and toolchain warnings. |
| Browser smoke test | The Web compilation was verified in the checkout. | Headless Chrome verified startup and assets, registration and return, recovery entry, policy pages, narrow viewport, reload and ten protected-route redirects to Sign In. Hosted requests were blocked. |
| Documentation links | Local Markdown targets resolved. All 44 unique public external URLs returned HTTP 200. | Included local Markdown targets resolved. |

The browser checks were signed-out. Android device behavior, hosted SQL and RLS behavior, provider calls, email delivery and signed-in hosted workflows were outside final verification. No hosted SQL, Edge Function deployment or record changes were performed. The package contains source, configuration templates and maintenance references. Build outputs, local credentials and test artifacts are excluded.
