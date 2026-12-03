import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/widgets/loading_feedback.dart';
import '../../shared/navigation/workspace_branches.dart';
import '../../shared/navigation/workspace_session.dart';

import '../../shared/theme/jobmate_theme.dart';
import '../../shared/widgets/operational_records.dart';
import '../../shared/widgets/app_workspace.dart';
import '../../shared/widgets/responsive_layout.dart';
import '../evaluations/radar_chart.dart';
import '../phase4/reputation_gateway.dart'
    show companyTrustReputationEligibilityEnabled;
import 'admin_activity_gateway.dart';
import 'admin_activity_sections.dart';
import 'admin_scoring_gateway.dart';
import 'admin_record_presentation.dart';
import 'admin_trust_eligibility_gateway.dart';
import 'user_management_gateway.dart';

typedef _TrustRead = ({
  AdminJobSeekerTrustScore? score,
  String? error,
  bool denied,
  bool targetUnavailable,
});

enum _AccountSection { overview, reputationSafety, management }

class UserAccountDetailsDialog extends StatefulWidget {
  const UserAccountDetailsDialog({
    super.key,
    required this.userId,
    required this.gateway,
    this.canManage = true,
    this.sectioned = false,
    this.onAccountChanged,
    this.profileImageUrl,
    this.onOpenCompany,
    this.scoringGateway,
    this.activityGateway,
    this.trustEligibilityGateway,
    this.scoringSessionSource,
    this.scoringEnabledForTesting,
  });

  final String userId;
  final UserManagementGateway gateway;
  final bool canManage;
  final bool sectioned;
  final VoidCallback? onAccountChanged;
  final String? profileImageUrl;
  final ValueChanged<String>? onOpenCompany;
  final AdminScoringGateway? scoringGateway;
  final AdminActivityGateway? activityGateway;
  final AdminTrustEligibilityGateway? trustEligibilityGateway;
  final AdminScoringSessionSource? scoringSessionSource;

  /// Test-only override for the explicit compile-time feature switch.
  final bool? scoringEnabledForTesting;

  @override
  State<UserAccountDetailsDialog> createState() =>
      _UserAccountDetailsDialogState();
}

