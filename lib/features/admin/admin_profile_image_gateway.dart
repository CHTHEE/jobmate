import 'package:supabase_flutter/supabase_flutter.dart';

abstract interface class AdminProfileImageGateway {
  Future<Map<String, String?>> profileImages(Iterable<String> userIds);
}

class SupabaseAdminProfileImageGateway implements AdminProfileImageGateway {
  SupabaseAdminProfileImageGateway(this.client)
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

  @override
  Future<Map<String, String?>> profileImages(Iterable<String> userIds) async {
    final ids = userIds.where((id) => id.isNotEmpty).toSet().toList();
    if (ids.isEmpty) return const {};
    if (ids.length > 101) {
      throw const FormatException('Too many profile images were requested.');
    }
    _checkSession();
    final response = await client.rpc(
      'list_admin_user_profile_images_v1',
      params: {'p_user_ids': ids},
    );
    _checkSession();
    return parseAdminProfileImageResponse(response, ids);
  }
}

Map<String, String?> parseAdminProfileImageResponse(
  dynamic response,
  Iterable<String> requestedUserIds,
) {
  final ids = requestedUserIds.toSet();
  if (response is! List) {
    throw const FormatException('Invalid Admin profile image response.');
  }
  final result = <String, String?>{};
  for (final item in response) {
    if (item is! Map) {
      throw const FormatException('Invalid Admin profile image row.');
    }
    final row = Map<String, dynamic>.from(item);
    if (row.length != 2 ||
        !row.containsKey('user_id') ||
        !row.containsKey('profile_image_url') ||
        row['user_id'] is! String ||
        !ids.contains(row['user_id'])) {
      throw const FormatException('Invalid Admin profile image row.');
    }
    final userId = row['user_id'] as String;
    if (result.containsKey(userId)) {
      throw const FormatException('Duplicate Admin profile image row.');
    }
    final rawUrl = row['profile_image_url'];
    if (rawUrl != null && rawUrl is! String) {
      throw const FormatException('Invalid Admin profile image URL.');
    }
    final url = rawUrl?.trim();
    result[userId] = url == null || url.isEmpty ? null : url;
  }
  return Map.unmodifiable(result);
}
