import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/navigation/workspace_session.dart';

const adminModerationPageSize = 30;
const adminModerationFirstPageKey = ('administrator', 'moderation-first-page');

abstract interface class JobModerationGateway {
  Future<List<Map<String, dynamic>>> list({
    required String? status,
    required int limit,
    required int offset,
  });
  Future<Map<String, dynamic>> details(String jobId);
  Future<List<Map<String, dynamic>>> history(String jobId);
  Future<void> act(String jobId, String action, String reason);
}

class SupabaseJobModerationGateway implements JobModerationGateway {
  SupabaseJobModerationGateway(this.client)
    : _actorId = client.auth.currentUser?.id;

  final SupabaseClient client;
  final String? _actorId;

  void _checkSession() {
    if (_actorId == null || client.auth.currentUser?.id != _actorId) {
      throw StateError(
        'Your administrator account changed. Reopen Job Moderation.',
      );
    }
  }

  @override
  Future<List<Map<String, dynamic>>> list({
    required String? status,
    required int limit,
    required int offset,
  }) async {
    _checkSession();
    final result = await client.rpc(
      'list_admin_job_moderation',
      params: {'p_status': status, 'p_limit': limit, 'p_offset': offset},
    );
    if (result is! List) {
      throw const FormatException('Unexpected Job Moderation list response.');
    }
    _checkSession();
    return result.map((row) {
      if (row is! Map) {
        throw const FormatException('Unexpected Job Moderation list record.');
      }
      final parsed = Map<String, dynamic>.from(row);
      if (parsed['job_id'] is! String ||
          parsed['title'] is! String ||
          parsed['company_name'] is! String ||
          parsed['job_status'] is! String ||
          parsed['moderation_status'] is! String) {
        throw const FormatException('Incomplete Job Moderation list record.');
      }
      return parsed;
    }).toList();
  }

  @override
  Future<Map<String, dynamic>> details(String jobId) async {
    _checkSession();
    final result = await client.rpc(
      'get_admin_job_moderation',
      params: {'p_job_id': jobId},
    );
    if (result is! Map) {
      throw const FormatException(
        'Unexpected Job Moderation details response.',
      );
    }
    _checkSession();
    final parsed = Map<String, dynamic>.from(result);
    if (parsed['job_id'] is! String ||
        parsed['title'] is! String ||
        parsed['company_name'] is! String ||
        parsed['job_status'] is! String ||
        parsed['moderation_status'] is! String) {
      throw const FormatException('Incomplete Job Moderation details.');
    }
    return parsed;
  }

  @override
  Future<List<Map<String, dynamic>>> history(String jobId) async {
    _checkSession();
    final result = await client.rpc(
      'list_job_moderation_history',
      params: {'p_job_id': jobId, 'p_limit': 51, 'p_offset': 0},
    );
    if (result is! List) {
      throw const FormatException(
        'Unexpected Job Moderation history response.',
      );
    }
    _checkSession();
    return result.map((row) {
      if (row is! Map) {
        throw const FormatException(
          'Unexpected Job Moderation history record.',
        );
      }
      return Map<String, dynamic>.from(row);
    }).toList();
  }

  @override
  Future<void> act(String jobId, String action, String reason) async {
    _checkSession();
    await client.rpc(
      'update_job_moderation',
      params: {'p_job_id': jobId, 'p_action': action, 'p_reason': reason},
    );
    _checkSession();
    workspaceSession(client).invalidate((key) => key == adminModerationFirstPageKey);
  }
}
