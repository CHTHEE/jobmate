import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/loading_feedback.dart';
import '../profile/people_profile_gateway.dart';
import '../profile/public_people_profile_page.dart';

class PeopleSearchResults extends StatefulWidget {
  const PeopleSearchResults({
    super.key,
    required this.gateway,
    required this.query,
    required this.onOpen,
  });

  final PeopleProfileGateway? gateway;
  final String query;
  final ValueChanged<String> onOpen;

  @override
  State<PeopleSearchResults> createState() => _PeopleSearchResultsState();
}

class _PeopleSearchResultsState extends State<PeopleSearchResults> {
  StreamSubscription<String?>? _accounts;
  Timer? _debounce;
  String? _actor;
  List<PeopleProfile>? _results;
  bool _unavailable = false;
  bool _searching = false;
  bool _failed = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _bind();
  }

  void _bind() {
    final gateway = widget.gateway;
    _actor = gateway?.actor;
    _unavailable = _actor == null;
    _accounts = gateway?.accountChanges.listen((actor) {
      if (!mounted || actor == _actor) return;
      setState(() {
        _actor = actor;
        _unavailable = true;
        _schedule();
      });
    });
    _schedule();
  }

  @override
  void didUpdateWidget(covariant PeopleSearchResults oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.gateway != widget.gateway) {
      unawaited(_accounts?.cancel());
      _bind();
    } else if (oldWidget.query.trim() != widget.query.trim()) {
      _schedule();
    }
  }

  void _schedule() {
    _debounce?.cancel();
    final request = ++_request;
    _results = null;
    _failed = false;
    final query = widget.query.trim();
    _searching = !_unavailable && query.length >= 2;
    if (!_searching) return;
    final gateway = widget.gateway!;
    final actor = _actor;
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      bool current() =>
          mounted && request == _request && gateway.actor == actor;
      if (!current()) return;
      try {
        final rows = await gateway.search(query);
        if (current()) setState(() => _results = rows);
      } on PeopleSearchUnavailable {
        if (current()) setState(() => _unavailable = true);
      } catch (_) {
        if (current()) setState(() => _failed = true);
      } finally {
        if (current()) setState(() => _searching = false);
      }
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    unawaited(_accounts?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_unavailable || _actor == null || widget.gateway?.actor != _actor) {
      return const Text('People search is not available yet');
    }
    if (widget.query.trim().length < 2) {
      return const Text('Enter at least two characters of a name or headline.');
    }
    if (_searching) return const LoadingStatus(label: 'Searching people');
    if (_failed) {
      return Row(
        children: [
          const Expanded(child: Text('Could not search people.')),
          TextButton(
            onPressed: () => setState(_schedule),
            child: const Text('Retry'),
          ),
        ],
      );
    }
    final results = _results ?? const <PeopleProfile>[];
    if (results.isEmpty) return const Text('No public profiles found.');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final profile in results)
          ListTile(
            dense: true,
            leading: PeopleProfileAvatar(profile: profile),
            title: Text(
              profile.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              [
                profile.roleLabel,
                if (profile.headline?.trim().isNotEmpty == true)
                  profile.headline!,
              ].join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              if (widget.gateway?.actor == _actor) widget.onOpen(profile.id);
            },
          ),
        if (results.length == 12)
          const Text('Refine your search to narrow these results.'),
      ],
    );
  }
}
