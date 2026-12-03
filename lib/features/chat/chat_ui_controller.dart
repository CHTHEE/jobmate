import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/navigation/workspace_memory.dart';
import '../../shared/navigation/workspace_session.dart';
import 'chat_models.dart';
import 'chat_realtime.dart';
import 'chat_repository.dart';
import 'chat_read_events.dart';

typedef _ChatInboxDenial = ({
  String actor,
  bool workforce,
  bool mediationOnly,
  String? conversationId,
});
final _inboxDenials = Expando<ValueNotifier<_ChatInboxDenial?>>();

class ChatUiController extends ChangeNotifier {
  ChatUiController({
    required this.repository,
    this.realtime,
    this.workspace,
    this.mediationOnly = false,
  }) {
    _actor = repository.source.userId;
    _restoreInbox();
    if (workspace case final memory?) {
      _denials = _inboxDenials[memory] ??= ValueNotifier(null);
      _denials!.addListener(_receiveDenial);
    }
    _auth = repository.source.accountChanges.listen((actor) {
      if (!_disposed && actor != _actor) _reset(actor);
    });
  }

  void _restoreInbox() {
    final cached = _inboxMemory?.peek<ChatConversationPage>(
      _inboxKey,
      maxAge: const Duration(seconds: 15),
    );
    if (cached != null) {
      conversations = cached.items;
      nextConversation = cached.nextCursor;
      hasLoadedInbox = true;
    }
  }

  final ChatRepository repository;
  final ChatRealtime? realtime;
  final WorkspaceMemory? workspace;
  final bool mediationOnly;
  ValueNotifier<_ChatInboxDenial?>? _denials;
  bool _sendingDenial = false;
  WorkspaceMemory? get _inboxMemory =>
      _actor != null && workspace?.actorId == _actor ? workspace : null;
  bool showArchived = false;
  Object get _inboxKey => mediationOnly
      ? ('chat-inbox-mediation', true)
      : (
          showArchived ? 'chat-inbox-archived' : 'chat-inbox',
          repository.workforce,
        );
  void _forgetInbox() => _inboxMemory?.invalidate(
    (key) =>
        key == _inboxKey ||
        !mediationOnly &&
            (key == ('chat-inbox', repository.workforce) ||
                key == ('chat-inbox-archived', repository.workforce)),
  );

  void setArchiveFilter(bool archived, {bool load = true}) {
    if (!repository.workforce || archived == showArchived) return;
    showArchived = archived;
    ++_listRequest;
    _listLoad = null;
    conversations = [];
    nextConversation = null;
    hasLoadedInbox = loadingList = false;
    listError = null;
    _restoreInbox();
    if (load) {
      notifyListeners();
      unawaited(loadConversations(background: hasLoadedInbox));
    }
  }

  Future<void> refreshGroupSettings() {
    _forgetInbox();
    return refresh(background: true);
  }

  void _forgetGroupAvatars(String? conversationId) {
    _inboxMemory?.invalidate(
      (key) =>
          key is (String, String, String) &&
          key.$1 == 'workforce-avatar' &&
          (conversationId == null || key.$2 == conversationId),
    );
  }

  void _shareDenial(String? conversationId) {
    _forgetInbox();
    if (repository.workforce) _forgetGroupAvatars(conversationId);
    final actor = _actor;
    if (actor == null || _inboxMemory == null || _denials == null) return;
    _sendingDenial = true;
    try {
      _denials!.value = (
        actor: actor,
        workforce: repository.workforce,
        mediationOnly: mediationOnly,
        conversationId: conversationId,
      );
      _denials!.value = null;
    } finally {
      _sendingDenial = false;
    }
  }

  void _receiveDenial() {
    final denial = _denials?.value;
    if (_sendingDenial ||
        denial == null ||
        _inboxMemory == null ||
        denial.actor != _actor ||
        denial.workforce != repository.workforce ||
        denial.mediationOnly != mediationOnly) {
      return;
    }
    final id = denial.conversationId;
    ++_inboxAccessRevision;
    if (id == null) {
      conversations = [];
      nextConversation = null;
      hasLoadedInbox = false;
      listError = 'This inbox is unavailable.';
    } else {
      conversations = conversations.where((row) => row.id != id).toList();
    }
    if (selectedId case final selected? when id == null || id == selected) {
      _denyThread(selected, share: false);
    } else {
      notifyListeners();
    }
  }

