# Admin invitation Edge correction gate

The exact deployed `admin-invitations-20261027-02` source was supplied separately.
Its SHA-256 is
`AFFEAAB8FAD9DB0BEB71AE9175AD3E56911811A98C3CBFAD130B61904CE0EC4B`.
The checked-in `supabase/functions/admin-invitations/index.ts` remains an older,
`check_access`-only implementation and is not the correction baseline.

The targeted source patch is
`supabase/functions/admin-invitations/admin-invitations-20261027-02-superadmin-effective.patch`.
It changes only the two raw invitation-permission decisions. The build marker is
deliberately not changed by that authorization-only diff.

The complete staged release artifact is now:

- source: `supabase/functions/admin-invitations/staging/admin-invitations-20261121-01/index.ts`
- build: `admin-invitations-20261121-01`
- exact file SHA-256:
  `6ADE95EDBF4D6F5676825A8AA4E0302A8AD38ECF365A721B646B7E1F24613E34`
- encoding: UTF-8 without BOM, LF line endings, one final LF

Its `RELEASE.md` records the exact byte/newline policy, SHA reconciliation,
logical three-change diff, and static verification. The preserved source was
not overwritten. No Edge deployment has been performed.

The only intended authorization delta is:

- `check_access`: report invitation access for an active Administrator when
  `can_manage_admin_permissions OR can_invite_admins` is true.
- `send_invitation`: after independently authenticating the caller, allow the
  same effective predicate. Continue deriving the actor from the verified JWT;
  never trust a client-supplied actor UUID.

The database workflow must be corrected first by
`superadmin_effective_invitation_database_candidate.sql`. Edge deployment must
remain blocked until the patch is applied to a byte-matching deployed baseline
and a real JWT test can prove ordinary Admin denial, delegated inviter access,
Superadmin access, expiry, revocation, retry/idempotency, and generic error
redaction.
