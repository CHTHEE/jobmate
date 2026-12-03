import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/navigation/app_routes.dart';
import '../../shared/navigation/workspace_branches.dart';
import '../../shared/theme/jobmate_theme.dart';
import '../../shared/widgets/app_workspace.dart';
import '../../shared/widgets/loading_feedback.dart';
import '../../shared/widgets/mobile_back_action.dart';
import '../evaluations/radar_chart.dart';
import '../evaluations/rating_display.dart';
import '../phase4/reputation_summary.dart';
import 'people_profile_gateway.dart';

class PeopleProfileAvatar extends StatelessWidget {
  const PeopleProfileAvatar({
    super.key,
    required this.profile,
    this.radius = 20,
  });

  final PeopleProfile profile;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final photo = profile.avatarUrl;
    return CircleAvatar(
      radius: radius,
      foregroundImage: photo == null ? null : NetworkImage(photo),
      onForegroundImageError: photo == null ? null : (_, _) {},
      child: Text(profile.name.characters.firstOrNull?.toUpperCase() ?? '?'),
    );
  }
}

class PublicPeopleProfilePage extends StatefulWidget {
  const PublicPeopleProfilePage({
    super.key,
    required this.userId,
    required this.gateway,
  });

  final String userId;
  final PeopleProfileGateway gateway;

  @override
  State<PublicPeopleProfilePage> createState() =>
      _PublicPeopleProfilePageState();
}

class _PublicPeopleProfilePageState extends State<PublicPeopleProfilePage> {
  late final String? _actor = widget.gateway.actor;
  late Future<PublicPeopleProfile?> _profile;
  late final StreamSubscription<String?> _accounts;
  bool? _wasVisible;
  bool _invalidated = false;
  bool get _current =>
      !_invalidated && _actor != null && _actor == widget.gateway.actor;

  @override
  void initState() {
    super.initState();
    _profile = _load();
    _accounts = widget.gateway.accountChanges.listen((actor) {
      if (mounted && actor != _actor) setState(() => _invalidated = true);
    });
  }

  Future<PublicPeopleProfile?> _load() async {
    if (!_current) return null;
    try {
      return await widget.gateway.read(widget.userId);
    } on PeopleSearchUnavailable {
      return null;
    }
  }