  ValueNotifier<int> get _readInvalidations =>
      chatReadInvalidationsFor(workforce: repository.workforce);
  late final StreamSubscription<String?> _auth;
  String? _actor;
  int _session = 0, _thread = 0, _listRequest = 0, _historyRequest = 0;
  Future<void>? _listLoad, _threadLoad, _reconciliation;
  bool _reconcileAgain = false;
  int? _subscribedThread;
  int _inboxAccessRevision = 0;
  bool hasLoadedInbox = false;
  bool get hasLoadedThread => _historyLoaded;
  final Map<String, int> _readThrough = {};
  bool _disposed = false, _visible = true;
  String? get actorId => _actor;
  String? selectedId;
  ChatConversation? selected;
  List<ChatConversation> conversations = [];
  List<ChatMessage> messages = []; // Descending sequence, deduplicated by ID.
  ChatConversationCursor? nextConversation;
  int? nextSequence;
  String? listError, threadError, sendError;
  String? readError;
  bool loadingList = false,
      loadingThread = false,
      sending = false,
      reading = false;
  bool recovering = false, recoveryFailed = false, _historyLoaded = false;
  final Map<String, String> _drafts = {};
  List<PendingChatSend> _pending = [];
  String? _activeSendRequestId;
  String get draft => _drafts[selectedId] ?? '';
  PendingChatSend? get pending => _pending
      .where(
        (row) =>
            row.conversationId == selectedId &&
            selected != null &&
            (!repository.workforce || row.periodId == selected!.periodId),
      )
      .firstOrNull;
  int get pendingCount => _pending.length;
  int get recoveryCount => _pending.where(_needsRecovery).length;
  bool get canRecoverPending {
    final saved = pending;
    return saved != null && _needsRecovery(saved);
  }

  bool _needsRecovery(PendingChatSend saved) =>
      !sending || saved.requestId != _activeSendRequestId;
  bool get needsExitConfirmation =>
      repository.source.userId == _actor &&
      (sending || _drafts.values.any((value) => value.isNotEmpty));
  bool _current(int session, [int? thread]) =>
      !_disposed &&
      session == _session &&
      _actor != null &&
      repository.source.userId == _actor &&
      (thread == null || thread == _thread);

  Future<void> revalidateAfterAccessDenial(Object failure) async {
    final id = selectedId;
    if (id == null || !_current(_session)) return;
    _denyThread(id);
    threadError = chatError(failure);
    // A denied action can leave read-only access. Refill only via fresh reads.
    await refresh(background: true);
  }

  void _reset(String? actor) {
    showArchived = false;
    _actor = actor;
    ++_session;
    ++_thread;
    ++_listRequest;
    ++_historyRequest;
    _listLoad = _threadLoad = _reconciliation = null;
    _reconcileAgain = hasLoadedInbox = false;
    _subscribedThread = null;
    _drafts.clear();
    _readThrough.clear();
    _pending = [];
    conversations = [];
    messages = [];
    selectedId = null;
    selected = null;
    nextConversation = null;
    nextSequence = null;
    listError = threadError = sendError = null;
    readError = null;
    loadingList = loadingThread = sending = reading = false;
    recovering = recoveryFailed = false;
    _historyLoaded = false;
    unawaited(realtime?.stop());
    notifyListeners();
  }

