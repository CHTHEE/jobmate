import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/navigation/workspace_session.dart';
import '../../shared/theme/jobmate_theme.dart';
import '../notifications/notifications_feed.dart';
import 'chat_download.dart';
import 'chat_models.dart';
import 'chat_source.dart';
import 'chat_realtime.dart';
import 'chat_read_events.dart';
import 'mediation_messages.dart';
import 'workforce_chat_source.dart';

/// Counts incoming unread messages across list pages, capped for display.
/// No message retrieval or read-cursor writes happen from navigation.
class ChatUnreadController extends ChangeNotifier {
  ChatUnreadController(this.source, {this.realtime, this.workforce = false}) {
    _actor = source.userId;
    _auth = source.accountChanges.listen((actor) {
      if (_disposed || actor == _actor) return;
      _actor = actor;
      ++_request;
      _refreshing = null;
      _refreshAgain = false;
      _unreadCount = 0;
      _periods = null;
      _discoveries.clear();
      _opened.clear();
      notifyListeners();
      unawaited(start());
    });
    _readInvalidations.addListener(_invalidate);
  }
  final ChatSource source;
  final ChatRealtime? realtime;
  final bool workforce;
  ValueNotifier<int> get _readInvalidations =>
      chatReadInvalidationsFor(workforce: workforce);
  late final StreamSubscription<String?> _auth;
  String? _actor;
  int _unreadCount = 0;
  int get unreadCount => source.userId == _actor ? _unreadCount : 0;
  Map<String, String>? _periods;
  final _discoveries = <String, String>{};
  final _opened = <String, String>{};
  bool get hasUnread => unreadCount > 0;
  bool get hasGroupDiscovery =>
      source.userId == _actor && _discoveries.isNotEmpty;

  bool isGroupDiscovered(String id, String? period) =>
      source.userId == _actor && period != null && _discoveries[id] == period;

  void groupOpened(String actor, String id, String period) {
    if (_disposed || !workforce || actor != _actor || actor != source.userId) {
      return;
    }
    _opened[id] = period;
    if (_discoveries[id] == period) {
      _discoveries.remove(id);
      notifyListeners();
    }
  }

  bool _disposed = false;
  int _request = 0;
  int _listenerRevision = 0;
  Future<void>? _refreshing;
  bool _refreshAgain = false;
  void _invalidate() => unawaited(refresh());
  Future<void> start() async {
    final revision = ++_listenerRevision;
    // Establish group membership from the authorized inbox even if the
    // Realtime channel is reconnecting or still closing.
    final groupBaseline = workforce ? refresh() : null;
    await realtime?.stop();
    if (_disposed || _actor == null || revision != _listenerRevision) return;
    await realtime?.listen(null, () {
      if (!_disposed && revision == _listenerRevision) _invalidate();
    });
    if (!_disposed && revision == _listenerRevision) {
      await (groupBaseline ?? refresh());
    }
  }

  Future<void> refresh({bool reconcile = true}) {
    if (_disposed) return Future.value();
    if (_refreshing case final active?) {
      if (reconcile) _refreshAgain = true;
      return active;
    }
    final request = ++_request;
    final load = Future<void>.microtask(() async {
      do {
        if (_disposed || request != _request) return;
        _refreshAgain = false;
        await _loadUnread(request);
      } while (request == _request && _refreshAgain && !_disposed);
    });
    return _refreshing = load.whenComplete(() {
      if (request == _request) _refreshing = null;
    });
  }

