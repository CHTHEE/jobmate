import 'package:supabase_flutter/supabase_flutter.dart';

typedef AdminActivityRow = Map<String, dynamic>;

abstract interface class AdminActivityGateway {
  Future<AdminUserActivity> userActivity(String targetUserId);
  Future<AdminCompanyActivity> companyActivity(String companyId);
}

abstract interface class AdminActivitySessionSource {
  String? get currentUserId;
  Stream<String?> get userIdChanges;
}

class SupabaseAdminActivitySessionSource implements AdminActivitySessionSource {
  const SupabaseAdminActivitySessionSource(this.client);

  final SupabaseClient client;

  @override
  String? get currentUserId => client.auth.currentUser?.id;

  @override
  Stream<String?> get userIdChanges =>
      client.auth.onAuthStateChange.map((event) => event.session?.user.id);
}

class AdminUserActivity {
  const AdminUserActivity({
    required this.targetUserId,
    required this.targetRole,
    required this.profile,
    required this.applications,
    required this.workHistory,
    required this.evaluations,
    required this.recruitmentActivity,
    required this.disputes,
    required this.reports,
    required this.canViewDisputes,
    required this.canViewReports,
  });

  final String targetUserId;
  final String targetRole;
  final AdminActivityRow profile;
  final List<AdminActivityRow> applications;
  final List<AdminActivityRow> workHistory;
  final List<AdminActivityRow> evaluations;
  final List<AdminActivityRow> recruitmentActivity;
  final List<AdminActivityRow>? disputes;
  final List<AdminActivityRow>? reports;
  final bool canViewDisputes;
  final bool canViewReports;

  factory AdminUserActivity.fromRpc(dynamic response, String targetUserId) {
    final row = _object(response, 'User activity');
    _exactKeys(row, const {
      'contract_version',
      'target_user_id',
      'target_role',
      'profile',
      'applications',
      'work_history',
      'evaluations',
      'recruitment_activity',
      'disputes',
      'reports',
      'capabilities',
    });
    if (row['contract_version'] != 'admin-user-activity-v1' ||
        row['target_user_id'] != targetUserId ||
        !{'job_seeker', 'employer'}.contains(row['target_role']) ||
        row['profile'] is! Map ||
        row['capabilities'] is! Map) {
      throw const FormatException('Invalid User activity contract.');
    }
    final capabilities = Map<String, dynamic>.from(row['capabilities'] as Map);
    _exactKeys(capabilities, const {'disputes', 'reports'});
    if (capabilities['disputes'] is! bool || capabilities['reports'] is! bool) {
      throw const FormatException('Invalid User activity capabilities.');
    }
    final canDisputes = capabilities['disputes'] as bool;
    final canReports = capabilities['reports'] as bool;
    final profile = Map<String, dynamic>.from(row['profile'] as Map);
    _exactKeys(
      profile,
      row['target_role'] == 'job_seeker'
          ? const {'headline', 'bio', 'skills', 'availability'}
          : const {'bio', 'job_title', 'department', 'professional_experience'},
    );
    return AdminUserActivity(
      targetUserId: targetUserId,
      targetRole: row['target_role'] as String,
      profile: Map.unmodifiable(profile),
      applications: _rows(row['applications'], 'applications', const {
        'application_id',
        'job_id',
        'job_title',
        'company_id',
        'company_name',
        'status',
        'applied_at',
      }),
      workHistory: _rows(row['work_history'], 'work history', const {
        'assignment_id',
        'application_id',
        'job_title',
        'company_name',
        'scheduled_start',
        'scheduled_end',
        'status',
        'verification_status',
        'verified_at',
      }),
      evaluations: _rows(row['evaluations'], 'evaluations', const {
        'evaluation_id',
        'application_id',
        'job_title',
        'company_name',
        'direction',
        'submitted_at',
        'core_average',
        'ratings',
      }),
      recruitmentActivity: _rows(
        row['recruitment_activity'],
        'recruitment activity',
        const {
          'company_id',
          'company_name',
          'job_id',
          'job_title',
          'application_id',
          'application_status',
          'applied_at',
        },
      ),
      disputes: _authorizedRows(
        row['disputes'],
        canDisputes,
        'disputes',
        const {'dispute_id', 'category', 'status', 'created_at'},
      ),
      reports: _authorizedRows(row['reports'], canReports, 'reports', const {
        'report_id',
        'category',
        'subject',
        'status',
        'created_at',
      }),
      canViewDisputes: canDisputes,
      canViewReports: canReports,
    );
  }
}

class AdminCompanyActivity {
  const AdminCompanyActivity({
    required this.companyId,
    required this.jobs,
    required this.members,
    required this.workforce,
    required this.evaluations,
    required this.disputes,
    required this.reports,
    required this.canViewDisputes,
    required this.canViewReports,
  });