  Future<void> start([String? conversationId]) async {
    if (recovering || _actor == null || _disposed) return;
    final session = _session, thread = _thread;
    recovering = true;
    final inbox = hasLoadedInbox ? null : loadConversations();
    try {
      await repository.restorePending();
      if (!_current(session)) return;
      _pending = repository.pendingSends;
      recoveryFailed = false;
      for (final row in _pending) {
        if (!repository.workforce) _drafts[row.conversationId] = row.body;
      }
    } catch (_) {
      if (_current(session)) {
        recoveryFailed = true;
        sendError = 'Saved message recovery failed. Sending is disabled until recovery succeeds.';
      }
    } finally {
      if (_current(session)) {
        recovering = false;
        notifyListeners();
      }
    }
    if (!_current(session, thread)) return;
    if (conversationId != null) {
      await open(conversationId);
    } else {
      await inbox;
      if (!_current(session)) return;
      await _subscribe();
      return;
    }
    await inbox;
  }

  void setDraft(String value) {
    if (selectedId == null || pending != null || sending || recovering) return;
    _drafts[selectedId!] = value;
    sendError = null;
    notifyListeners();
  }

  void discardUnsentDraft() {
    if (pending == null) _drafts.remove(selectedId);
  }

  Future<void> loadConversations({
    bool older = false,
    bool background = false,
  }) {
    if (_listLoad case final active?) {
      final session = _session;
      return older
          ? active.then((_) async {
              if (_current(session) && _listLoad == null) {
                await loadConversations(older: true);
              }
            })
          : active;
    }
    if (_actor == null || _disposed || older && nextConversation == null) {
      return Future.value();
    }
    final session = _session, request = ++_listRequest;
    final load = Future<void>.microtask(
      () => _loadConversations(
        session,
        request,
        older: older,
        silent: background && (hasLoadedInbox || listError != null),
      ),
    );
    return _listLoad = load.whenComplete(() {
      if (request == _listRequest) _listLoad = null;
    });
  }

  Future<void> _loadConversations(
    int session,
    int request, {
    required bool older,
    required bool silent,
  }) async {
    if (!_current(session) || request != _listRequest) return;
    final accessRevision = _inboxAccessRevision;
    final cursor = older ? nextConversation : null;
    if (!silent) {
      loadingList = true;
      listError = null;
      notifyListeners();
    }
    try {
      final loadedCount = conversations.length;
      final preserveWindow = !older && (!repository.workforce || silent);
      final limit = preserveWindow && !repository.workforce
          ? loadedCount.clamp(50, 100)
          : 50;
      final memory = older || limit != 50 ? null : _inboxMemory;
      final archived = repository.workforce ? showArchived : null;
      final key = _inboxKey;
      Future<ChatConversationPage> readPage() => memory == null
          ? repository.conversations(
              before: cursor,
              archived: archived,
              limit: limit,
            )
          : memory.read(
              key,
              () => repository.conversations(archived: archived),
            );
      ChatConversationPage page;
      try {
        page = await readPage();
      } on ChatSessionChanged {
        // A rapid tab return can join a read owned by the disposed route.
        if (memory == null ||
            !_current(session) ||
            request != _listRequest ||
            memory.actorId != _actor) {
          return;
        }
        page = await readPage();
      }
      if (!_current(session) || request != _listRequest) return;
      final rows = <String, ChatConversation>{
        if (older)
          for (final row in conversations) row.id: row,
        for (final row in page.items) row.id: row,
      };
      while (preserveWindow &&
          rows.length < loadedCount &&
          page.nextCursor != null) {
        final next = page.nextCursor!;
        page = await repository.conversations(
          before: next,
          archived: archived,
          limit: repository.workforce
              ? 50
              : (loadedCount - rows.length).clamp(1, 100),
        );
        if (!_current(session) || request != _listRequest) return;
        for (final row in page.items) {
          rows[row.id] = row;
        }
      }
      if (accessRevision != _inboxAccessRevision) return;
      if (repository.workforce && !older) {
        for (final prior in conversations) {
          final fresh = rows[prior.id];
          if (fresh == null && page.nextCursor == null ||
              fresh != null && fresh.periodId != prior.periodId) {
            _forgetGroupAvatars(prior.id);
          }
        }
      }
      if (selectedId case final id? when !older) {
        final fresh = rows[id];
        if (selected != null &&
            (!repository.workforce &&
                    fresh == null &&
                    page.nextCursor == null ||
                repository.workforce &&
                    fresh != null &&
                    fresh.periodId != selected!.periodId)) {
          _denyThread(id);
        }
      }
      conversations = rows.values.toList()
        ..sort((a, b) {
          final activity = b.activityAt.compareTo(a.activityAt);
          return activity != 0 ? activity : b.id.compareTo(a.id);
        });
      nextConversation = page.nextCursor;
      hasLoadedInbox = true;
      listError = null;
    } catch (failure) {
      if (_current(session) && request == _listRequest) {
        if (workspaceAccessDenied(failure)) {
          _shareDenial(null);
          listError = chatError(failure);
          hasLoadedInbox = false;
          conversations = [];
          nextConversation = null;
          if (selectedId case final id?) {
            _denyThread(id, share: false);
          }
        } else if (!silent) {
          listError = chatError(failure);
        }
      }
    } finally {
      if (_current(session) && request == _listRequest) {
        loadingList = false;
        notifyListeners();
      }
    }
  }