  Future<void> _loadUnread(int request) async {
    final actor = _actor;
    bool current() =>
        !_disposed &&
        request == _request &&
        actor != null &&
        actor == _actor &&
        actor == source.userId;
    if (!current()) return;
    try {
      ChatConversationCursor? cursor;
      final visited = <String>{};
      final seen = <String>{};
      final periods = <String, String>{};
      var total = 0;
      do {
        final rows =
            chatRows(
                  await source.conversations(limit: 100, before: cursor),
                  100,
                )
                .map(
                  (row) => ChatConversation.fromRow(row, workforce: workforce),
                )
                .toList();
        if (!current()) return;
        for (final row in rows) {
          if (!seen.add(row.id)) continue;
          if (row.periodId case final period?) periods[row.id] = period;
          if (total < 100) total = (total + row.unreadCount).clamp(0, 100);
          if (total == 100 && !workforce) break;
        }
        if (total == 100 && !workforce || rows.length < 100) break;
        final next = rows.last.cursor;
        if (!visited.add(
          '${next.activityAt.toIso8601String()}/${next.conversationId}',
        )) {
          throw const FormatException('Invalid conversation cursor');
        }
        cursor = next;
      } while (true);
      if (current()) {
        final discoveryChanged = workforce && _observePeriods(periods);
        if (unreadCount == total && !discoveryChanged) return;
        _unreadCount = total;
        notifyListeners();
      }
    } catch (error) {
      if (current() && workspaceAccessDenied(error)) {
        final changed = hasUnread || hasGroupDiscovery;
        _unreadCount = 0;
        _periods = null;
        _discoveries.clear();
        _opened.clear();
        if (changed) notifyListeners();
      }
    }
  }

  bool _observePeriods(Map<String, String> periods) {
    final previous = _periods;
    _periods = periods;
    if (previous == null) return false;
    final before = _discoveries.length;
    _discoveries.removeWhere((id, period) => periods[id] != period);
    var changed = before != _discoveries.length;
    for (final entry in periods.entries) {
      if (previous[entry.key] == entry.value ||
          _opened[entry.key] == entry.value) {
        continue;
      }
      _discoveries[entry.key] = entry.value;
      changed = true;
    }
    return changed;
  }

  @override
  void dispose() {
    _disposed = true;
    ++_request;
    _readInvalidations.removeListener(_invalidate);
    unawaited(_auth.cancel());
    unawaited(realtime?.stop());
    super.dispose();
  }
}

String chatUnreadLabel(int count) => count > 99 ? '99+' : '$count';

/// One pair of unread scans, subscriptions and repair timer for the sidebar
/// and all mounted Messages routes using the same authenticated client.
class ChatUnreadCounts extends ChangeNotifier with WidgetsBindingObserver {
  ChatUnreadCounts({required this.privateChat, this.groups}) {
    for (final controller in _controllers) {
      controller.addListener(notifyListeners);
    }
  }

  final ChatUnreadController privateChat;
  final ChatUnreadController? groups;
  Iterable<ChatUnreadController> get _controllers => [privateChat, ?groups];
  bool get hasUnread => privateChat.hasUnread || groups?.hasUnread == true;
  int _users = 0;
  SupabaseClient? _client;
  Timer? _repair;
  NotificationsFeed? _notifications;
  String? _notificationActor;
  Set<String> _invitationIds = {};
  static final _shared = Expando<ChatUnreadCounts>();

  static final _mediationShared = Expando<ChatUnreadCounts>();

  static ChatUnreadCounts acquire(
    SupabaseClient client, {
    bool mediationOnly = false,
  }) {
    final shared = mediationOnly ? _mediationShared : _shared;
    var counts = shared[client];
    if (counts == null) {
      counts = ChatUnreadCounts(
        privateChat: ChatUnreadController(
          SupabaseChatSource(
            client,
            mediationEnabled: mediationMessagesEnabled,
            mediationOnly: mediationOnly,
          ),
          realtime: SupabaseChatRealtime(client, mediationOnly: mediationOnly),
        ),
        groups: workforceGroupChatEnabled && !mediationOnly
            ? ChatUnreadController(
                SupabaseWorkforceChatSource(client),
                realtime: SupabaseChatRealtime(
                  client,
                  workforce: true,
                  recheckAccess: false,
                ),
                workforce: true,
              )
            : null,
      );
      shared[client] = counts;
      counts._start(client);
    }
    counts._users++;
    return counts;
  }

  void _start(SupabaseClient client) {
    _client = client;
    WidgetsBinding.instance.addObserver(this);
    for (final controller in _controllers) {
      unawaited(controller.start());
    }
    if (groups != null) {
      final feed = _notifications = NotificationsFeed.acquire(client);
      feed.repository.addListener(_invitationRefresh);
      _invitationRefresh();
    }
    // Repair missed events and ordinary Chat receipts with the shared timer.
    _repair = Timer.periodic(workspaceFreshness, (_) {
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if ((lifecycle == null || lifecycle == AppLifecycleState.resumed) &&
          chatDocumentVisible()) {
        _refresh();
      }
    });
  }

