import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'workspace_memory.dart';
import 'workspace_branches.dart';
import 'app_routes.dart';

final _sessions = Expando<WorkspaceMemory>();
const workspaceFreshness = Duration(seconds: 30);
const _workspaceAccountKey = 'workspace-account';

typedef WorkspaceAccount = ({
  String id,
  String role,
  String status,
  String? name,
  String? avatarUrl,
  String? phone,
  String? verificationStatus,
});

bool workspaceAccessDenied(Object error) =>
    error is AuthException ||
    (error is FunctionException && const {401, 403}.contains(error.status)) ||
    (error is PostgrestException &&
        const {
          '42501',
          'PGRST301',
          'PGRST302',
          'PGRST303',
        }.contains(error.code));

WorkspaceAccount? recentWorkspaceAccount(SupabaseClient client) =>
    workspaceSession(
      client,
    ).peek<WorkspaceAccount>(_workspaceAccountKey, maxAge: workspaceFreshness);

void invalidateWorkspaceAccount(SupabaseClient client, String actorId) {
  final memory = workspaceSession(client);
  if (memory.actorId == actorId) {
    memory.invalidate((key) => key == _workspaceAccountKey);
  }
}

Future<WorkspaceAccount?> loadWorkspaceAccount(
  SupabaseClient client, {
  bool reuseFresh = false,
}) async {
  final id = client.auth.currentSession?.user.id;
  if (id == null) return null;
  final memory = workspaceSession(client);
  final revision = memory.revision;
  final account = await memory.read(_workspaceAccountKey, () async {
    final row = await client
        .from('users')
        .select(
          'role, status, name, profile_image_url, phone_num, verification_status',
        )
        .eq('user_id', id)
        .single();
    return (
      id: id,
      role: row['role'] as String,
      status: row['status'] as String,
      name: row['name'] as String?,
      avatarUrl: row['profile_image_url'] as String?,
      phone: row['phone_num'] as String?,
      verificationStatus: row['verification_status'] as String?,
    );
  }, freshFor: reuseFresh ? workspaceFreshness : Duration.zero);
  if (client.auth.currentSession?.user.id != id ||
      memory.revision != revision) {
    return null;
  }
  memory.observeAccess('account', (account.role, account.status));
  return memory.revision == revision ? account : null;
}

Future<bool> verifyWorkspaceRole(
  SupabaseClient client,
  String role, {
  bool reuseFresh = false,
}) async {
  final account = await loadWorkspaceAccount(client, reuseFresh: reuseFresh);
  return account?.role == role && account?.status == 'active';
}

// Share simultaneous access reads without retaining a permission decision.
Future<FunctionResponse> checkWorkspaceAdminAccess(SupabaseClient client) =>
    workspaceSession(client).read(
      ('administrator', 'workspace-access'),
      () => client.functions.invoke(
        'admin-invitations',
        body: const {'action': 'check_access'},
      ),
      storeResult: false,
    );

Future<Map<String, dynamic>?> loadWorkspaceAdminProfile(
  SupabaseClient client,
  String actor,
) async {
  final memory = workspaceSession(client);
  if (memory.actorId != actor) return null;
  final result = await memory.read(
    ('administrator', 'workspace-profile'),
    () async => (
      profile: await client
          .from('administrator_profiles')
          .select('*')
          .eq('user_id', actor)
          .maybeSingle(),
    ),
    storeResult: false,
  );
  return result.profile;
}

WorkspaceMemory workspaceSession(SupabaseClient client) {
  return _sessions[client] ??= _createSession(client);
}

WorkspaceMemory _createSession(SupabaseClient client) {
  var sessionReadable = true;
  String? actor() =>
      sessionReadable ? client.auth.currentSession?.user.id : null;
  var previous = actor();
  final memory = WorkspaceMemory(
    actor: actor,
    discardOnFailure: workspaceAccessDenied,
  );
  client.auth.onAuthStateChange.listen(
    (event) {
      sessionReadable = true;
      final current = actor();
      if (previous != current ||
          event.event == AuthChangeEvent.signedOut ||
          event.event == AuthChangeEvent.userUpdated) {
        previous = current;
        memory.reset();
      }
    },
    onError: (Object _) {
      sessionReadable = false;
      previous = null;
      memory.reset();
    },
  );
  return memory;
}

class SessionWorkspacePage extends StatefulWidget {
  const SessionWorkspacePage({
    super.key,
    required this.memory,
    required this.path,
    required this.child,
  });

  final WorkspaceMemory memory;
  final String path;
  final Widget child;

  @override
  State<SessionWorkspacePage> createState() => _SessionWorkspacePageState();
}

class _SessionWorkspacePageState extends State<SessionWorkspacePage> {
  int? _shownRevision;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.memory,
    builder: (context, _) {
      final revision = widget.memory.revision;
      if (WorkspaceBranch.isHosted(context) &&
          !WorkspaceBranch.isSelected(context) &&
          _shownRevision != revision) {
        return const SizedBox.shrink();
      }
      final view = widget.memory.view(widget.path);
      if (view == null &&
          widget.path != AppRoutes.home &&
          WorkspaceBranch.isHosted(context)) {
        return const SizedBox.shrink();
      }
      _shownRevision = revision;
      return KeyedSubtree(
        key: ValueKey((widget.path, revision)),
        child: view == null
            ? widget.child
            : WorkspaceViewScope(
                view: view,
                child: PageStorage(bucket: view.bucket, child: widget.child),
              ),
      );
    },
  );
}
