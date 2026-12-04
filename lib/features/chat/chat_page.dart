import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../shared/navigation/app_routes.dart';
import '../../shared/navigation/workspace_branches.dart';
import '../../shared/navigation/workspace_session.dart';
import '../../shared/navigation/workspace_memory.dart';
import '../../shared/theme/jobmate_theme.dart';
import '../../shared/widgets/app_workspace.dart';
import '../applications/employer_applicant_profile.dart';
import '../applications/module2_widgets.dart';
import '../disputes/dispute_gateway.dart';
import '../disputes/dispute_page.dart';
import '../disputes/dispute_submission_context.dart';
import '../disputes/dispute_submit_dialog.dart';
import 'chat_dependencies.dart';
import 'chat_dispute_shifts.dart';
import 'chat_attachment_draft.dart';
import 'chat_models.dart';
import 'chat_ui_controller.dart';
import 'chat_unread.dart';
import 'chat_attachment_models.dart';
import 'chat_attachments.dart';
import 'chat_attachment_card.dart';
import 'chat_avatar.dart';
import 'chat_download.dart';
import 'chat_source.dart';
import 'mediation_messages.dart';
import 'workforce_chat_members_dialog.dart';
import 'workforce_chat_source.dart';
import 'workforce_group_info_dialog.dart';
import 'workforce_group_avatar.dart';
import 'workforce_group_settings.dart';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/widgets/loading_feedback.dart';

enum _ApplicationChatAction { profile, related, dispute }

class ChatPage extends StatefulWidget {
  const ChatPage({
    super.key,
    this.employer = false,
    this.workforce = false,
    this.conversationId,
    this.controller,
    this.pickAttachment,
    this.attachments,
    this.administrator = false,
    this.embedded = false,
    this.unreadCounts,
    this.disputeGateway,
    this.disputeShifts,
  });
  final bool employer;
  final bool workforce;
  final String? conversationId;
  final ChatUiController? controller;
  final Future<XFile?> Function()? pickAttachment;
  final ChatAttachmentsController? attachments;
  final bool administrator, embedded;
  final ChatUnreadCounts? unreadCounts;
  final DisputeGateway? disputeGateway;
  final ChatDisputeShiftLoader? disputeShifts;
  @override
  State<ChatPage> createState() => ChatPageState();
}

class ChatPageState extends State<ChatPage> with WidgetsBindingObserver {
  late final ChatUiController _chat;
  ChatAttachmentsController? _files;
  List<ChatAttachment> _recoverable = [];
  String? _fileRecoveryError;
  final _text = TextEditingController(), _search = TextEditingController();
  WorkspaceView? _inboxView;
  final _composerFocus = FocusNode(debugLabel: 'Chat message');
  ChatUnreadCounts? _sharedUnread;
  bool _foreground = true;
  bool _picking = false;
  int _selectionGeneration = 0;
  ChatAttachmentDraft? _attachment;
  String? _attachmentError;
  String? _actor;
  final _historyViewport = GlobalKey();
  final _messageKeys = <String, GlobalKey>{};
  final _displayedImages = <String>{};
  final _fileAccess = ValueNotifier<int>(0);
  String? _groupAccessKey;
  final _groupPhotoEdits = <String, int>{};
  bool _groupArchived = false, _canManageGroup = false;
  bool _readScheduled = false;
  String? _attemptedRead;
  Timer? _mediationRepair;
  bool _archiving = false;
  bool _disputeOpen = false;
  bool _embeddedSessionEnded = false;
  bool get _textOnly =>
      widget.administrator ||
      widget.embedded ||
      _chat.selected?.isMediation == true;

