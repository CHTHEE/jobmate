import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../shared/navigation/workspace_session.dart';
import '../../shared/widgets/design_primitives.dart';
import '../../shared/widgets/loading_feedback.dart';
import '../../shared/theme/jobmate_theme.dart';
import 'workforce_chat_source.dart';
import 'workforce_member_card.dart';

typedef WorkforceChatDialogResult = ({
  String? conversationId,
  String? feedback,
});

class WorkforceChatMembersDialog extends StatefulWidget {
  const WorkforceChatMembersDialog({
    super.key,
    required this.source,
    this.groupId,
    this.onAccessDenied,
  });

  final WorkforceChatManagement source;
  final String? groupId;
  final VoidCallback? onAccessDenied;

  @override
  State<WorkforceChatMembersDialog> createState() =>
      _WorkforceChatMembersDialogState();
}

class _WorkforceChatMembersDialogState
    extends State<WorkforceChatMembersDialog> {
  final _name = TextEditingController();
  final _search = TextEditingController();
  final _selected = <String>{};
  List<WorkforceChatWorker> _eligible = [], _members = [];
  late final String? _actor = widget.source.userId;
  late final StreamSubscription<String?> _auth;
  Timer? _accessCheck, _searchDebounce;
  int _pickerRequest = 0;
  bool _loading = true,
      _loadingMore = false,
      _searching = false,
      _checking = false,
      _saving = false;
  bool _more = false, _denied = false, _discarding = false;
  WorkforceChatWorker? _removing;
  String? _error, _requestId;
  bool get _creating => widget.groupId == null;
  bool get _dirty => _name.text.trim().isNotEmpty || _selected.isNotEmpty;
  bool get _current =>
      mounted && !_denied && _actor != null && _actor == widget.source.userId;
  bool get _canSubmit =>
      _current &&
      !_loading &&
      !_loadingMore &&
      !_searching &&
      !_saving &&
      _selected.isNotEmpty &&
      (!_creating || _name.text.trim().isNotEmpty);

  @override
  void initState() {
    super.initState();
    final actor = _actor;
    _auth = widget.source.accountChanges.listen((next) {
      if (next != actor && mounted) _deny();
    });
    unawaited(_load());
    _accessCheck = Timer.periodic(
      const Duration(seconds: 15),
      (_) => unawaited(_checkAccess()),
    );
  }

  @override
  void dispose() {
    _accessCheck?.cancel();
    _searchDebounce?.cancel();
    unawaited(_auth.cancel());
    _name.dispose();
    _search.dispose();
    super.dispose();
  }

  void _deny() {
    if (_denied) return;
    _name.clear();
    _search.clear();
    _searchDebounce?.cancel();
    setState(() {
      _denied = true;
      _saving = _loading = _loadingMore = _searching = false;
      _eligible = _members = [];
      _removing = null;
      _discarding = false;
      _selected.clear();
      _error = 'Group management is unavailable for this account.';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onAccessDenied?.call();
    });
  }

  bool _isDenied(Object error) => workspaceAccessDenied(error);

  void _queueSearch(String _) {
    _searchDebounce?.cancel();
    final revision = ++_pickerRequest;
    setState(() {
      _searching = true;
      _loadingMore = false;
    });
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      if (_current && revision == _pickerRequest) {
        unawaited(_load(searchOnly: true));
      }
    });
  }

  Future<void> _load({bool older = false, bool searchOnly = false}) async {
    if (older && (!_more || _loadingMore || _searching)) return;
    if (!_current) {
      if (mounted) _deny();
      return;
    }
    final revision = ++_pickerRequest;
    bool current() => _current && revision == _pickerRequest;
    setState(() {
      if (older) {
        _loadingMore = true;
      } else if (searchOnly) {
        _searching = true;
      } else {
        _loading = true;
      }
      _error = null;
    });
    try {
      if (!_creating && !older && !searchOnly) {
        final members = await widget.source.members(widget.groupId!);
        if (!current()) return;
        _setMembers(members);
      }
      final rows = await widget.source.eligible(
        after: older ? _eligible.last.id : null,
        groupId: widget.groupId,
        search: _search.text.trim(),
      );
      if (!current()) return;
      setState(() {
        _eligible = <String, WorkforceChatWorker>{
          if (older)
            for (final worker in _eligible) worker.id: worker,
          for (final worker in rows) worker.id: worker,
        }.values.toList();
        _more = rows.length == SupabaseWorkforceChatSource.eligiblePageSize;
      });
    } catch (failure) {
      if (!_current) return;
      if (_isDenied(failure)) {
        _deny();
      } else if (current()) {
        setState(() => _error = 'Workers could not be loaded. Try again.');
      }
    } finally {
      if (current()) {
        setState(() => _loading = _loadingMore = _searching = false);
      }
    }
  }

  void _setMembers(List<WorkforceChatWorker> members) {
    setState(() {
      _members = members;
      if (_selected.removeWhereAndReport(members.map((member) => member.id))) {
        _requestId = null;
      }
    });
  }

  Future<void> _checkAccess() async {
    if (!_current ||
        _checking ||
        _loading ||
        _loadingMore ||
        _searching ||
        _saving) {
      return;
    }
    _checking = true;
    try {
      if (_creating) {
        await widget.source.eligible(limit: 1);
      } else {
        final members = await widget.source.members(widget.groupId!);
        if (_current && !_saving) _setMembers(members);
      }
    } catch (failure) {
      if (_current && _isDenied(failure)) _deny();
    } finally {
      _checking = false;
    }
  }

  Future<void> _submit() async {
    if (!_canSubmit) return;
    final request = _requestId ??= const Uuid().v4();
    final workers = _selected.toList()..sort();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (_creating) {
        final id = await widget.source.create(
          _name.text.trim(),
          workers,
          request,
        );
        if (mounted && _current) {
          Navigator.pop<WorkforceChatDialogResult>(context, (
            conversationId: id,
            feedback: null,
          ));
        }
      } else {
        await widget.source.add(widget.groupId!, workers, request);
        if (mounted && _current) {
          Navigator.pop<WorkforceChatDialogResult>(context, (
            conversationId: null,
            feedback: workers.length == 1
                ? 'Member added.'
                : '${workers.length} members added.',
          ));
        }
      }
    } catch (failure) {
      if (_current) await _mutationError(failure);
    } finally {
      if (_current) setState(() => _saving = false);
    }
  }

  void _confirmRemoval(WorkforceChatWorker member) => setState(() {
    _removing = member;
    _error = null;
  });

  Future<void> _remove() async {
    final member = _removing;
    if (member == null || !_current || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.source.remove(widget.groupId!, member.periodId!);
      if (mounted && _current) {
        Navigator.pop<WorkforceChatDialogResult>(context, (
          conversationId: null,
          feedback: 'Member removed.',
        ));
      }
    } catch (failure) {
      if (_current) await _mutationError(failure);
    } finally {
      if (_current) setState(() => _saving = false);
    }
  }

  Future<void> _mutationError(Object failure) async {
    if (_isDenied(failure)) {
      await _checkAuthority();
    }
    if (!_current) return;
    setState(
      () => _error =
          failure is PostgrestException &&
              {'42501', '22023'}.contains(failure.code)
          ? _removing == null
                ? 'Refresh workers and check their eligibility and the 100-worker group limit.'
                : 'This member is unavailable. Return to the roster and check their membership.'
          : _removing == null
          ? 'The update could not be confirmed. Retry with the same selection.'
          : 'Removal could not be confirmed. Retry or return to the roster.',
    );
  }

  Future<void> _checkAuthority() async {
    try {
      if (_creating) {
        await widget.source.eligible(limit: 1);
      } else {
        final members = await widget.source.members(widget.groupId!);
        if (_current) _setMembers(members);
      }
    } catch (failure) {
      if (_current && _isDenied(failure)) _deny();
    }
  }

  void _close() {
    if (_saving) return;
    if (_removing != null || _discarding) {
      setState(() {
        if (_removing != null) _error = null;
        _removing = null;
        _discarding = false;
      });
      return;
    }
    if (_dirty && !_denied) {
      setState(() => _discarding = true);
      return;
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final memberIds = _members.map((member) => member.id).toSet();
    final candidates = _eligible
        .where((worker) => !memberIds.contains(worker.id))
        .toList();
    final query = _search.text.trim().toLowerCase();
    final available = candidates
        .where((worker) => worker.matches(query))
        .toList();
    final removing = _removing;
    final confirm = removing != null || _discarding;
    final style = Theme.of(context).textTheme;
    return PopScope(
      canPop: !_saving && !_dirty && !confirm,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: AlertDialog(
        title: Text(
          removing != null
              ? 'Remove group member?'
              : _discarding
              ? 'Discard group changes?'
              : _creating
              ? 'New group'
              : 'Manage group members',
        ),
        content: SizedBox(
          width: 480,
          height: confirm || _denied
              ? null
              : MediaQuery.sizeOf(context).height * .56,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (removing != null) ...[
                  WorkforceMemberCard(worker: removing, showJobs: false),
                  const Text(
                    'This worker will lose access to the group and its messages.',
                  ),
                  if (_error case final message?)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          message,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    ),
                ] else if (_discarding)
                  const Text(
                    'Your unsaved name and worker selection will be cleared.',
                  )
                else ...[
                  if (_creating && !_denied)
                    TextField(
                      controller: _name,
                      enabled: !_saving,
                      maxLength: 80,
                      decoration: const InputDecoration(
                        labelText: 'Group name',
                      ),
                      onChanged: (_) => setState(() => _requestId = null),
                    ),
                  if (_loading || _loadingMore)
                    const LoadingStatus(label: 'Loading workers'),
                  if (_error case final message?) ...[
                    Semantics(liveRegion: true, child: Text(message)),
                    if (!_denied && !_loading)
                      TextButton(
                        onPressed: _saving ? null : () => _load(),
                        child: const Text('Refresh workers'),
                      ),
                  ],
                  if (!_denied && !_loading) ...[
                    if (!_creating) ...[
                      Text('Current members', style: style.titleSmall),
                      for (final member in _members)
                        WorkforceMemberCard(
                          key: ValueKey(('member', member.id)),
                          worker: member,
                          creator: member.id == _actor,
                          action: member.id == _actor || member.periodId == null
                              ? null
                              : IconButton(
                                  onPressed: _saving
                                      ? null
                                      : () => _confirmRemoval(member),
                                  tooltip: 'Remove ${member.name}',
                                  icon: const Icon(
                                    Icons.person_remove_outlined,
                                  ),
                                ),
                        ),
                      const Divider(),
                    ],
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        Text('Eligible hired workers', style: style.titleSmall),
                        if (_selected.isNotEmpty)
                          Text(
                            '${_selected.length} selected',
                            style: style.labelMedium,
                          ),
                      ],
                    ),
                    if (candidates.length > 1 ||
                        candidates.any((w) => w.jobs.isNotEmpty) ||
                        _more ||
                        query.isNotEmpty ||
                        _searching)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: TextField(
                          controller: _search,
                          enabled: !_saving,
                          onChanged: _queueSearch,
                          maxLength: 120,
                          decoration: const InputDecoration(
                            labelText: 'Search workers',
                            prefixIcon: Icon(Icons.search),
                            isDense: true,
                            counterText: '',
                          ),
                        ),
                      ),
                    if (_searching)
                      const LoadingStatus(label: 'Searching workers')
                    else if (available.isEmpty && !_more)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.people_outline),
                        title: Text(
                          query.isNotEmpty
                              ? 'No workers match your search.'
                              : 'No eligible workers to select.',
                        ),
                        subtitle: Text(
                          query.isNotEmpty
                              ? 'Try a different name or job title.'
                              : 'Workers with a hired part-time or full-time application can be selected if they are not already members.',
                        ),
                      ),
                    if (!_searching)
                      for (final worker in available)
                        WorkforceMemberCard(
                          key: ValueKey(('eligible', worker.id)),
                          worker: worker,
                          selected: _selected.contains(worker.id),
                          onSelect: _saving
                              ? null
                              : (checked) => setState(() {
                                  if (checked) {
                                    _selected.add(worker.id);
                                  } else {
                                    _selected.remove(worker.id);
                                  }
                                  _requestId = null;
                                }),
                        ),
                    if (_more)
                      TextButton(
                        onPressed: _saving || _loadingMore || _searching
                            ? null
                            : () => _load(older: true),
                        child: const Text('Load more workers'),
                      ),
                  ],
                ],
              ],
            ),
          ),
        ),
        actions: [
          if (removing != null) ...[
            TextButton(
              onPressed: _saving ? null : _close,
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: JobMateTheme.destructiveFilledActionStyle(context),
              onPressed: _saving ? null : _remove,
              child: ActionButtonLabel(loading: _saving, label: 'Remove'),
            ),
          ] else if (_discarding) ...[
            TextButton(onPressed: _close, child: const Text('Keep editing')),
            FilledButton(
              style: JobMateTheme.destructiveFilledActionStyle(context),
              onPressed: () => Navigator.pop(context),
              child: const Text('Discard'),
            ),
          ] else ...[
            TextButton(
              onPressed: _saving ? null : _close,
              child: Text(_creating && !_denied ? 'Cancel' : 'Close'),
            ),
            if (!_denied)
              FilledButton(
                onPressed: _canSubmit ? _submit : null,
                child: ActionButtonLabel(
                  loading: _saving,
                  label: _creating ? 'Create group' : 'Add selected',
                ),
              ),
          ],
        ],
      ),
    );
  }
}

extension on Set<String> {
  bool removeWhereAndReport(Iterable<String> values) {
    final previousLength = length;
    removeAll(values);
    return length != previousLength;
  }
}