class _UserAccountDetailsDialogState extends State<UserAccountDetailsDialog>
    with RefreshOnWorkspaceReturn<UserAccountDetailsDialog> {
  Map<String, dynamic>? _account;
  List<Map<String, dynamic>> _history = [];
  int _offset = 0;
  bool _more = false;
  bool _loading = true;
  bool _accountReading = false;
  bool _saving = false;
  String? _error;
  String? _message;
  AdminScoringGateway? _scoringGateway;
  AdminActivityGateway? _activityGateway;
  AdminTrustEligibilityGateway? _trustEligibilityGateway;
  AdminScoringSessionSource? _scoringSessionSource;
  StreamSubscription<String?>? _scoringSessionSubscription;
  String? _scoringActorId;
  int _scoringGeneration = 0;
  int _activityGeneration = 0;
  bool _scoringLoading = false;
  bool _scoringRequested = false;
  bool _scoringSessionInvalid = false;
  AdminJobSeekerReputation? _reputation;
  AdminJobSeekerTrustScore? _trustScore;
  AdminUserActivity? _activity;
  AdminReputationBreakdown? _reputationBreakdown;
  List<Map<String, dynamic>> _reputationExclusions = const [];
  bool _activityLoading = false;
  bool _activityRequested = false;
  String? _activityError;
  String? _breakdownError;
  String? _reputationError;
  String? _trustError;
  bool _trustAccessDenied = false;
  bool _trustTargetUnavailable = false;
  bool _trustRefreshing = false;
  var _accountGeneration = 0;
  _AccountSection _section = _AccountSection.overview;

  // Scroll offsets (double) and expansion state (bool) must not share a
  // PageStorage identifier. Keep separate storage boundaries for each.
  PageStorageBucket _sectionScrollStorage = PageStorageBucket();
  final Map<_AccountSection, PageStorageBucket> _sectionContentStorage = {};

  void _resetSectionStorage() {
    _sectionScrollStorage = PageStorageBucket();
    _sectionContentStorage.clear();
  }

  bool get _scoringEnabled =>
      widget.scoringEnabledForTesting ?? adminScoringEnabled;

  @override
  void initState() {
    super.initState();
    _configureScoring();
    _load();
  }

  void _configureScoring() {
    unawaited(_scoringSessionSubscription?.cancel());
    _scoringSessionSubscription = null;
    _scoringSessionInvalid = false;
    _scoringSessionSource = widget.scoringSessionSource;
    _scoringGateway = _scoringEnabled ? widget.scoringGateway : null;
    _activityGateway = _scoringEnabled ? widget.activityGateway : null;
    _trustEligibilityGateway = _scoringEnabled
        ? widget.trustEligibilityGateway
        : null;
    if (widget.gateway is SupabaseUserManagementGateway) {
      final client = Supabase.instance.client;
      _scoringSessionSource ??= SupabaseAdminScoringSessionSource(client);
      if (_scoringEnabled) {
        _scoringGateway ??= SupabaseAdminScoringGateway(client);
        _activityGateway ??= SupabaseAdminActivityGateway(client);
        _trustEligibilityGateway ??= SupabaseAdminTrustEligibilityGateway(
          client,
        );
      }
    }
    final session = _scoringSessionSource;
    _scoringActorId = session?.currentUserId;
    if (session == null) return;
    if (_scoringActorId == null) _scoringSessionInvalid = true;
    _scoringSessionSubscription = session.userIdChanges.listen((userId) {
      if (userId != _scoringActorId) _invalidateScoringSession();
    }, onError: (_, _) => _invalidateScoringSession());
  }

  void _invalidateScoringSession() {
    if (!mounted || _scoringSessionInvalid) return;
    setState(() {
      _scoringSessionInvalid = true;
      _resetSectionStorage();
      _accountGeneration++;
      _loading = false;
      _account = null;
      _history = [];
      _clearScoring();
    });
  }

  void _clearScoring() {
    _scoringGeneration++;
    _scoringLoading = false;
    _scoringRequested = false;
    _reputation = null;
    _trustScore = null;
    _reputationError = null;
    _trustError = null;
    _trustAccessDenied = false;
    _trustTargetUnavailable = false;
    _trustRefreshing = false;
    _activityLoading = false;
    _activityRequested = false;
    _activityGeneration++;
    _activity = null;
    _activityError = null;
    _reputationBreakdown = null;
    _reputationExclusions = const [];
    _breakdownError = null;
  }

  Future<void> _load({bool silent = false, bool afterMutation = false}) async {
    if (_scoringSessionInvalid ||
        (silent && _accountReading && !afterMutation)) {
      return;
    }
    final generation = ++_accountGeneration;
    final target = widget.userId;
    final gateway = widget.gateway;
    final canManage = widget.canManage;
    final page = _offset;
    bool isCurrent() =>
        mounted &&
        generation == _accountGeneration &&
        !_scoringSessionInvalid &&
        (_scoringSessionSource == null ||
            _scoringSessionSource!.currentUserId == _scoringActorId);
    setState(() {
      _accountReading = true;
      _loading = !silent;
      _error = null;
      if (!silent) {
        _account = null;
        _history = [];
        _clearScoring();
      }
    });
    var failed = false;
    try {
      Future<void> readAccount() async {
        final account =
            await (canManage
                    ? gateway.details(target)
                    : gateway.directoryDetails(target))
                .timeout(workspaceFreshness);
        if (failed || !isCurrent()) return;
        setState(() {
          _account = account;
          _loading = false;
        });
        if (widget.sectioned) {
          _loadSelectedSection();
        } else if (_scoringEnabled &&
            account?['role'] == 'job_seeker' &&
            !silent) {
          unawaited(_loadScoring(target));
        }
        if (!widget.sectioned && _scoringEnabled && canManage && !silent) {
          unawaited(_loadActivity(target));
        }
      }

      Future<void> readHistory() async {
        final history = await gateway
            .history(target, page)
            .timeout(workspaceFreshness);
        if (failed || !isCurrent()) return;
        setState(() {
          _history = history.take(20).toList();
          _more = history.length > 20;
        });
      }

      await Future.wait<void>([
        readAccount(),
        if (canManage) readHistory(),
      ], eagerError: true);
    } on PostgrestException catch (error) {
      failed = true;
      if (isCurrent()) {
        setState(() {
          if (workspaceAccessDenied(error) ||
              error.message == 'User Management permission is required.') {
            _account = null;
            _history = [];
            _clearScoring();
          }
          _error = switch (error.code) {
            'PGRST202' => 'Account details are temporarily unavailable. Please try again later.',
            'P0001'
                when error.message ==
                    'User Management permission is required.' =>
              'You do not have access to these account details.',
            _ => 'Unable to load account details. Please retry.',
          };
        });
      }
    } catch (failure) {
      failed = true;
      if (isCurrent()) {
        setState(() {
          if (workspaceAccessDenied(failure) || failure is StateError) {
            _account = null;
            _history = [];
            _clearScoring();
          }
          _error = 'Unable to load account details. Please retry.';
        });
      }
    } finally {
      if (isCurrent()) {
        setState(() {
          _accountReading = false;
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadScoring(String targetUserId) async {
    final gateway = _scoringGateway;
    if (gateway == null || _scoringSessionInvalid || _scoringLoading) return;
    final generation = ++_scoringGeneration;
    _scoringRequested = true;
    final actorId = _scoringActorId;
    bool isCurrent() =>
        mounted &&
        generation == _scoringGeneration &&
        !_scoringSessionInvalid &&
        (_scoringSessionSource == null ||
            _scoringSessionSource!.currentUserId == actorId);
    setState(() {
      _scoringLoading = true;
      _trustRefreshing = false;
      _reputation = null;
      _trustScore = null;
      _reputationError = null;
      _trustError = null;
      _trustAccessDenied = false;
      _trustTargetUnavailable = false;
      _reputationBreakdown = null;
      _reputationExclusions = const [];
      _breakdownError = null;
    });
    AdminJobSeekerReputation? reputation;
    String? reputationError;
    AdminReputationBreakdown? breakdown;
    List<Map<String, dynamic>> exclusions = const [];
    String? breakdownError;
    Future<void> readReputation() async {
      try {
        reputation = await gateway
            .jobSeekerReputation(targetUserId)
            .timeout(workspaceFreshness);
      } catch (_) {
        reputationError = 'Job Seeker Reputation is unavailable.';
      }
    }

    final eligibilityGateway = _trustEligibilityGateway;
    Future<void> readBreakdown() async {
      if (eligibilityGateway == null ||
          !companyTrustReputationEligibilityEnabled) {
        return;
      }
      try {
        breakdown = await eligibilityGateway
            .jobSeekerBreakdown(targetUserId)
            .timeout(workspaceFreshness);
      } catch (_) {
        breakdownError = 'The eligible skill breakdown is unavailable.';
      }
    }

    final (trust, _, _) = await (
      _readTrust(gateway, targetUserId),
      readReputation(),
      readBreakdown(),
    ).wait;
    if (!isCurrent()) return;
    if (eligibilityGateway != null &&
        companyTrustReputationEligibilityEnabled) {
      if (breakdown != null && !trust.denied && !trust.targetUnavailable) {
        try {
          exclusions = await eligibilityGateway
              .reputationExclusions(targetUserId)
              .timeout(workspaceFreshness);
        } on PostgrestException catch (error) {
          if (error.code != '42501') {
            breakdownError =
                'Evaluation exclusion details are temporarily unavailable.';
          }
        } catch (_) {
          breakdownError =
              'Evaluation exclusion details are temporarily unavailable.';
        }
      }
    }
    if (!isCurrent()) return;
    setState(() {
      _scoringLoading = false;
      _reputation = reputation;
      _applyTrustRead(trust);
      _reputationError = reputationError;
      _reputationBreakdown = breakdown;
      _reputationExclusions = exclusions;
      _breakdownError = breakdownError;
    });
  }

  Future<_TrustRead> _readTrust(
    AdminScoringGateway gateway,
    String targetUserId,
  ) async {
    try {
      final score = await gateway
          .jobSeekerTrustScore(targetUserId)
          .timeout(workspaceFreshness);
      return (
        score: score,
        error: null,
        denied: false,
        targetUnavailable: false,
      );
    } on AdminTrustAccessDenied catch (denial) {
      return (
        score: null,
        denied: !denial.targetUnavailable,
        targetUnavailable: denial.targetUnavailable,
        error: denial.targetUnavailable
            ? 'Internal Trust is unavailable for this account or restricted by conflict rules.'
            : null,
      );
    } on FormatException {
      return (
        score: null,
        error: 'Internal Trust returned an invalid response.',
        denied: false,
        targetUnavailable: false,
      );
    } on StateError {
      return (
        score: null,
        error: 'Internal Trust was cleared because the administrator account changed.',
        denied: false,
        targetUnavailable: false,
      );
    } catch (_) {
      return (
        score: null,
        error: 'Internal Trust Score is temporarily unavailable.',
        denied: false,
        targetUnavailable: false,
      );
    }
  }

  void _applyTrustRead(_TrustRead read) {
    _trustScore = read.score;
    _trustError = read.error;
    _trustAccessDenied = read.denied;
    _trustTargetUnavailable = read.targetUnavailable;
    if (read.denied || read.targetUnavailable) _reputationExclusions = const [];
  }

  Future<void> _refreshTrust() async {
    final gateway = _scoringGateway;
    if (gateway == null ||
        _scoringSessionInvalid ||
        _trustRefreshing ||
        _scoringLoading) {
      return;
    }
    final generation = _scoringGeneration;
    final actorId = _scoringActorId;
    final targetId = widget.userId;
    _trustRefreshing = true;
    final read = await _readTrust(gateway, targetId);
    if (!mounted ||
        generation != _scoringGeneration ||
        _scoringSessionInvalid ||
        targetId != widget.userId ||
        (_scoringSessionSource != null &&
            _scoringSessionSource!.currentUserId != actorId)) {
      return;
    }
    setState(() {
      _trustRefreshing = false;
      _applyTrustRead(read);
    });
  }

  Future<void> _loadActivity(String targetUserId) async {
    final gateway = _activityGateway;
    if (gateway == null || _scoringSessionInvalid) return;
    _activityRequested = true;
    final generation = ++_activityGeneration;
    setState(() {
      _activityLoading = true;
      _activity = null;
      _activityError = null;
    });
    try {
      final activity = await gateway.userActivity(targetUserId);
      if (!mounted ||
          generation != _activityGeneration ||
          targetUserId != widget.userId ||
          _scoringSessionInvalid) {
        return;
      }
      setState(() => _activity = activity);
    } catch (_) {
      if (mounted &&
          generation == _activityGeneration &&
          targetUserId == widget.userId &&
          !_scoringSessionInvalid) {
        setState(() {
          _activityError = 'Extended account activity is unavailable until its read contract is deployed.';
        });
      }
    } finally {
      if (mounted &&
          generation == _activityGeneration &&
          targetUserId == widget.userId) {
        setState(() => _activityLoading = false);
      }
    }
  }

  Future<void> _changeStatus(String action) async {
    final target = widget.userId;
    final generation = _accountGeneration;
    final result = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AccountRestrictionDialog(action: action),
    );
    if (!mounted ||
        result == null ||
        generation != _accountGeneration ||
        !widget.canManage ||
        _scoringSessionInvalid) {
      return;
    }
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      await widget.gateway.changeStatus(
        target,
        action,
        result.isEmpty ? null : result,
      );
      if (mounted && generation == _accountGeneration) {
        widget.onAccountChanged?.call();
        _offset = 0;
        _message = action == 'suspend'
            ? 'Account suspended.'
            : 'Account reactivated.';
      }
    } on PostgrestException catch (error) {
      if (mounted && generation == _accountGeneration) {
        _message = error.message;
      }
    } catch (_) {
      if (mounted && generation == _accountGeneration) {
        _message =
            'Unable to confirm the action. Check the saved status and history.';
      }
    } finally {
      if (mounted && generation == _accountGeneration) {
        await _load(silent: true, afterMutation: true);
      }
      if (mounted) setState(() => _saving = false);
    }
  }

  String _value(Object? value) => value == null || value.toString().isEmpty
      ? 'Not provided'
      : value.toString();

  Widget _companyAccounts(Map<String, dynamic> account) {
    final rows = account['memberships'];
    final memberships = rows is List
        ? rows.whereType<Map>().toList()
        : [if (account['company_name'] != null) account];
    if (memberships.isEmpty) {
      return const Text('No company association recorded.');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final company in memberships)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.business_outlined),
            title: Text(_value(company['company_name'])),
            subtitle: Text(adminRecordLabel(company['member_role'])),
            trailing:
                widget.onOpenCompany != null && company['company_id'] is String
                ? const Icon(Icons.chevron_right)
                : null,
            onTap:
                widget.onOpenCompany != null && company['company_id'] is String
                ? () => widget.onOpenCompany!(company['company_id'] as String)
                : null,
          ),
      ],
    );
  }

  Widget _scoringSection({bool showReputation = true, bool showTrust = true}) {
    final reputation = _reputation;
    final trust = _trustScore;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        if (showReputation)
          Text('Reputation', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        if (_scoringSessionInvalid)
          const Text(
            'Scoring was cleared because the administrator account changed.',
          )
        else if (_scoringLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: SizedBox(
              height: 20,
              width: 20,
              child: LoadingIndicator(compact: true),
            ),
          )
        else ...[
          if (showReputation) ...[
            if (reputation != null)
              Text(
                reputation.coreAverage == null
                    ? companyTrustReputationEligibilityEnabled
                          ? 'Job Seeker Reputation: No eligible ratings'
                          : 'Job Seeker Reputation: Unavailable (no released ratings)'
                    : 'Job Seeker Reputation: ${reputation.coreAverage!.toStringAsFixed(1)} / 5',
              )
            else
              Text(_reputationError ?? 'Job Seeker Reputation is unavailable.'),
            if (reputation != null)
              Text(
                '${reputation.publishedApplicationCount} applications with published evaluations · '
                '${reputation.ratedApplicationCount} with core ratings',
              ),
            if (reputation != null)
              Text(
                '${reputation.verifiedCompletedShiftCount} verified completed shifts',
              ),
            if (_reputationBreakdown case final breakdown?) ...[
              const SizedBox(height: 12),
              Text(
                'Evaluation eligibility: ${breakdown.eligibleCount} eligible, '
                '${breakdown.excludedCount} excluded from ${breakdown.publishedCount} published',
              ),
              if (breakdown.criteria.length >= 3)
                EvaluationRadarChart(
                  presentation: RadarChartPresentation.compact,
                  criteria: [
                    for (final criterion in breakdown.criteria)
                      RadarChartCriterion(
                        id: criterion['skill_id'] as String,
                        label: criterion['label'] as String,
                        score: (criterion['average'] as num).toDouble(),
                      ),
                  ],
                ),
              if (_reputationExclusions.isNotEmpty)
                ExpansionTile(
                  key: widget.sectioned
                      ? const PageStorageKey<String>(
                          'account-excluded-evaluations',
                        )
                      : null,
                  tilePadding: EdgeInsets.zero,
                  title: Text(
                    'Excluded evaluations (${_reputationExclusions.length})',
                  ),
                  subtitle: const Text(
                    'Original published evaluations are preserved.',
                  ),
                  children: [
                    for (final row in _reputationExclusions)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: Text(row['job_title'] as String),
                        subtitle: Text(
                          '${row['company_name']} · ${adminRecordLabel(row['exclusion_reason'])}',
                        ),
                      ),
                  ],
                ),
            ],
            if (_breakdownError case final message?) Text(message),
          ],
          if (showTrust) ...[
            const SizedBox(height: 16),
            Text(
              'Trust & Safety',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (_trustAccessDenied)
              const Text(
                'You do not have permission to view Internal Trust Score.',
              )
            else if (trust != null && trust.isEventBased)
              _eventTrustPanel(trust)
            else if (trust != null) ...[
              Text(
                trust.isAvailable
                    ? '${trust.trustScore!.toStringAsFixed(1)} / 100'
                    : 'Unavailable',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              Text(
                trust.isAvailable
                    ? 'Current status: Available · Provisional, not certified'
                    : 'Current status: ${adminRecordLabel(trust.state)}',
              ),
              if (trust.isAvailable) ...[
                const SizedBox(height: 8),
                ExcludeSemantics(
                  child: LinearProgressIndicator(
                    value: trust.trustScore!.toDouble() / 100,
                  ),
                ),
              ] else ...[
                Text(switch (trust.state) {
                  'insufficient_history' => 'More eligible history is needed.',
                  'temporarily_blocked_evidence' =>
                    'Evidence is temporarily blocked.',
                  'dispute_evidence_unavailable' =>
                    'Reviewed dispute evidence is unavailable.',
                  _ => 'The evidence needed to calculate this score is unavailable.',
                }),
              ],
              ExpansionTile(
                key: widget.sectioned
                    ? const PageStorageKey<String>(
                        'account-legacy-score-breakdown',
                      )
                    : null,
                tilePadding: EdgeInsets.zero,
                title: const Text('Score Breakdown'),
                subtitle: const Text(
                  'Availability, evidence and provisional status',
                ),
                children: [
                  const ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text('Assessment status'),
                    subtitle: Text(
                      'Calculated on demand from eligible evidence. This provisional score is not certified.',
                    ),
                  ),
                  if (trust.missingFactors.isNotEmpty)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Missing evidence'),
                      subtitle: Text(
                        trust.missingFactors.map(adminRecordLabel).join(', '),
                      ),
                    ),
                ],
              ),
            ] else
              Text(
                _trustError ??
                    'Internal Trust Score is temporarily unavailable.',
              ),
            if (_trustTargetUnavailable)
              const Text(
                'For privacy, target and conflict restrictions are not disclosed separately.',
              ),
          ],
          if (_reputationError != null ||
              _breakdownError != null ||
              _trustError != null)
            TextButton.icon(
              onPressed: () => _loadScoring(widget.userId),
              icon: const Icon(Icons.refresh),
              label: const Text('Retry scoring'),
            ),
        ],
      ],
    );
  }

  Widget _eventTrustPanel(AdminJobSeekerTrustScore trust) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final score = trust.trustScore;
    final scoreLabel = score == null
        ? 'N/A'
        : '${score.toStringAsFixed(0)} / 100';
    final events = trust.eventBreakdown;

    String points(String key) {
      final value = events[key];
      return value == null
          ? 'Unavailable'
          : '${value > 0 && key != 'initial_score' ? '+' : ''}${value.toInt()}';
    }

    String count(String key) => '${events[key]?.toInt() ?? 'Unavailable'}';
    Widget metric(String label, String key, [String? subtitle]) => ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      trailing: Text(points(key)),
      subtitle: subtitle == null ? null : Text(subtitle),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(JobMateTheme.controlRadius),
          ),
          child: Padding(
            padding: const EdgeInsets.all(JobMateTheme.space16),
            child: Wrap(
              spacing: JobMateTheme.space16,
              runSpacing: JobMateTheme.space12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Semantics(
                  label: score == null
                      ? 'Trust score unavailable'
                      : 'Trust score $scoreLabel',
                  excludeSemantics: true,
                  child: SizedBox.square(
                    dimension: JobMateTheme.space48 * 2,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (score == null)
                          DecoratedBox(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: colors.outlineVariant,
                                width: 5,
                              ),
                            ),
                          )
                        else
                          CircularProgressIndicator(
                            value: score.toDouble() / 100,
                            strokeWidth: 5,
                            backgroundColor: colors.outlineVariant,
                          ),
                        Padding(
                          padding: const EdgeInsets.all(JobMateTheme.space12),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              scoreLabel,
                              style: theme.textTheme.titleLarge,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Internal Trust V3',
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: JobMateTheme.space4),
                    OperationalStatus(
                      score == null
                          ? 'Inactive account'
                          : 'Calculated automatically',
                      score == null ? 'pending' : 'verified',
                    ),
                    const SizedBox(height: JobMateTheme.space4),
                    Text(
                      'Checked ${adminRecordDate(context, trust.calculatedAt)}',
                    ),
                    Text(
                      'Provisional · Not certified',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (score != null)
          ExpansionTile(
            key: widget.sectioned
                ? const PageStorageKey<String>('account-event-score-breakdown')
                : null,
            tilePadding: EdgeInsets.zero,
            title: const Text('Score Breakdown'),
            children: [
              metric('Starting score', 'initial_score'),
              metric(
                'Completed engagement rewards',
                'engagement_points',
                '${count('completed_engagement_count')} verified and closed',
              ),
              metric(
                'Verified attendance rewards',
                'attendance_points',
                '${count('verified_attendance_count')} qualifying assignments',
              ),
              metric(
                'Late attendance deductions',
                'late_attendance_points',
                'No authoritative lateness decision is recorded.',
              ),
              metric(
                'No-show deductions',
                'no_show_points',
                'Attendance records do not establish a worker-fault no-show.',
              ),
              metric(
                'Confirmed dispute deductions',
                'dispute_points',
                '${count('confirmed_dispute_count')} currently penalized',
              ),
              metric(
                'Appeal and correction adjustments',
                'adjustment_points',
                '${count('adjustment_count')} adjustments',
              ),
            ],
          ),
      ],
    );
  }

  Widget _activitySection({AdminUserActivityArea? area}) {
    if (_activityLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: LoadingStatus(label: 'Loading account details'),
      );
    }
    final activity = _activity;
    if (activity != null) {
      return AdminUserActivitySections(activity: activity, area: area);
    }
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Account activity',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          Text(_activityError ?? 'Account activity is unavailable.'),
          TextButton.icon(
            onPressed: () => _loadActivity(widget.userId),
            icon: const Icon(Icons.refresh),
            label: const Text('Retry activity'),
          ),
        ],
      ),
    );
  }

  void _loadSelectedSection() {
    if (_account == null || !_scoringEnabled) return;
    if (widget.canManage &&
        !_activityRequested &&
        (_section == _AccountSection.overview ||
            _section == _AccountSection.reputationSafety)) {
      unawaited(_loadActivity(widget.userId));
    }
    if (_account?['role'] == 'job_seeker' &&
        !_scoringRequested &&
        _section == _AccountSection.reputationSafety) {
      unawaited(_loadScoring(widget.userId));
    }
  }

  @override
  void didUpdateWidget(covariant UserAccountDetailsDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scoringGateway != widget.scoringGateway ||
        oldWidget.activityGateway != widget.activityGateway ||
        oldWidget.trustEligibilityGateway != widget.trustEligibilityGateway ||
        oldWidget.scoringSessionSource != widget.scoringSessionSource ||
        oldWidget.scoringEnabledForTesting != widget.scoringEnabledForTesting) {
      _clearScoring();
      _configureScoring();
      if (widget.sectioned && oldWidget.userId == widget.userId) {
        _loadSelectedSection();
      }
      if (!widget.sectioned &&
          oldWidget.userId == widget.userId &&
          _scoringEnabled &&
          _account?['role'] == 'job_seeker') {
        unawaited(_loadScoring(widget.userId));
      }
      if (!widget.sectioned &&
          oldWidget.userId == widget.userId &&
          _scoringEnabled &&
          widget.canManage) {
        unawaited(_loadActivity(widget.userId));
      }
    }
    if (oldWidget.userId != widget.userId ||
        oldWidget.canManage != widget.canManage) {
      _section = _AccountSection.overview;
      _resetSectionStorage();
      _offset = 0;
      _load();
    }
  }

  @override
  Duration? get workspaceRefreshInterval =>
      widget.gateway is SupabaseUserManagementGateway
      ? workspaceFreshness
      : null;

  @override
  void refreshOnReturn() {
    if (workspaceRefreshInterval == null || _saving || _scoringSessionInvalid) {
      return;
    }
    unawaited(_load(silent: true));
    if (_scoringEnabled &&
        !_scoringLoading &&
        (!widget.sectioned || _section == _AccountSection.reputationSafety) &&
        _account?['role'] == 'job_seeker' &&
        (ModalRoute.of(context)?.isCurrent ?? true)) {
      unawaited(_refreshTrust());
    }
  }

  @override
  void dispose() {
    _scoringGeneration++;
    unawaited(_scoringSessionSubscription?.cancel());
    super.dispose();
  }

  List<Widget> _overviewFields(Map<String, dynamic> account) => [
    OperationalStatus(
      workspaceLabel(_value(account['account_status'])),
      account['account_status'],
    ),
    for (final field in <(String, Object?)>[
      ('Role', adminRecordLabel(account['role'])),
      ('Verification', adminRecordLabel(account['verification_status'])),
      ('Joined', adminRecordDate(context, account['created_at'], time: false)),
    ])
      Padding(
        padding: const EdgeInsets.only(bottom: JobMateTheme.space8),
        child: Text('${field.$1}: ${_value(field.$2)}'),
      ),
  ];

  List<Widget> _contactFields(Map<String, dynamic> account) => [
    if (widget.canManage) ...[
      const SizedBox(height: 12),
      Text(
        'Authorized contact information',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: 8),
      for (final field in <(String, Object?)>[
        ('Email', account['email']),
        ('Phone', account['phone_num']),
      ])
        Padding(
          padding: const EdgeInsets.only(bottom: JobMateTheme.space8),
          child: Text('${field.$1}: ${_value(field.$2)}'),
        ),
    ],
  ];

  List<Widget> _companyFields(Map<String, dynamic> account) => [
    if (widget.canManage &&
        (account['role'] == 'employer' ||
            account['company_name'] != null ||
            (account['memberships'] as List?)?.isNotEmpty == true)) ...[
      const SizedBox(height: 12),
      Text(
        'Associated company accounts',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: 4),
      const Text('Company-wide activity appears in Company Management.'),
      _companyAccounts(account),
    ],
  ];

  List<Widget> _managementFields(Map<String, dynamic> account) => [
    if (_message != null) ...[const SizedBox(height: 12), Text(_message!)],
    if (widget.canManage) ...[
      const SizedBox(height: 16),
      Card.outlined(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Account management',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              const Text(
                'Administrative account actions are kept separate from profile and scoring information.',
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (account['account_status'] == 'active')
                    FilledButton(
                      onPressed: _saving
                          ? null
                          : () => _changeStatus('suspend'),
                      child: const Text('Suspend account'),
                    ),
                  if (account['account_status'] == 'suspended')
                    FilledButton(
                      onPressed: _saving
                          ? null
                          : () => _changeStatus('reactivate'),
                      child: const Text('Reactivate account'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 20),
      Text(
        'Account restriction history',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      if (_history.isEmpty) const Text('No recorded actions.'),
      for (final item in _history)
        OperationalHistoryItem(
          title: _value(item['action']).replaceAll('_', ' '),
          fields: [
            ('Recorded', adminRecordDate(context, item['performed_at'])),
            ('Administrator', _value(item['actor_name'])),
            if (item['reason'] != null) ('Reason', _value(item['reason'])),
          ],
        ),
      ResponsivePagination(
        page: _offset ~/ 20 + 1,
        onPrevious: _saving || _offset == 0
            ? null
            : () {
                _offset -= 20;
                _load();
              },
        onNext: _saving || !_more
            ? null
            : () {
                _offset += 20;
                _load();
              },
      ),
    ],
  ];

  Widget _sectionedOverview(Map<String, dynamic> account) {
    final theme = Theme.of(context);
    return Card.outlined(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(JobMateTheme.space16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: JobMateTheme.space16,
              runSpacing: JobMateTheme.space8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Account overview', style: theme.textTheme.titleMedium),
                OperationalStatus(
                  workspaceLabel(_value(account['account_status'])),
                  account['account_status'],
                ),
              ],
            ),
            const SizedBox(height: JobMateTheme.space16),
            Wrap(
              spacing: JobMateTheme.space16,
              runSpacing: JobMateTheme.space12,
              children: [
                for (final field in <(String, Object?)>[
                  ('Role', adminRecordLabel(account['role'])),
                  (
                    'Verification',
                    adminRecordLabel(account['verification_status']),
                  ),
                  (
                    'Joined',
                    adminRecordDate(
                      context,
                      account['created_at'],
                      time: false,
                    ),
                  ),
                ])
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 140),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(field.$1, style: theme.textTheme.bodySmall),
                        const SizedBox(height: JobMateTheme.space4),
                        Text(
                          _value(field.$2),
                          style: theme.textTheme.titleSmall,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionedDetails(Map<String, dynamic> account) {
    final hasScore = _scoringEnabled && account['role'] == 'job_seeker';
    final hasActivity = _scoringEnabled && widget.canManage;
    final sections = <_AccountSection, String>{
      _AccountSection.overview: 'Overview',
      if (hasScore || hasActivity)
        _AccountSection.reputationSafety: 'Reputation & Safety',
      if (widget.canManage) _AccountSection.management: 'Account',
    };
    final section = sections.containsKey(_section)
        ? _section
        : _AccountSection.overview;
    final items = sections.keys.toList();
    final fields = switch (section) {
      _AccountSection.overview => [
        _sectionedOverview(account),
        ..._contactFields(account),
        ..._companyFields(account),
        if (hasActivity) ...[
          const SizedBox(height: JobMateTheme.space16),
          _activitySection(area: AdminUserActivityArea.workAndProfile),
        ],
      ],
      _AccountSection.reputationSafety => [
        if (hasScore) _scoringSection(),
        if (hasActivity) ...[
          const SizedBox(height: JobMateTheme.space16),
          _activitySection(area: AdminUserActivityArea.evaluations),
          // Show a shared loading/error state only once; both areas use
          // the same activity response.
          if (!_activityLoading && _activity != null)
            _activitySection(area: AdminUserActivityArea.safety),
        ],
      ],
      _AccountSection.management => [..._managementFields(account)],
    };
    // Keep all tabs at the same viewport-relative height. Only the tab
    // content scrolls; the dialog, tab bar and Close action remain stable.
    return SizedBox(
      height: (MediaQuery.sizeOf(context).height * .60)
          .clamp(160.0, 520.0)
          .toDouble(),
      child: DefaultTabController(
        key: ValueKey(items.join(',')),
        length: items.length,
        initialIndex: items.indexOf(section),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (items.length > 1)
              IgnorePointer(
                ignoring: _saving,
                child: TabBar(
                  key: const ValueKey('account-detail-sections'),
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  tabs: [for (final label in sections.values) Tab(text: label)],
                  onTap: (index) {
                    setState(() => _section = items[index]);
                    _loadSelectedSection();
                  },
                ),
              ),
            Expanded(
              child: PageStorage(
                bucket: _sectionScrollStorage,
                child: SingleChildScrollView(
                  key: PageStorageKey<_AccountSection>(section),
                  primary: false,
                  padding: const EdgeInsets.only(top: JobMateTheme.space16),
                  // Descendants must not inherit the scroll view's storage key.
                  child: PageStorage(
                    bucket: _sectionContentStorage.putIfAbsent(
                      section,
                      () => PageStorageBucket(),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: fields,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final account = _account;
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: account == null
            ? const Text('User account')
            : Row(
                children: [
                  AdminRecordAvatar(
                    name: _value(account['name']),
                    imageUrl: widget.profileImageUrl,
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text(_value(account['name']))),
                ],
              ),
        content: SizedBox(
          width: widget.sectioned ? 700 : 600,
          child: _loading
              ? SizedBox(
                  height: widget.sectioned ? 120 : null,
                  child: const LoadingStatus(label: 'Loading account activity'),
                )
              : widget.sectioned &&
                    !_scoringSessionInvalid &&
                    _error == null &&
                    account != null
              ? _sectionedDetails(account)
              : SingleChildScrollView(
                  child: _scoringSessionInvalid
                      ? Text(
                          _scoringEnabled
                              ? 'Scoring was cleared because the administrator account changed.'
                              : 'Reopen this account with your current administrator session.',
                        )
                      : _error != null
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_error!),
                            TextButton(
                              onPressed: _load,
                              child: const Text('Retry'),
                            ),
                          ],
                        )
                      : account == null
                      ? const Text('This account is unavailable.')
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ..._overviewFields(account),
                            if (_scoringEnabled &&
                                account['role'] == 'job_seeker')
                              _scoringSection(),
                            ..._contactFields(account),
                            ..._companyFields(account),
                            if (_scoringEnabled && widget.canManage)
                              _activitySection(),
                            ..._managementFields(account),
                          ],
                        ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}

class AccountRestrictionDialog extends StatefulWidget {
  const AccountRestrictionDialog({super.key, required this.action});
  final String action;

  @override
  State<AccountRestrictionDialog> createState() =>
      _AccountRestrictionDialogState();
}

class _AccountRestrictionDialogState extends State<AccountRestrictionDialog> {
  final _reason = TextEditingController();
  final _form = GlobalKey<FormState>();
  bool _allowPop = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _cancel() async {
    if (_reason.text.trim().isNotEmpty) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Discard the reason?'),
          content: const Text('The reason you entered will be lost.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep editing'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Discard'),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) return;
    }
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  void _confirm() {
    if (!_form.currentState!.validate()) return;
    final reason = _reason.text.trim();
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(reason);
    });
  }

  @override
  Widget build(BuildContext context) {
    final suspending = widget.action == 'suspend';
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancel();
      },
      child: AlertDialog(
        title: Text(suspending ? 'Suspend account?' : 'Reactivate account?'),
        scrollable: true,
        content: Form(
          key: _form,
          child: TextFormField(
            controller: _reason,
            maxLength: 2000,
            minLines: 2,
            maxLines: 5,
            decoration: InputDecoration(
              labelText: suspending
                  ? 'Suspension reason (required)'
                  : 'Reactivation reason (required)',
            ),
            validator: (value) =>
                (value?.trim().isEmpty ?? true) ? 'Enter a reason.' : null,
          ),
        ),
        actions: [
          TextButton(onPressed: _cancel, child: const Text('Cancel')),
          FilledButton(
            onPressed: _confirm,
            child: Text(suspending ? 'Suspend' : 'Reactivate'),
          ),
        ],
      ),
    );
  }
}
