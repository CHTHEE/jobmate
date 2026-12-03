import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/widgets/loading_feedback.dart';

import '../../shared/navigation/app_routes.dart';
import '../../shared/navigation/workspace_memory.dart';
import '../../shared/navigation/workspace_session.dart';
import '../../shared/theme/jobmate_theme.dart';
import '../../shared/widgets/app_workspace.dart';
import '../../shared/widgets/design_primitives.dart';
import '../profile/people_profile_gateway.dart';
import 'people_search_results.dart';

enum SearchCategory { jobs, companies, people }

class PublicCompanyResult {
  const PublicCompanyResult({
    required this.id,
    required this.name,
    required this.industry,
    required this.location,
  });

  final String id, name, industry, location;
}

abstract class PublicCompanySearch {
  Future<List<PublicCompanyResult>> find(String query);
}

/// Calls a narrow RPC that returns only approved company summary fields.
class SupabasePublicCompanySearch implements PublicCompanySearch {
  const SupabasePublicCompanySearch();

  @override
  Future<List<PublicCompanyResult>> find(String query) async {
    final data = await Supabase.instance.client.rpc(
      'search_public_companies',
      params: {'p_query': query, 'p_limit': 20},
    );
    if (data is! List) throw const FormatException('Invalid company results.');
    return data.map((value) {
      final row = Map<String, dynamic>.from(value as Map);
      return PublicCompanyResult(
        id: row['company_id'] as String,
        name: row['company_name'] as String,
        industry: row['industry'] as String? ?? '',
        location: row['location'] as String? ?? '',
      );
    }).toList();
  }
}

/// Compact Web and native layouts use the search dialog.
Future<void> showJobMateSearchPanel(
  BuildContext context, {
  PublicCompanySearch? companySearch,
  PeopleProfileGateway? peopleSearch,
  WorkspaceMemory? session,
}) {
  var searchSession = session;
  if (searchSession == null) {
    try {
      searchSession = workspaceSession(Supabase.instance.client);
    } on AssertionError {
      // Standalone previews can use the dialog without a configured client.
    }
  }
  return showDialog<void>(
    context: context,
    barrierColor: const Color(0x29000000),
    builder: (dialogContext) => Dialog(
      alignment: Alignment.topCenter,
      insetPadding: const EdgeInsets.fromLTRB(12, 72, 12, 12),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 640,
          maxHeight: MediaQuery.sizeOf(dialogContext).height - 84,
        ),
        child: SizedBox(
          width: 640,
          child: UniversalSearchPage(
            embedded: true,
            companySearch: companySearch,
            peopleSearch: peopleSearch,
            session: searchSession,
          ),
        ),
      ),
    ),
  );
}

class UniversalSearchPage extends StatefulWidget {
  const UniversalSearchPage({
    super.key,
    this.companySearch,
    this.peopleSearch,
    this.embedded = false,
    this.inline = false,
    this.session,
    this.role = 'job_seeker',
    this.location,
    this.locked = false,
  });
  final PublicCompanySearch? companySearch;
  final PeopleProfileGateway? peopleSearch;
  final bool embedded;
  final bool inline;
  final WorkspaceMemory? session;
  final String role;
  final String? location;
  final bool locked;

  @override
  State<UniversalSearchPage> createState() => _UniversalSearchPageState();
}

class _UniversalSearchPageState extends State<UniversalSearchPage> {
  final _query = TextEditingController();
  final _fieldFocus = FocusNode();
  final _searchFocus = FocusNode(skipTraversal: true);
  final _firstCategory = FocusNode();
  final _anchor = LayerLink();
  final _overlay = OverlayPortalController();
  final _tapGroup = Object();
  late final _peopleSearch =
      widget.peopleSearch ?? SupabasePeopleProfileGateway.current();
  SearchCategory _category = SearchCategory.jobs;
  List<PublicCompanyResult> _companies = const [];
  bool _loading = false;
  String? _error;
  int _request = 0;
  bool _searched = false;
  List<String> _recent = [];
  int? _sessionRevision;

