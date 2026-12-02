import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jobmate/features/chat/chat_models.dart';
import 'package:jobmate/features/chat/chat_attachment_models.dart';
import 'package:jobmate/features/chat/chat_source.dart';
import 'package:jobmate/features/chat/workforce_chat_source.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const actor = '10000000-0000-0000-0000-000000000001';
const id = '20000000-0000-0000-0000-000000000001';

void main() {
  late HttpServer server;
  late SupabaseClient client;
  late SupabaseChatSource source;
  late List<(String, Object?)> requests;
  late int status;
  late Object? response;
  (int, Object?) Function(String)? responseFor;
  late Completer<void> received;
  Completer<void>? hold;
  setUp(() async {
    requests = [];
    status = 200;
    response = [];
    responseFor = null;
    hold = null;
    received = Completer<void>();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requests.add((
        request.uri.path,
        jsonDecode(await utf8.decoder.bind(request).join()),
      ));
      expect(request.method, 'POST');
      expect(request.headers.value('authorization'), 'Bearer local-test-token');
      if (!received.isCompleted) received.complete();
      if (hold != null) await hold!.future;
      final (statusCode, body) =
          responseFor?.call(request.uri.pathSegments.last) ??
          (status, response);
      request.response
        ..statusCode = statusCode
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(body));
      await request.response.close();
    });
    client = SupabaseClient(
      'http://127.0.0.1:${server.port}',
      'local-public-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    source = SupabaseChatSource(client);
  });
  Future<void> signIn(String userId) => client.auth.setInitialSession(
    jsonEncode({
      'access_token': 'local-test-token',
      'token_type': 'bearer',
      'user': {'id': userId},
    }),
  );
  tearDown(() async {
    if (hold != null && !hold!.isCompleted) hold!.complete();
    await client.dispose();
    await server.close(force: true);
  });

  test('explicit attachment capability uses basic history without changing other text contracts', () async {
    await signIn(actor);
    final basic = SupabaseChatSource(client, attachmentsEnabled: true);
    await basic.messages(id, limit: 1, beforeSequence: 2);
    expect(requests.single.$1, '/rest/v1/rpc/list_chat_messages_basic_v1');
    expect(requests.single.$2, {
      'p_conversation_id': id,
      'p_limit': 1,
      'p_before_sequence': 2,
    });
  });
  test('five exact RPC names and parameters use current session, no sender parameter', () async {
    await signIn(actor);
    response = id;
    expect(await source.getOrCreate(id), id);
    await source.conversations(
      limit: 25,
      before: ChatConversationCursor(DateTime.utc(2026, 11, 12), id),
      conversationId: id,
    );
    await source.messages(id, limit: 25, beforeSequence: 12);
    await source.send(
      PendingChatSend(
        actorId: actor,
        conversationId: id,
        requestId: id,
        body: 'Exact body 😀',
      ),
    );
    response = 12;
    expect(await source.markRead(id, id), 12);
    final expected = <(String, Map<String, Object?>)>[
      (
        '/rest/v1/rpc/get_or_create_chat_conversation',
        {'p_application_id': id},
      ),
      (
        '/rest/v1/rpc/list_my_chat_conversations',
        {
          'p_limit': 25,
          'p_before_activity_at': '2026-11-12T00:00:00.000Z',
          'p_before_conversation_id': id,
          'p_conversation_id': id,
        },
      ),
      (
        '/rest/v1/rpc/list_chat_messages',
        {'p_conversation_id': id, 'p_limit': 25, 'p_before_sequence': 12},
      ),
      (
        '/rest/v1/rpc/send_chat_message',
        {
          'p_conversation_id': id,
          'p_client_request_id': id,
          'p_body': 'Exact body 😀',
        },
      ),
      (
        '/rest/v1/rpc/mark_chat_conversation_read',
        {'p_conversation_id': id, 'p_message_id': id},
      ),
    ];
    expect(requests.length, expected.length);
    for (var i = 0; i < expected.length; i++) {
      expect(requests[i].$1, expected[i].$1);
      expect(requests[i].$2, expected[i].$2);
    }
  });

  test(
    'mixed Messages keeps private, mediation and workforce RPCs separate',
    () async {
      await signIn(actor);
      const mediationId = "30000000-0000-0000-0000-000000000001";
      final mixed = SupabaseChatSource(
        client,
        attachmentsEnabled: true,
        mediationEnabled: true,
      );
      response = [
        {'conversation_id': id, 'kind': 'private'},
        {'conversation_id': mediationId, 'kind': 'mediation'},
      ];
      await mixed.conversations(limit: 2);
      response = [];
      await mixed.messages(id, limit: 1);
      await mixed.messages(mediationId, limit: 1);
      await mixed.send(
        PendingChatSend(
          actorId: actor,
          conversationId: mediationId,
          requestId: id,
          body: "Reply",
        ),
      );
      await mixed.markRead(mediationId, id);
      await mixed.archiveMediation(mediationId);
      await SupabaseWorkforceChatSource(client).conversations(limit: 2);
      expect(requests.map((entry) => entry.$1.split("/").last), [
        'list_jobmate_messages_v1',
        'list_chat_messages_basic_v1',
        'list_jobmate_mediation_thread_v1',
        'send_jobmate_mediation_text_v1',
        'mark_jobmate_mediation_read_v1',
        'archive_dispute_mediation_v1',
        'list_my_workforce_chat_groups',
      ]);
      expect((requests.first.$2 as Map)['p_mediation_only'], false);
      expect((requests[2].$2 as Map)['p_group_id'], mediationId);
      final admin = SupabaseChatSource(
        client,
        mediationEnabled: true,
        mediationOnly: true,
      );
      response = [
        {'conversation_id': id, 'kind': 'private'},
      ];
      await expectLater(
        admin.conversations(limit: 2),
        throwsA(isA<AuthException>()),
      );
      expect((requests.last.$2 as Map)['p_mediation_only'], true);
      await expectLater(admin.getOrCreate(id), throwsA(isA<AuthException>()));
      expect(requests.length, 8);
    },
  );

  test('unsigned and foreign pending calls dispatch nothing', () async {
    await expectLater(source.getOrCreate(id), throwsA(isA<AuthException>()));
    await signIn(actor);
    await expectLater(
      source.send(
        PendingChatSend(
          actorId: id,
          conversationId: id,
          requestId: id,
          body: 'message',
        ),
      ),
      throwsA(isA<AuthException>()),
    );
    expect(requests, isEmpty);
  });

  test(
    'workforce archive and group photo requests are scoped and typed',
    () async {
      await signIn(actor);
      final workforce = SupabaseWorkforceChatSource(client);
      await workforce.groupInbox(limit: 50, archived: true);
      response = null;
      expect(await workforce.groupPhoto(id, actor), isNull);
      response = true;
      await workforce.updateGroup(
        id,
        requestId: actor,
        revision: 3,
        archived: true,
      );
      expect(requests.map((read) => read.$1.split('/').last), [
        'list_my_workforce_chat_groups_v1',
        'get_workforce_chat_group_photo_v1',
        'update_workforce_chat_group_v1',
      ]);
      expect((requests.first.$2 as Map)['p_archived'], true);
      expect(requests[1].$2, {'p_conversation_id': id, 'p_photo_id': actor});
      expect(requests.last.$2, {
        'p_conversation_id': id,
        'p_request_id': actor,
        'p_expected_revision': 3,
        'p_name': null,
        'p_description': null,
        'p_photo_action': 'keep',
        'p_photo_png': null,
        'p_archive': true,
      });
    },
  );

  test('HTTP failures are not retried by transport', () async {
    await signIn(actor);
    status = 503;
    response = {'code': '503', 'message': 'local failure'};
    await expectLater(
      source.send(
        PendingChatSend(
          actorId: actor,
          conversationId: id,
          requestId: id,
          body: 'message',
        ),
      ),
      throwsA(isA<PostgrestException>()),
    );
    expect(requests, hasLength(1));
  });

  test(
    'enhanced workforce reads fall back only for an absent API contract',
    () async {
      await signIn(actor);
      final workforce = SupabaseWorkforceChatSource(client);
      responseFor = (endpoint) => endpoint.endsWith('_v1')
          ? (404, {'code': 'PGRST202', 'message': 'missing RPC'})
          : (200, []);
      await workforce.messagesForPeriod(id, actor, 10, null);
      await workforce.messagesForPeriod(id, actor, 10, null);
      expect(workforce.timelineAvailable, false);
      expect(requests.map((request) => request.$1.split('/').last), [
        if (workforceChatAttachmentsEnabled)
          'list_workforce_chat_attachments_timeline_v1',
        'list_workforce_chat_timeline_v1',
        'list_workforce_chat_messages',
        'list_workforce_chat_messages',
      ]);
      requests.clear();
      responseFor = (_) => (403, {'code': '42501', 'message': 'denied'});
      await expectLater(
        workforce.eligible(groupId: id, search: 'front desk'),
        throwsA(
          isA<PostgrestException>().having(
            (error) => error.code,
            'code',
            '42501',
          ),
        ),
      );
      expect(
        requests.single.$1,
        endsWith('/list_workforce_chat_eligible_workers_v1'),
      );
      expect((requests.single.$2 as Map)['p_search'], 'front desk');
    },
  );

  test('session change during HTTP response discards result', () async {
    await signIn(actor);
    hold = Completer<void>();
    final fetching = source.conversations(limit: 50);
    final assertion = expectLater(fetching, throwsA(isA<AuthException>()));
    await received.future;
    await signIn(id);
    hold!.complete();
    await assertion;
  });
}
