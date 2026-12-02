import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../chat/chat_models.dart';
import '../chat/chat_page.dart';

class DisputeMediationActions extends StatefulWidget {
  const DisputeMediationActions({
    super.key,
    required this.client,
    required this.disputeId,
  });

  final SupabaseClient client;
  final String disputeId;

  @override
  State<DisputeMediationActions> createState() =>
      _DisputeMediationActionsState();
}

class _DisputeMediationActionsState extends State<DisputeMediationActions> {
  late final String? _actor = widget.client.auth.currentUser?.id;
  late final StreamSubscription<AuthState> _session;
  bool _busy = false, _sessionEnded = false;
  String? _state, _error, _groupId, _employerId;
  List<Map<String, dynamic>> _representatives = const [];

  bool get _current =>
      mounted &&
      !_sessionEnded &&
      _actor != null &&
      _actor == widget.client.auth.currentUser?.id;

  @override
  void initState() {
    super.initState();
    final actor = _actor;
    _session = widget.client.auth.onAuthStateChange.listen((change) {
      if (!mounted || change.session?.user.id == actor) return;
      setState(() {
        _sessionEnded = true;
        _clear();
      });
    });
    unawaited(_load());
  }

  void _clear() {
    _state = _error = _groupId = _employerId = null;
    _representatives = const [];
  }

  Future<void> _load({bool open = false, bool create = false}) async {
    if (!_current || _busy) return;
    final employerId = _employerId;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (create) {
        await widget.client
            .rpc(
              'create_or_open_dispute_mediation_v1',
              params: {
                'p_dispute_id': widget.disputeId,
                'p_employer_id': employerId,
              },
            )
            .retry(enabled: false, requestTimeout: const Duration(seconds: 30));
        if (!_current) return;
      }
      final result = await widget.client
          .rpc(
            'get_dispute_mediation_entry_v1',
            params: {'p_dispute_id': widget.disputeId},
          )
          .retry(enabled: false, requestTimeout: const Duration(seconds: 30));
      if (!_current) return;
      if (result is! Map) throw const FormatException('Invalid mediation');
      final state = result['state'];
      if (state != 'existing' &&
          state != 'eligible' &&
          state != 'unlinked' &&
          state != 'closed') {
        throw const FormatException('Invalid mediation state');
      }
      final groupId = state == 'existing' ? chatUuid(result['group_id']) : null;
      final representatives = state == 'eligible'
          ? chatRows(result['representatives'], 100).map((row) {
              final name = row['name'];
              if (name is! String || name.trim().isEmpty) {
                throw const FormatException('Invalid representative');
              }
              return <String, dynamic>{'id': chatUuid(row['id']), 'name': name};
            }).toList()
          : <Map<String, dynamic>>[];
      setState(() {
        _state = state as String;
        _groupId = groupId;
        _representatives = representatives;
        _employerId = representatives.any((row) => row['id'] == employerId)
            ? employerId
            : null;
      });
      if ((open || create) && groupId != null) await _open(groupId);
    } on PostgrestException catch (error) {
      if (_current) {
        setState(() {
          _clear();
          _error = error.code == '42501'
              ? 'Mediation is unavailable to this account.'
              : 'Could not load mediation. Try again.';
        });
      }
    } catch (_) {
      if (_current) {
        setState(() {
          _clear();
          _error = 'Could not load mediation. Try again.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(String groupId) async {
    if (!_current) return;
    final page = GlobalKey<ChatPageState>();
    var closing = false;
    Future<void> close(BuildContext dialog) async {
      if (closing) return;
      closing = true;
      try {
        final allowed = await page.currentState?.confirmExit() ?? true;
        if (allowed && dialog.mounted) Navigator.of(dialog).pop();
      } finally {
        closing = false;
      }
    }

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) unawaited(close(dialog));
        },
        child: Dialog(
          child: SizedBox(
            width: 740,
            height: MediaQuery.sizeOf(dialog).height * .78,
            child: Column(
              children: [
                ListTile(
                  title: const Text('Dispute mediation'),
                  trailing: IconButton(
                    tooltip: 'Close group chat',
                    onPressed: () => close(dialog),
                    icon: const Icon(Icons.close),
                  ),
                ),
                Expanded(
                  child: ChatPage(
                    key: page,
                    administrator: true,
                    embedded: true,
                    conversationId: groupId,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    unawaited(_session.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_current) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_busy) const LinearProgressIndicator(),
        if (_groupId != null)
          OutlinedButton(
            onPressed: _busy ? null : () => _load(open: true),
            child: const Text('Open Group Chat'),
          ),
        if (_state == 'eligible' && _representatives.isNotEmpty) ...[
          DropdownButtonFormField<String>(
            initialValue: _employerId,
            decoration: const InputDecoration(
              labelText: 'Employer representative',
            ),
            items: [
              for (final row in _representatives)
                DropdownMenuItem(
                  value: row['id'] as String,
                  child: Text(
                    row['name'] as String,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            isExpanded: true,
            onChanged: _busy ? null : (id) => setState(() => _employerId = id),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _busy || _employerId == null
                ? null
                : () => _load(create: true),
            child: const Text('Create Group Chat'),
          ),
        ],
        if (_state == 'eligible' && _representatives.isEmpty)
          const Text('No active Employer representative is available.'),
        if (_state == 'unlinked')
          const Text(
            'Link this case to an incident before creating a group chat.',
          ),
        if (_state == 'closed')
          const Text('This case is closed and has no group chat.'),
        if (_error case final error?) ...[
          Text(error),
          TextButton(
            onPressed: _busy ? null : _load,
            child: const Text('Retry'),
          ),
        ],
      ],
    );
  }
}
