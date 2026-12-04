import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../chat/mediation_messages.dart';

/// Enable only after the separately reviewed signal publication is installed.
const _reputationSignalsEnabled = bool.fromEnvironment(
  'JOBMATE_REPUTATION_REALTIME_SIGNALS',
);

abstract interface class ReputationInvalidationSource {
  Stream<void> changes(String actorId, {required bool employer});
}

class SupabaseReputationInvalidationSource
    implements ReputationInvalidationSource {
  SupabaseReputationInvalidationSource(this.client);

  final SupabaseClient client;

  @override
  Stream<void> changes(String actorId, {required bool employer}) {
    RealtimeChannel? channel;
    var subscribed = false;
    late final StreamController<void> events;
    void invalidate() {
      if (!events.isClosed && client.auth.currentUser?.id == actorId) {
        events.add(null);
      }
    }

    events = StreamController<void>(
      onListen: () {
        if ((!mediationMessagesEnabled && !_reputationSignalsEnabled) ||
            client.auth.currentUser?.id != actorId) {
          return;
        }
        final active = channel = client.channel(
          'reputation-${const Uuid().v4()}',
        );
        for (final event in [
          PostgresChangeEvent.insert,
          PostgresChangeEvent.update,
        ]) {
          if (mediationMessagesEnabled) {
            active.onPostgresChanges(
              event: event,
              schema: 'public',
              table: disputeInvalidationsTable,
              filter: const PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'kind',
                value: 'dispute',
              ),
              callback: (_) => invalidate(),
            );
          }
          if (_reputationSignalsEnabled) {
            active.onPostgresChanges(
              event: event,
              schema: 'public',
              table: 'jobmate_reputation_invalidations_v1',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: employer ? 'kind' : 'scope_id',
                value: employer ? 'company' : actorId,
              ),
              callback: (_) => invalidate(),
            );
          }
        }
        active.subscribe((status, _) {
          if (status != RealtimeSubscribeStatus.subscribed) return;
          // The screen reads on entry. Subsequent connects repair missed events.
          if (subscribed) invalidate();
          subscribed = true;
        });
      },
      onCancel: () async {
        if (channel case final active?) {
          try {
            await client.removeChannel(active);
          } catch (_) {
            // Subscription cleanup must not alter the displayed summary.
          }
        }
        unawaited(events.close());
      },
    );
    return events.stream;
  }
}
