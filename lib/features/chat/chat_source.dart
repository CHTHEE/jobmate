import 'package:supabase_flutter/supabase_flutter.dart';

import 'chat_models.dart';

abstract class ChatSource {
  String? get userId;
  Stream<String?> get accountChanges;
  Future<Object?> getOrCreate(String applicationId);
  Future<Object?> conversations({
    required int limit,
    ChatConversationCursor? before,
    String? conversationId,
  });
  Future<Object?> messages(
    String conversationId, {
    required int limit,
    int? beforeSequence,
  });
  Future<Object?> send(PendingChatSend pending);
  Future<Object?> markRead(String conversationId, String messageId);
}

class SupabaseChatSource implements ChatSource {
  SupabaseChatSource(
    this.client, {
    this.attachmentsEnabled = false,
    this.mediationEnabled = false,
    this.mediationOnly = false,
  });
  final SupabaseClient client;
  final bool attachmentsEnabled;
  final bool mediationEnabled, mediationOnly;
  final _mediationIds = <String>{};
  String? _conversationActor;
  bool _isMediation(String id) =>
      mediationOnly ||
      (mediationEnabled &&
          _conversationActor == userId &&
          _mediationIds.contains(id));
  @override
  String? get userId => client.auth.currentUser?.id;
  @override
  Stream<String?> get accountChanges =>
      client.auth.onAuthStateChange.map((event) => event.session?.user.id);

  Future<Object?> chatRpc(String name, Map<String, Object?> params) async {
    if (mediationOnly && !mediationEnabled) {
      throw const AuthException(
        'Mediation Messages is unavailable in this build.',
      );
    }
    final actor = userId;
    if (actor == null) throw const AuthException('Sign in to access Chat.');
    final result = await client
        .rpc(name, params: params)
        .retry(enabled: false, requestTimeout: const Duration(seconds: 30));
    if (userId != actor) throw const AuthException('Chat account changed.');
    return result;
  }

  @override
  Future<Object?> getOrCreate(String applicationId) async {
    if (mediationOnly) {
      throw const AuthException('Application chat unavailable.');
    }
    return chatRpc('get_or_create_chat_conversation', {
      'p_application_id': chatUuid(applicationId),
    });
  }

  Future<void> archiveMediation(String groupId) async {
    if (!mediationEnabled || !_isMediation(groupId)) {
      throw const AuthException('Mediation unavailable.');
    }
    await chatRpc('archive_dispute_mediation_v1', {
      'p_group_id': chatUuid(groupId),
    });
  }

  @override
  Future<Object?> conversations({
    required int limit,
    ChatConversationCursor? before,
    String? conversationId,
  }) async {
    final actor = userId;
    if (actor != _conversationActor) {
      _conversationActor = actor;
      _mediationIds.clear();
    }
    final result = await chatRpc(
      mediationEnabled
          ? 'list_jobmate_messages_v1'
          : 'list_my_chat_conversations',
      {
        'p_limit': limit,
        'p_before_activity_at': before?.activityAt.toUtc().toIso8601String(),
        'p_before_conversation_id': before == null
            ? null
            : chatUuid(before.conversationId),
        'p_conversation_id': conversationId == null
            ? null
            : chatUuid(conversationId),
        if (mediationEnabled) 'p_mediation_only': mediationOnly,
      },
    );
    if (mediationEnabled) {
      for (final row in chatRows(result, limit)) {
        final id = chatUuid(row['conversation_id']);
        if (row['kind'] == 'mediation') {
          _mediationIds.add(id);
        } else if (mediationOnly) {
          throw const AuthException(
            'Unexpected conversation for mediation-only access.',
          );
        } else {
          _mediationIds.remove(id);
        }
      }
    }
    return result;
  }

  @override
  Future<Object?> messages(
    String conversationId, {
    required int limit,
    int? beforeSequence,
  }) => chatRpc(
    _isMediation(conversationId)
        ? 'list_jobmate_mediation_thread_v1'
        : attachmentsEnabled
        ? 'list_chat_messages_basic_v1'
        : 'list_chat_messages',
    {
      (_isMediation(conversationId) ? 'p_group_id' : 'p_conversation_id'):
          chatUuid(conversationId),
      'p_limit': limit,
      'p_before_sequence': beforeSequence,
    },
  );
  @override
  Future<Object?> send(PendingChatSend pending) async {
    if (userId != pending.actorId) {
      throw const AuthException('Chat account changed.');
    }
    final mediation = _isMediation(pending.conversationId);
    return chatRpc(
      mediation ? 'send_jobmate_mediation_text_v1' : 'send_chat_message',
      {
        (mediation ? 'p_group_id' : 'p_conversation_id'):
            pending.conversationId,
        'p_client_request_id': pending.requestId,
        'p_body': pending.body,
      },
    );
  }

  @override
  Future<Object?> markRead(String conversationId, String messageId) {
    final mediation = _isMediation(conversationId);
    return chatRpc(
      mediation
          ? 'mark_jobmate_mediation_read_v1'
          : 'mark_chat_conversation_read',
      {
        (mediation ? 'p_group_id' : 'p_conversation_id'): chatUuid(
          conversationId,
        ),
        'p_message_id': chatUuid(messageId),
      },
    );
  }
}
