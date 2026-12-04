import 'dart:async';

import 'package:jobmate/features/disputes/dispute_gateway.dart';

AdminDisputeQueuePage fixtureAdminDisputePage(
  List<Map<String, dynamic>> rows, {
  required int limit,
  required int offset,
}) => (
  rows: [
    for (final row in rows.skip(offset).take(limit))
      {
        'entry_key': row['dispute_id'],
        'status_summary': row['status'],
        'latest_created_at': row['created_at'],
        'dispute_count': 1,
        'total_count': rows.length,
        'total_dispute_count': rows.length,
        'categories': [row['category']],
        'children': [row],
      },
  ],
  supportsSort: true,
);

/// Supplies only the list endpoint used by offline dispute-list fixtures.
class DisputeListFixture implements DisputeGateway {
  final result = Completer<List<Map<String, dynamic>>>();

  @override
  Future<List<Map<String, dynamic>>> list(
    bool admin, {
    required int limit,
    required int offset,
  }) async {
    final rows = await result.future;
    return rows.skip(offset).take(limit).toList();
  }

  @override
  Future<AdminDisputeQueuePage> adminQueue({
    required String? search,
    required String? category,
    required String? status,
    required AdminDisputeSort sort,
    required int limit,
    required int offset,
  }) async => fixtureAdminDisputePage(
    await result.future,
    limit: limit,
    offset: offset,
  );

  @override
  Never noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
