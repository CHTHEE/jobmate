import 'dart:convert';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'chat_models.dart';
import 'chat_attachment_models.dart';
import 'chat_source.dart';
import 'workforce_group_settings.dart';

const workforceGroupChatEnabled = bool.fromEnvironment(
  'JOBMATE_WORKFORCE_GROUP_CHAT',
  defaultValue: true,
);

class WorkforceChatWorker {
  WorkforceChatWorker.fromRow(
    Map<String, dynamic> row, {
    String Function(String path)? avatarUrlFor,
  }) : id = chatUuid(row['user_id']),
       name = chatText(row, 'display_name'),
       jobs = List.unmodifiable(_workerJobs(row['jobs'])),
       avatarUrl = _workerAvatar(row, avatarUrlFor),
       periodId = row['membership_id'] == null
           ? null
           : chatUuid(row['membership_id']);

  final String id, name;
  final String? periodId, avatarUrl;
  final List<WorkforceChatJob> jobs;

  bool matches(String query) =>
      name.toLowerCase().contains(query) ||
      jobs.any((job) => job.title.toLowerCase().contains(query));

  static String? _workerAvatar(
    Map<String, dynamic> row,
    String Function(String path)? urlFor,
  ) {
    final path = row['avatar_path'];
    if (urlFor == null || path is! String) return null;
    final id = chatUuid(row['user_id']);
    final prefix = '$id/';
    return path.startsWith(prefix) &&
            RegExp(r'^[0-9]{1,20}\.(jpg|png|webp)$')
                .hasMatch(path.substring(prefix.length))
        ? urlFor(path)
        : null;
  }

  static Iterable<WorkforceChatJob> _workerJobs(Object? value) sync* {
    if (value == null) return;
    if (value is! List) throw const FormatException('Invalid worker jobs.');
    final seen = <(String, String)>{};
    for (final item in value) {
      final data = chatRow(item);
      final title = chatText(data, 'title');
      final type = chatText(data, 'employment_type');
      if (!{'part_time', 'full_time'}.contains(type)) {
        throw const FormatException('Invalid worker employment type.');
      }
      if (seen.add((title, type))) yield WorkforceChatJob(title, type);
    }
  }
}

class WorkforceChatJob {
  const WorkforceChatJob(this.title, this.employmentType);
  final String title, employmentType;
  String get label =>
      '$title · ${employmentType == 'part_time' ? 'Part-time' : 'Full-time'}';
}

abstract interface class WorkforceChatManagement {
  String? get userId;
  Stream<String?> get accountChanges;
  Future<List<WorkforceChatWorker>> eligible({
    String? after,
    String? groupId,
    String? search,
    int limit = SupabaseWorkforceChatSource.eligiblePageSize,
  });
  Future<List<WorkforceChatWorker>> members(String id);
  Future<String> create(String name, List<String> workers, String requestId);
  Future<void> add(String id, List<String> workers, String requestId);
  Future<void> remove(String id, String periodId);
}

abstract interface class WorkforceChatTransport {
  Future<Object?> messagesForPeriod(
    String id,
    String periodId,
    int limit,
    int? beforeSequence,
  );
  Future<Object?> markReadForPeriod(
    String id,
    String periodId,
    String messageId,
  );
}

abstract interface class WorkforceChatInbox {
  Future<Object?> groupInbox({
    required int limit,
    required bool archived,
    ChatConversationCursor? before,
  });
}