  void _invitationRefresh() {
    final repository = _notifications!.repository;
    final actor = repository.source.userId;
    if (_notificationActor != actor) {
      _notificationActor = actor;
      _invitationIds.clear();
    }
    if (actor == null || repository.loading || repository.error != null) return;
    final ids = {
      for (final item in repository.notifications)
        if (item.type == 'workforce_chat_invitation') item.id,
    };
    final incoming = ids.difference(_invitationIds).isNotEmpty;
    _invitationIds = ids;
    if (incoming) unawaited(groups!.refresh());
  }

  void release() {
    if (--_users != 0) return;
    scheduleMicrotask(() {
      final client = _client;
      if (client == null || _users != 0) return;
      if (identical(_shared[client], this)) _shared[client] = null;
      if (identical(_mediationShared[client], this)) {
        _mediationShared[client] = null;
      }
      dispose();
    });
  }

  void _refresh() {
    for (final controller in _controllers) {
      unawaited(controller.refresh(reconcile: false));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _client = null;
    _repair?.cancel();
    _notifications?.repository.removeListener(_invitationRefresh);
    _notifications?.release();
    for (final controller in _controllers) {
      controller.removeListener(notifyListeners);
      controller.dispose();
    }
    super.dispose();
  }
}

class ChatUnreadIcon extends StatefulWidget {
  const ChatUnreadIcon({
    super.key,
    required this.icon,
    this.counts,
    this.showGroupDiscovery = true,
    this.mediationOnly = false,
    this.showCount = false,
    this.expandedLabel,
    this.idleLabel = 'Messages',
  });
  final IconData icon;
  final ChatUnreadCounts? counts;
  final bool showGroupDiscovery, mediationOnly;
  final bool showCount;
  final Widget? expandedLabel;
  final String idleLabel;
  @override
  State<ChatUnreadIcon> createState() => _ChatUnreadIconState();
}

class _ChatUnreadIconState extends State<ChatUnreadIcon> {
  ChatUnreadCounts? _shared;

  @override
  void initState() {
    super.initState();
    if (widget.counts == null) {
      try {
        _shared = ChatUnreadCounts.acquire(
          Supabase.instance.client,
          mediationOnly: widget.mediationOnly,
        );
      } catch (_) {
        /* Unconfigured previews have no authenticated backend. */
      }
    }
  }

  @override
  void dispose() {
    _shared?.release();
    super.dispose();
  }

  Widget _icon(bool unread, bool discovery, {int count = 0}) {
    final countLabel = widget.showCount && unread
        ? ExcludeSemantics(child: Text(chatUnreadLabel(count)))
        : null;
    final icon = Badge(
      key: const ValueKey('messages-discovery-dot'),
      alignment: AlignmentDirectional.topStart,
      backgroundColor: JobMateTheme.applicantNotification,
      isLabelVisible: discovery,
      smallSize: 7,
      child: Icon(widget.icon, size: 20),
    );
    final expanded = widget.expandedLabel;
    return Semantics(
      label: [
        if (unread)
          widget.showCount
              ? '${chatUnreadLabel(count)} unread messages'
              : 'Unread messages',
        if (discovery) 'New group invitations',
        if (!unread && !discovery && !widget.showCount) widget.idleLabel,
      ].join(', '),
      child: expanded == null
          ? Badge(
              isLabelVisible: unread,
              smallSize: 7,
              label: countLabel,
              child: icon,
            )
          : Row(
              children: [
                icon,
                const SizedBox(width: JobMateTheme.space12),
                Expanded(child: expanded),
                if (countLabel != null) ...[
                  const SizedBox(width: JobMateTheme.space8),
                  Badge(label: countLabel),
                ],
              ],
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final counts = widget.counts ?? _shared;
    return counts == null
        ? _icon(false, false)
        : ListenableBuilder(
            listenable: counts,
            builder: (_, _) => _icon(
              counts.hasUnread,
              widget.showGroupDiscovery &&
                  counts.groups?.hasGroupDiscovery == true,
              count: counts.privateChat.unreadCount,
            ),
          );
  }
}
