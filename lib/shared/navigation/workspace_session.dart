import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'workspace_memory.dart';
import 'workspace_branches.dart';
import 'app_routes.dart';

final _sessions = Expando<WorkspaceMemory>();
const workspaceFreshness = Duration(seconds: 30);

bool workspaceAccessDenied(Object error) =>
    error is AuthException ||
    (error is FunctionException && const {401, 403}.contains(error.status)) ||
    (error is PostgrestException &&
        const {'42501', 'PGRST301', 'PGRST302', 'PGRST303'}.contains(error.code));

Future<bool> verifyWorkspaceRole(SupabaseClient client, String role) async {
  final id = client.auth.currentSession?.user.id;
  if (id == null) return false;
  final memory = workspaceSession(client);
  final revision = memory.revision;
  final account = await memory.read(
    (role, 'live-role-check'),
    () async =>
        client.from('users').select('role, status').eq('user_id', id).single(),
    storeResult: false,
  );
  if (client.auth.currentSession?.user.id != id ||
      memory.revision != revision) {
    return false;
  }
  memory.observeAccess('account', (account['role'], account['status']));
  return memory.revision == revision &&
      account['role'] == role && account['status'] == 'active';
}

WorkspaceMemory workspaceSession(SupabaseClient client) {
  return _sessions[client] ??= _createSession(client);
}

WorkspaceMemory _createSession(SupabaseClient client) {
  var sessionReadable = true;
  String? actor() => sessionReadable ? client.auth.currentSession?.user.id : null;
  var previous = actor();
  final memory = WorkspaceMemory(
    actor: actor,
    discardOnFailure: workspaceAccessDenied,
  );
  client.auth.onAuthStateChange.listen((event) {
    sessionReadable = true;
    final current = actor();
    if (previous != current ||
        event.event == AuthChangeEvent.signedOut ||
        event.event == AuthChangeEvent.userUpdated) {
      previous = current;
      memory.reset();
    }
  }, onError: (Object _) {
    sessionReadable = false;
    previous = null;
    memory.reset();
  });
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
          !WorkspaceBranch.isSelected(context) && _shownRevision != revision) {
        return const SizedBox.shrink();
      }
      final view = widget.memory.view(widget.path);
      if (view == null && widget.path != AppRoutes.home &&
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
