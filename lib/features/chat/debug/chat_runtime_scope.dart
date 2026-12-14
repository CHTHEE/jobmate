import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../chat_models.dart';
import '../chat_source.dart';

// Synthetic defaults are used by the offline controller and transport tests.
const approvedChatApplication = String.fromEnvironment(
  'JOBMATE_QA_CHAT_APPLICATION_ID',
  defaultValue: '00000000-0000-4000-8000-f0f000000001',
);
const approvedChatSeeker = String.fromEnvironment(
  'JOBMATE_QA_CHAT_SEEKER_ID',
  defaultValue: '00000000-0000-4000-8000-f0f000000002',
);
const approvedChatEmployer = String.fromEnvironment(
  'JOBMATE_QA_CHAT_EMPLOYER_ID',
  defaultValue: '00000000-0000-4000-8000-f0f000000003',
);

final _hasApprovedChatScope = _validateApprovedChatScope();

bool _validateApprovedChatScope() {
  const ids = [
    approvedChatApplication,
    approvedChatSeeker,
    approvedChatEmployer,
  ];
  final uuid = RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$');
  final fixtureCount = ids
      .where((id) => id.startsWith('00000000-0000-4000-8000-f0f00000000'))
      .length;
  return ids.every(uuid.hasMatch) &&
      ids.toSet().length == ids.length &&
      (fixtureCount == 0 || fixtureCount == ids.length);
}

String? approvedChatRole(String? actor) => !_hasApprovedChatScope
    ? null
    : switch (actor) {
        approvedChatSeeker => 'job_seeker',
        approvedChatEmployer => 'employer',
        _ => null,
      };
String? approvedChatBody(String? actor) => switch (approvedChatRole(actor)) {
  'job_seeker' => 'Hi, this is a JobMate Chat QA test.',
  'employer' => 'Hello, employer reply received. Chat QA test.',
  _ => null,
};
String approvedChatRequestId(String? actor) {
  if (approvedChatRole(actor) == null) {
    throw StateError('Participant outside approved trial.');
  }
  // Same identity across reloads, tabs, devices and cleared local retry storage.
  // Backend uniqueness + exact body permits only one logical message per sender.
  return const Uuid().v5(
    Namespace.url.value,
    'jobmate/approved-chat-qa/2026-11-13/$approvedChatApplication/$actor',
  );
}

/// Defense at the RPC boundary as well as the controller/buttons. Reads delegate
/// normally. This wraps the existing source; it adds no authentication or RPCs.
class ScopedChatRuntimeSource implements ChatSource {
  ScopedChatRuntimeSource(this.delegate, {required this.writePermit});
  final ChatSource delegate;
  final bool Function() writePermit;
  String? _conversation;
  void bindConversation(ChatConversation row) {
    if (row.applicationId != approvedChatApplication ||
        _conversation != null && _conversation != row.id) {
      throw StateError('Conversation outside approved trial.');
    }
    _conversation = row.id;
  }

  void _guard([String? conversation]) {
    if (!kDebugMode ||
        !writePermit() ||
        approvedChatRole(userId) == null ||
        conversation != null && conversation != _conversation) {
      throw StateError('Write outside approved Chat scope.');
    }
  }

  @override
  String? get userId => delegate.userId;
  @override
  Stream<String?> get accountChanges => delegate.accountChanges;
  @override
  Future<Object?> getOrCreate(String applicationId) async {
    _guard();
    if (applicationId != approvedChatApplication) {
      throw StateError('Application outside approved trial.');
    }
    return delegate.getOrCreate(applicationId);
  }

  @override
  Future<Object?> send(PendingChatSend pending) async {
    _guard(pending.conversationId);
    if (pending.actorId != userId ||
        pending.requestId != approvedChatRequestId(userId) ||
        pending.body != approvedChatBody(userId)) {
      throw StateError('Only the fixed approved message/request is permitted.');
    }
    return delegate.send(pending);
  }

  @override
  Future<Object?> markRead(String conversationId, String messageId) async {
    _guard(conversationId);
    return delegate.markRead(conversationId, messageId);
  }

  @override
  Future<Object?> conversations({
    required int limit,
    ChatConversationCursor? before,
    String? conversationId,
  }) => delegate.conversations(
    limit: limit,
    before: before,
    conversationId: conversationId,
  );
  @override
  Future<Object?> messages(
    String conversationId, {
    required int limit,
    int? beforeSequence,
  }) => delegate.messages(
    conversationId,
    limit: limit,
    beforeSequence: beforeSequence,
  );
}