  bool get _enabled =>
      !widget.locked &&
      (widget.session == null || widget.session!.actorId != null);

  @override
  void initState() {
    super.initState();
    _fieldFocus.addListener(_openOnFocus);
    widget.session?.addListener(_sessionChanged);
    _loadHistory();
  }

  void _loadHistory() {
    final session = widget.session;
    _sessionRevision = session?.revision;
    final scope = session?.view('global-search');
    _recent = scope?.fields as List<String>? ?? <String>[];
    scope?.fields = _recent;
  }

  void _sessionChanged() {
    if (!mounted || widget.session?.revision == _sessionRevision) return;
    _closeDropdown();
    setState(() {
      _query.clear();
      _resetResults();
      _category = SearchCategory.jobs;
      _loadHistory();
    });
  }

  @override
  void didUpdateWidget(covariant UniversalSearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.session != oldWidget.session) {
      oldWidget.session?.removeListener(_sessionChanged);
      widget.session?.addListener(_sessionChanged);
      _query.clear();
      _resetResults();
      _loadHistory();
    }
    if (widget.locked && !oldWidget.locked) _resetResults();
    if (widget.locked || widget.location != oldWidget.location) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _closeDropdown();
      });
    }
  }

  void _openOnFocus() {
    if (widget.inline && _enabled && _fieldFocus.hasFocus) _overlay.show();
  }

  void _closeDropdown() {
    if (!widget.inline) return;
    _overlay.hide();
    if (_searchFocus.hasFocus) _searchFocus.unfocus();
  }

  void _resetResults() {
    _request++;
    _companies = const [];
    _error = null;
    _loading = false;
    _searched = false;
  }

  void _rememberQuery() {
    final value = _query.text.trim();
    if (value.isEmpty) return;
    setState(() {
      _recent.removeWhere((item) => item.toLowerCase() == value.toLowerCase());
      _recent.insert(0, value);
      if (_recent.length > 5) _recent.removeLast();
    });
  }

  @override
  void dispose() {
    _request++;
    widget.session?.removeListener(_sessionChanged);
    _fieldFocus.removeListener(_openOnFocus);
    _fieldFocus.dispose();
    _searchFocus.dispose();
    _firstCategory.dispose();
    _query.dispose();
    super.dispose();
  }

  void _select(SearchCategory category) {
    if (!_enabled || _category == category) return;
    setState(() {
      _resetResults();
      _category = category;
    });
    if (category == SearchCategory.companies) _searchCompanies();
  }

  Future<void> _searchCompanies() async {
    final query = _query.text.trim();
    if (!_enabled || query.length < 2 || _loading) return;
    final request = ++_request;
    _rememberQuery();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results =
          await (widget.companySearch ?? const SupabasePublicCompanySearch())
              .find(query);
      if (!mounted || request != _request || !_enabled) return;
      setState(() {
        _companies = results;
        _searched = true;
      });
    } catch (_) {
      if (!mounted || request != _request || !_enabled) return;
      setState(() {
        _companies = const [];
        _error = 'Company search is unavailable. The public company search function may not be installed yet.';
      });
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.inline) return _inlineSearch();
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.embedded)
          const PageHeading(
            title: 'Search JobMate',
            description: 'Explore jobs and verified companies.',
            fontSize: 24,
          ),
        if (widget.embedded) ...[
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Search JobMate',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                tooltip: 'Close search',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        _searchField(),
        _searchBody(context),
      ],
    );
    if (widget.embedded) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: content,
      );
    }
    return AppWorkspace(
      title: 'Search',
      path: AppRoutes.search,
      role: 'job_seeker',
      child: WorkspaceContent(maxWidth: 960, child: content),
    );
  }

  Widget _inlineSearch() => Focus(
    focusNode: _searchFocus,
    onFocusChange: (focused) {
      if (!focused && _overlay.isShowing) _overlay.hide();
    },
    onKeyEvent: (_, event) {
      if (event is! KeyDownEvent || !_overlay.isShowing) {
        return KeyEventResult.ignored;
      }
      if (event.logicalKey == LogicalKeyboardKey.escape) {
        _closeDropdown();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
          _fieldFocus.hasFocus) {
        _firstCategory.requestFocus();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: OverlayPortal(
      controller: _overlay,
      overlayChildBuilder: (context) {
        if (!_enabled) return const SizedBox.shrink();
        return Positioned(
          width: 320,
          child: CompositedTransformFollower(
            link: _anchor,
            showWhenUnlinked: false,
            targetAnchor: Alignment.bottomRight,
            followerAnchor: Alignment.topRight,
            offset: const Offset(0, JobMateTheme.space4),
            child: TapRegion(
              groupId: _tapGroup,
              onTapOutside: (_) => _closeDropdown(),
              child: Material(
                key: const ValueKey('workspace-search-dropdown'),
                color: JobMateTheme.surface,
                elevation: 6,
                shape: RoundedRectangleBorder(
                  side: const BorderSide(color: JobMateTheme.divider),
                  borderRadius: BorderRadius.circular(JobMateTheme.cardRadius),
                ),
                clipBehavior: Clip.antiAlias,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight:
                        (MediaQuery.sizeOf(context).height -
                                MediaQuery.paddingOf(context).top -
                                JobMateTheme.workspaceHeaderHeight -
                                JobMateTheme.space16)
                            .clamp(0, 360)
                            .toDouble(),
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(JobMateTheme.space12),
                    child: _searchBody(context),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      child: SizedBox(
        width: 248,
        child: Center(
          child: CompositedTransformTarget(
            link: _anchor,
            child: _searchField(),
          ),
        ),
      ),
    ),
  );

  Widget _searchField() {
    final inline = widget.inline;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(JobMateTheme.controlRadius),
      borderSide: const BorderSide(color: JobMateTheme.navigationControlBorder),
    );
    return TextField(
      key: inline ? const ValueKey('workspace-search-input') : null,
      groupId: _tapGroup,
      controller: _query,
      focusNode: _fieldFocus,
      enabled: _enabled,
      maxLength: 100,
      buildCounter: (
        _, {
        required currentLength,
        required isFocused,
        required maxLength,
      }) => null,
      textInputAction: TextInputAction.search,
      onTap: inline ? _openOnFocus : null,
      onTapOutside: inline ? (_) => _closeDropdown() : null,
      onChanged: (_) {
        setState(_resetResults);
        _openOnFocus();
      },
      onSubmitted: (_) {
        if (_category == SearchCategory.companies) {
          _searchCompanies();
          if (inline) _fieldFocus.requestFocus();
        } else if (inline && _category == SearchCategory.jobs) {
          _browseJobs(context);
        } else {
          _rememberQuery();
          if (inline) _fieldFocus.requestFocus();
        }
      },
      style: inline
          ? JobMateTheme.controlText.copyWith(color: JobMateTheme.onNavigation)
          : null,
      cursorColor: inline ? JobMateTheme.highlight : null,
      decoration: InputDecoration(
        labelText: inline ? null : 'Search jobs or companies',
        hintText: inline
            ? switch (widget.role) {
                'administrator' || 'admin' => 'Search public listings',
                'employer' => 'Search jobs and companies',
                _ => 'Search jobs',
              }
            : null,
        hintStyle: inline
            ? JobMateTheme.controlText.copyWith(
                color: JobMateTheme.navigationMuted,
              )
            : null,
        isDense: inline,
        fillColor: inline ? JobMateTheme.navigationHover : null,
        filled: inline ? true : null,
        contentPadding: inline
            ? const EdgeInsets.symmetric(vertical: JobMateTheme.space12)
            : null,
        enabledBorder: inline ? border : null,
        disabledBorder: inline ? border : null,
        focusedBorder: inline
            ? border.copyWith(
                borderSide: const BorderSide(color: JobMateTheme.highlight),
              )
            : null,
        prefixIcon: Icon(
          Icons.search,
          color: inline ? JobMateTheme.navigationMuted : null,
          size: inline ? 18 : null,
        ),
        suffixIcon: _query.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear search',
                color: inline ? JobMateTheme.onNavigation : null,
                onPressed: !_enabled
                    ? null
                    : () {
                        _query.clear();
                        setState(_resetResults);
                        _fieldFocus.requestFocus();
                        _openOnFocus();
                      },
                icon: const Icon(Icons.close, size: 18),
              ),
      ),
    );
  }

  void _browseJobs(BuildContext context) {
    if (!_enabled) return;
    final router = GoRouter.maybeOf(context);
    if (router == null) return;
    final keyword = _query.text.trim();
    _rememberQuery();
    _closeDropdown();
    if (widget.embedded) Navigator.of(context).pop();
    final destination = AppRoutes.browseJobsLocation(keyword);
    final request = {'keyword': keyword};
    if (router.state.uri.path == AppRoutes.browseJobs) {
      router.replace<void>(destination, extra: request);
    } else {
      router.push<void>(destination, extra: request);
    }
  }

  Widget _searchBody(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if ((widget.embedded || widget.inline) && _query.text.isEmpty) ...[
        if (!widget.inline) const SizedBox(height: 16),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Recent',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            if (_recent.isNotEmpty)
              TextButton(
                onPressed: () => setState(_recent.clear),
                child: const Text('Clear'),
              ),
          ],
        ),
        if (_recent.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('No recent searches in this session.'),
          )
        else
          for (final item in _recent)
            ListTile(
              leading: const Icon(Icons.history),
              title: Text(item),
              onTap: () {
                _query.text = item;
                setState(_resetResults);
                if (_category == SearchCategory.companies) _searchCompanies();
              },
            ),
      ],
      const SizedBox(height: 16),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final item in SearchCategory.values)
            ChoiceChip(
              label: Text(switch (item) {
                SearchCategory.jobs => 'Jobs',
                SearchCategory.companies => 'Companies',
                SearchCategory.people => 'People',
              }),
              selected: _category == item,
              focusNode: widget.inline && item == SearchCategory.jobs
                  ? _firstCategory
                  : null,
              onSelected: (_) => _select(item),
            ),
        ],
      ),
      const SizedBox(height: 20),
      if (_category == SearchCategory.jobs)
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            onPressed: _enabled ? () => _browseJobs(context) : null,
            icon: const Icon(Icons.search),
            label: const Text('Browse jobs'),
          ),
        ),
      if (_category == SearchCategory.companies &&
          (!(widget.embedded || widget.inline) ||
              _query.text.trim().isNotEmpty))
        _companyResults(context),
      if (_category == SearchCategory.people)
        PeopleSearchResults(
          gateway: _peopleSearch,
          query: _query.text,
          onOpen: (id) {
            if (!_enabled) return;
            final router = GoRouter.maybeOf(context);
            if (router == null) return;
            _rememberQuery();
            _closeDropdown();
            if (widget.embedded) Navigator.of(context).pop();
            router.push<void>(AppRoutes.publicPeopleProfileLocation(id));
          },
        ),
    ],
  );

  Widget _companyResults(BuildContext context) {
    if (_query.text.trim().length < 2) {
      return const WorkspaceCard(
        title: 'Verified companies',
        child: Text('Enter at least two letters of a company name.'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            onPressed: _loading || !_enabled ? null : _searchCompanies,
            icon: const Icon(Icons.search),
            label: const Text('Search companies'),
          ),
        ),
        const SizedBox(height: 16),
        if (_loading) const LoadingStatus(label: 'Searching companies'),
        if (_error != null)
          WorkspaceCard(title: 'Unable to search', child: Text(_error!))
        else if (_searched && !_loading && _companies.isEmpty)
          const WorkspaceCard(
            title: 'No verified companies found',
            child: Text('Try another company name.'),
          )
        else
          for (final company in _companies) ...[
            WorkspaceCard(
              title: company.name,
              subtitle: 'Verified company',
              child: Text(
                [
                  company.industry,
                  company.location,
                ].where((value) => value.isNotEmpty).join(' • '),
              ),
            ),
            const SizedBox(height: 12),
          ],
      ],
    );
  }
}