  Future<void> open(String id) async {
    final session = _session;
    try {
      id = chatUuid(id);
    } catch (_) {
      ++_thread;
      ++_historyRequest;
      _threadLoad = null;
      _historyLoaded = loadingThread = false;
      selectedId = null;
      selected = null;
      messages = [];
      nextSequence = null;
      threadError = 'Conversation unavailable.';
      notifyListeners();
      return;
    }
    ++_thread;
    ++_historyRequest;
    _threadLoad = null;
    final thread = _thread;
    selectedId = id;
    selected = null;
    messages = [];
    nextSequence = null;
    _historyLoaded = false;
    threadError = null;
    sendError = null;
    readError = null;
    reading = false;
    sending = false;
    await refreshThread();
    if (_current(session, thread)) await _subscribe();
  }

  Future<void> refreshThread({bool older = false, bool background = false}) {
    if (_threadLoad case final active?) {
      final session = _session, thread = _thread;
      return older
          ? active.then((_) async {
              if (_current(session, thread) && _threadLoad == null) {
                await refreshThread(older: true);
              }
            })
          : active;
    }
    final id = selectedId;
    if (id == null ||
        _actor == null ||
        _disposed ||
        older && nextSequence == null) {
      return Future.value();
    }
    final session = _session, thread = _thread, request = ++_historyRequest;
    final load = Future<void>.microtask(
      () => _refreshThread(
        id,
        session,
        thread,
        request,
        older: older,
        silent: background && (_historyLoaded || threadError != null),
      ),
    );
    late final Future<void> flight;
    flight = load.whenComplete(() {
      if (identical(_threadLoad, flight)) _threadLoad = null;
    });
    return _threadLoad = flight;
  }