  @override
  void didUpdateWidget(covariant PublicPeopleProfilePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.userId != oldWidget.userId) _profile = _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible =
        WorkspaceBranch.isSelected(context) &&
        (ModalRoute.isCurrentOf(context) ?? true);
    if (visible && _wasVisible == false && _current) _profile = _load();
    _wasVisible = visible;
  }

  @override
  void dispose() {
    unawaited(_accounts.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final viewer = WorkspaceSidebarHost.activeNativeAccountOf(context);
    return AppWorkspace(
      title: 'Public profile',
      breadcrumbSection: 'People',
      path: AppRoutes.publicPeopleProfileLocation(widget.userId),
      role: viewer?.role ?? '',
      focused: true,
      child: WorkspaceContent(
        maxWidth: 1160,
        centered: true,
        scrollKey: PageStorageKey('public-profile-${widget.userId}'),
        child: Column(
          key: const ValueKey('public-profile-content'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: JobMateTheme.space12,
          children: [
            if (kIsWeb || WorkspaceSidebarHost.isHosted(context))
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const ValueKey('public-profile-back'),
                  onPressed: () => returnToPage(context, AppRoutes.home),
                  icon: const Icon(Icons.arrow_back, size: 18),
                  label: const Text('Back'),
                ),
              ),
            FutureBuilder<PublicPeopleProfile?>(
              key: ValueKey(widget.userId),
              future: _profile,
              builder: (_, snapshot) {
                if (!_current) return const _UnavailableProfile();
                if (snapshot.connectionState != ConnectionState.done) {
                  return const WorkspaceCard(
                    child: LoadingStatus(label: 'Loading public profile'),
                  );
                }
                if (snapshot.hasError) {
                  return WorkspaceCard(
                    title: 'Could not load this profile.',
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton(
                        onPressed: () => setState(() {
                          _profile = _load();
                        }),
                        child: const Text('Retry'),
                      ),
                    ),
                  );
                }
                final profile = snapshot.data;
                return profile == null
                    ? const _UnavailableProfile()
                    : _ProfessionalProfile(profile: profile);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _UnavailableProfile extends StatelessWidget {
  const _UnavailableProfile();

  @override
  Widget build(BuildContext context) =>
      const WorkspaceCard(child: Text('This profile is unavailable.'));
}

class _ProfessionalProfile extends StatelessWidget {
  const _ProfessionalProfile({required this.profile});

  final PublicPeopleProfile profile;

  @override
  Widget build(BuildContext context) {
    final person = profile.identity;
    final seeker = person.role == 'job_seeker';
    final sections = <Widget>[
      _ProfileHeader(profile: profile),
      _section(
        Icons.person_outline,
        'About Me',
        Text(_line([profile.aboutMe]) ?? 'No introduction added yet.'),
      ),
      if (seeker) ...[
        _section(
          Icons.category_outlined,
          'Skills',
          profile.skills.isEmpty
              ? const Text('No skills added yet.')
              : Wrap(
                  spacing: JobMateTheme.space8,
                  runSpacing: JobMateTheme.space4,
                  children: [
                    for (final skill in profile.skills)
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(_line([skill.name, skill.proficiency])!),
                      ),
                  ],
                ),
        ),
        _pair(
          sideBySide:
              profile.education.length <= 1 &&
              profile.workExperience.length <= 1,
          first: _section(
            Icons.school_outlined,
            'Education',
            profile.education.isEmpty
                ? const Text('No education details added yet.')
                : Column(
                    children: [
                      for (final entry in profile.education)
                        _entry(entry.institution, [
                          entry.qualification,
                          entry.fieldOfStudy,
                          _period(
                            context,
                            entry.startedOn,
                            entry.completedOn,
                            entry.isCurrent,
                          ),
                        ]),
                    ],
                  ),
          ),
          second: _section(
            Icons.work_outline,
            'Work Experience',
            profile.workExperience.isEmpty
                ? const Text('No work experience added yet.')
                : Column(
                    children: [
                      for (final entry in profile.workExperience)
                        _entry(entry.title, [
                          entry.employer,
                          _period(
                            context,
                            entry.startedOn,
                            entry.endedOn,
                            entry.isCurrent,
                          ),
                        ]),
                    ],
                  ),
          ),
        ),
      ] else ...[
        _section(
          Icons.business_outlined,
          'Department',
          Text(_line([profile.department]) ?? 'No department specified.'),
        ),
        _section(
          Icons.work_outline,
          'Professional Experience',
          Text(
            _line([profile.professionalExperience]) ??
                'No professional experience added yet.',
          ),
        ),
      ],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: JobMateTheme.space12,
      children: sections,
    );
  }

  static Widget _section(IconData icon, String title, Widget child) =>
      WorkspaceCard(
        title: title,
        leading: Icon(icon, size: 20, color: JobMateTheme.primary),
        child: child,
      );

  static Widget _pair({
    required bool sideBySide,
    required Widget first,
    required Widget second,
  }) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      return sideBySide && constraints.maxWidth >= 720 * scale
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: JobMateTheme.space12,
              children: [
                Expanded(child: first),
                Expanded(child: second),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: JobMateTheme.space12,
              children: [first, second],
            );
    },
  );

  static ListTile _entry(String title, List<String?> details) {
    final subtitle = _line(details);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle),
    );
  }

  static String? _line(List<String?> items) {
    final text = items
        .whereType<String>()
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .join(' · ');
    return text.isEmpty ? null : text;
  }

  static String? _period(
    BuildContext context,
    DateTime? start,
    DateTime? end,
    bool current,
  ) {
    final format = MaterialLocalizations.of(context).formatMonthYear;
    final from = start == null ? null : format(start);
    final to = current
        ? 'Present'
        : end == null
        ? null
        : format(end);
    if (from == null) return to;
    return to == null ? from : '$from – $to';
  }
}

class _ProfileHeader extends StatelessWidget {
  const _ProfileHeader({required this.profile});

  final PublicPeopleProfile profile;

  @override
  Widget build(BuildContext context) {
    final ratings = profile.reputation;
    final stats = profile.stats;
    final profileIdentity = _identity(context);
    final identity = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: JobMateTheme.space24,
      children: [
        profileIdentity,
        if (profile.identity.role == 'job_seeker' &&
            (ratings != null ||
                stats?.ratedCount != null ||
                stats?.completedJobs != null ||
                stats?.verifiedCompletedShifts != null))
          Wrap(
            spacing: JobMateTheme.space24,
            runSpacing: JobMateTheme.space12,
            children: [
              if (ratings != null)
                _stat('Evaluation rating', formatRating(ratings.average)),
              if (ratings?.ratedCount ?? stats?.ratedCount case final rated?)
                _stat('Rated applications', '$rated'),
              if (stats?.completedJobs case final jobs?)
                _stat('Closed engagements', '$jobs'),
              if (stats?.verifiedCompletedShifts case final shifts?)
                _stat('Verified completed shifts', '$shifts'),
            ],
          ),
      ],
    );
    return WorkspaceCard(
      key: const ValueKey('public-profile-header'),
      variant: WorkspaceCardVariant.summary,
      padding: const EdgeInsets.all(JobMateTheme.space24),
      child: profile.identity.role != 'job_seeker'
          ? identity
          : _ProfessionalProfile._pair(
              sideBySide: true,
              first: identity,
              second: _ProfileReputation(profile: profile),
            ),
    );
  }

  Widget _identity(BuildContext context) {
    final person = profile.identity;
    final label = _ProfessionalProfile._line([person.headline]);
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: JobMateTheme.space4,
      children: [
        Semantics(
          header: true,
          child: Text(person.name, style: JobMateTheme.pageHeading),
        ),
        if (label != null) Text(label, style: JobMateTheme.bodyText),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: JobMateTheme.space8,
          children: [
            Text(person.roleLabel, style: JobMateTheme.metadata),
            DecoratedBox(
              decoration: BoxDecoration(
                color: JobMateTheme.teal50,
                borderRadius: BorderRadius.circular(JobMateTheme.controlRadius),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: JobMateTheme.space8,
                  vertical: JobMateTheme.space4,
                ),
                child: Text(
                  'Public profile',
                  style: JobMateTheme.metadata.copyWith(
                    color: JobMateTheme.darkTeal,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
    final avatar = PeopleProfileAvatar(profile: person, radius: 38);
    return LayoutBuilder(
      builder: (context, constraints) =>
          constraints.maxWidth >=
              320 * MediaQuery.textScalerOf(context).scale(14) / 14
          ? Row(
              spacing: JobMateTheme.space16,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                avatar,
                Expanded(child: info),
              ],
            )
          : Column(
              spacing: JobMateTheme.space12,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [avatar, info],
            ),
    );
  }

  static Widget _stat(String label, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(value, style: JobMateTheme.numberText),
      Text(label, style: JobMateTheme.metadata),
    ],
  );
}

class _ProfileReputation extends StatelessWidget {
  const _ProfileReputation({required this.profile});

  final PublicPeopleProfile profile;

  @override
  Widget build(BuildContext context) {
    final published = profile.stats?.hasPublishedRatings;
    final observed = profile.stats?.criteria ?? const [];
    final axes = workerSkillRadarCriteria({
      'criteria_averages': observed
          .where((item) => item['group'] == 'core')
          .toList(),
      'additional_skill_averages': observed
          .where((item) => item['group'] == 'worker_additional')
          .toList(),
    });
    final hasRadar =
        axes.where((axis) => axis.score != null && !axis.notObserved).length >=
        3;
    return DecoratedBox(
      key: const ValueKey('public-profile-reputation'),
      decoration: BoxDecoration(
        color: JobMateTheme.teal50,
        borderRadius: BorderRadius.circular(JobMateTheme.controlRadius),
      ),
      child: Padding(
        padding: const EdgeInsets.all(JobMateTheme.space16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: JobMateTheme.space8,
          children: [
            Text('Professional reputation', style: JobMateTheme.cardTitle),
            if (hasRadar) ...[
              Text(
                'Ratings are based on published evaluations.',
                style: JobMateTheme.metadata,
              ),
              EvaluationRadarChart(
                criteria: axes,
                presentation: RadarChartPresentation.compact,
              ),
            ] else if (published == false && profile.reputation == null) ...[
              const Text('No ratings yet.'),
              Text(
                'Published evaluations will appear here when available.',
                style: JobMateTheme.metadata,
              ),
            ] else if (published != null || profile.reputation != null)
              const Text('Not enough evaluation data to display.')
            else
              Text(switch (profile.reputationState) {
                PublicReputationState.notShared =>
                  'This profile does not share professional reputation.',
                PublicReputationState.unavailable =>
                  'Professional reputation sharing is currently unavailable.',
                PublicReputationState.restricted =>
                  'Reputation information is not available.',
              }),
          ],
        ),
      ),
    );
  }
}
