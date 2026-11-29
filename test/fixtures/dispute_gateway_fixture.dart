import 'dart:async';

import 'package:jobmate/features/disputes/dispute_gateway.dart';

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
  Never noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
