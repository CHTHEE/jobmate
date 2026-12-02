import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../shared/navigation/workspace_session.dart';
import '../../shared/theme/jobmate_theme.dart';
import '../../shared/widgets/design_primitives.dart';
import '../../shared/widgets/loading_feedback.dart';
import 'chat_avatar.dart';
import 'workforce_group_photo.dart';
import 'workforce_group_settings.dart';

class WorkforceGroupInfoDialog extends StatefulWidget {
  const WorkforceGroupInfoDialog({
    super.key,
    required this.id,
    required this.source,
    required this.onAccessDenied,
    this.pickPhoto = pickWorkforceGroupPhoto,
  });

  final String id;
  final WorkforceGroupSettings source;
  final VoidCallback onAccessDenied;
  final Future<Uint8List?> Function() pickPhoto;

  @override
  State<WorkforceGroupInfoDialog> createState() =>
      _WorkforceGroupInfoDialogState();
}

class _WorkforceGroupInfoDialogState extends State<WorkforceGroupInfoDialog> {
  final _name = TextEditingController(), _description = TextEditingController();
  late final String? _actor;
  late final StreamSubscription<String?> _auth;
  Timer? _recheck;
  WorkforceGroupInfo? _info, _base;
  Uint8List? _photo, _newPhoto;
  bool _loading = true, _checking = false, _saving = false, _picking = false;
  bool _denied = false,
      _editing = false,
      _discarding = false,
      _removePhoto = false;
  bool? _archive;
  String? _error, _requestId;
  int _readRevision = 0;

