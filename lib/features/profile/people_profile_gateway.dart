import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/navigation/workspace_session.dart';
import '../phase4/reputation_gateway.dart';

const _ownerCompletedJobsEnabled = bool.fromEnvironment(
  'JOBMATE_PUBLIC_PROFILE_OWNER_JOB_TOTALS',
);

class PeopleProfile {
  const PeopleProfile({
    required this.id,
    required this.name,
    required this.role,
    this.headline,
    this.avatarUrl,
  });

  final String id, name, role;
  final String? headline, avatarUrl;

  String get roleLabel => role == 'employer' ? 'Employer' : 'Job Seeker';
}

typedef PublicProfileSkill = ({String name, String? proficiency});
typedef PublicProfileEducation = ({
  String institution,
  String? qualification,
  String? fieldOfStudy,
  DateTime? startedOn,
  DateTime? completedOn,
  bool isCurrent,
});
typedef PublicProfileWork = ({
  String title,
  String? employer,
  DateTime? startedOn,
  DateTime? endedOn,
  bool isCurrent,
});
typedef PublicProfileReputation = ({double average, int ratedCount});

class PublicProfileOwnerStats {
  const PublicProfileOwnerStats({
    this.publishedCount,
    this.verifiedCompletedShifts,
    this.completedJobs,
    this.criteria = const [],
  });

  final int? publishedCount, verifiedCompletedShifts, completedJobs;
  final List<Map<String, dynamic>> criteria;
}

class PublicPeopleProfile {
  const PublicPeopleProfile({
    required this.identity,
    this.aboutMe,
    this.skills = const [],
    this.education = const [],
    this.workExperience = const [],
    this.department,
    this.professionalExperience,
    this.reputation,
    this.ownerStats,
  });

  final PeopleProfile identity;
  final String? aboutMe, department, professionalExperience;
  final List<PublicProfileSkill> skills;
  final List<PublicProfileEducation> education;
  final List<PublicProfileWork> workExperience;
  final PublicProfileReputation? reputation;
  final PublicProfileOwnerStats? ownerStats;
}

class PeopleSearchUnavailable implements Exception {
  const PeopleSearchUnavailable();
}

abstract interface class PeopleProfileGateway {
  String? get actor;
  Stream<String?> get accountChanges;
  Future<bool> visibility();
  Future<bool> saveVisibility(bool isPublic);
  Future<List<PeopleProfile>> search(String query);
  Future<PublicPeopleProfile?> read(String id);
}

class SupabasePeopleProfileGateway implements PeopleProfileGateway {
  const SupabasePeopleProfileGateway(this.client);

  final SupabaseClient client;

  static PeopleProfileGateway? current() {
    try {
      return SupabasePeopleProfileGateway(Supabase.instance.client);
    } on AssertionError {
      return null;
    }
  }

  @override
  String? get actor => client.auth.currentSession?.user.id;

  @override
  Stream<String?> get accountChanges => client.auth.onAuthStateChange
      .map((event) => event.session?.user.id)
      .distinct();

  Future<Object?> _call(String name, [Map<String, Object>? parameters]) async {
    final currentActor = actor;
    final memory = workspaceSession(client);
    final revision = memory.sessionRevision;
    if (currentActor == null) throw const PeopleSearchUnavailable();
    try {
      final response = await client.rpc(name, params: parameters);
      if (actor != currentActor || memory.sessionRevision != revision) {
        throw const PeopleSearchUnavailable();
      }
      return response;
    } on PostgrestException catch (error) {
      if (const {'PGRST202', '42883', '42501'}.contains(error.code)) {
        throw const PeopleSearchUnavailable();
      }
      rethrow;
    }
  }

  PeopleProfile _profile(Object? value) {
    final row = value as Map;
    final id = row['user_id'] as String;
    final role = row['role'] as String;
    if (!const {'job_seeker', 'employer'}.contains(role)) {
      throw const FormatException('Unexpected public profile role.');
    }
    final path = row['avatar_path'] as String?;
    final ownPath =
        path != null &&
        path.startsWith('$id/') &&
        RegExp(r'^[0-9]{1,20}\.(jpg|png|webp)$')
            .hasMatch(path.substring(id.length + 1));
    return PeopleProfile(
      id: id,
      name: row['display_name'] as String,
      role: role,
      headline: row['headline'] as String?,
      avatarUrl: ownPath
          ? client.storage.from('jobmate-avatars').getPublicUrl(path)
          : null,
    );
  }

  @override
  Future<bool> visibility() async =>
      (await _call('get_my_people_profile_visibility_v1')) as bool;

  @override
  Future<bool> saveVisibility(bool isPublic) async {
    final expectedActor = actor;
    if (expectedActor == null) throw const PeopleSearchUnavailable();
    return (await _call('set_my_people_profile_visibility_v1', {
      'p_is_public': isPublic,
      'p_expected_actor': expectedActor,
    })) as bool;
  }

