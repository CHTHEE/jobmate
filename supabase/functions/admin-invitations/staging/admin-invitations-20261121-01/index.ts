import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { withSupabase } from "jsr:@supabase/server@^1";

const BUILD = "admin-invitations-20261121-01";

export default {
  fetch: withSupabase(
    { auth: "user" },
    async (req, ctx) => {
      const json = (
        body: Record<string, unknown>,
        status = 200,
      ) =>
        Response.json(
          {
            ...body,
            build: BUILD,
          },
          { status },
        );

      if (req.method !== "POST") {
        return json({ error: "Method not allowed." }, 405);
      }

      let body: unknown;

      try {
        body = await req.json();
      } catch {
        return json({ error: "Invalid JSON body." }, 400);
      }

      if (
  body === null ||
  typeof body !== "object" ||
  !("action" in body) ||
  (
    body.action !== "check_access" &&
    body.action !== "send_invitation"
  )
) {
  return json({ error: "Unsupported action." }, 400);
}

      const userId = ctx.userClaims?.id;

      if (!userId) {
        return json({ error: "Please log in first." }, 401);
      }

      try {
        const { data: user, error: userError } =
          await ctx.supabase
            .from("users")
            .select("role, status")
            .eq("user_id", userId)
            .maybeSingle();

        if (userError) throw userError;

        if (
          !user ||
          user.role !== "administrator" ||
          user.status !== "active"
        ) {
          return json(
            {
              error:
                "An active administrator account is required.",
            },
            403,
          );
        }

        const { data: permissions, error: permissionsError } =
          await ctx.supabase
            .from("administrator_profiles")
            .select(
              "can_manage_admin_permissions, can_invite_admins",
            )
            .eq("user_id", userId)
            .maybeSingle();

        if (permissionsError) throw permissionsError;

        if (!permissions) {
          return json(
            { error: "Administrator profile was not found." },
            403,
          );
        }

        // Action 1：只查询权限。
if (body.action === "check_access") {
  return json({
    isAdmin: true,
    canManageAdminPermissions:
      permissions.can_manage_admin_permissions,
    canInviteAdmins:
      permissions.can_manage_admin_permissions ||
      permissions.can_invite_admins,
  });
}

// Action 2：发送邀请。
if (
  !permissions.can_manage_admin_permissions &&
  !permissions.can_invite_admins
) {
  return json(
    { error: "You do not have permission to invite administrators." },
    403,
  );
}

const payload = body as Record<string, unknown>;

if (
  typeof payload.invitation_id !== "string" ||
  !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
    .test(payload.invitation_id) ||
  typeof payload.name !== "string" ||
  typeof payload.email !== "string"
) {
  return json(
    { error: "Invitation ID, name and email are required." },
    400,
  );
}

const webUrl = Deno.env.get("JOBMATE_WEB_URL");

if (!webUrl) {
  return json(
    { error: "JOBMATE_WEB_URL is not configured in Edge Function Secrets." },
    500,
  );
}

const callbackUrl = new URL(webUrl);

if (
  callbackUrl.protocol !== "https:" &&
  !(
    callbackUrl.protocol === "http:" &&
    callbackUrl.hostname === "localhost"
  )
) {
  return json(
    { error: "JOBMATE_WEB_URL must use HTTPS or local HTTP." },
    500,
  );
}

const backend = ctx.supabaseAdmin;

// 保存或找回同一次邀请。
// Database 会再次检查发送者权限、Email 和有效期。
const { data: invitation, error: prepareError } =
  await backend.rpc("prepare_admin_invitation", {
    p_actor_id: userId,
    p_invitation_id: payload.invitation_id,
    p_email: payload.email,
    p_name: payload.name,
  });

if (prepareError) {
  if (prepareError.code === "P0001") {
    return json({ error: prepareError.message }, 400);
  }

  if (prepareError.code === "23505") {
    return json(
      { error: "An invitation is already being processed for this email." },
      409,
    );
  }

  throw prepareError;
}

if (!invitation) {
  throw new Error("Invitation preparation returned no data.");
}

// 之前已成功发送，重试时直接返回保存的结果。
if (invitation.status === "pending") {
  return json({
    invitationId: invitation.invitation_id,
    status: "pending",
    expiresAt: invitation.expires_at,
    message: "This invitation was already sent.",
  });
}

if (invitation.status !== "preparing") {
  return json(
    { error: `This invitation is ${invitation.status}.` },
    409,
  );
}

// 查找这次邀请预留的固定 User ID。
const lookup = await backend.auth.admin.getUserById(
  invitation.provisioning_user_id,
);

if (lookup.error && lookup.error.status !== 404) {
  throw lookup.error;
}

let invitedUser = lookup.data.user;

if (!invitedUser) {
  const created = await backend.auth.admin.createUser({
    id: invitation.provisioning_user_id,
    email: invitation.invitee_email,
    email_confirm: false,
    user_metadata: {
      name: invitation.invitee_name,
    },
  });

  if (created.error) {
    // 创建可能成功，但返回结果时断网。
    // 先检查固定 User ID，避免重复创建。
    const recovered = await backend.auth.admin.getUserById(
      invitation.provisioning_user_id,
    );

    if (recovered.error && recovered.error.status !== 404) {
      throw recovered.error;
    }

    invitedUser = recovered.data.user;

    if (!invitedUser) {
      const definiteFailure =
        created.error.status === 400 ||
        created.error.status === 422;

      if (definiteFailure) {
        const { error: failureError } = await backend
          .from("admin_invitations")
          .update({ status: "failed" })
          .eq("invitation_id", invitation.invitation_id)
          .eq("invited_by", userId)
          .eq("status", "preparing");

        if (failureError) throw failureError;

        const emailExists =
          created.error.code === "email_exists" ||
          created.error.code === "user_already_exists";

        return json(
          {
            error: emailExists
              ? "This email is already registered."
              : "Unable to create the invited account. Check the email address.",
          },
          emailExists ? 409 : 400,
        );
      }

      throw created.error;
    }
  } else {
    invitedUser = created.data.user;
  }
}

if (
  !invitedUser ||
  invitedUser.id !== invitation.provisioning_user_id ||
  invitedUser.email?.toLowerCase() !== invitation.invitee_email
) {
  throw new Error("Invited account does not match the reservation.");
}

callbackUrl.searchParams.set(
  "flow",
  "admin-invitation",
);

callbackUrl.searchParams.set(
  "invitation_id",
  invitation.invitation_id,
);

// 上一次请求已经成功发送时，继续完成 Database 记录即可。
if (!invitedUser.invited_at) {
  const sent = await backend.auth.admin.inviteUserByEmail(
    invitation.invitee_email,
    {
      redirectTo: callbackUrl.toString(),
      data: {
        name: invitation.invitee_name,
      },
    },
  );

  if (sent.error) {
    console.error("Invitation email failed:", sent.error);

    return json(
      {
        error: sent.error.status === 429
          ? "Email rate limit reached. Please wait and retry the same invitation."
          : "Unable to send invitation email. Check SMTP settings and Function logs.",
        stage: "send_email",
        code: sent.error.code,
      },
      sent.error.status === 429 ? 429 : 500,
    );
  }

  if (
    sent.data.user?.id !== invitation.provisioning_user_id
  ) {
    throw new Error("Invitation returned an unexpected user.");
  }
}

// 邮件发送后重新检查邀请状态。
// 如果已经 revoked，RPC 不会把它改回 pending。
const { data: completed, error: completeError } =
  await backend.rpc(
    "complete_admin_invitation_delivery",
    {
      p_actor_id: userId,
      p_invitation_id: invitation.invitation_id,
    },
  );

if (completeError) throw completeError;

if (!completed) {
  throw new Error("Invitation completion returned no data.");
}

if (completed.status !== "pending") {
  return json(
    { error: `This invitation is ${completed.status}.` },
    409,
  );
}

return json({
  invitationId: completed.invitation_id,
  status: "pending",
  expiresAt: completed.expires_at,
  message: "Invitation email sent.",
});
      } catch (error) {
  console.error("Admin invitation operation failed:", error);

  return json(
    {
      error:
        "Unable to complete the request. "
        + "Check Function logs and retry using the same invitation ID.",
    },
    500,
  );
}
    },
  ),
};