  final String companyId;
  final List<AdminActivityRow> jobs;
  final List<AdminActivityRow> members;
  final List<AdminActivityRow> workforce;
  final List<AdminActivityRow> evaluations;
  final List<AdminActivityRow>? disputes;
  final List<AdminActivityRow>? reports;
  final bool canViewDisputes;
  final bool canViewReports;

  factory AdminCompanyActivity.fromRpc(dynamic response, String companyId) {
    final row = _object(response, 'Company activity');
    _exactKeys(row, const {
      'contract_version',
      'company_id',
      'jobs',
      'members',
      'workforce',
      'evaluations',
      'disputes',
      'reports',
      'capabilities',
    });
    if (row['contract_version'] != 'admin-company-activity-v1' ||
        row['company_id'] != companyId ||
        row['capabilities'] is! Map) {
      throw const FormatException('Invalid Company activity contract.');
    }
    final capabilities = Map<String, dynamic>.from(row['capabilities'] as Map);
    _exactKeys(capabilities, const {'disputes', 'reports'});
    if (capabilities['disputes'] is! bool || capabilities['reports'] is! bool) {
      throw const FormatException('Invalid Company activity capabilities.');
    }
    final canDisputes = capabilities['disputes'] as bool;
    final canReports = capabilities['reports'] as bool;
    return AdminCompanyActivity(
      companyId: companyId,
      jobs: _rows(row['jobs'], 'jobs', const {
        'job_id',
        'title',
        'status',
        'employment_type',
        'location',
        'published_at',
        'created_at',
      }),
      members: _rows(row['members'], 'members', const {
        'user_id',
        'name',
        'profile_image_url',
        'member_role',
        'account_status',
      }),
      workforce: _rows(row['workforce'], 'workforce', const {
        'worker_id',
        'worker_name',
        'application_id',
        'job_id',
        'job_title',
        'application_status',
        'assignment_count',
        'verified_assignment_count',
        'engagement_closed',
      }),
      evaluations: _rows(row['evaluations'], 'evaluations', const {
        'evaluation_id',
        'application_id',
        'job_title',
        'submitted_at',
        'core_average',
        'ratings',
      }),
      disputes: _authorizedRows(
        row['disputes'],
        canDisputes,
        'disputes',
        const {'dispute_id', 'category', 'status', 'created_at'},
      ),
      reports: _authorizedRows(row['reports'], canReports, 'reports', const {
        'report_id',
        'category',
        'subject',
        'status',
        'created_at',
      }),
      canViewDisputes: canDisputes,
      canViewReports: canReports,
    );
  }
}

class SupabaseAdminActivityGateway implements AdminActivityGateway {
  SupabaseAdminActivityGateway(this.client)
    : _actorId = client.auth.currentUser?.id;

  final SupabaseClient client;
  final String? _actorId;

  void _checkSession() {
    if (_actorId == null || client.auth.currentUser?.id != _actorId) {
      throw StateError(
        'Your administrator account changed. Reopen these details.',
      );
    }
  }

  Future<dynamic> _rpc(String name, Map<String, dynamic> parameters) async {
    _checkSession();
    final response = await client.rpc(name, params: parameters);
    _checkSession();
    return response;
  }

  @override
  Future<AdminUserActivity> userActivity(String targetUserId) async =>
      AdminUserActivity.fromRpc(
        await _rpc('get_admin_user_activity_v1', {
          'p_target_user_id': targetUserId,
        }),
        targetUserId,
      );

  @override
  Future<AdminCompanyActivity> companyActivity(String companyId) async =>
      AdminCompanyActivity.fromRpc(
        await _rpc('get_admin_company_activity_v1', {
          'p_company_id': companyId,
        }),
        companyId,
      );
}

Map<String, dynamic> _object(dynamic value, String label) {
  if (value is! Map) throw FormatException('$label is unavailable.');
  return Map<String, dynamic>.from(value);
}

void _exactKeys(Map<String, dynamic> row, Set<String> expected) {
  if (row.length != expected.length ||
      !row.keys.toSet().containsAll(expected)) {
    throw const FormatException('Unexpected Admin activity response fields.');
  }
}

List<AdminActivityRow> _rows(
  Object? value,
  String label,
  Set<String> expected,
) {
  if (value is! List) throw FormatException('Invalid $label response.');
  return List.unmodifiable(
    value.map((item) {
      if (item is! Map) throw FormatException('Invalid $label row.');
      final row = Map<String, dynamic>.from(item);
      _exactKeys(row, expected);
      return Map<String, dynamic>.unmodifiable(row);
    }),
  );
}

List<AdminActivityRow>? _authorizedRows(
  Object? value,
  bool authorized,
  String label,
  Set<String> expected,
) {
  if (!authorized) {
    if (value != null) {
      throw FormatException('Unauthorized $label data was returned.');
    }
    return null;
  }
  return _rows(value, label, expected);
}