  Future<void> _refreshThread(
    String id,
    int session,
    int thread,
    int request, {
    required bool older,
    required bool silent,
  }) async {
    if (!_current(session, thread) || request != _historyRequest) return;
    var before = older ? nextSequence : null;
    if (!silent) {
      loadingThread = true;
      threadError = null;
      notifyListeners();
    }
    try {
      // Filtered lookup also works for direct URLs outside the first list page.
      final context = await repository.conversations(
        conversationId: id,
        limit: 1,
      );
      if (!_current(session, thread) || request != _historyRequest) return;
      if (context.items.length != 1) {
        throw const PostgrestException(message: 'Unavailable', code: '42501');
      }
      final fresh = context.items.single;
      final previousPeriod = selected?.periodId;
      selected = fresh;
      if (repository.workforce && previousPeriod != fresh.periodId) {
        if (previousPeriod != null) _shareDenial(id);
        _clearGroupHistory(id, fresh.periodId);
        conversations = conversations
            .map((row) => row.id == id ? fresh : row)
            .toList();
        before = null;
        final saved = _pending
            .where((row) => row.conversationId == id)
            .firstOrNull;
        if (saved != null) _drafts[id] = saved.body;
        notifyListeners();
      }
      final page = await repository.messages(
        id,
        beforeSequence: before,
        periodId: fresh.periodId,
      );
      if (!_current(session, thread) || request != _historyRequest) return;
      final oldIds = messages.map((row) => row.id).toSet();
      final gap =
          !older &&
          messages.isNotEmpty &&
          page.nextBeforeSequence != null &&
          page.items.isNotEmpty &&
          page.items.last.sequence > messages.first.sequence &&
          !page.items.any((row) => oldIds.contains(row.id));
      if (gap || !older && page.items.isEmpty) {
        messages = [];
        nextSequence = null;
        _historyLoaded = false;
      }
      final rows = <String, ChatMessage>{
        if (older || messages.isNotEmpty)
          for (final row in messages) row.id: row,
        for (final row in page.items) row.id: row,
      };
      messages = rows.values.toList()
        ..sort((a, b) => b.sequence.compareTo(a.sequence));
      // A first-page reconcile retains any older pages already loaded.
      if (older || !_historyLoaded) nextSequence = page.nextBeforeSequence;
      _historyLoaded = true;
      threadError = null;
    } catch (failure) {
      if (_current(session, thread) && request == _historyRequest) {
        if (workspaceAccessDenied(failure)) {
          _denyThread(id);
        } else if (!silent || !_historyLoaded) {
          threadError = chatError(failure);
        }
      }
    } finally {
      if (_current(session, thread) && request == _historyRequest) {
        loadingThread = false;
        notifyListeners();
      }
    }
  }

  void _denyThread(String id, {bool share = true}) {
    if (share) _shareDenial(id);
    final hadAccess =
        selected != null || conversations.any((row) => row.id == id);
    ++_inboxAccessRevision;
    ++_listRequest;
    ++_historyRequest;
    _listLoad = _threadLoad = null;
    loadingList = false;
    selected = null;
    loadingThread = false;
    threadError = 'This conversation is unavailable.';
    conversations = conversations.where((row) => row.id != id).toList();
    if (repository.workforce) {
      _clearGroupHistory(id, null);
    } else {
      _drafts.remove(id);
      _readThrough.remove(id);
      messages = [];
      nextSequence = null;
      _historyLoaded = false;
    }
    if (hadAccess) _readInvalidations.value++;
    notifyListeners();
  }

  void clearWorkforceAccess(String id) {
    if (!repository.workforce || _disposed) return;
    if (selectedId == id) {
      _denyThread(id);
    } else if (conversations.any((row) => row.id == id)) {
      _shareDenial(id);
      ++_inboxAccessRevision;
      conversations = conversations.where((row) => row.id != id).toList();
      notifyListeners();
    }
  }

  void _clearGroupHistory(String id, String? keepPeriod) {
    messages = [];
    nextSequence = null;
    _historyLoaded = false;
    _drafts.remove(id);
    _readThrough.remove(id);
    final discarded = _pending
        .where((row) => row.conversationId == id && row.periodId != keepPeriod)
        .toList();
    if (discarded.isNotEmpty) {
      _pending = _pending.where((row) => !discarded.contains(row)).toList();
      unawaited(
        repository.discardGroupPending(discarded).catchError((Object _) {}),
      );
    }
  }

