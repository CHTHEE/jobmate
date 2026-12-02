import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../shared/navigation/workspace_memory.dart';
import '../../shared/navigation/workspace_session.dart';
import 'chat_avatar.dart';
import 'workforce_group_settings.dart';

Object workforceAvatarKey(String id, String period) =>
    ('workforce-avatar', id, period);

typedef _SavedPhoto = ({String? id, MemoryImage? image});

/// Loads the current saved image through the same membership-scoped RPCs as
/// group details. Only mounted inbox rows and the thread header request images.
class WorkforceGroupAvatar extends StatefulWidget {
  const WorkforceGroupAvatar({
    super.key,
    required this.source,
    required this.id,
    required this.name,
    required this.revision,
    required this.period,
    this.memory,
    this.onAccessDenied,
  });

  final WorkforceGroupSettings source;
  final String id, name;
  final (int?, String?) revision;
  final String period;
  final WorkspaceMemory? memory;
  final VoidCallback? onAccessDenied;

  @override
  State<WorkforceGroupAvatar> createState() => _WorkforceGroupAvatarState();
}

class _WorkforceGroupAvatarState extends State<WorkforceGroupAvatar> {
  static const _refreshInterval = Duration(seconds: 30);
  late final String? _actor = widget.source.userId;
  _SavedPhoto? _photo;
  Object get _key => workforceAvatarKey(widget.id, widget.period);
  DateTime? _checkedAt;
  int _request = 0;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _photo = widget.memory?.peek<_SavedPhoto>(_key, maxAge: _refreshInterval);
    unawaited(_load(reuseFresh: true));
  }

  @override
  void didUpdateWidget(covariant WorkforceGroupAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.revision.$1 != oldWidget.revision.$1 ||
        widget.revision.$2 != null &&
            widget.revision.$2 != oldWidget.revision.$2) {
      ++_request;
      _loading = false;
      widget.memory?.invalidate((key) => key == _key);
      unawaited(_load());
    } else if (_checkedAt case final readAt?
        when DateTime.now().difference(readAt) >= _refreshInterval) {
      unawaited(_load());
    }
  }

  void _replace(_SavedPhoto? photo) {
    final prior = _photo?.image;
    _photo = photo;
    if (prior != null && prior != photo?.image) unawaited(prior.evict());
  }

  Future<void> _load({bool reuseFresh = false}) async {
    if (_loading || _actor == null || _actor != widget.source.userId) return;
    _loading = true;
    _checkedAt = DateTime.now();
    final request = ++_request;
    final source = widget.source, id = widget.id, memory = widget.memory;
    bool current() =>
        mounted && request == _request && _actor == widget.source.userId;
    try {
      Future<_SavedPhoto> fetch() async {
        final info = await source.groupInfo(id);
        if (source.userId != _actor || info.id != id) {
          throw StateError('Group photo access changed.');
        }
        final photoId = info.photoId;
        final prior = _photo;
        if (prior != null && photoId == prior.id) return prior;
        if (photoId == null) return (id: null, image: null);
        final bytes = await source.groupPhoto(id, photoId);
        if (source.userId != _actor) {
          throw StateError('Group photo access changed.');
        }
        return bytes == null
            ? (id: null, image: null)
            : (id: photoId, image: MemoryImage(bytes));
      }

      final photo = memory == null
          ? await fetch()
          : await memory.read(
              _key,
              fetch,
              freshFor: reuseFresh ? _refreshInterval : Duration.zero,
            );
      if (current()) setState(() => _replace(photo));
    } catch (failure) {
      if (current() && workspaceAccessDenied(failure)) {
        memory?.invalidate((key) => key == _key);
        setState(() => _replace(null));
        widget.onAccessDenied?.call();
      }
    } finally {
      if (current()) _loading = false;
    }
  }

  @override
  void dispose() {
    if (widget.memory == null) _replace(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fallback = ChatAvatar(widget.name, group: true);
    final photo = _photo?.image;
    if (_actor == null || _actor != widget.source.userId || photo == null) {
      return fallback;
    }
    return ClipOval(
      child: Image(
        image: photo,
        width: 40,
        height: 40,
        fit: BoxFit.cover,
        excludeFromSemantics: true,
        errorBuilder: (context, error, stack) => fallback,
      ),
    );
  }
}
