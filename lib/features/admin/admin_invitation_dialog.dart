import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../shared/widgets/design_primitives.dart';
import '../../shared/widgets/mobile_back_action.dart';
import 'admin_invitation_gateway.dart';
import 'admin_record_presentation.dart';

final _openInvitationDialogs = <NavigatorState>{};

Future<void> showAdminInvitationDialog(
  BuildContext context, {
  AdminInvitationGateway? gateway,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  if (!_openInvitationDialogs.add(navigator)) return;
  try {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AdminInvitationDialog(gateway: gateway),
    );
  } finally {
    _openInvitationDialogs.remove(navigator);
  }
}

enum _InvitationState {
  form,
  submitting,
  sent,
  failed,
  uncertain,
  sessionChanged,
}

typedef _InvitationAttempt = ({String id, String name, String email});

class _AdminInvitationDialog extends StatefulWidget {
  const _AdminInvitationDialog({this.gateway});

  final AdminInvitationGateway? gateway;

  @override
  State<_AdminInvitationDialog> createState() => _AdminInvitationDialogState();
}

class _AdminInvitationDialogState extends State<_AdminInvitationDialog> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _client = Supabase.instance.client;
  late final String? _actorId;
  late final StreamSubscription<AuthState> _authChanges;
  _InvitationAttempt? _attempt;
  AdminInvitationReceipt? _receipt;
  String? _error;
  var _state = _InvitationState.form;
  var _confirmingClose = false;

  bool get _sessionIsCurrent =>
      _actorId != null && _client.auth.currentUser?.id == _actorId;

  @override
  void initState() {
    super.initState();
    _actorId = _client.auth.currentUser?.id;
    _authChanges = _client.auth.onAuthStateChange.listen((_) {
      if (mounted && !_sessionIsCurrent) _invalidateSession();
    });
    if (!_sessionIsCurrent) _state = _InvitationState.sessionChanged;
  }

  @override
  void dispose() {
    unawaited(_authChanges.cancel());
    _name.dispose();
    _email.dispose();
    super.dispose();
  }

  void _invalidateSession() {
    if (_state == _InvitationState.sessionChanged) return;
    setState(() {
      _state = _InvitationState.sessionChanged;
      _attempt = null;
      _receipt = null;
      _error = null;
      _name.clear();
      _email.clear();
    });
  }

  bool _canHandleResponse() {
    if (!mounted || _state != _InvitationState.submitting) return false;
    if (_sessionIsCurrent) return true;
    _invalidateSession();
    return false;
  }

  Future<void> _submit() async {
    if (_state == _InvitationState.submitting ||
        _state == _InvitationState.sent ||
        _state == _InvitationState.sessionChanged) {
      return;
    }
    if (!_sessionIsCurrent) {
      _invalidateSession();
      return;
    }
    final reconciling = _state == _InvitationState.uncertain;
    if (!reconciling && !(_formKey.currentState?.validate() ?? false)) return;

    final attempt =
        _attempt ??
        (
          id: const Uuid().v4(),
          name: _name.text.trim(),
          email: _email.text.trim().toLowerCase(),
        );
    FocusScope.of(context).unfocus();
    setState(() {
      _attempt = attempt;
      _state = _InvitationState.submitting;
      _error = null;
    });

    try {
      final receipt =
          await (widget.gateway ?? SupabaseAdminInvitationGateway(_client))
              .sendInvitation(
                invitationId: attempt.id,
                name: attempt.name,
                email: attempt.email,
              );
      if (!_canHandleResponse()) return;
      setState(() {
        _receipt = receipt;
        _state = _InvitationState.sent;
      });
    } on FunctionException catch (error) {
      if (!_canHandleResponse()) return;
      final failure = switch (error.status) {
        400 => 'Check the recipient details and try again.',
        403 => 'Your current account cannot send this invitation.',
        409 => 'Check whether this email already has an invitation or account.',
        _ => null,
      };
      if (failure == null || reconciling) {
        // A failure during reconciliation cannot confirm the earlier outcome.
        _markUncertain();
      } else {
        setState(() {
          _attempt = null;
          _error = failure;
          _state = _InvitationState.failed;
        });
      }
    } catch (_) {
      if (_canHandleResponse()) _markUncertain();
    }
  }

  void _markUncertain() {
    setState(() {
      _state = _InvitationState.uncertain;
      _error =
          'We couldn’t confirm whether the invitation was sent. '
          'Try again to check the same invitation.';
    });
  }

  void _startAnother() {
    setState(() {
      _attempt = null;
      _receipt = null;
      _error = null;
      _name.clear();
      _email.clear();
      _state = _InvitationState.form;
    });
  }

  Future<void> _cancel() async {
    if (_state == _InvitationState.submitting || _confirmingClose) return;
    _confirmingClose = true;
    try {
      final discard = await confirmDiscardChanges(
        context,
        _name.text.isNotEmpty || _email.text.isNotEmpty,
      );
      if (mounted && discard && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
    } finally {
      _confirmingClose = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop:
          _state == _InvitationState.sent ||
          _state == _InvitationState.sessionChanged,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_cancel());
      },
      child: switch (_state) {
        _InvitationState.sent => _buildSuccess(context, _receipt!, _attempt!),
        _InvitationState.sessionChanged => AlertDialog(
          title: const Text('Sign in again'),
          content: const Text(
            'Your signed-in account has changed. Close this dialog and sign in again.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
          ],
        ),
        _ => _buildForm(context),
      },
    );
  }

  Widget _buildForm(BuildContext context) {
    final submitting = _state == _InvitationState.submitting;
    final canEdit = !submitting && _state != _InvitationState.uncertain;
    final actionLabel = switch (_state) {
      _InvitationState.submitting => 'Sending invitation...',
      _InvitationState.failed || _InvitationState.uncertain => 'Try again',
      _ => 'Send Invitation',
    };
    return AlertDialog(
      constraints: const BoxConstraints(maxWidth: 520),
      scrollable: true,
      title: const Text('Invite Administrator'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              controller: _name,
              enabled: canEdit,
              maxLength: 100,
              decoration: const InputDecoration(labelText: 'Full Name'),
              validator: (value) => (value?.trim().isEmpty ?? true)
                  ? 'Please enter a name.'
                  : (value!.runes.length > 100
                        ? 'Name must not exceed 100 characters.'
                        : null),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _email,
              enabled: canEdit,
              maxLength: 254,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'Email Address'),
              validator: (value) {
                final email = value?.trim() ?? '';
                return RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email) &&
                        email.length <= 254
                    ? null
                    : 'Please enter a valid email.';
              },
            ),
            if (_error case final error?) ...[
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: submitting ? null : _cancel,
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: submitting ? null : _submit,
          child: ActionButtonLabel(label: actionLabel, loading: submitting),
        ),
      ],
    );
  }

  Widget _buildSuccess(
    BuildContext context,
    AdminInvitationReceipt receipt,
    _InvitationAttempt attempt,
  ) => AlertDialog(
    constraints: const BoxConstraints(maxWidth: 520),
    scrollable: true,
    icon: Icon(
      Icons.check_circle_outline,
      color: Theme.of(context).colorScheme.primary,
    ),
    title: const Text('Invitation sent successfully'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        const Text(
          'The recipient must accept the invitation before administrator access begins.',
        ),
        if (attempt.name.isNotEmpty) Text('Name: ${attempt.name}'),
        Text('Email: ${attempt.email}'),
        const Text('Role: Administrator'),
        const Text('Assigned permissions: Not included in the confirmation'),
        const Text('Status: Pending acceptance'),
        Text('Expires: ${adminRecordDate(context, receipt.expiresAt)}'),
      ],
    ),
    actions: [
      TextButton(onPressed: _startAnother, child: const Text('Invite another')),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Done'),
      ),
    ],
  );
}
