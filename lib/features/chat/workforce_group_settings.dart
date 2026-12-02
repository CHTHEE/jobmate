import 'dart:typed_data';

import 'chat_models.dart';

const workforceGroupPhotoMaxBytes = 327680;

class WorkforceGroupInfo {
  WorkforceGroupInfo.fromRow(Map<String, dynamic> row)
    : id = chatUuid(row['conversation_id']),
      name = chatText(row, 'group_name'),
      description = chatNullableText(row, 'description'),
      companyName = chatText(row, 'company_name'),
      creatorName = chatText(row, 'creator_name'),
      createdAt = chatTime(row['created_at']),
      memberCount = chatInteger(row['member_count'], minimum: 1),
      archived = _boolean(row['archived']),
      canManage = _boolean(row['can_manage']),
      revision = chatInteger(row['settings_revision']),
      photoId = row['photo_id'] == null ? null : chatUuid(row['photo_id']);

  final String id, name, companyName, creatorName;
  final String? description, photoId;
  final DateTime createdAt;
  final int memberCount, revision;
  final bool archived, canManage;

  static bool _boolean(Object? value) {
    if (value is bool) return value;
    throw const FormatException('Invalid group status.');
  }
}

abstract interface class WorkforceGroupSettings {
  String? get userId;
  Stream<String?> get accountChanges;
  Future<WorkforceGroupInfo> groupInfo(String id);
  Future<Uint8List?> groupPhoto(String id, String photoId);
  Future<void> updateGroup(
    String id, {
    required String requestId,
    required int revision,
    String? name,
    String? description,
    Uint8List? photo,
    bool removePhoto = false,
    bool? archived,
  });
}
