import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/navigation/workspace_session.dart';
import 'chat_realtime.dart';
import 'chat_repository.dart';
import 'chat_ui_controller.dart';
import 'mediation_messages.dart';
import 'chat_pending_store.dart';
import 'chat_source.dart';
import 'chat_attachment_models.dart';
import 'workforce_chat_source.dart';

// Stores serialize I/O across page instances, but cache no account rows. Auth
// changes still clear every repository/controller; disk keys remain owner-scoped.
final _pendingStores = <String, LocalChatPendingStore>{};
LocalChatPendingStore sharedChatPendingStore(
  String projectUrl, {
  bool workforce = false,
}) => _pendingStores.putIfAbsent(
  '${Uri.parse(projectUrl).origin}/$workforce',
  () => LocalChatPendingStore(
    storage: SharedPreferencesGotrueAsyncStorage(),
    projectUrl: projectUrl,
    workforce: workforce,
  ),
);

ChatRepository authenticatedChatRepository({
  bool workforce = false,
  bool mediationOnly = false,
}) {
  final client = Supabase.instance.client;
  return ChatRepository(
    workforce: workforce,
    source: workforce
        ? SupabaseWorkforceChatSource(client)
        : SupabaseChatSource(
            client,
            attachmentsEnabled: chatAttachmentsEnabled && !mediationOnly,
            mediationEnabled: mediationMessagesEnabled,
            mediationOnly: mediationOnly,
          ),
    pendingStore: sharedChatPendingStore(
      dotenv.env['SUPABASE_URL']!,
      workforce: workforce,
    ),
  );
}

ChatUiController authenticatedChatUi({
  bool workforce = false,
  bool mediationOnly = false,
}) {
  final client = Supabase.instance.client;
  final repository = authenticatedChatRepository(
    workforce: workforce,
    mediationOnly: mediationOnly,
  );
  final source = repository.source;
  return ChatUiController(
    workspace: workspaceSession(client),
    repository: repository,
    mediationOnly: mediationOnly,
    realtime: SupabaseChatRealtime(
      client,
      workforce: workforce,
      mediationOnly: mediationOnly,
      readMembershipEvents: source is SupabaseWorkforceChatSource
          ? () => source.timelineAvailable
          : null,
    ),
  );
}
