import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/navigation/workspace_session.dart';
import '../jobs/job_postings_repository.dart';
import 'chat_models.dart';

typedef ChatDisputeShiftLoader = Future<List<Map<String, dynamic>>> Function(
  ChatConversation conversation, {
  required bool employer,
  required int limit,
  required int offset,
});

/// Reads only shift labels for the exact Application and Job in the selected
/// conversation. The dispute submission RPC remains the final authority.
Future<List<Map<String, dynamic>>> loadChatDisputeShifts(
  SupabaseClient client,
  ChatConversation conversation, {
  required bool employer,
  required int limit,
  required int offset,
}) async {
  final applicationId = chatUuid(conversation.applicationId);
  final jobId = chatUuid(conversation.jobId);
  final actor = client.auth.currentUser?.id;
  final session = workspaceSession(client);
  final revision = session.sessionRevision;
  void checkSession() {
    if (actor == null ||
        client.auth.currentUser?.id != actor ||
        session.sessionRevision != revision) {
      throw StateError('Your account changed. Reopen this conversation.');
    }
  }

  checkSession();
  String? companyId;
  if (employer) {
    final access = await JobPostingsRepository(client)
        .loadAccess(includeLogo: false);
    checkSession();
    if (!access.allowed) {
      throw StateError('The active company could not be verified.');
    }
    companyId = chatUuid(access.company!['company_id']);
  }

  final rows = await client
      .rpc(
        employer ? 'list_company_work_assignments' : 'list_my_work_assignments',
        params: companyId == null ? null : {'p_company_id': companyId},
      )
      .eq('application_id', applicationId)
      .eq('job_id', jobId)
      .select(
        'assignment_id,application_id,job_id,scheduled_start,assignment_status',
      )
      .order('scheduled_start')
      .order('assignment_id')
      .range(offset, offset + limit - 1);
  checkSession();
  return [
    for (final row in rows)
      if (row['application_id'] == applicationId && row['job_id'] == jobId)
        {
          'related_id': chatUuid(row['assignment_id']),
          'job_title': conversation.jobTitle,
          'company_name': conversation.companyName,
          'related_at': row['scheduled_start'],
          'related_status': row['assignment_status'],
        }
      else
        throw const FormatException(
          'Unexpected assignment for this conversation.',
        ),
  ];
}
