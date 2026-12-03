import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/app_workspace.dart';
import '../../shared/widgets/loading_feedback.dart';
import 'people_profile_gateway.dart';

class ProfileVisibilitySection extends StatefulWidget {
  const ProfileVisibilitySection({
    super.key,
    required this.gateway,
    required this.owner,
    required this.enabled,
    this.canShareAchievementsAndReputation = false,
  });

  final PeopleProfileGateway gateway;
  final String owner;
  final bool enabled;
  final bool canShareAchievementsAndReputation;

  @override
  State<ProfileVisibilitySection> createState() =>
      _ProfileVisibilitySectionState();
}

class _ProfileVisibilitySectionState extends State<ProfileVisibilitySection> {
  late final StreamSubscription<String?> _accounts;
  bool? _visibility;
  PeopleProfileSharing? _sharing;
  String? _status;
  bool _busy = true;
  bool _invalidated = false;

  bool get _current =>
      mounted && !_invalidated && widget.gateway.actor == widget.owner;

  @override
  void initState() {
    super.initState();
    _accounts = widget.gateway.accountChanges.listen((actor) {
      if (actor == widget.owner || !mounted) return;
      setState(() {
        _invalidated = true;
        _visibility = null;
        _sharing = null;
        _status = 'Your session changed. Reopen My Account.';
        _busy = false;
      });
    });
    unawaited(_load());
  }

  @override
  void dispose() {
    unawaited(_accounts.cancel());
    super.dispose();
  }

  Future<void> _load() async {
    if (!_current) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final sharingFuture = _loadSharing();
      final visibility = await widget.gateway.visibility();
      final sharing = await sharingFuture;
      if (_current) {
        setState(() {
          _visibility = visibility;
          _sharing = sharing;
        });
      }
    } on PeopleSearchUnavailable {
      if (_current) {
        setState(
          () => _status = 'Profile visibility is currently unavailable.',
        );
      }
    } catch (_) {
      if (_current) {
        setState(
          () => _status = 'Could not load your visibility. Please retry.',
        );
      }
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<PeopleProfileSharing?> _loadSharing() async {
    if (!widget.canShareAchievementsAndReputation) return null;
    try {
      return await widget.gateway.sharing();
    } on Exception {
      return null;
    }
  }

  Future<void> _saveSharing(
    PeopleProfileDisclosure disclosure,
    bool enabled,
  ) async {
    if (!_current || _busy || !widget.enabled || _sharing == null) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final saved = await widget.gateway.saveSharing(disclosure, enabled);
      if (_current) {
        setState(() {
          _sharing = saved;
          _status = 'Sharing preferences saved.';
        });
      }
    } catch (_) {
      if (_current) {
        setState(() {
          _sharing = null;
          _status = 'Could not confirm your sharing preferences. Reload before trying again.';
        });
      }
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _save(bool? value) async {
    if (value == null ||
        value == _visibility ||
        !_current ||
        _busy ||
        !widget.enabled) {
      return;
    }
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final saved = await widget.gateway.saveVisibility(value);
      if (!_current) return;
      setState(() {
        _visibility = saved;
        _status = saved ? 'Public profile saved.' : 'Private profile saved.';
      });
    } catch (_) {
      if (_current) {
        setState(() {
          _status = 'Could not confirm the change. Reload your visibility before trying again.';
          _visibility = null;
        });
      }
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = _current ? _visibility : null;
    return WorkspaceCard(
      title: 'Privacy & visibility',
      subtitle: 'Choose whether signed-in JobMate users can find your professional profile.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (value != null)
            RadioGroup<bool>(
              groupValue: value,
              onChanged: _save,
              child: Column(
                children: [
                  RadioListTile<bool>(
                    value: false,
                    enabled: !_busy && widget.enabled,
                    title: const Text('Private profile'),
                    subtitle: const Text(
                      'Hide your profile from People Search and unrelated users. Existing authorized access stays the same.',
                    ),
                  ),
                  RadioListTile<bool>(
                    value: true,
                    enabled: !_busy && widget.enabled,
                    title: const Text('Public profile'),
                    subtitle: const Text(
                      'Share your name, role, headline or job title, eligible photo and About Me with signed-in JobMate users. Job Seekers also share skills, education and work history. Employers share department and professional experience.',
                    ),
                  ),
                ],
              ),
            ),
          if (value != null && widget.canShareAchievementsAndReputation)
            if (_sharing case final sharing?) ...[
              if (!value)
                const Text(
                  'These preferences apply only while your profile is Public.',
                ),
              SwitchListTile(
                title: const Text('Show professional reputation'),
                subtitle: const Text(
                  'Share your published rating, rated application count and radar chart with active JobMate users while your profile is Public.',
                ),
                value: sharing.reputation,
                onChanged: _busy || !widget.enabled
                    ? null
                    : (enabled) => _saveSharing(
                        PeopleProfileDisclosure.reputation,
                        enabled,
                      ),
              ),
              SwitchListTile(
                title: const Text('Show employment achievements'),
                subtitle: const Text(
                  'Share your closed engagement and verified completed shift totals with active JobMate users while your profile is Public.',
                ),
                value: sharing.achievements,
                onChanged: _busy || !widget.enabled
                    ? null
                    : (enabled) => _saveSharing(
                        PeopleProfileDisclosure.achievements,
                        enabled,
                      ),
              ),
            ] else if (!_busy)
              const Text(
                'Additional sharing settings are currently unavailable.',
              ),
          if (_busy && _current)
            LoadingStatus(
              label: value == null
                  ? 'Loading profile visibility'
                  : 'Updating privacy settings',
            ),
          if (_status != null)
            Semantics(liveRegion: true, child: Text(_status!)),
          if (_current &&
              !_busy &&
              (value == null ||
                  (widget.canShareAchievementsAndReputation &&
                      _sharing == null)))
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(onPressed: _load, child: const Text('Retry')),
            ),
        ],
      ),
    );
  }
}
