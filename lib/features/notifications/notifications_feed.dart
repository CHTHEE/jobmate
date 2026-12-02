import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'notifications_repository.dart';

/// One foreground poll per client, shared by the bell and notification views.
class NotificationsFeed with WidgetsBindingObserver {
  NotificationsFeed(NotificationsSource source)
    : repository = NotificationsRepository(source) {
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      final state = WidgetsBinding.instance.lifecycleState;
      if (state == null || state == AppLifecycleState.resumed) refresh();
    });
    unawaited(repository.load());
  }

  static final _feeds = Expando<NotificationsFeed>();
  final NotificationsRepository repository;
  late final Timer _timer;
  SupabaseClient? _client;
  int _users = 1;

  static NotificationsFeed acquire(SupabaseClient client) {
    final existing = _feeds[client];
    if (existing != null) {
      existing._users++;
      return existing;
    }
    final feed = NotificationsFeed(SupabaseNotificationsSource(client));
    feed._client = client;
    return _feeds[client] = feed;
  }

  void refresh() => unawaited(repository.load(background: true));

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refresh();
  }

  void release() {
    if (--_users != 0) return;
    if (_client case final client?) {
      scheduleMicrotask(() {
        if (_users != 0) return;
        _feeds[client] = null;
        _dispose();
      });
      return;
    }
    _dispose();
  }

  void _dispose() {
    _timer.cancel();
    WidgetsBinding.instance.removeObserver(this);
    repository.dispose();
  }
}

class NotificationsBell extends StatefulWidget {
  const NotificationsBell({super.key, this.feed});

  final NotificationsFeed? feed;

  @override
  State<NotificationsBell> createState() => _NotificationsBellState();
}

class _NotificationsBellState extends State<NotificationsBell> {
  NotificationsFeed? _shared;

  @override
  void initState() {
    super.initState();
    if (widget.feed == null) {
      try {
        _shared = NotificationsFeed.acquire(Supabase.instance.client);
      } on AssertionError {
        // Standalone widgets can render before Supabase is initialized.
      }
    }
  }

  @override
  void dispose() {
    _shared?.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const icon = Icon(Icons.notifications_none_outlined);
    final repository = (widget.feed ?? _shared)?.repository;
    if (repository == null) return icon;
    return ListenableBuilder(
      listenable: repository,
      builder: (_, _) => Semantics(
        label: repository.hasUnread ? 'Unread notifications' : null,
        child: Badge(
          isLabelVisible: repository.hasUnread,
          smallSize: 8,
          child: icon,
        ),
      ),
    );
  }
}