  bool get _current =>
      mounted && !_denied && _actor != null && _actor == widget.source.userId;
  bool get _busy => _saving || _picking;
  bool get _dirty =>
      _editing &&
      (_name.text.trim() != _base?.name ||
          _description.text.trim() != (_base?.description ?? '') ||
          _newPhoto != null ||
          _removePhoto);
  bool get _canSave =>
      _current &&
      !_busy &&
      _dirty &&
      _info?.canManage == true &&
      _info?.archived == false &&
      _name.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _actor = widget.source.userId;
    _auth = widget.source.accountChanges.listen((id) {
      if (id != _actor) _deny();
    }, onError: (Object _) => _deny());
    unawaited(_load());
    _recheck = Timer.periodic(
      const Duration(seconds: 15),
      (_) => unawaited(_load()),
    );
  }

  @override
  void dispose() {
    _recheck?.cancel();
    unawaited(_auth.cancel());
    _evict(_photo);
    _evict(_newPhoto);
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  void _deny() {
    if (!mounted || _denied) return;
    _name.clear();
    _description.clear();
    _evict(_photo);
    _evict(_newPhoto);
    setState(() {
      _denied = true;
      _info = _base = null;
      _photo = _newPhoto = null;
      _loading = _saving = _picking = _editing = _discarding = false;
      _archive = null;
      _error = 'Group information is unavailable to this account.';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onAccessDenied();
    });
  }

  void _evict(Uint8List? bytes) {
    if (bytes != null) unawaited(MemoryImage(bytes).evict());
  }

  Future<void> _load() async {
    if (!_current) {
      _deny();
      return;
    }
    if (_busy || _checking) return;
    final revision = ++_readRevision;
    _checking = true;
    bool current() => _current && revision == _readRevision;
    try {
      final info = await widget.source.groupInfo(widget.id);
      if (!current()) return;
      final changedPhoto = info.photoId != _info?.photoId;
      if (changedPhoto) _evict(_photo);
      setState(() {
        _loading = false;
        if (_info == null) _error = null;
        _info = info;
        if (changedPhoto) _photo = null;
        if (!info.canManage || info.archived && _editing) {
          _editing = _discarding = false;
          _archive = null;
          _evict(_newPhoto);
          _newPhoto = null;
        }
      });
      final photoId = info.photoId;
      if (photoId != null && _photo == null) {
        final bytes = await widget.source.groupPhoto(widget.id, photoId);
        if (current()) setState(() => _photo = bytes);
      }
    } catch (failure) {
      if (!_current) return;
      if (workspaceAccessDenied(failure)) {
        _deny();
      } else if (current() && _info == null) {
        setState(() {
          _loading = false;
          _error = failure is PostgrestException && failure.code == 'PGRST202'
              ? 'Group information requires the updated group chat backend.'
              : 'Group information could not be loaded. Try again.';
        });
      }
    } finally {
      _checking = false;
    }
  }

  void _edit() {
    final info = _info;
    if (_busy || info == null || !info.canManage || info.archived) return;
    _name.text = info.name;
    _description.text = info.description ?? '';
    setState(() {
      _base = info;
      _editing = true;
      _error = _requestId = null;
      _removePhoto = false;
      _newPhoto = null;
    });
  }

  void _confirmArchive(bool archive) {
    if (_info?.canManage != true || _busy) return;
    setState(() {
      _base = _info;
      _archive = archive;
      _requestId = _error = null;
    });
  }

  void _changed() => setState(() => _requestId = _error = null);

  Future<void> _choosePhoto() async {
    if (_busy || !_current) return;
    setState(() => _picking = true);
    try {
      final bytes = await widget.pickPhoto();
      if (!_current || bytes == null) return;
      _evict(_newPhoto);
      setState(() {
        _newPhoto = bytes;
        _removePhoto = false;
        _requestId = _error = null;
      });
    } catch (failure) {
      if (_current) {
        setState(() {
          _error = failure is FormatException
              ? failure.message.toString()
              : 'The photo could not be opened. Try a different image.';
        });
      }
    } finally {
      if (_current) setState(() => _picking = false);
    }
  }

  Future<void> _save() async {
    final base = _base, archive = _archive;
    if (!_current ||
        _busy ||
        base == null ||
        (archive == null ? !_canSave : _info?.canManage != true)) {
      return;
    }
    final request = _requestId ??= const Uuid().v4();
    ++_readRevision;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.source.updateGroup(
        widget.id,
        requestId: request,
        revision: base.revision,
        name: archive == null ? _name.text.trim() : null,
        description: archive == null ? _description.text.trim() : null,
        photo: archive == null ? _newPhoto : null,
        removePhoto: archive == null && _removePhoto,
        archived: archive,
      );
      if (mounted && _current) {
        Navigator.pop(context, switch (archive) {
          true => 'Group archived.',
          false => 'Group restored.',
          null => 'Group settings saved.',
        });
      }
    } catch (failure) {
      if (!_current) return;
      if (workspaceAccessDenied(failure)) {
        _deny();
      } else {
        setState(
          () => _error = switch (failure) {
            PostgrestException(code: '40001') => 'Settings changed. Close and reopen group information for the latest version.',
            PostgrestException(code: '55000') =>
              'This group is archived and its settings are read-only.',
            PostgrestException(code: '22023') =>
              'Check the group name, description and photo, then try again.',
            _ => 'The change could not be confirmed. Retry to check the same request.',
          },
        );
      }
    } finally {
      if (_current) setState(() => _saving = false);
    }
  }

  void _close() {
    if (_busy) return;
    if (_archive != null) {
      setState(() => _archive = _error = null);
    } else if (_discarding) {
      setState(() => _discarding = false);
    } else if (_dirty) {
      setState(() => _discarding = true);
    } else {
      Navigator.pop(context);
    }
  }

  Widget _avatar(WorkforceGroupInfo info) {
    final image = _removePhoto ? null : _newPhoto ?? _photo;
    final fallback = ChatAvatar(info.name, group: true, radius: 32);
    if (image == null) return fallback;
    return ClipOval(
      child: Image.memory(
        image,
        width: 64,
        height: 64,
        fit: BoxFit.cover,
        semanticLabel: 'Group photo',
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final info = _info, archive = _archive;
    final dates = MaterialLocalizations.of(context);
    return PopScope(
      canPop: !_busy && !_dirty && archive == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: AlertDialog(
        scrollable: true,
        title: Text(
          _discarding
              ? 'Discard group edits?'
              : archive == true
              ? 'Archive group?'
              : archive == false
              ? 'Restore group?'
              : _editing
              ? 'Group settings'
              : 'Group information',
        ),
        content: SizedBox(
          width: 440,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_loading)
                const LoadingStatus(label: 'Loading group information'),
              if (_discarding)
                const Text('Your unsaved group settings will be lost.')
              else if (archive != null)
                Text(
                  archive
                      ? 'Members can still view the group and its history. Sending and group changes will be paused until you restore it.'
                      : 'Current authorized members will be able to send messages again.',
                )
              else if (info != null) ...[
                Center(child: _avatar(info)),
                const SizedBox(height: 12),
                if (_editing) ...[
                  TextField(
                    controller: _name,
                    enabled: !_busy,
                    maxLength: 80,
                    decoration: const InputDecoration(labelText: 'Group name'),
                    onChanged: (_) => _changed(),
                  ),
                  TextField(
                    controller: _description,
                    enabled: !_busy,
                    maxLength: 500,
                    minLines: 2,
                    maxLines: 4,
                    decoration: const InputDecoration(labelText: 'Description'),
                    onChanged: (_) => _changed(),
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton.icon(
                        icon: const Icon(Icons.photo_outlined),
                        onPressed: _busy ? null : _choosePhoto,
                        label: ActionButtonLabel(
                          loading: _picking,
                          label: 'Choose photo',
                        ),
                      ),
                      if (!_removePhoto &&
                          (info.photoId != null || _newPhoto != null))
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() {
                                  _evict(_newPhoto);
                                  _newPhoto = null;
                                  _removePhoto = info.photoId != null;
                                  _requestId = _error = null;
                                }),
                          style: JobMateTheme.destructiveActionStyle(context),
                          child: const Text('Remove photo'),
                        ),
                    ],
                  ),
                ] else ...[
                  Text(
                    info.name,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 6),
                  Text(info.description ?? 'No description'),
                  const SizedBox(height: 12),
                  Text('Company · ${info.companyName}'),
                  Text(
                    'Created by ${info.creatorName} · ${dates.formatMediumDate(info.createdAt.toLocal())}',
                  ),
                  Text(
                    info.memberCount == 1
                        ? '1 current member'
                        : '${info.memberCount} current members',
                  ),
                  Text(info.archived ? 'Archived · Read-only' : 'Active'),
                ],
              ],
              if (_error case final message?)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Semantics(liveRegion: true, child: Text(message)),
                ),
            ],
          ),
        ),
        actions: [
          if (_discarding) ...[
            TextButton(onPressed: _close, child: const Text('Keep editing')),
            FilledButton(
              style: JobMateTheme.destructiveFilledActionStyle(context),
              onPressed: () => Navigator.pop(context),
              child: const Text('Discard changes'),
            ),
          ] else ...[
            TextButton(
              onPressed: _busy ? null : _close,
              child: Text(archive != null ? 'Cancel' : 'Close'),
            ),
            if (archive != null || _editing)
              FilledButton(
                style: archive == true
                    ? JobMateTheme.destructiveFilledActionStyle(context)
                    : null,
                onPressed: (archive != null ? !_busy : _canSave) ? _save : null,
                child: ActionButtonLabel(
                  loading: _saving,
                  label: archive == true
                      ? 'Archive group'
                      : archive == false
                      ? 'Restore group'
                      : 'Save settings',
                ),
              )
            else if (info?.canManage == true) ...[
              if (!info!.archived)
                TextButton(
                  onPressed: _edit,
                  child: const Text('Edit settings'),
                ),
              OutlinedButton(
                style: info.archived
                    ? null
                    : JobMateTheme.destructiveActionStyle(context),
                onPressed: () => _confirmArchive(!info.archived),
                child: Text(info.archived ? 'Restore group' : 'Archive group'),
              ),
            ] else if (info == null && !_loading && !_denied)
              TextButton(onPressed: _load, child: const Text('Retry')),
          ],
        ],
      ),
    );
  }
}
