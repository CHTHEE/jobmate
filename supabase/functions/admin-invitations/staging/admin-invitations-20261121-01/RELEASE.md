# Admin invitations staged Edge release

This directory is preparation only. Nothing in it authorizes or performs an
Edge Function deployment, database write, account creation, or invitation.

## Artifact identity

- Preserved deployed build: `admin-invitations-20261027-02`
- Preserved deployed source SHA-256:
  `AFFEAAB8FAD9DB0BEB71AE9175AD3E56911811A98C3CBFAD130B61904CE0EC4B`
- Staged build: `admin-invitations-20261121-01`
- Exact staged `index.ts` SHA-256:
  `6ADE95EDBF4D6F5676825A8AA4E0302A8AD38ECF365A721B646B7E1F24613E34`

The staged file is UTF-8 without a BOM, uses LF line endings, and ends with one
LF. The preserved source is UTF-8 without a BOM, uses CRLF line endings, and
has no final newline. Hashes are over exact file bytes, so these byte-level
newline differences are intentionally part of the recorded artifact identity.
The exact staging path is pinned to LF in the repository `.gitattributes` so a
Windows checkout does not silently invalidate the recorded artifact hash.

## Approved logical changes

Only these three source changes are present when CRLF/LF differences are
ignored:

1. Set `BUILD` to `admin-invitations-20261121-01`.
2. Return `can_manage_admin_permissions || can_invite_admins` from
   `check_access` as `canInviteAdmins`.
3. Allow `send_invitation` unless both permissions are false.

Request parsing, active-Administrator validation, payload validation,
`JOBMATE_WEB_URL` validation, database RPC parameters, idempotent reservation,
Auth-user recovery, email delivery, completion, expiry/status behavior, error
responses, and response fields are otherwise unchanged.

## SHA reconciliation

Applying only the two authorization hunks to the exact preserved source did
not reproduce the previously documented
`3495D3CB291A583A13D385DCDDF5F17BDC323781A9A4DF9AC1DABD26F8CCE1D1`.
The exact patched content produced different hashes under CRLF/LF and
final-newline variants. Therefore that earlier value is not an approved
release hash. The staged hash above was calculated only after the final build
identifier and exact newline policy were fixed.

## Verification performed

- Original file SHA-256: matched the reviewed baseline.
- UTF-8 strict decoding: passed for original and staged files.
- Logical diff: exactly the three approved changes above.
- `deno check`: passed for the staged file.
- `deno fmt --check`: failed because the preserved deployed source is not Deno
  formatted. The staged artifact was deliberately not reformatted because that
  would introduce broad unrelated source changes.
- No Supabase invocation, database SQL, invitation, or deployment occurred.