/// An explicit route selects this transport. Recruitment and group IDs never
/// fall back to each other's endpoints, including on reconnect and saved retry.
class SupabaseWorkforceChatSource extends SupabaseChatSource
    implements
        WorkforceChatManagement,
        WorkforceChatTransport,
        WorkforceChatInbox,
        WorkforceGroupSettings {
  SupabaseWorkforceChatSource(super.client);
  final _missingContracts = <String>{};
  static final _eventFeed = Expando<bool>();
  bool get timelineAvailable => _eventFeed[client] == true;

  Future<Object?> _enhancedRpc(
    String enhanced,
    String legacy,
    Map<String, Object?> params, {
    Map<String, Object?>? enhancedParams,
  }) async {
    if (!_missingContracts.contains(enhanced)) {
      try {
        final result = await chatRpc(enhanced, enhancedParams ?? params);
        if (enhanced == 'list_workforce_chat_timeline_v1' ||
            enhanced == 'list_my_workforce_chat_groups_v1') {
          _eventFeed[client] = true;
        }
        return result;
      } on PostgrestException catch (error) {
        if (error.code != 'PGRST202') rethrow;
        _missingContracts.add(enhanced);
        if (enhanced == 'list_workforce_chat_timeline_v1' ||
            enhanced == 'list_my_workforce_chat_groups_v1') {
          _eventFeed[client] = false;
        }
      }
    }
    return chatRpc(legacy, params);
  }

  @override
  Future<Object?> getOrCreate(String applicationId) =>
      throw UnsupportedError('Use explicit workforce group creation.');

  @override
  Future<Object?> conversations({
    required int limit,
    ChatConversationCursor? before,
    String? conversationId,
  }) => chatRpc('list_my_workforce_chat_groups', {
    'p_limit': limit,
    'p_before_activity_at': before?.activityAt.toUtc().toIso8601String(),
    'p_before_conversation_id': before?.conversationId,
    'p_conversation_id': conversationId,
  });

  @override
  Future<Object?> groupInbox({
    required int limit,
    required bool archived,
    ChatConversationCursor? before,
  }) {
    final params = <String, Object?>{
      'p_limit': limit,
      'p_before_activity_at': before?.activityAt.toUtc().toIso8601String(),
      'p_before_conversation_id': before?.conversationId,
      'p_conversation_id': null,
    };
    return _enhancedRpc(
      'list_my_workforce_chat_groups_v1',
      'list_my_workforce_chat_groups',
      params,
      enhancedParams: {...params, 'p_archived': archived},
    );
  }

  @override
  Future<Object?> messages(
    String conversationId, {
    required int limit,
    int? beforeSequence,
  }) => throw UnsupportedError('Group history requires a membership period.');

  @override
  Future<Object?> messagesForPeriod(
    String id,
    String periodId,
    int limit,
    int? beforeSequence,
  ) => workforceChatAttachmentsEnabled
      ? _attachmentTimeline(id, periodId, limit, beforeSequence)
      : _legacyTimeline(id, periodId, limit, beforeSequence);

  Future<Object?> _attachmentTimeline(
    String id,
    String periodId,
    int limit,
    int? beforeSequence,
  ) async {
    const endpoint = 'list_workforce_chat_attachments_timeline_v1';
    if (!_missingContracts.contains(endpoint)) {
      try {
        final result = await chatRpc(endpoint, {
          'p_conversation_id': id,
          'p_membership_id': periodId,
          'p_limit': limit,
          'p_before_sequence': beforeSequence,
        });
        _eventFeed[client] = true;
        return result;
      } on PostgrestException catch (failure) {
        if (failure.code != 'PGRST202') rethrow;
        _missingContracts.add(endpoint);
      }
    }
    return _legacyTimeline(id, periodId, limit, beforeSequence);
  }

  Future<Object?> _legacyTimeline(
    String id,
    String periodId,
    int limit,
    int? beforeSequence,
  ) => _enhancedRpc(
    'list_workforce_chat_timeline_v1',
    'list_workforce_chat_messages',
    {
      'p_conversation_id': id,
      'p_membership_id': periodId,
      'p_limit': limit,
      'p_before_sequence': beforeSequence,
    },
  );

  @override
  Future<Object?> send(PendingChatSend pending) async {
    if (userId != pending.actorId) {
      throw const AuthException('Chat account changed.');
    }
    return chatRpc('send_workforce_chat_message', {
      'p_conversation_id': pending.conversationId,
      'p_membership_id': chatUuid(pending.periodId),
      'p_client_request_id': pending.requestId,
      'p_body': pending.body,
    });
  }

  @override
  Future<Object?> markRead(String conversationId, String messageId) =>
      throw UnsupportedError('Group reads require a membership period.');

  @override
  Future<Object?> markReadForPeriod(
    String id,
    String periodId,
    String messageId,
  ) => chatRpc('mark_workforce_chat_read', {
    'p_conversation_id': id,
    'p_membership_id': periodId,
    'p_message_id': messageId,
  });

  static const eligiblePageSize = 50;

  @override
  Future<List<WorkforceChatWorker>> eligible({
    String? after,
    String? groupId,
    String? search,
    int limit = eligiblePageSize,
  }) async {
    final params = <String, Object?>{
      'p_after_user_id': after,
      'p_conversation_id': groupId,
      'p_limit': limit,
    };
    final rows = chatRows(
      await _enhancedRpc(
        'list_workforce_chat_eligible_workers_v1',
        'list_workforce_chat_eligible_workers',
        params,
        enhancedParams: {...params, 'p_search': search},
      ),
      limit,
    ).map(_worker).toList();
    var previous = after;
    for (final worker in rows) {
      if (previous != null && worker.id.compareTo(previous) <= 0) {
        throw const FormatException('Invalid workforce picker order.');
      }
      previous = worker.id;
    }
    return rows;
  }

  @override
  Future<List<WorkforceChatWorker>> members(String id) async {
    final rows = chatRows(
      await _enhancedRpc(
        'list_workforce_chat_members_v1',
        'list_workforce_chat_members',
        {'p_conversation_id': id},
      ),
      101,
    ).map(_worker).toList();
    final users = <String>{};
    if (rows.isEmpty || rows.any((row) => !users.add(row.id))) {
      throw const FormatException('Invalid workforce roster.');
    }
    return rows;
  }

  WorkforceChatWorker _worker(Map<String, dynamic> row) =>
      WorkforceChatWorker.fromRow(
        row,
        avatarUrlFor: client.storage.from('jobmate-avatars').getPublicUrl,
      );

  @override
  Future<String> create(
    String name,
    List<String> workers,
    String requestId,
  ) async => chatUuid(
    await chatRpc('create_workforce_chat_group', {
      'p_name': name,
      'p_worker_ids': workers,
      'p_client_request_id': requestId,
    }),
  );

  @override
  Future<void> add(String id, List<String> workers, String requestId) async {
    if (await chatRpc('add_workforce_chat_members', {
          'p_conversation_id': id,
          'p_worker_ids': workers,
          'p_client_request_id': requestId,
        }) !=
        true) {
      throw const FormatException('Group membership change is unconfirmed.');
    }
  }

  @override
  Future<void> remove(String id, String periodId) async {
    if (await chatRpc('remove_workforce_chat_member', {
          'p_conversation_id': id,
          'p_membership_id': periodId,
        }) !=
        true) {
      throw const FormatException('Group membership change is unconfirmed.');
    }
  }

  @override
  Future<WorkforceGroupInfo> groupInfo(String id) async {
    final rows = chatRows(
      await chatRpc('get_workforce_chat_group_info_v1', {
        'p_conversation_id': chatUuid(id),
      }),
      1,
    );
    if (rows.length != 1) {
      throw const FormatException('Group information is unavailable.');
    }
    final group = WorkforceGroupInfo.fromRow(rows.single);
    if (group.id != id) {
      throw const FormatException('Unexpected group information.');
    }
    return group;
  }

  @override
  Future<Uint8List?> groupPhoto(String id, String photoId) async {
    final encoded = await chatRpc('get_workforce_chat_group_photo_v1', {
      'p_conversation_id': chatUuid(id),
      'p_photo_id': chatUuid(photoId),
    });
    if (encoded == null) return null;
    if (encoded is! String || encoded.length > 436908) {
      throw const FormatException('Invalid group photo.');
    }
    final bytes = base64Decode(encoded);
    if (bytes.length < 57 || bytes.length > workforceGroupPhotoMaxBytes) {
      throw const FormatException('Invalid group photo.');
    }
    return bytes;
  }

  @override
  Future<void> updateGroup(
    String id, {
    required String requestId,
    required int revision,
    String? name,
    String? description,
    Uint8List? photo,
    bool removePhoto = false,
    bool? archived,
  }) async {
    if (await chatRpc('update_workforce_chat_group_v1', {
          'p_conversation_id': chatUuid(id),
          'p_request_id': chatUuid(requestId),
          'p_expected_revision': revision,
          'p_name': name,
          'p_description': description,
          'p_photo_action': photo != null
              ? 'replace'
              : removePhoto
              ? 'remove'
              : 'keep',
          'p_photo_png': photo == null ? null : base64Encode(photo),
          'p_archive': archived,
        }) !=
        true) {
      throw const FormatException('The group change was not confirmed.');
    }
  }
}
