import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'mediation_messages.dart';

abstract class ChatRealtime {
  Future<void> listen(String? conversationId, void Function() reconcile);
  Future<void> stop();
}

/// Events are invalidations only. All visible data is reloaded through Chat RPCs.
class SupabaseChatRealtime implements ChatRealtime {
  SupabaseChatRealtime(
    this.client, {
    this.workforce = false,
    this.mediationOnly = false,
    this.recheckAccess = true,
    this.readMembershipEvents,
  });
  static int _instances = 0;
  final int _instance = ++_instances;
  final SupabaseClient client;
  final bool workforce, mediationOnly, recheckAccess;
  final bool Function()? readMembershipEvents;
  RealtimeChannel? _channel;
  int _generation = 0;
  Timer? _debounce;
  Timer? _accessRecheck;

  @override
  Future<void> listen(String? conversationId, void Function() reconcile) async {
    final expected = _generation + 1;
    await stop();
    if (expected != _generation) return;
    final generation = expected;
    void invalidate() {
      if (generation != _generation) return;
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 150), () {
        if (generation == _generation) reconcile();
      });
    }

    final channel = client.channel(
      'chat-ui-$_instance-$generation-${conversationId ?? 'list'}',
    );
    for (final event in [
      PostgresChangeEvent.insert,
      PostgresChangeEvent.update,
    ]) {
      if (!workforce && !mediationOnly) {
        channel.onPostgresChanges(
          event: event,
          schema: 'public',
          table: 'chat_conversations',
          callback: (_) => invalidate(),
        );
      }
      if (!workforce && mediationMessagesEnabled) {
        channel.onPostgresChanges(
          event: event,
          schema: 'public',
          table: disputeInvalidationsTable,
          filter: conversationId == null
              ? const PostgresChangeFilter(
                  type: PostgresChangeFilterType.eq,
                  column: 'kind',
                  value: 'mediation',
                )
              : PostgresChangeFilter(
                  type: PostgresChangeFilterType.eq,
                  column: 'scope_id',
                  value: conversationId,
                ),
          callback: (change) {
            if (change.newRecord['kind'] == 'mediation') invalidate();
          },
        );
        final actor = client.auth.currentUser?.id;
        if (actor != null) {
          channel.onPostgresChanges(
            event: event,
            schema: 'public',
            table: disputeInvalidationsTable,
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'scope_id',
              value: actor,
            ),
            callback: (change) {
              if (const {
                'receipt',
                'access',
              }.contains(change.newRecord['kind'])) {
                invalidate();
              }
            },
          );
        }
      }
    }
    if (!mediationOnly && (conversationId != null || workforce)) {
      channel.onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: workforce ? 'workforce_chat_messages' : 'chat_messages',
        filter: workforce || conversationId == null
            ? null
            : PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'conversation_id',
                value: conversationId,
              ),
        callback: (_) => invalidate(),
      );
    }
    if (workforce && readMembershipEvents?.call() == true) {
      channel.onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'workforce_chat_events',
        filter: conversationId == null
            ? null
            : PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'conversation_id',
                value: conversationId,
              ),
        callback: (_) => invalidate(),
      );
    }
    _channel = channel;
    if (workforce && recheckAccess) {
      // Removal cannot rely on a message feed that stops delivering once access ends.
      _accessRecheck = Timer.periodic(
        const Duration(seconds: 15),
        (_) => invalidate(),
      );
    }
    channel.subscribe((status, _) {
      // Initial subscribe and reconnect both repair gaps with authoritative reads.
      if (status == RealtimeSubscribeStatus.subscribed) invalidate();
    });
  }

  @override
  Future<void> stop() async {
    ++_generation;
    _debounce?.cancel();
    _debounce = null;
    _accessRecheck?.cancel();
    _accessRecheck = null;
    final channel = _channel;
    _channel = null;
    if (channel != null) {
      try {
        await client.removeChannel(channel);
      } catch (_) {
        /* No raw logs. */
      }
    }
  }
}