  Future<void> send({bool retry = false}) async {
    if (sending ||
        recovering ||
        recoveryFailed ||
        selected == null ||
        !retry && threadError != null ||
        !retry && !selected!.canSend) {
      return;
    }
    final id = selectedId!, session = _session, thread = _thread;
    final period = selected!.periodId;
    final existing = pending;
    if (retry && existing == null) return;
    if (existing == null) {
      try {
        validateChatBody(draft);
      } on FormatException {
        sendError = 'Enter a nonblank message of at most 4000 characters.';
        notifyListeners();
        return;
      }
    }
    sending = true;
    _activeSendRequestId = existing?.requestId;
    sendError = null;
    notifyListeners();
    try {
      final saved =
          existing ?? await repository.prepareSend(id, draft, periodId: period);
      if (!_current(session, thread)) return;
      if (selected?.periodId != period) {
        await repository.discardGroupPending([saved]);
        return;
      }
      _activeSendRequestId = saved.requestId;
      _pending = repository.pendingSends;
      notifyListeners();
      final receipt = await repository.sendPending(saved);
      if (!_current(session, thread) || selected?.periodId != period) return;
      _pending = repository.pendingSends;
      _drafts[id] = receipt.retryRecordRetained ? saved.body : '';
      if (receipt.retryRecordRetained) sendError = 'Message confirmed. Saved retry record remains; retry only to reconcile it.';
      // A validated receipt is persisted; reload canonical history for sender name.
      await refresh(background: true);
    } catch (failure) {
      if (_current(session, thread) && selected?.periodId == period) {
        _pending = repository.pendingSends;
        sendError = chatError(failure, sending: true);
        if (workspaceAccessDenied(failure)) {
          await revalidateAfterAccessDenial(failure);
        } else if (failure is PostgrestException && failure.code == '55000') {
          await refreshThread();
        }
      }
    } finally {
      if (_current(session, thread)) {
        _activeSendRequestId = null;
        sending = false;
        notifyListeners();
      }
    }
  }

  Future<void> markRead(ChatMessage message) async {
    if (reading ||
        !_visible ||
        message.event != null ||
        message.senderId == _actor ||
        message.sequence <= (_readThrough[message.conversationId] ?? 0) ||
        selected == null ||
        message.conversationId != selectedId ||
        !messages.any((row) => row.id == message.id)) {
      return;
    }
    final session = _session, thread = _thread;
    final period = selected?.periodId;
    reading = true;
    readError = null;
    notifyListeners();
    try {
      await repository.markRead(
        message.conversationId,
        message.id,
        periodId: period,
      );
      if (_current(session, thread) && selected?.periodId == period) {
        _readThrough[message.conversationId] = message.sequence;
        _readInvalidations.value++;
        await _listLoad;
        if (_current(session, thread)) {
          await loadConversations(background: true);
        }
      }
    } catch (failure) {
      if (_current(session, thread) && selected?.periodId == period) {
        readError = chatError(failure);
        if (workspaceAccessDenied(failure)) {
          _denyThread(message.conversationId);
        }
      }
    } finally {
      if (_current(session, thread)) {
        reading = false;
        notifyListeners();
      }
    }
  }

  Future<void> refresh({bool background = false}) {
    if (_reconciliation case final active?) {
      _reconcileAgain = true;
      return active;
    }
    final session = _session;
    final load = Future<void>.microtask(() async {
      do {
        if (!_current(session)) return;
        _reconcileAgain = false;
        if (_listLoad case final active?) await active;
        if (!_current(session)) return;
        await loadConversations(background: background);
        if (_current(session) &&
            selectedId != null &&
            (hasLoadedInbox || listError == null)) {
          if (_threadLoad case final active?) await active;
          if (_current(session)) await refreshThread(background: background);
        }
        background = true;
      } while (_current(session) && _reconcileAgain);
    });
    return _reconciliation = load.whenComplete(() {
      if (_session == session) _reconciliation = null;
    });
  }

  Future<void> _subscribe() async {
    if (!_visible ||
        _disposed ||
        _actor == null ||
        _subscribedThread == _thread) {
      return;
    }
    final session = _session, thread = _thread;
    _subscribedThread = thread;
    await realtime?.listen(selectedId, () {
      if (_current(session, thread) && _visible) {
        unawaited(refresh(background: true));
      }
    });
  }

  void setVisible(bool value) {
    if (_visible == value || _disposed) return;
    _visible = value;
    if (value) {
      unawaited(_subscribe());
      unawaited(refresh(background: true));
    } else {
      _subscribedThread = null;
      unawaited(realtime?.stop());
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _denials?.removeListener(_receiveDenial);
    _drafts.clear();
    _pending = [];
    conversations = [];
    messages = [];
    selected = null;
    selectedId = null;
    ++_session;
    ++_thread;
    unawaited(_auth.cancel());
    unawaited(realtime?.stop());
    repository.dispose();
    super.dispose();
  }
}
