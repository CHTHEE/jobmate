import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jobmate/features/chat/chat_unread.dart';
import 'package:jobmate/features/chat/chat_read_events.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'fixtures/chat_ui.dart';

void main() {
  late ChatFixtureSource source;
  late ChatFixtureFeed feed;
  late ChatUnreadController unread;
  setUp(() {
    source = ChatFixtureSource();
    feed = ChatFixtureFeed();
    unread = ChatUnreadController(source, realtime: feed);
  });
  tearDown(() async {
    unread.dispose();
    await source.accounts.close();
  });
  test(
    'the authorized group baseline does not wait for Realtime setup',
    () async {
      final realtime = _DelayedRealtime();
      final groups = ChatUnreadController(
        source,
        workforce: true,
        realtime: realtime,
      );
      addTearDown(groups.dispose);
      source.inbox = [
        {
          ...conversationRow(last: 0),
          'group_name': 'Crew',
          'membership_id': chatId(10),
        },
      ];
      final start = groups.start();
      await Future<void>.delayed(Duration.zero);
      expect(source.reads, 1);
      expect(groups.hasGroupDiscovery, isFalse);
      source.inbox = [
        {...source.inbox.single, 'membership_id': chatId(11)},
      ];
      await groups.refresh();
      expect(groups.isGroupDiscovered(chatConversation, chatId(11)), isTrue);
      realtime.closing.complete();
      await start;
      expect(source.reads, 2);
    },
  );

  test(
    'navigation unread checks all pages, using server incoming-only counts',
    () async {
      source.inbox = [
        for (var i = 1; i <= 101; i++)
          {
            ...conversationRow(id: i),
            'unread_count': i == 1
                ? 2
                : i == 101
                ? 1
                : 0,
          },
      ];
      await unread.refresh();
      expect(source.reads, 2);
      expect(unread.hasUnread, true);
      expect(unread.unreadCount, 3);
      expect(source.marks, 0);
      source.inbox = [
        for (final row in source.inbox) {...row, 'unread_count': 0},
      ];
      await unread.refresh();
      expect(unread.hasUnread, false);
    },
  );
  test('Realtime and local read invalidations repair and clear the dot without writes', () async {
    source.inbox = [
      {...conversationRow(), 'unread_count': 0},
    ];
    await unread.start();
    expect(unread.hasUnread, false);
    source.inbox = [conversationRow()];
    feed.callback!();
    await Future<void>.delayed(Duration.zero);
    expect(unread.hasUnread, true);
    source.inbox = [
      {...conversationRow(), 'unread_count': 0},
    ];
    chatReadInvalidations.value++;
    await Future<void>.delayed(Duration.zero);
    expect(unread.hasUnread, false);
    expect(source.marks, 0);
    expect(source.sends, isEmpty);
  });
  test('account change clears immediately and rejects a stale old-account response', () async {
    await unread.refresh();
    expect(unread.hasUnread, true);
    final hold = Completer<Object?>();
    source.hold = hold;
    final loading = unread.refresh();
    source.changeAccount(null);
    expect(unread.hasUnread, false);
    hold.complete([conversationRow()]);
    await loading;
    expect(unread.hasUnread, false);
  });

  test(
    'new membership periods are discovered separately from message counts',
    () async {
      final groups = ChatUnreadController(source, workforce: true);
      addTearDown(groups.dispose);
      Map<String, Object?> group(int id, int period) => {
        ...conversationRow(id: id, last: 0),
        'group_name': 'Crew $id',
        'membership_id': chatId(period),
      };
      source.inbox = [group(11, 101)];
      await groups.refresh();
      expect(groups.hasGroupDiscovery, isFalse);
      source.inbox = [group(11, 102), group(12, 103)];
      await groups.refresh();
      expect(groups.unreadCount, 0);
      expect(groups.isGroupDiscovered(chatId(11), chatId(102)), isTrue);
      groups.groupOpened(chatOther, chatId(11), chatId(102));
      groups.groupOpened(chatActor, chatId(11), chatId(101));
      expect(groups.isGroupDiscovered(chatId(11), chatId(102)), isTrue);
      groups.groupOpened(chatActor, chatId(11), chatId(102));
      await groups.refresh();
      expect(groups.isGroupDiscovered(chatId(11), chatId(102)), isFalse);
      expect(groups.isGroupDiscovered(chatId(12), chatId(103)), isTrue);
      source.inbox = [group(11, 104)];
      await groups.refresh();
      expect(groups.isGroupDiscovered(chatId(12), chatId(103)), isFalse);
      expect(groups.isGroupDiscovered(chatId(11), chatId(104)), isTrue);
      source.failure = const PostgrestException(
        code: '57014',
        message: 'Temporary failure',
      );
      await groups.refresh();
      expect(groups.isGroupDiscovered(chatId(11), chatId(104)), isTrue);
      source.failure = const PostgrestException(
        code: '42501',
        message: 'Denied',
      );
      await groups.refresh();
      expect(groups.hasGroupDiscovery, isFalse);
      source.failure = null;
      source.inbox = [group(11, 105)];
      final refresh = groups.refresh();
      source.changeAccount(null);
      await refresh;
      expect(groups.hasGroupDiscovery, isFalse);
      expect(source.marks, 0);
    },
  );
}

class _DelayedRealtime extends ChatFixtureFeed {
  final closing = Completer<void>();

  @override
  Future<void> stop() => closing.future;
}