  @override
  Future<List<PeopleProfile>> search(String query) {
    final keyword = query.trim().toLowerCase();
    return workspaceSession(
      client,
    ).read(('public-people-search', keyword), () async {
      final data = await _call('search_public_people_v1', {'p_query': keyword});
      return (data as List).map(_profile).toList(growable: false);
    }, storeResult: false);
  }

  @override
  Future<PublicPeopleProfile?> read(String id) async {
    final viewer = actor;
    final sessionRevision = workspaceSession(client).sessionRevision;
    final data = await _call('get_public_people_profile_v1', {'p_user_id': id});
    final row = (data as List).singleOrNull as Map?;
    if (row == null) return null;
    final identity = _profile(row);
    if (identity.id != id) {
      throw const FormatException('Unexpected public profile identity.');
    }
    if (identity.role == 'employer') {
      return PublicPeopleProfile(
        identity: identity,
        aboutMe: _text(row['about_me']),
        department: _text(row['department']),
        professionalExperience: _text(row['professional_experience']),
      );
    }
    final average = row['reputation_core_average'] as num?;
    final rated = row['reputation_rated_application_count'] as int?;
    // The expanded statistics are available only to the profile owner.
    final ownerStats = viewer == id ? await _readOwnerStats(id) : null;
    if (actor != viewer ||
        workspaceSession(client).sessionRevision != sessionRevision) {
      throw const PeopleSearchUnavailable();
    }
    return PublicPeopleProfile(
      identity: identity,
      aboutMe: _text(row['about_me']),
      skills: [
        for (final skill in _rows(row['skills']))
          if (_text(skill['skill_name']) case final name?)
            (name: name, proficiency: _text(skill['proficiency'])),
      ],
      education: [
        for (final education in _rows(row['education']))
          if (_text(education['institution']) case final institution?)
            (
              institution: institution,
              qualification: _text(education['qualification']),
              fieldOfStudy: _text(education['field_of_study']),
              startedOn: _date(education['started_on']),
              completedOn: _date(education['completed_on']),
              isCurrent: education['is_current'] == true,
            ),
      ],
      workExperience: [
        for (final work in _rows(row['work_experience']))
          if (_text(work['job_title']) case final title?)
            (
              title: title,
              employer: _text(work['employer_name']),
              startedOn: _date(work['started_on']),
              endedOn: _date(work['ended_on']),
              isCurrent: work['is_current'] == true,
            ),
      ],
      reputation:
          average != null &&
              average >= 1 &&
              average <= 5 &&
              rated != null &&
              rated > 0
          ? (average: average.toDouble(), ratedCount: rated)
          : null,
      ownerStats: ownerStats,
    );
  }

  Future<PublicProfileOwnerStats?> _readOwnerStats(String id) async {
    if (actor != id) throw const PeopleSearchUnavailable();
    final (summary, breakdown, completedJobs) = await (
      _optional(
        () async => workerReputationSummaryFromRpc(
          await _call('get_my_worker_reputation'),
        ),
      ),
      companyTrustReputationEligibilityEnabled
          ? _optional(
              () async => workerReputationBreakdownFromRpc(
                await _call('get_my_worker_reputation_breakdown_v1'),
              ),
            )
          : Future<Map<String, dynamic>?>.value(),
      _ownerCompletedJobsEnabled
          ? _optional(() async {
              final result = await _call(
                'get_my_people_profile_completed_jobs_v1',
                {'p_user_id': id},
              );
              if (result is! num ||
                  !result.isFinite ||
                  result < 0 ||
                  result != result.round()) {
                throw const FormatException('Invalid completed jobs count.');
              }
              return result.toInt();
            })
          : Future<int?>.value(),
    ).wait;
    if (summary == null && breakdown == null && completedJobs == null) {
      return null;
    }
    return PublicProfileOwnerStats(
      publishedCount:
          (breakdown?['published_application_count'] as int?) ??
          (summary?['published_application_count'] as num?)?.toInt(),
      verifiedCompletedShifts:
          (summary?['verified_completed_shift_count'] as num?)?.toInt(),
      completedJobs: completedJobs,
      criteria:
          (breakdown?['criteria'] as List?)?.cast<Map<String, dynamic>>() ??
          const [],
    );
  }

  static Future<T?> _optional<T>(Future<T> Function() read) async {
    try {
      return await read();
    } on Exception {
      return null;
    }
  }

  static String? _text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;

  static DateTime? _date(Object? value) =>
      value is String ? DateTime.tryParse(value) : null;

  static Iterable<Map> _rows(Object? value) =>
      value == null ? const [] : (value as List).cast<Map>();
}