  void _scheduleDisplayedRead() {
    if (_readScheduled || !mounted) return;
    _readScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _readScheduled = false;
      if (!mounted ||
          !_foreground ||
          !chatDocumentVisible() ||
          !WorkspaceBranch.isVisible(context) ||
          _chat.loadingThread ||
          _chat.threadError != null) {
        return;
      }
      final group = _chat.selected;
      if (widget.workforce &&
          !widget.employer &&
          group != null &&
          _chat.hasLoadedThread &&
          group.id == widget.conversationId) {
        final actor = _chat.actorId;
        final period = group.periodId;
        if (actor != null && period != null) {
          (widget.unreadCounts ?? _sharedUnread)?.groups?.groupOpened(
            actor,
            group.id,
            period,
          );
        }
      }
      if (_chat.reading || (group?.unreadCount ?? 0) == 0) {
        return;
      }
      final viewport = _historyViewport.currentContext?.findRenderObject();
      if (viewport is! RenderBox || !viewport.hasSize || !viewport.attached) {
        return;
      }
      final screen = MediaQuery.sizeOf(context);
      final bounds = (viewport.localToGlobal(Offset.zero) & viewport.size)
          .intersect(
            Rect.fromLTRB(
              0,
              MediaQuery.paddingOf(context).top,
              screen.width,
              screen.height - MediaQuery.viewInsetsOf(context).bottom,
            ),
          );
      ChatMessage? latest;
      for (final message in _chat.messages) {
        if (message.event != null || message.senderId == _chat.actorId) {
          continue;
        }
        if (message.attachment?.isImage == true &&
            _files != null &&
            !_displayedImages.contains(message.attachment!.id)) {
          continue;
        }
        final box = _messageKeys[message.id]?.currentContext
            ?.findRenderObject();
        if (box is! RenderBox || !box.hasSize || !box.attached) continue;
        final bubble = box.localToGlobal(Offset.zero) & box.size;
        final visiblePart = bubble.intersect(bounds);
        if ((bubble.top >= bounds.top ||
                bubble.height > bounds.height && visiblePart.height >= 48) &&
            bubble.bottom <= bounds.bottom &&
            bubble.overlaps(bounds) &&
            (latest == null || message.sequence > latest.sequence)) {
          latest = message;
        }
      }
      if (latest == null) return;
      final identity = '${_chat.actorId}/${latest.conversationId}/${latest.id}';
      if (_attemptedRead == identity) return;
      _attemptedRead = identity;
      _chat.setVisible(true);
      unawaited(_chat.markRead(latest));
    });
  }

  String get _privateRoot => widget.administrator
      ? AppRoutes.adminMessages
      : widget.employer
      ? AppRoutes.employerMessages
      : AppRoutes.messages;
  String get _workforceRoot => widget.employer
      ? AppRoutes.employerWorkforceMessages
      : AppRoutes.workforceMessages;
  String get _root => widget.workforce ? _workforceRoot : _privateRoot;
  @override
  void initState() {
    super.initState();
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _chat =
        widget.controller ??
        authenticatedChatUi(
          workforce: widget.workforce,
          mediationOnly: widget.administrator || widget.embedded,
        );
    if (widget.controller == null &&
        widget.unreadCounts == null &&
        workforceGroupChatEnabled &&
        !widget.administrator &&
        !widget.embedded) {
      _sharedUnread = ChatUnreadCounts.acquire(Supabase.instance.client);
    }
    _files =
        widget.attachments ??
        // Injected Chat controllers must also inject their attachment gateway;
        // never attach the global authenticated client to another data source.
        ((widget.workforce
                    ? workforceGroupChatEnabled &&
                          workforceChatAttachmentsEnabled
                    : chatAttachmentsEnabled) &&
                widget.controller == null &&
                !widget.administrator &&
                !widget.embedded
            ? ChatAttachmentsController(
                SupabaseChatAttachmentGateway(
                  Supabase.instance.client,
                  enabled: true,
                  workforce: widget.workforce,
                ),
              )
            : null);
    _files?.addListener(_filesChanged);
    _actor = _chat.actorId;
    _chat.addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
    if (mediationMessagesEnabled &&
        !widget.workforce &&
        widget.controller == null) {
      _mediationRepair = Timer.periodic(const Duration(seconds: 30), (_) {
        if (mounted &&
            _foreground &&
            WorkspaceBranch.isVisible(context) &&
            !_chat.loadingList &&
            !_chat.loadingThread &&
            !_chat.sending) {
          unawaited(_chat.refresh(background: true));
        }
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_start());
    });
  }

  void _filesChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final view = WorkspaceViewScope.of(context);
    if (view != _inboxView) {
      _inboxView = view;
      if (view?.fields case (final String query, final bool archived)) {
        _search.text = query;
        _chat.setArchiveFilter(archived, load: false);
      } else {
        _search.clear();
      }
    }
  }

  Future<void> _start() async {
    final id = widget.conversationId;
    final actor = _chat.actorId;
    await _chat.start(id);
    if (mounted &&
        actor == _chat.actorId &&
        id == _chat.selectedId &&
        id == widget.conversationId) {
      await _loadPendingFiles();
    }
  }

  Future<void> _loadPendingFiles() async {
    final id = _chat.selectedId, actor = _chat.actorId;
    final generation = _selectionGeneration;
    if (_files == null ||
        id == null ||
        _textOnly ||
        widget.workforce && _chat.selected?.canSend != true) {
      return;
    }
    bool current() =>
        mounted &&
        actor == _chat.actorId &&
        id == _chat.selectedId &&
        generation == _selectionGeneration &&
        !_textOnly;
    try {
      final rows = await _files!.gateway.pending(id);
      if (current()) {
        setState(() => _recoverable = rows);
      }
    } catch (_) {
      if (current()) {
        setState(
          () => _fileRecoveryError =
              'Saved attachment requests could not be loaded.',
        );
      }
    }
  }

  void _changed() {
    if (!mounted) return;
    if (widget.workforce) _syncGroupAccess();
    if (_actor != _chat.actorId) {
      if (widget.embedded) _embeddedSessionEnded = true;
      _groupPhotoEdits.clear();
      _messageKeys.clear();
      _displayedImages.clear();
      _attemptedRead = null;
      ++_selectionGeneration;
      _attachment = null;
      _recoverable = [];
      _fileRecoveryError = null;
      _files?.clear();
      _attachmentError = null;
      _picking = false;
      _actor = _chat.actorId;
      _search.clear();
      // Do not reuse a role-gated route after its authenticated owner changes.
      if (!widget.embedded) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) GoRouter.maybeOf(context)?.go(AppRoutes.home);
        });
      }
    }
    if (_text.text != _chat.draft) {
      _text.value = TextEditingValue(
        text: _chat.draft,
        selection: TextSelection.collapsed(offset: _chat.draft.length),
      );
    }
    setState(() {});
  }

  void _syncGroupAccess() {
    final row = _chat.selected;
    final key = row == null
        ? null
        : '${_chat.actorId}/${row.id}/${row.periodId}';
    final changedPeriod = _groupAccessKey != key;
    if (changedPeriod || !_groupArchived && row?.archived == true) {
      ++_selectionGeneration;
      _attachment = null;
      _attachmentError = _fileRecoveryError = null;
      _picking = false;
      _recoverable = [];
      _files?.clear();
    }
    final restored = _groupArchived && row?.archived == false;
    _groupArchived = row?.archived ?? false;
    if (changedPeriod) {
      _fileAccess.value++;
      _displayedImages.clear();
      _groupAccessKey = key;
      _canManageGroup = false;
      final source = _chat.repository.source;
      if (key != null &&
          row != null &&
          widget.employer &&
          source is WorkforceGroupSettings) {
        unawaited(
          _readGroupManagement(source as WorkforceGroupSettings, row.id, key),
        );
      }
    }
    if (restored) unawaited(_loadPendingFiles());
  }

  Future<void> _readGroupManagement(
    WorkforceGroupSettings source,
    String id,
    String key,
  ) async {
    try {
      final info = await source.groupInfo(id);
      if (mounted && _groupAccessKey == key && info.id == id) {
        setState(() => _canManageGroup = info.canManage);
      }
    } catch (_) {
      // Keep the information action available. The dialog performs its own check.
    }
  }

  @override
  void didUpdateWidget(covariant ChatPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final id = widget.conversationId;
    if (id != oldWidget.conversationId && id != null) {
      _chat.discardUnsentDraft();
      _messageKeys.clear();
      _displayedImages.clear();
      _attemptedRead = null;
      ++_selectionGeneration;
      _attachment = null;
      _recoverable = [];
      _fileRecoveryError = null;
      _files?.clear();
      _attachmentError = null;
      _picking = false;
      final actor = _chat.actorId;
      unawaited(
        _chat.open(id).then((_) {
          if (mounted &&
              widget.conversationId == id &&
              _chat.selectedId == id &&
              _chat.actorId == actor) {
            return _loadPendingFiles();
          }
        }),
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _chat.setVisible(_foreground && WorkspaceBranch.isVisible(context));
    if (_foreground) {
      _attemptedRead = null;
      _scheduleDisplayedRead();
    }
  }

  Future<bool> confirmExit() async {
    if (!_chat.needsExitConfirmation &&
        _attachment == null &&
        !_picking &&
        _files?.needsExit != true) {
      return true;
    }
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Leave this conversation?'),
            content: Text(
              widget.workforce
                  ? 'Unsent text will be discarded. A saved send can be retried while your membership is current.'
                  : 'Unsent text and selected files will be discarded. Any saved send awaiting confirmation '
                        'will remain available for recovery; it will not be sent automatically.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Stay'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Leave'),
              ),
            ],
          ),
        ) ??
        false;
  }

  void _back() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(_root);
    }
  }

  void _openFromInbox(String id) {
    final destination = '$_root/$id';
    // GoRouter runs the existing detail exit guard before replacing the match.
    if (kIsWeb && widget.conversationId != null) {
      context.replace(destination);
    } else {
      unawaited(context.push<void>(destination));
    }
  }

  @override
  void dispose() {
    _mediationRepair?.cancel();
    _fileAccess.dispose();
    ++_selectionGeneration;
    _attachment = null;
    _files?.removeListener(_filesChanged);
    _files?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _chat.removeListener(_changed);
    _chat.dispose();
    _sharedUnread?.release();
    _composerFocus.dispose();
    _text.dispose();
    _search.dispose();
    super.dispose();
  }

  bool get _validText {
    try {
      validateChatBody(_text.text);
      return true;
    } on FormatException {
      return false;
    }
  }

  bool get _canCompose =>
      _chat.selected?.canSend == true &&
      !_chat.loadingThread &&
      _chat.threadError == null &&
      !_chat.sending &&
      _chat.pending == null &&
      !_chat.recoveryFailed &&
      !_chat.recovering &&
      !_archiving &&
      !_picking &&
      _files?.busy != true &&
      _files?.hasIdentity != true;

  bool get _canSend =>
      _canCompose &&
      (_attachment == null
          ? _validText
          : _files != null && (_text.text.isEmpty || _validText));

  bool get _compositionInProgress =>
      _text.value.isComposingRangeValid && !_text.value.composing.isCollapsed;

  bool get _desktopComposer => switch (defaultTargetPlatform) {
    TargetPlatform.android ||
    TargetPlatform.iOS ||
    TargetPlatform.fuchsia => false,
    _ => true,
  };

  KeyEventResult _composerKey(FocusNode node, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (!_desktopComposer ||
        (event.logicalKey != LogicalKeyboardKey.enter &&
            event.logicalKey != LogicalKeyboardKey.numpadEnter) ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed ||
        event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    // Let the platform IME commit its candidate without invoking a shortcut.
    if (_compositionInProgress) return KeyEventResult.skipRemainingHandlers;
    if (event is! KeyDownEvent) return KeyEventResult.handled;
    if (keyboard.isShiftPressed) {
      if (_canCompose) {
        final value = _text.value;
        final selection = value.selection;
        final inRange = selection.isValid && selection.end <= value.text.length;
        final start = inRange ? selection.start : value.text.length;
        final end = inRange ? selection.end : value.text.length;
        final text = value.text.replaceRange(start, end, '\n');
        _text.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: start + 1),
        );
        _chat.setDraft(text);
      }
    } else {
      _sendText();
    }
    return KeyEventResult.handled;
  }

  void _sendText() {
    if (!_canSend || _compositionInProgress) return;
    if (_files != null && (_attachment != null || _files!.hasIdentity)) {
      unawaited(_sendAttachment());
      return;
    }
    unawaited(_chat.send());
  }

  Future<void> _sendAttachment() async {
    if (_textOnly) return;
    final files = _files, id = _chat.selectedId, actor = _chat.actorId;
    if (files == null ||
        id == null ||
        _chat.sending ||
        _chat.recovering ||
        _chat.recoveryFailed ||
        _chat.pending != null ||
        _chat.selected?.canSend != true) {
      return;
    }
    try {
      await files.run(id, _text.text);
      if (!mounted || actor != _chat.actorId || id != _chat.selectedId) return;
      if (files.receipt != null) {
        setState(() => _attachment = null);
        files.clear();
        _chat.setDraft('');
        await _chat.refresh(background: true);
        await _loadPendingFiles();
      }
    } on FormatException {
      if (mounted) {
        setState(
          () => _attachmentError =
              'Use an optional caption of at most 4000 characters.',
        );
      }
    }
  }

  Future<void> _chooseAttachment() async {
    if (_textOnly) return;
    if (_picking ||
        _chat.sending ||
        _chat.recovering ||
        _chat.recoveryFailed ||
        _chat.pending != null ||
        _chat.selected?.canSend != true) {
      return;
    }
    final actor = _chat.actorId;
    final conversation = _chat.selectedId;
    final generation = ++_selectionGeneration;
    bool current() =>
        mounted &&
        generation == _selectionGeneration &&
        actor == _chat.actorId &&
        actor == _chat.repository.source.userId &&
        conversation == _chat.selectedId &&
        _chat.selected?.canSend == true;
    setState(() {
      _picking = true;
      _attachmentError = null;
    });
    try {
      final file =
          await (widget.pickAttachment?.call() ??
              openFile(
                acceptedTypeGroups: [
                  const XTypeGroup(
                    label: 'Chat images and documents',
                    extensions: ChatAttachmentDraft.extensions,
                    mimeTypes: [
                      'image/jpeg',
                      'image/png',
                      'application/pdf',
                      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
                      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
                    ],
                    uniformTypeIdentifiers: [
                      'public.jpeg',
                      'public.png',
                      'com.adobe.pdf',
                      'org.openxmlformats.wordprocessingml.document',
                      'org.openxmlformats.spreadsheetml.sheet',
                    ],
                  ),
                ],
              ));
      if (!current() || file == null) return;
      if (await file.length() > ChatAttachmentDraft.maximumBytes) {
        throw const FormatException(
          'Choose a file of at most 5 MB (5,242,880 bytes).',
        );
      }
      if (!current()) return;
      final bytes = await file.readAsBytes();
      if (!current()) return;
      final selected = ChatAttachmentDraft.select(file.name, bytes);
      _files?.select(selected);
      setState(() => _attachment = _files == null ? selected : _files!.file);
    } catch (error) {
      if (current()) {
        setState(
          () => _attachmentError = error is FormatException
              ? error.message.toString()
              : 'Unable to open this file. Try again.',
        );
      }
    } finally {
      if (current()) setState(() => _picking = false);
    }
  }

  String _timestamp(DateTime value) {
    final local = value.toLocal();
    final today = DateTime.now();
    final l = MaterialLocalizations.of(context);
    return local.year == today.year &&
            local.month == today.month &&
            local.day == today.day
        ? l.formatTimeOfDay(TimeOfDay.fromDateTime(local))
        : l.formatShortDate(local);
  }

  Widget _error(String title, String message, VoidCallback retry) => Padding(
    padding: const EdgeInsets.all(12),
    child: ModuleState(
      title: title,
      message: message,
      action: retry,
      actionLabel: 'Retry',
    ),
  );

  String _participant(ChatConversation row) {
    if (row.groupName case final name?) return name;
    if (!row.isMediation) {
      return widget.employer ? row.workerName : row.companyName;
    }
    final parties = row.participants
        .where((person) => person.role != 'mediator')
        .map((person) => person.name)
        .take(2)
        .join(' · ');
    return parties.isEmpty ? 'Dispute mediation' : parties;
  }

  Future<void> _archiveMediation(ChatConversation row) async {
    final source = _chat.repository.source;
    if (_archiving || !row.canArchive || source is! SupabaseChatSource) return;
    final actor = _chat.actorId;
    final proceed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Archive mediation?'),
        content: const Text(
          'Participants can still read the existing messages.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Archive'),
          ),
        ],
      ),
    );
    if (!mounted ||
        proceed != true ||
        _archiving ||
        actor == null ||
        actor != _chat.actorId ||
        source.userId != actor ||
        _chat.selectedId != row.id) {
      return;
    }
    setState(() => _archiving = true);
    try {
      await source.archiveMediation(row.id);
      if (mounted && actor == _chat.actorId) {
        await _chat.refresh(background: true);
      }
    } catch (failure) {
      if (mounted && actor == _chat.actorId) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Could not archive this mediation.')),
        );
        if (_chat.selectedId == row.id && workspaceAccessDenied(failure)) {
          await _chat.revalidateAfterAccessDenial(failure);
        }
      }
    } finally {
      if (mounted) setState(() => _archiving = false);
    }
  }

  WorkforceChatManagement? get _groupManagement {
    final source = _chat.repository.source;
    return widget.workforce &&
            widget.employer &&
            source is WorkforceChatManagement
        ? source as WorkforceChatManagement
        : null;
  }

  Future<void> _groupInfo(
    ChatConversation group,
    WorkforceGroupSettings settings,
  ) async {
    final actor = _chat.actorId;
    final result = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => WorkforceGroupInfoDialog(
        id: group.id,
        source: settings,
        onAccessDenied: () => _chat.clearWorkforceAccess(group.id),
      ),
    );
    if (result == null ||
        !mounted ||
        _chat.actorId != actor ||
        _chat.selectedId != group.id) {
      return;
    }
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(result)));
    setState(
      () => _groupPhotoEdits.update(
        group.id,
        (value) => value + 1,
        ifAbsent: () => 1,
      ),
    );
    unawaited(_chat.refreshGroupSettings());
  }

  Future<void> _manageGroup([String? id]) async {
    final source = _groupManagement;
    if (source == null) return;
    final actor = _chat.actorId;
    final result = await showDialog<WorkforceChatDialogResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => WorkforceChatMembersDialog(
        source: source,
        groupId: id,
        onAccessDenied: id == null
            ? null
            : () => _chat.clearWorkforceAccess(id),
      ),
    );
    if (!mounted || actor != _chat.actorId) return;
    if (result?.conversationId case final created?) {
      context.push<void>('$_root/$created');
    } else if (result?.feedback case final feedback?) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(feedback)));
      if (id == _chat.selectedId) {
        unawaited(_chat.refreshThread(background: true));
      }
    }
  }

  Widget _avatar(ChatConversation? row) {
    final name = row == null ? 'Conversation' : _participant(row);
    final source = _chat.repository.source;
    final period = row?.periodId;
    if (!widget.workforce ||
        row == null ||
        period == null ||
        source is! WorkforceGroupSettings) {
      return ChatAvatar(name, group: widget.workforce);
    }
    final changingEvent = _chat.selectedId == row.id
        ? _chat.messages
              .where(
                (message) =>
                    message.event == ChatMembershipEvent.photoUpdated ||
                    message.event == ChatMembershipEvent.photoRemoved,
              )
              .firstOrNull
              ?.id
        : null;
    return WorkforceGroupAvatar(
      key: ValueKey((_chat.actorId, row.id, row.periodId)),
      source: source as WorkforceGroupSettings,
      id: row.id,
      name: name,
      period: period,
      memory: _chat.workspace?.actorId == _chat.actorId
          ? _chat.workspace
          : null,
      onAccessDenied: () {
        final current = _chat.selectedId == row.id
            ? _chat.selected
            : _chat.conversations
                  .where((group) => group.id == row.id)
                  .firstOrNull;
        if (current?.periodId == period) _chat.clearWorkforceAccess(row.id);
      },
      revision: (_groupPhotoEdits[row.id], changingEvent),
    );
  }

  String _preview(ChatConversation row) {
    final preview = row.lastMessagePreview;
    if (preview == null) return 'No messages yet';
    final latest = _chat.messages.firstOrNull;
    if (widget.workforce &&
        _chat.selected?.periodId == row.periodId &&
        latest?.conversationId == row.id &&
        latest?.sequence == row.lastSequence) {
      final name = latest?.senderId == _chat.actorId
          ? 'You'
          : latest?.senderName;
      if (name != null) return '$name: $preview';
    }
    return preview;
  }

  Widget _tabs() {
    final counts = widget.unreadCounts ?? _sharedUnread;
    Widget tab(bool groups, int count) => ChoiceChip(
      showCheckmark: false,
      selected: widget.workforce == groups,
      selectedColor: JobMateTheme.teal100,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      label: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          children: [
            Text(groups ? 'Groups' : 'Private'),
            if (groups &&
                !widget.employer &&
                counts?.groups?.hasGroupDiscovery == true)
              const _GroupDiscoveryDot(key: ValueKey('groups-discovery')),
            if (count > 0)
              Semantics(
                label: count > 99
                    ? '99 or more unread messages'
                    : '$count unread messages',
                excludeSemantics: true,
                child: Badge(
                  key: ValueKey(groups ? 'groups-unread' : 'private-unread'),
                  label: Text(chatUnreadLabel(count)),
                  backgroundColor: JobMateTheme.darkTeal,
                ),
              ),
          ],
        ),
      ),
      onSelected: (selected) {
        if (selected && groups != widget.workforce) {
          context.go(groups ? _workforceRoot : _privateRoot);
        }
      },
    );
    Widget segments() => Container(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: JobMateTheme.background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(child: tab(false, counts?.privateChat.unreadCount ?? 0)),
          const SizedBox(width: 6),
          Expanded(child: tab(true, counts?.groups?.unreadCount ?? 0)),
        ],
      ),
    );
    return counts == null
        ? segments()
        : ListenableBuilder(listenable: counts, builder: (_, _) => segments());
  }

  Widget _groupDiscovery(ChatConversation row) {
    final groups = (widget.unreadCounts ?? _sharedUnread)?.groups;
    if (!widget.workforce || widget.employer || groups == null) {
      return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: groups,
      builder: (_, _) => groups.isGroupDiscovered(row.id, row.periodId)
          ? Padding(
              padding: const EdgeInsetsDirectional.only(start: 6),
              child: _GroupDiscoveryDot(
                key: ValueKey(('group-discovery', row.id)),
                showLabel: true,
              ),
            )
          : const SizedBox.shrink(),
    );
  }

  Widget _jobLabel(String title) => Container(
    margin: const EdgeInsets.symmetric(vertical: 5),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
    decoration: BoxDecoration(
      color: JobMateTheme.teal50,
      borderRadius: BorderRadius.circular(5),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.work_outline, size: 12, color: JobMateTheme.darkTeal),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: JobMateTheme.darkTeal),
          ),
        ),
      ],
    ),
  );

  Widget _emptyThread() => ColoredBox(
    color: JobMateTheme.background,
    child: Center(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: JobMateTheme.teal100,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Icon(
                  Icons.forum_outlined,
                  size: 40,
                  color: JobMateTheme.darkTeal,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Select a conversation',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  Widget _list() {
    final query = _search.text.trim().toLowerCase();
    final rows = _chat.conversations
        .where(
          (row) =>
              (!widget.workforce || row.archived == _chat.showArchived) &&
              (widget.workforce
                      ? '${row.groupName} ${row.companyName}'
                      : '${row.jobTitle} ${row.companyName} ${row.workerName}')
                  .toLowerCase()
                  .contains(query),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 0, 8),
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: Text(
                  'Conversations',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (widget.employer &&
                  (workforceGroupChatEnabled || widget.workforce)) ...[
                const SizedBox(width: 4),
                Flexible(
                  flex: 2,
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Visibility(
                      visible: _groupManagement != null,
                      maintainState: true,
                      maintainAnimation: true,
                      maintainSize: true,
                      child: FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 48),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                        ),
                        onPressed: () => _manageGroup(),
                        icon: const Icon(Icons.group_add_outlined, size: 16),
                        label: const Text('New group'),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (!widget.administrator &&
            (workforceGroupChatEnabled || widget.workforce))
          Padding(padding: const EdgeInsets.only(bottom: 8), child: _tabs()),
        TextField(
          controller: _search,
          onChanged: (query) =>
              setState(() => _inboxView?.fields = (query, _chat.showArchived)),
          decoration: const InputDecoration(
            labelText: 'Search conversations',
            prefixIcon: Icon(Icons.search),
            isDense: true,
          ),
        ),
        if (widget.workforce)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilterChip(
              label: const Text('Archived groups'),
              selected: _chat.showArchived,
              onSelected: (archived) {
                _inboxView?.fields = (_search.text, archived);
                _chat.setArchiveFilter(archived);
              },
            ),
          ),
        if (_chat.recoveryCount > 0)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              '${_chat.recoveryCount} saved send(s) awaiting confirmation. Open the conversation to recover.',
            ),
          ),
        if (!widget.administrator && _chat.loadingList && rows.isNotEmpty)
          const LoadingProgress(label: 'Refreshing conversations'),
        if (_chat.listError != null)
          _error(
            'Unable to load conversations',
            _chat.listError!,
            () => _chat.loadConversations(),
          ),
        Expanded(
          child: !_chat.hasLoadedInbox && _chat.listError == null
              ? const LoadingStatus(label: 'Loading conversations')
              : rows.isEmpty && _chat.listError == null
              ? Center(
                  child: SingleChildScrollView(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            query.isNotEmpty
                                ? Icons.search_off
                                : widget.workforce
                                ? Icons.group_outlined
                                : Icons.forum_outlined,
                            color: JobMateTheme.darkTeal,
                            size: 28,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            query.isEmpty
                                ? widget.workforce
                                      ? (_chat.showArchived
                                            ? 'No archived groups.'
                                            : 'No workforce groups yet.')
                                      : 'No conversations yet. Open an application and choose Message.'
                                : 'No matching conversations.',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(color: JobMateTheme.body),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : ListView(
                  children: [
                    for (final row in rows) ...[
                      Material(
                        key: ValueKey(row.id),
                        borderRadius: BorderRadius.circular(10),
                        color: row.id == _chat.selectedId
                            ? JobMateTheme.teal100
                            : row.unreadCount > 0
                            ? JobMateTheme.teal50
                            : JobMateTheme.surface,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: row.id == widget.conversationId
                              ? null
                              : () => _openFromInbox(row.id),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 9,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _avatar(row),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            flex: 2,
                                            child: Text(
                                              _participant(row),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                          _groupDiscovery(row),
                                          const SizedBox(width: 6),
                                          Flexible(
                                            child: Align(
                                              alignment: AlignmentDirectional
                                                  .centerEnd,
                                              child: Text(
                                                _timestamp(row.activityAt),
                                                textAlign: TextAlign.end,
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .labelSmall
                                                    ?.copyWith(
                                                      color: JobMateTheme.body,
                                                    ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      _jobLabel(
                                        widget.workforce
                                            ? row.companyName
                                            : row.jobTitle,
                                      ),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              _preview(row),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall
                                                  ?.copyWith(
                                                    color: JobMateTheme.body,
                                                    fontWeight:
                                                        row.unreadCount > 0
                                                        ? FontWeight.w600
                                                        : FontWeight.normal,
                                                  ),
                                            ),
                                          ),
                                          if (row.unreadCount > 0) ...[
                                            const SizedBox(width: 6),
                                            Badge(
                                              label: Text(
                                                chatUnreadLabel(
                                                  row.unreadCount,
                                                ),
                                              ),
                                              backgroundColor:
                                                  JobMateTheme.darkTeal,
                                            ),
                                          ],
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                    ],
                    if (_chat.nextConversation != null)
                      TextButton(
                        onPressed: _chat.loadingList
                            ? null
                            : () => _chat.loadConversations(older: true),
                        child: const Text('More conversations'),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _messageBubble(BuildContext context, ChatMessage message, bool mine) {
    if (message.event != null) {
      final timestamp = MaterialLocalizations.of(context)
          .formatTimeOfDay(TimeOfDay.fromDateTime(message.sentAt.toLocal()));
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
        child: Text(
          '${message.eventText} · $timestamp',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: JobMateTheme.body),
        ),
      );
    }
    final style = Theme.of(context).textTheme;
    final file = _files == null ? null : message.attachment;
    final body = file == null ? message.body : file.caption;
    final bubble = Card(
      elevation: 0,
      margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      color: mine ? JobMateTheme.teal50 : JobMateTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(14),
          topRight: const Radius.circular(14),
          bottomLeft: Radius.circular(mine ? 14 : 4),
          bottomRight: Radius.circular(mine ? 4 : 14),
        ),
        side: BorderSide(
          color: mine ? JobMateTheme.teal200 : JobMateTheme.divider,
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          10,
          file == null ? 4 : 5,
          10,
          file == null ? 3 : 4,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (message.senderName case final name? when widget.workforce)
              Text(
                name,
                style: style.labelMedium?.copyWith(
                  color: JobMateTheme.darkTeal,
                  fontWeight: FontWeight.w700,
                ),
              ),
            if (body != null)
              SelectableText(
                body,
                style: style.bodyMedium?.copyWith(
                  color: JobMateTheme.heading,
                  height: 1.25,
                ),
                textWidthBasis: TextWidthBasis.longestLine,
                textHeightBehavior: const TextHeightBehavior(
                  applyHeightToFirstAscent: false,
                  applyHeightToLastDescent: false,
                ),
              ),
            if (file != null)
              ChatAttachmentCard(
                key: ValueKey((
                  _chat.actorId,
                  _chat.selected?.periodId,
                  file.id,
                )),
                attachment: file,
                gateway: _files!.gateway,
                accessRevision: widget.workforce ? _fileAccess : null,
                foregroundColor: JobMateTheme.body,
                onImageDisplayed: () {
                  _displayedImages.add(file.id);
                  _scheduleDisplayedRead();
                },
              ),
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                MaterialLocalizations.of(context).formatTimeOfDay(
                  TimeOfDay.fromDateTime(message.sentAt.toLocal()),
                ),
                style: style.labelSmall?.copyWith(color: JobMateTheme.body),
              ),
            ),
          ],
        ),
      ),
    );
    // A compact text bubble uses the text's natural width. Attachment layouts
    // keep their own responsive constraints and do not participate in intrinsics.
    return file == null ? IntrinsicWidth(child: bubble) : bubble;
  }

  Widget _applicationActions(ChatConversation row) {
    final source = _chat.repository.source;
    final client = source is SupabaseChatSource ? source.client : null;
    final canRequest = widget.disputeGateway != null || client != null;
    final actor = _chat.actorId;
    final generation = _selectionGeneration;
    return PopupMenuButton<_ApplicationChatAction>(
      tooltip: 'Conversation actions',
      enabled: !_disputeOpen,
      onSelected: (action) {
        if (actor == null ||
            actor != _chat.actorId ||
            generation != _selectionGeneration ||
            _chat.selectedId != row.id ||
            _chat.threadError != null) {
          return;
        }
        switch (action) {
          case _ApplicationChatAction.profile:
            unawaited(
              showApplicantProfile(
                context,
                applicationId: row.applicationId!,
                jobTitle: row.jobTitle,
              ),
            );
          case _ApplicationChatAction.related:
            final location = widget.employer
                ? Uri(
                    path: AppRoutes.applicants,
                    queryParameters: {'posting': row.jobId!},
                  ).toString()
                : '${AppRoutes.applications}/${row.applicationId}';
            unawaited(context.push<void>(location));
          case _ApplicationChatAction.dispute:
            unawaited(_requestDispute(row, client));
        }
      },
      itemBuilder: (_) => [
        if (widget.employer && client != null)
          const PopupMenuItem(
            value: _ApplicationChatAction.profile,
            child: Text('View applicant profile'),
          ),
        PopupMenuItem(
          value: _ApplicationChatAction.related,
          child: Text(
            widget.employer
                ? 'View job applicants'
                : 'View related application',
          ),
        ),
        if (canRequest)
          const PopupMenuItem(
            value: _ApplicationChatAction.dispute,
            child: Text('Request dispute'),
          ),
      ],
    );
  }

  Future<void> _requestDispute(
    ChatConversation row,
    SupabaseClient? client,
  ) async {
    final actor = _chat.actorId;
    final generation = _selectionGeneration;
    final employer = widget.employer;
    bool current() =>
        mounted &&
        actor != null &&
        actor == _chat.actorId &&
        (client == null || client.auth.currentUser?.id == actor) &&
        generation == _selectionGeneration &&
        row.id == _chat.selectedId &&
        employer == widget.employer;
    if (_disputeOpen || !current()) return;
    final gateway = widget.disputeGateway ?? SupabaseDisputeGateway(client!);
    setState(() => _disputeOpen = true);
    try {
      final id = await showDisputeSubmitDialog(
        context,
        gateway: gateway,
        applicationScope: ApplicationDisputeScope(
          application: DisputeSubmissionContext(
            category: 'recruitment',
            relatedId: row.applicationId!,
            jobTitle: row.jobTitle,
            companyName: row.companyName,
            workerName: row.workerName,
            recordLabel: 'Application status: ${row.status.label}',
          ),
          isCurrent: current,
          listShifts: ({required limit, required offset}) {
            if (!current()) {
              throw StateError('This conversation is no longer available.');
            }
            if (widget.disputeShifts case final load?) {
              return load(
                row,
                employer: employer,
                limit: limit,
                offset: offset,
              );
            }
            if (client == null) {
              throw StateError('Shift access is unavailable.');
            }
            return loadChatDisputeShifts(
              client,
              row,
              employer: employer,
              limit: limit,
              offset: offset,
            );
          },
        ),
      );
      if (!mounted || !current() || id == null) return;
      await showDisputeSubmissionSuccess(
        context,
        disputeId: id,
        gateway: gateway,
        role: employer ? 'employer' : 'job_seeker',
      );
    } finally {
      if (mounted) setState(() => _disputeOpen = false);
    }
  }

  Widget _thread({required bool compact}) {
    final row = _chat.selected;
    final compose = _canCompose;
    if (row == null && !_chat.hasLoadedThread && _chat.threadError == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!widget.embedded && kIsWeb && compact)
            TextButton(onPressed: _back, child: const Text('Conversations')),
          const Expanded(child: LoadingStatus(label: 'Loading conversation…')),
        ],
      );
    }
    if (row == null && _chat.threadError != null) {
      return Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.forum_outlined,
                size: 32,
                color: JobMateTheme.darkTeal,
              ),
              _error(
                'Conversation unavailable',
                _chat.threadError!,
                () => _chat.refreshThread(),
              ),
              if (!widget.embedded)
                TextButton.icon(
                  onPressed: () => context.go(_root),
                  icon: const Icon(Icons.arrow_back),
                  label: const Text('Back to conversations'),
                ),
            ],
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          key: const ValueKey('chat-thread-header'),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Row(
            children: [
              _avatar(row),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      row == null ? 'Conversation' : _participant(row),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    if (row != null) ...[
                      Text(
                        widget.workforce ? row.companyName : row.jobTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: JobMateTheme.body),
                      ),
                      if (!widget.workforce)
                        Container(
                          margin: const EdgeInsets.only(top: 4),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: JobMateTheme.teal50,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            row.isMediation
                                ? (row.archived
                                      ? 'Archived mediation'
                                      : 'Mediation')
                                : row.status.label,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: JobMateTheme.darkTeal),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              if (row?.canArchive == true)
                IconButton(
                  tooltip: 'Archive mediation',
                  onPressed: _archiving ? null : () => _archiveMediation(row!),
                  icon: const Icon(Icons.archive_outlined),
                ),
              if (row != null &&
                  row.applicationId != null &&
                  row.jobId != null &&
                  !widget.embedded &&
                  !widget.administrator &&
                  !widget.workforce &&
                  !row.isMediation &&
                  _chat.actorId != null &&
                  _chat.threadError == null)
                _applicationActions(row),
              if (row != null && !row.archived && _groupManagement != null)
                if (compact)
                  IconButton(
                    tooltip: 'Manage group members',
                    icon: const Icon(Icons.group_outlined),
                    onPressed: () => _manageGroup(row.id),
                  )
                else
                  Tooltip(
                    message: 'Manage group members',
                    child: OutlinedButton.icon(
                      onPressed: () => _manageGroup(row.id),
                      icon: const Icon(Icons.group_outlined, size: 18),
                      label: const Text('Members'),
                    ),
                  ),
              if (row != null &&
                  widget.workforce &&
                  _chat.repository.source is WorkforceGroupSettings)
                IconButton(
                  tooltip: _canManageGroup
                      ? 'Group settings'
                      : 'Group information',
                  onPressed: () => _groupInfo(
                    row,
                    _chat.repository.source as WorkforceGroupSettings,
                  ),
                  icon: Icon(
                    _canManageGroup
                        ? Icons.settings_outlined
                        : Icons.info_outline,
                  ),
                ),
              if (compact && !widget.embedded)
                IconButton(
                  tooltip: 'Conversations',
                  onPressed: () => context.go(_root),
                  icon: const Icon(Icons.forum_outlined),
                ),
            ],
          ),
        ),
        const Divider(height: 1, color: JobMateTheme.divider),
        if (row?.isMediation == true)
          ExpansionTile(
            title: const Text('Participants'),
            children: [
              for (final participant in row!.participants)
                ListTile(
                  dense: true,
                  title: Text(participant.name),
                  subtitle: Text(switch (participant.role) {
                    'mediator' => 'Mediator',
                    'worker' => 'Job Seeker',
                    _ => 'Employer representative',
                  }),
                ),
            ],
          ),
        if (_chat.loadingThread && _chat.messages.isNotEmpty)
          const LoadingProgress(label: 'Updating messages'),
        if (_chat.threadError != null)
          _error(
            'Conversation unavailable',
            _chat.threadError!,
            () => _chat.refreshThread(),
          ),
        if (row != null && !row.canSend && !row.archived)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'Read-only history · ${_readOnlyReason(row.readOnlyReason)}',
            ),
          ),
        Expanded(
          key: _historyViewport,
          child: ColoredBox(
            color: JobMateTheme.background,
            child: _chat.messages.isEmpty
                ? _chat.loadingThread
                      ? const LoadingStatus(label: 'Loading conversation…')
                      : _chat.threadError != null
                      ? const SizedBox.shrink()
                      : Center(
                          child: Text(
                            row == null
                                ? 'Choose an available conversation.'
                                : 'No messages yet.',
                          ),
                        )
                : LayoutBuilder(
                    builder: (context, pane) =>
                        NotificationListener<ScrollNotification>(
                          onNotification: (_) {
                            _scheduleDisplayedRead();
                            return false;
                          },
                          child: ListView.builder(
                            key: ValueKey(_chat.selectedId),
                            reverse: true,
                            itemCount:
                                _chat.messages.length +
                                (_chat.nextSequence != null ? 1 : 0),
                            itemBuilder: (context, index) {
                              if (index == _chat.messages.length) {
                                return TextButton(
                                  onPressed: _chat.loadingThread
                                      ? null
                                      : () => _chat.refreshThread(older: true),
                                  child: const Text('Older messages'),
                                );
                              }
                              final message = _chat.messages[index];
                              final mine = message.senderId == _chat.actorId;
                              final firstOfDay =
                                  index == _chat.messages.length - 1 ||
                                  !DateUtils.isSameDay(
                                    message.sentAt.toLocal(),
                                    _chat.messages[index + 1].sentAt.toLocal(),
                                  );
                              return Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (firstOfDay)
                                    Padding(
                                      key: ValueKey(
                                        'chat-date-${DateUtils.dateOnly(message.sentAt.toLocal()).toIso8601String()}',
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 8,
                                      ),
                                      child: Text(
                                        MaterialLocalizations.of(context)
                                            .formatMediumDate(
                                              message.sentAt.toLocal(),
                                            ),
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall
                                            ?.copyWith(
                                              color: JobMateTheme.body,
                                            ),
                                      ),
                                    ),
                                  Align(
                                    key: _messageKeys.putIfAbsent(
                                      message.id,
                                      GlobalKey.new,
                                    ),
                                    alignment: message.event != null
                                        ? Alignment.center
                                        : mine
                                        ? Alignment.centerRight
                                        : Alignment.centerLeft,
                                    child: ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxWidth: (pane.maxWidth * .88).clamp(
                                          0.0,
                                          480.0,
                                        ),
                                      ),
                                      child: _messageBubble(
                                        context,
                                        message,
                                        mine,
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                  ),
          ),
        ),
        if (_chat.sendError != null)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              _chat.sendError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (_chat.readError != null)
          TextButton(
            child: const Text('Retry marking as read'),
            onPressed: () {
              _attemptedRead = null;
              _scheduleDisplayedRead();
            },
          ),
        if (_chat.recoveryFailed && row?.archived != true)
          TextButton(
            onPressed: () => _chat.start(_chat.selectedId),
            child: const Text('Recover saved sends'),
          ),
        if (row?.archived == true) ...[
          const Divider(),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              row!.isMediation
                  ? 'This mediation is archived. Participants can still read the history.'
                  : 'This group is archived. You cannot send messages until the group creator restores it.',
            ),
          ),
        ] else if (row != null) ...[
          const Divider(),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 144),
            child: SingleChildScrollView(
              key: const ValueKey('attachment-composer-details'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_files case final files?) ...[
                    if (_fileRecoveryError != null)
                      TextButton(
                        onPressed: () {
                          setState(() => _fileRecoveryError = null);
                          unawaited(_loadPendingFiles());
                        },
                        child: Text('$_fileRecoveryError Retry'),
                      ),
                    if (files.hasIdentity || files.busy) Text(files.phase),
                    if (files.busy)
                      if (files.phase == 'Uploading')
                        LinearProgressIndicator(value: files.progress)
                      else
                        LoadingProgress(label: files.phase),
                    if (files.error.isNotEmpty) Text(files.error),
                    if (files.busy)
                      TextButton(
                        onPressed: files.cancel,
                        child: const Text('Cancel transfer'),
                      ),
                    if (files.hasIdentity && !files.busy)
                      TextButton(
                        onPressed: _sendAttachment,
                        child: const Text('Retry same attachment request'),
                      ),
                    if (files.reservation?.state == 'rejected' ||
                        files.reservation?.state == 'expired')
                      TextButton(
                        onPressed: () {
                          files.clear();
                          setState(() => _attachment = null);
                        },
                        child: const Text(
                          'Dismiss rejected or expired attachment',
                        ),
                      ),
                    if (!files.hasIdentity && _attachment == null)
                      for (final saved in _recoverable)
                        TextButton(
                          onPressed: () {
                            files.recover(saved);
                            _chat.setDraft(saved.caption ?? '');
                          },
                          child: Text('Recover ${saved.name} (${saved.state})'),
                        ),
                  ],
                  if (_attachmentError != null)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(
                        _attachmentError!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  if (_attachment case final attachment?)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                if (attachment.isImage)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: Image.memory(
                                      attachment.bytes,
                                      width: 48,
                                      height: 48,
                                      cacheWidth: 96,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) => const Icon(
                                        Icons.broken_image_outlined,
                                      ),
                                    ),
                                  )
                                else
                                  const Padding(
                                    padding: EdgeInsets.only(right: 8),
                                    child: Icon(Icons.description_outlined),
                                  ),
                                Expanded(
                                  child: Text(
                                    '${attachment.name} · ${attachment.sizeLabel}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Remove selected file',
                                  onPressed: _files?.hasIdentity == true
                                      ? null
                                      : () => setState(() {
                                          _attachment = null;
                                          _files?.clear();
                                          _attachmentError = null;
                                        }),
                                  icon: const Icon(Icons.close),
                                ),
                              ],
                            ),
                            if (_files == null)
                              const Text(ChatAttachmentDraft.unavailable),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_chat.canRecoverPending)
            const Text(
              'Saved send awaiting confirmation. Retry uses the original message and request identity.',
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (!_textOnly &&
                  ((!widget.workforce && kDebugMode) || _files != null))
                IconButton(
                  tooltip: _files == null
                      ? 'Preview attachment (upload unavailable)'
                      : 'Attach file',
                  onPressed:
                      compose ||
                          (_files?.hasIdentity == true &&
                              _files?.file == null &&
                              _files?.busy == false)
                      ? _chooseAttachment
                      : null,
                  icon: _picking
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: LoadingIndicator(compact: true),
                        )
                      : const Icon(Icons.attach_file),
                ),
              if (!_textOnly && _files != null)
                const Tooltip(
                  message: 'JPG, PNG, PDF, DOCX and XLSX up to 5 MB. Type/content validation is not antivirus scanning. Share trusted files only.',
                  triggerMode: TooltipTriggerMode.tap,
                  child: Padding(
                    padding: EdgeInsets.all(8),
                    child: Icon(Icons.info_outline, size: 18),
                  ),
                ),
              Expanded(
                child: Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onKeyEvent: _composerKey,
                  child: TextField(
                    controller: _text,
                    focusNode: _composerFocus,
                    readOnly: !compose,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.newline,
                    onChanged: _chat.setDraft,
                    decoration: const InputDecoration(
                      labelText: 'Message',
                      floatingLabelBehavior: FloatingLabelBehavior.never,
                      hintText: 'Write a message',
                      filled: true,
                      fillColor: JobMateTheme.surface,
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                style: IconButton.styleFrom(
                  backgroundColor: JobMateTheme.darkTeal,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: JobMateTheme.divider,
                  disabledForegroundColor: JobMateTheme.body,
                ),
                tooltip: _chat.sending
                    ? 'Sending message'
                    : _attachment != null && _files == null
                    ? 'Attachment sending is unavailable'
                    : 'Send',
                onPressed: _canSend ? _sendText : null,
                icon: _chat.sending
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: LoadingIndicator(compact: true),
                      )
                    : const Icon(Icons.send_outlined),
              ),
            ],
          ),
          Wrap(
            spacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (_desktopComposer && _chat.selected?.canSend == true)
                Text(
                  'Enter to send · Shift + Enter for a new line',
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: JobMateTheme.body),
                ),
              if (_text.text.runes.length >= 3800)
                Text(
                  '${_text.text.runes.length}/4000',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: _text.text.runes.length > 4000
                        ? JobMateTheme.error
                        : JobMateTheme.body,
                  ),
                ),
              if (_chat.canRecoverPending)
                OutlinedButton(
                  onPressed: _chat.sending || _attachment != null || _picking
                      ? null
                      : () => _chat.send(retry: true),
                  child: const Text('Retry saved message'),
                ),
            ],
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_embeddedSessionEnded) {
      return const Center(child: Text('This chat session ended.'));
    }
    _scheduleDisplayedRead();
    final visible = _foreground && WorkspaceBranch.isVisible(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _chat.setVisible(visible);
    });
    if (widget.embedded) return _thread(compact: true);
    return AppWorkspace(
      title: 'Messages',
      path: widget.conversationId == null
          ? _root
          : '$_root/${widget.conversationId}',
      role: widget.administrator
          ? 'administrator'
          : widget.employer
          ? 'employer'
          : 'job_seeker',
      focused: widget.conversationId != null,
      backFallback: _root,
      leading: !kIsWeb && widget.conversationId != null
          ? BackButton(onPressed: _back)
          : null,
      actions: [
        if (!widget.administrator)
          IconButton(
            tooltip: 'Refresh messages',
            onPressed: () {
              _attemptedRead = null;
              unawaited(_chat.refresh());
            },
            icon: const Icon(Icons.refresh),
          ),
      ],
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final split = constraints.maxWidth >= 840 * textScale;
          final inboxWidth = (constraints.maxWidth * .28).clamp(280.0, 400.0);
          final panel = Padding(
            padding: const EdgeInsets.all(12),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: JobMateTheme.divider),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: split
                    ? Row(
                        children: [
                          SizedBox(width: inboxWidth, child: _list()),
                          const VerticalDivider(width: 24),
                          Expanded(
                            child: widget.conversationId == null
                                ? _emptyThread()
                                : _thread(compact: false),
                          ),
                        ],
                      )
                    : widget.conversationId == null
                    ? _list()
                    : _thread(compact: true),
              ),
            ),
          );
          final minimumHeight = MediaQuery.textScalerOf(context)
              .scale(widget.workforce ? 488 : 440);
          if (constraints.maxHeight < minimumHeight) {
            return SingleChildScrollView(
              child: SizedBox(
                height: minimumHeight,
                width: constraints.maxWidth,
                child: panel,
              ),
            );
          }
          return panel;
        },
      ),
    );
  }
}

class _GroupDiscoveryDot extends StatelessWidget {
  const _GroupDiscoveryDot({super.key, this.showLabel = false});

  final bool showLabel;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'New group invitation',
    child: Badge(
      backgroundColor: JobMateTheme.applicantNotification,
      label: showLabel ? const Text('New') : null,
    ),
  );
}

String _readOnlyReason(String? reason) => switch (reason) {
  'application_terminal' => 'This application is no longer active.',
  'recruitment_restricted' =>
    'Messaging is currently restricted for this application.',
  'company_unverified' => 'Company verification is required to send.',
  'mediation_archived' => 'This mediation has been archived.',
  _ => 'Sending is currently unavailable. Your existing messages remain here.',
};
