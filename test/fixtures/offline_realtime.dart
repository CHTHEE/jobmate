import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:web_socket_channel/web_socket_channel.dart';

final offlineRealtimeOptions = RealtimeClientOptions(
  transport: (_, _) => _OfflineRealtimeSocket(),
  timeout: const Duration(milliseconds: 100),
  disconnectOnEmptyChannelsAfter: Duration.zero,
);

class _OfflineRealtimeSocket extends Fake implements WebSocketChannel {
  final _incoming = StreamController<Object?>();

  @override
  late final WebSocketSink sink = _OfflineRealtimeSink(_incoming);
  @override
  Stream<Object?> get stream => _incoming.stream;
  @override
  Future<void> get ready => Future.value();
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;
}

class _OfflineRealtimeSink extends Fake implements WebSocketSink {
  _OfflineRealtimeSink(this.incoming);
  final StreamController<Object?> incoming;

  @override
  void add(Object? event) {}
  @override
  Future<void> close([int? closeCode, String? closeReason]) async {
    unawaited(incoming.close());
  }
}
