import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:jobmate/features/chat/chat_avatar.dart';
import 'package:jobmate/features/chat/chat_models.dart';
import 'package:jobmate/features/chat/chat_page.dart';
import 'package:jobmate/features/chat/chat_pending_store.dart';
import 'package:jobmate/features/chat/chat_repository.dart';
import 'package:jobmate/features/chat/chat_ui_controller.dart';
import 'package:jobmate/features/chat/chat_unread.dart';
import 'package:jobmate/features/chat/chat_read_events.dart';
import 'package:jobmate/features/chat/workforce_chat_members_dialog.dart';
import 'package:jobmate/features/chat/workforce_chat_source.dart';
import 'package:jobmate/features/chat/workforce_group_avatar.dart';
import 'package:jobmate/features/chat/workforce_group_info_dialog.dart';
import 'package:jobmate/features/chat/workforce_group_settings.dart';
import 'package:jobmate/features/chat/workforce_member_card.dart';
import 'package:jobmate/shared/navigation/app_routes.dart';
import 'package:jobmate/shared/navigation/workspace_memory.dart';
import 'package:jobmate/shared/theme/jobmate_theme.dart';
import 'package:jobmate/shared/widgets/design_primitives.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'fixtures/chat_ui.dart';

void main() {
  late _GroupSource source;
  late ChatFixtureStorage storage;
  late ChatUiController ui;
  late ChatFixtureFeed feed;
  var pageOwnsController = false;

  setUp(() {
    source = _GroupSource();
    storage = ChatFixtureStorage();
    feed = ChatFixtureFeed();
    ui = ChatUiController(
      repository: ChatRepository(
        source: source,
        pendingStore: ChatFixturePendingStore(storage),
        workforce: true,
      ),
      realtime: feed,
    );
    pageOwnsController = false;
  });

  tearDown(() async {
    if (!pageOwnsController) ui.dispose();
    await source.accounts.close();
  });

  test('group Realtime reconciles canonical history and read tracking uses current period', () async {
    await ui.start(chatConversation);
    expect(ui.selected!.groupName, 'Event crew');
    expect(ui.messages.map((row) => row.sequence), [2, 1]);
    source.history.insert(0, messageRow(3));
    source.inbox = [source.groupRow(3)];
    feed.callback!();
    await Future<void>.delayed(Duration.zero);
    expect(ui.messages.map((row) => row.sequence), [3, 2, 1]);
    await ui.markRead(ui.messages.first);
    expect(source.marks, 1);
    expect(source.readPeriod, source.period);
  });

  test(
    'warm inbox is reused and a thread denial clears all same-session copies',
    () async {
      final memory = WorkspaceMemory(actor: () => source.userId);
      addTearDown(memory.dispose);
      ChatUiController controller() => ChatUiController(
        workspace: memory,
        repository: ChatRepository(
          source: source,
          pendingStore: ChatFixturePendingStore(storage),
          workforce: true,
        ),
      );
      final inbox = controller();
      addTearDown(inbox.dispose);
      await inbox.start();
      final reads = source.reads;
      final detail = controller();
      addTearDown(detail.dispose);
      expect(detail.hasLoadedInbox, true);
      await detail.start(chatConversation);
      expect(
        source.reads - reads,
        2,
        reason: 'only filtered lookup and history',
      );
      expect(inbox.conversations, hasLength(1));
      source.inbox = [];
      await detail.refreshThread(background: true);
      expect(detail.messages, isEmpty);
      expect(inbox.conversations, isEmpty);
      final afterDenial = controller();
      addTearDown(afterDenial.dispose);
      expect(afterDenial.hasLoadedInbox, false);
    },
  );

  test('an inbox reopened during a disposed route read retries with its own session', () async {
    final memory = WorkspaceMemory(actor: () => source.userId);
    addTearDown(memory.dispose);
    ChatUiController controller() => ChatUiController(
      workspace: memory,
      repository: ChatRepository(
        source: source,
        pendingStore: ChatFixturePendingStore(storage),
        workforce: true,
      ),
    );
    final original = controller();
    final hold = Completer<Object?>();
    source.hold = hold;
    final oldRead = original.start();
    await Future<void>.delayed(Duration.zero);
    expect(source.reads, 1);
    final reopened = controller();
    addTearDown(reopened.dispose);
    final newRead = reopened.start();
    await Future<void>.delayed(Duration.zero);
    expect(source.reads, 1);
    original.dispose();
    source.hold = null;
    hold.complete(source.inbox);
    await Future.wait([oldRead, newRead]);
    expect(source.reads, 2);
    expect(reopened.listError, isNull);
    expect(reopened.conversations, hasLength(1));
  });

  testWidgets(
    'server system items are centered and never advance the read cursor',
    (tester) async {
      source.history = [
        {
          ...messageRow(5),
          'body': null,
          'event_kind': 'archived',
          'sender_name': 'Employer',
        },
        {
          ...messageRow(4),
          'body': null,
          'event_kind': 'renamed',
          'event_detail': 'Night crew',
          'sender_name': 'Employer',
        },
        {
          ...messageRow(3),
          'body': null,
          'event_kind': 'rejoined',
          'target_name': 'Worker Ada',
          'sender_name': 'Employer',
        },
        messageRow(2),
        {
          ...messageRow(1),
          'body': null,
          'event_kind': 'created',
          'sender_name': 'Employer',
        },
      ];
      pageOwnsController = true;
      await tester.pumpWidget(
        MaterialApp(
          home: ChatPage(
            controller: ui,
            workforce: true,
            conversationId: chatConversation,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final joined = find.textContaining(
        'Employer added Worker Ada back to the group.',
      );
      final created = find.textContaining('Employer created this group.');
      expect(joined, findsOneWidget);
      expect(created, findsOneWidget);
      expect(
        find.textContaining('Employer renamed the group to Night crew.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Employer archived this group.'),
        findsOneWidget,
      );
      expect(tester.widget<Text>(joined).textAlign, TextAlign.center);
      expect(
        tester.getTopLeft(created).dy,
        lessThan(tester.getTopLeft(joined).dy),
      );
      expect(
        find.ancestor(of: joined, matching: find.byType(Card)),
        findsNothing,
      );
      await ui.markRead(ui.messages.first);
      expect(source.marks, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'saved group photo loads from the backend and clears after removal',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 880);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      source.savedPhotoId = chatId(56);
      source.savedPhoto = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
      );
      pageOwnsController = true;
      await tester.pumpWidget(
        MaterialApp(
          home: ChatPage(
            controller: ui,
            workforce: true,
            conversationId: chatConversation,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final avatars = find.descendant(
        of: find.byType(WorkforceGroupAvatar),
        matching: find.byType(Image),
      );
      expect(avatars, findsNWidgets(2));
      expect(source.photoReads, contains(source.savedPhotoId));
      for (final image in tester.widgetList<Image>(avatars)) {
        expect((image.image as MemoryImage).bytes, source.savedPhoto);
      }
      for (var open = 0; open < 2; ++open) {
        await tester.tap(find.byTooltip('Group information'));
        await tester.pumpAndSettle();
        final saved = tester.widget<Image>(
          find.descendant(
            of: find.byType(WorkforceGroupInfoDialog),
            matching: find.byType(Image),
          ),
        );
        expect((saved.image as MemoryImage).bytes, source.savedPhoto);
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
      }
      source.savedPhotoId = chatId(57);
      source.history.insert(0, {
        ...messageRow(3),
        'body': null,
        'event_kind': 'photo_updated',
        'sender_name': 'Employer',
      });
      source.inbox = [source.groupRow(3)];
      await ui.refresh(background: true);
      await tester.pumpAndSettle();
      expect(source.photoReads, contains(chatId(57)));
      expect(avatars, findsNWidgets(2));
      source.savedPhotoId = null;
      source.history.insert(0, {
        ...messageRow(4),
        'body': null,
        'event_kind': 'photo_removed',
        'sender_name': 'Employer',
      });
      source.inbox = [source.groupRow(4)];
      await ui.refresh(background: true);
      await tester.pumpAndSettle();
      expect(ui.messages.first.event, ChatMembershipEvent.photoRemoved);
      expect(avatars, findsNothing);
      expect(find.byType(WorkforceGroupAvatar), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'worker avatar survives a tab remount and a rejoin fetches a new authorized photo',
    (tester) async {
      final memory = WorkspaceMemory(actor: () => source.userId);
      addTearDown(memory.dispose);
      source.savedPhotoId = chatId(56);
      source.savedPhoto = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
      );
      var denials = 0;
      Widget page({String? event}) => MaterialApp(
        home: Scaffold(
          body: WorkforceGroupAvatar(
            key: ValueKey((source.userId, source.period)),
            source: source,
            id: chatConversation,
            period: source.period,
            name: 'Event crew',
            revision: (null, event),
            memory: memory,
            onAccessDenied: () => denials++,
          ),
        ),
      );
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      final avatar = find.byType(Image);
      expect(avatar, findsOneWidget);
      expect(source.photoReads, [chatId(56)]);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(page());
      expect(avatar, findsOneWidget);
      await tester.pumpAndSettle();
      expect(source.photoReads, [chatId(56)]);
      source.period = chatId(65);
      source.savedPhotoId = chatId(57);
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      expect(source.photoReads, [chatId(56), chatId(57)]);
      expect(avatar, findsOneWidget);
      source.groupInfoDenied = true;
      await tester.pumpWidget(page(event: chatId(58)));
      await tester.pumpAndSettle();
      expect(avatar, findsNothing);
      expect(denials, 1);
      source.changeAccount(chatId(99));
      memory.reset();
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      expect(avatar, findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'member job counts and narrow expansion are independent of selection',
    (tester) async {
      WorkforceChatWorker worker(
        int number,
        int jobs,
      ) => WorkforceChatWorker.fromRow({
        'user_id': chatId(200 + number),
        'display_name': 'Worker with a long name $number',
        'jobs': List.generate(
          jobs,
          (index) => {
            'title':
                'Position ${index + 1} for worker $number with a long descriptive title',
            'employment_type': index.isEven ? 'full_time' : 'part_time',
          },
        ),
      });
      var selections = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 235,
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      for (final (number, jobs) in [
                        (1, 0),
                        (2, 1),
                        (3, 2),
                        (4, 3),
                        (5, 4),
                      ])
                        WorkforceMemberCard(
                          key: ValueKey(number),
                          worker: worker(number, jobs),
                          selected: number == 4 ? false : null,
                          onSelect: (_) => selections++,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('0 hired jobs'), findsOneWidget);
      expect(find.text('1 hired job'), findsOneWidget);
      expect(find.text('2 hired jobs'), findsOneWidget);
      final first = find.text('Show 1 more job');
      await tester.ensureVisible(first);
      await tester.tap(first);
      await tester.pumpAndSettle();
      expect(find.textContaining('Position 3 for worker 4'), findsOneWidget);
      final second = find.text('Show 2 more jobs');
      await tester.ensureVisible(second);
      await tester.tap(second);
      await tester.pumpAndSettle();
      expect(find.textContaining('Position 4 for worker 5'), findsOneWidget);
      final collapse = find.descendant(
        of: find.byKey(const ValueKey(4)),
        matching: find.text('Show fewer jobs'),
      );
      await tester.ensureVisible(collapse);
      await tester.tap(collapse);
      await tester.pumpAndSettle();
      expect(find.textContaining('Position 3 for worker 4'), findsNothing);
      expect(find.textContaining('Position 4 for worker 5'), findsOneWidget);
      expect(selections, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'archive filter lists archived groups and their threads are read-only',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 880);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      source.inbox = [
        {
          ...source.groupRow(2),
          'group_name': 'Archived crew',
          'can_send': false,
          'read_only_reason': 'group_archived',
        },
        {
          ...source.groupRow(2),
          'group_name': 'Active crew',
          'conversation_id': chatId(9),
        },
      ];
      pageOwnsController = true;
      await tester.pumpWidget(
        MaterialApp(
          home: ChatPage(
            controller: ui,
            workforce: true,
            employer: true,
            conversationId: chatConversation,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Active crew'), findsOneWidget);
      expect(find.textContaining('This group is archived'), findsOneWidget);
      expect(find.byTooltip('Manage group members'), findsNothing);
      expect(find.widgetWithText(TextField, 'Message'), findsNothing);
      expect(find.byTooltip('Send'), findsNothing);
      await tester.tap(find.text('Archived groups'));
      await tester.pumpAndSettle();
      expect(find.text('Active crew'), findsNothing);
      expect(find.text('Archived crew'), findsWidgets);
      expect(ui.selected?.canSend, false);
      expect(source.sends, isEmpty);
      source.inbox = [source.groupRow(2)];
      feed.callback!();
      await tester.pumpAndSettle();
      expect(find.textContaining('This group is archived'), findsNothing);
      expect(find.widgetWithText(TextField, 'Message'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final creator in [false, true]) {
    testWidgets(
      'group header displays the ${creator ? 'creator settings' : 'worker information'} action',
      (tester) async {
        pageOwnsController = true;
        source.creatorSettings = creator;
        await tester.pumpWidget(
          MaterialApp(
            home: ChatPage(
              controller: ui,
              workforce: true,
              employer: creator,
              conversationId: chatConversation,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byTooltip(creator ? 'Group settings' : 'Group information'),
          findsOneWidget,
        );
        expect(
          find.byIcon(creator ? Icons.settings_outlined : Icons.info_outline),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  test(
    'worker projection accepts only a canonical avatar path for this worker',
    () {
      WorkforceChatWorker fromPath(String path) => WorkforceChatWorker.fromRow({
        'user_id': chatOther,
        'display_name': 'Worker Ada',
        'avatar_path': path,
      }, avatarUrlFor: (value) => 'https://project.invalid/$value');
      expect(
        fromPath('$chatOther/123.png').avatarUrl,
        'https://project.invalid/$chatOther/123.png',
      );
      expect(fromPath('$chatActor/123.png').avatarUrl, isNull);
      expect(fromPath('$chatOther/../123.png').avatarUrl, isNull);
      expect(
        fromPath('https://external.invalid/$chatOther/123.png').avatarUrl,
        isNull,
      );
    },
  );

  testWidgets(
    'worker jobs are searchable and selecting across jobs keeps one worker',
    (tester) async {
      tester.view.physicalSize = const Size(320, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      source.projectJobs = true;
      await _openDialog(tester, source);
      await tester.enterText(
        find.widgetWithText(TextField, 'Group name'),
        'Setup',
      );
      final search = find.widgetWithText(TextField, 'Search workers');
      await tester.enterText(search, 'front desk');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();
      expect(source.pickerQuery, 'front desk');
      expect(find.byType(Checkbox), findsOneWidget);
      expect(find.text('Front desk'), findsOneWidget);
      expect(find.text('Full-time'), findsOneWidget);
      expect(find.text('Stage crew'), findsOneWidget);
      expect(find.text('Part-time'), findsOneWidget);
      expect(
        tester.widget<ChatAvatar>(find.byType(ChatAvatar)).avatarUrl,
        isNull,
      );
      expect(find.text('WA'), findsOneWidget);
      await tester.tap(find.text('Worker Ada'));
      await tester.pump();
      await tester.enterText(search, 'stage crew');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();
      expect(source.pickerQuery, 'stage crew');
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, true);
      expect(find.text('1 selected'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Create group'));
      await tester.pumpAndSettle();
      expect(source.createdWith, [chatOther]);
      source.memberAdded = true;
      await _openDialog(tester, source, groupId: chatConversation);
      expect(find.text('Worker Ada'), findsOneWidget);
      expect(find.text('Stage crew'), findsOneWidget);
      expect(find.byType(Checkbox), findsNothing);
      expect(find.byTooltip('Remove Worker Ada'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test('rejoin replaces cached pages and discards a saved send from the old period', () async {
    final oldPeriod = source.period;
    await ui.start(chatConversation);
    ui.setDraft('Old draft');
    source.onSend = (_) async => throw StateError('lost response');
    await ui.send();
    expect(ui.pending!.periodId, oldPeriod);
    source.period = chatId(99);
    source.inbox = [source.groupRow(3)];
    source.history = [messageRow(3)];
    await ui.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(ui.messages.map((row) => row.sequence), [3]);
    expect(ui.draft, isEmpty);
    expect(ui.pending, isNull);
    expect(storage.pending[chatActor], isEmpty);
    await ui.send(retry: true);
    expect(source.sends.length, 1);
  });

  test(
    'background checks coalesce and keep an authorized empty thread and draft',
    () async {
      source.inbox = [source.groupRow(0)];
      source.history = [];
      await ui.start(chatConversation);
      ui.setDraft('still editing');
      final original = ui.selected;
      final readsBefore = source.reads;
      final held = Completer<Object?>();
      source.hold = held;
      final states = <bool>[];
      ui.addListener(() => states.add(ui.loadingList || ui.loadingThread));
      feed.callback!();
      await Future<void>.delayed(Duration.zero);
      for (var i = 0; i < 5; i++) {
        feed.callback!();
      }
      expect(source.reads - readsBefore, 1);
      expect(ui.selected, same(original));
      expect(ui.draft, 'still editing');
      expect(ui.hasLoadedThread, true);
      source.hold = null;
      held.complete(source.inbox);
      await Future<void>.delayed(Duration.zero);
      expect(source.reads - readsBefore, 6); // One pass and one trailing pass.
      expect(states, everyElement(false));
      expect(ui.messages, isEmpty);
      expect(ui.draft, 'still editing');
      expect(ui.selectedId, chatConversation);
    },
  );

  test('confirmed revocation clears the open group and discards an in-flight preview', () async {
    await ui.start(chatConversation);
    ui.setDraft('Unsent');
    final held = Completer<Object?>();
    source.hold = held;
    final stale = source.inbox;
    final reconciliation = ui.refresh(background: true);
    await Future<void>.delayed(Duration.zero);
    ui.clearWorkforceAccess(chatConversation);
    expect(ui.messages, isEmpty);
    expect(ui.conversations, isEmpty);
    expect(ui.draft, isEmpty);
    source.hold = null;
    source.inbox = [];
    held.complete(stale);
    await reconciliation;
    expect(ui.conversations, isEmpty);
    expect(ui.selected, isNull);
    expect(ui.threadError, 'This conversation is unavailable.');
  });

  testWidgets('Groups empty inbox stays visible during authorization refresh', (
    tester,
  ) async {
    source.inbox = [];
    pageOwnsController = true;
    await tester.pumpWidget(
      MaterialApp(
        home: ChatPage(controller: ui, workforce: true, employer: true),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No workforce groups yet.'), findsOneWidget);
    final held = Completer<Object?>();
    source.hold = held;
    feed.callback!();
    await tester.pump();
    expect(find.text('No workforce groups yet.'), findsOneWidget);
    expect(find.text('Loading messages'), findsNothing);
    expect(find.text('Refreshing conversations'), findsNothing);
    source.hold = null;
    held.complete([]);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test(
    'server denial purges selected group, preview, history and draft',
    () async {
      await ui.start(chatConversation);
      ui.setDraft('Unsent');
      source.inbox = [];
      await ui.refreshThread();
      expect(ui.selected, isNull);
      expect(ui.conversations, isEmpty);
      expect(ui.messages, isEmpty);
      expect(ui.draft, isEmpty);
      expect(ui.threadError, 'This conversation is unavailable.');
    },
  );

  test(
    'group unread icon uses server unread and clears on account denial',
    () async {
      final unread = ChatUnreadController(source, workforce: true);
      addTearDown(unread.dispose);
      await unread.refresh();
      expect(unread.hasUnread, true);
      source.failure = const PostgrestException(
        message: 'Denied',
        code: '42501',
      );
      await unread.refresh();
      expect(unread.hasUnread, false);
    },
  );

  for (final width in [320.0, 1440.0]) {
    final narrow = width == 320;
    testWidgets(
      'group thread names and text-only composer at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 750);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        pageOwnsController = true;
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(narrow ? 1.6 : 1),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: ChatPage(
              controller: ui,
              workforce: true,
              employer: true,
              conversationId: chatConversation,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Event crew'), findsWidgets);
        expect(find.text('Participant'), findsWidgets);
        expect(find.byTooltip('Manage group members'), findsOneWidget);
        expect(find.byTooltip('Attach file'), findsNothing);
        expect(
          find.byTooltip('Preview attachment (upload unavailable)'),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant({
        narrow ? TargetPlatform.android : TargetPlatform.windows,
      }),
    );
  }

  testWidgets('Employer creates a named group with an explicit selection', (
    tester,
  ) async {
    await _openDialog(tester, source);
    await tester.enterText(find.byType(TextField), 'Saturday crew');
    await tester.pump();
    final create = find.widgetWithText(FilledButton, 'Create group');
    expect(tester.widget<FilledButton>(create).onPressed, isNull);
    expect(source.createdName, isNull);
    await tester.tap(find.text('Worker Ada'));
    await tester.pump();
    await tester.tap(find.text('Create group'));
    await tester.pumpAndSettle();
    expect(source.createdName, 'Saturday crew');
    expect(source.createdWith, [chatOther]);
    expect(find.byType(WorkforceChatMembersDialog), findsNothing);
  });

  testWidgets('Employer adds and explicitly removes selected members', (
    tester,
  ) async {
    await _openDialog(tester, source, groupId: chatConversation);
    expect(find.text('Current members'), findsOneWidget);
    await tester.tap(find.text('Worker Ada'));
    await tester.pump();
    await tester.tap(find.text('Add selected'));
    await tester.pumpAndSettle();
    expect(source.added, [chatOther]);
    expect(find.byType(WorkforceChatMembersDialog), findsNothing);
    await _openDialog(tester, source, groupId: chatConversation);
    await tester.tap(find.byTooltip('Remove Worker Ada'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    final remove = find.widgetWithText(FilledButton, 'Remove');
    final colors = Theme.of(tester.element(remove)).colorScheme;
    final surface = find.descendant(
      of: remove,
      matching: find.byType(Material),
    );
    expect(tester.widget<Material>(surface).color, colors.error);
    expect(
      DefaultTextStyle.of(tester.element(find.text('Remove'))).style.color,
      colors.onError,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Current members'), findsOneWidget);
    expect(source.removedPeriod, isNull);
    await tester.tap(find.byTooltip('Remove Worker Ada'));
    await tester.pumpAndSettle();
    source.removeFailure = true;
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Removal could not be confirmed. Retry or return to the roster.',
      ),
      findsOneWidget,
    );
    expect(find.text('Remove group member?'), findsOneWidget);
    expect(source.removedPeriod, isNull);
    source.removeFailure = false;
    source.removeHold = Completer<void>();
    await tester.tap(find.text('Remove'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.widget<FilledButton>(remove).onPressed, isNull);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Cancel'))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<ActionButtonLabel>(
            find.descendant(
              of: remove,
              matching: find.byType(ActionButtonLabel),
            ),
          )
          .loading,
      isTrue,
    );
    expect(
      tester.widget<Material>(surface).color,
      JobMateTheme.disabledSurface,
    );
    source.removeHold!.complete();
    await tester.pumpAndSettle();
    expect(source.removedPeriod, chatId(64));
    expect(find.byType(WorkforceChatMembersDialog), findsNothing);
    await _openDialog(tester, source, groupId: chatConversation);
    expect(find.text('Owner'), findsOneWidget);
    expect(find.byTooltip('Remove Worker Ada'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'adding members returns to the same group draft with success feedback',
    (tester) async {
      pageOwnsController = true;
      await tester.pumpWidget(
        MaterialApp(
          home: ChatPage(
            controller: ui,
            workforce: true,
            employer: true,
            conversationId: chatConversation,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final field = find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == 'Message',
      );
      await tester.enterText(field, 'Draft stays');
      await tester.tap(find.byTooltip('Manage group members'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Worker Ada'));
      await tester.pump();
      source.addHold = Completer<void>();
      await tester.tap(find.text('Add selected'));
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.byType(WorkforceChatMembersDialog), findsOneWidget);
      expect(source.addCalls, 1);
      source.addHold!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(WorkforceChatMembersDialog), findsNothing);
      expect(find.text('Member added.'), findsOneWidget);
      expect(ui.selectedId, chatConversation);
      expect(ui.draft, 'Draft stays');
      expect(ui.messages, isNotEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Groups shares desktop Enter sending and the current membership period',
    (tester) async {
      tester.view.physicalSize = const Size(1300, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      pageOwnsController = true;
      await tester.pumpWidget(
        MaterialApp(
          home: ChatPage(
            controller: ui,
            workforce: true,
            conversationId: chatConversation,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Conversations'), findsOneWidget);
      final field = find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == 'Message',
      );
      await tester.enterText(field, 'Group reply');
      final receipt = Completer<Object?>();
      source.onSend = (_) => receipt.future;
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(ui.pending, isNotNull);
      expect(find.byTooltip('Sending message'), findsOneWidget);
      expect(find.textContaining('awaiting confirmation'), findsNothing);
      expect(find.text('Retry saved message'), findsNothing);
      receipt.complete([source.commit(source.sends.single)]);
      await tester.pumpAndSettle();
      expect(ui.pending, isNull);
      expect(source.sends.single.periodId, source.period);
      expect(source.sends.single.body, 'Group reply');
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, true);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'Employer inbox tabs fill the width and keep the header aligned',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final private = ChatFixtureSource();
      addTearDown(private.accounts.close);
      final router = GoRouter(
        initialLocation: AppRoutes.employerMessages,
        routes: [
          GoRoute(
            path: AppRoutes.employerMessages,
            builder: (_, _) => ChatPage(
              employer: true,
              controller: fixtureChatUi(source: private),
            ),
          ),
          GoRoute(
            path: AppRoutes.employerWorkforceMessages,
            builder: (_, _) =>
                ChatPage(employer: true, workforce: true, controller: ui),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: router,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.6)),
            child: child!,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final chips = find.byType(ChoiceChip);
      final search = find.widgetWithText(TextField, 'Search conversations');
      final privatePosition = tester.getTopLeft(search);
      expect(
        find.widgetWithText(FilledButton, 'New group').hitTestable(),
        findsNothing,
      );
      expect(
        tester.getSize(chips.first).width,
        closeTo(tester.getSize(chips.last).width, 0.01),
      );
      expect(tester.getSize(chips.first).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(chips.first).width, greaterThan(100));
      pageOwnsController = true;
      await tester.tap(find.text('Groups'));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(FilledButton, 'New group').hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byIcon(Icons.group_add_outlined).hitTestable(),
        findsOneWidget,
      );
      expect(
        tester.getTopRight(find.widgetWithText(FilledButton, 'New group')).dx,
        closeTo(tester.getTopRight(search).dx, 0.01),
      );
      expect(tester.getTopLeft(search), privatePosition);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    skip: !workforceGroupChatEnabled,
  );

  testWidgets('worker discovery clears only after authorized history opens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 880);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final selected = ValueNotifier<String?>(null);
    addTearDown(selected.dispose);
    final counts = ChatUnreadCounts(
      privateChat: ChatUnreadController(source),
      groups: ChatUnreadController(source, workforce: true),
    );
    addTearDown(counts.dispose);
    final group = source.groupRow(0);
    source.inbox = [];
    await counts.groups!.refresh();
    source.inbox = [group];
    await counts.groups!.refresh();
    pageOwnsController = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            ChatUnreadIcon(
              key: const ValueKey('discovery-sidebar'),
              icon: Icons.chat_bubble_outline,
              counts: counts,
            ),
            Expanded(
              child: ValueListenableBuilder(
                valueListenable: selected,
                builder: (_, id, _) => ChatPage(
                  controller: ui,
                  workforce: true,
                  unreadCounts: counts,
                  conversationId: id,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final tab = find.byKey(const ValueKey('groups-discovery'));
    final row = find.byKey(ValueKey(('group-discovery', chatConversation)));
    final dot = find.descendant(
      of: find.byKey(const ValueKey('discovery-sidebar')),
      matching: find.byKey(const ValueKey('messages-discovery-dot')),
    );
    expect(tab, findsOneWidget);
    expect(row, findsOneWidget);
    expect(tester.widget<Badge>(dot).isLabelVisible, isTrue);
    expect(find.byKey(const ValueKey('groups-unread')), findsNothing);
    final hold = Completer<Object?>();
    source.hold = hold;
    selected.value = chatConversation;
    await tester.pump();
    expect(tab, findsOneWidget);
    expect(row, findsOneWidget);
    hold.complete([group]);
    source.hold = null;
    await tester.pumpAndSettle();
    expect(tab, findsNothing);
    expect(row, findsNothing);
    expect(tester.widget<Badge>(dot).isLabelVisible, isFalse);
    expect(counts.groups!.unreadCount, 0);
    expect(source.marks, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'unread tab counts update independently and keep the shared sidebar dot',
    (tester) async {
      final private = ChatFixtureSource()
        ..inbox = [
          {...conversationRow(last: 8), 'unread_count': 3},
        ];
      final privateFeed = ChatFixtureFeed(), groupFeed = ChatFixtureFeed();
      source.inbox = [
        {...source.groupRow(103), 'unread_count': 102},
      ];
      final counts = ChatUnreadCounts(
        privateChat: ChatUnreadController(private, realtime: privateFeed),
        groups: ChatUnreadController(
          source,
          realtime: groupFeed,
          workforce: true,
        ),
      );
      addTearDown(counts.dispose);
      addTearDown(private.accounts.close);
      await counts.privateChat.start();
      await counts.groups!.start();
      pageOwnsController = true;
      await tester.pumpWidget(
        MaterialApp(
          home: Column(
            children: [
              ChatUnreadIcon(
                key: const ValueKey('unread-sidebar'),
                icon: Icons.forum_outlined,
                counts: counts,
              ),
              Expanded(
                child: ChatPage(
                  controller: ui,
                  workforce: true,
                  unreadCounts: counts,
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final privateBadge = find.byKey(const ValueKey('private-unread'));
      final groupBadge = find.byKey(const ValueKey('groups-unread'));
      final sidebarBadge = find.descendant(
        of: find.byKey(const ValueKey('unread-sidebar')),
        matching: find.byWidgetPredicate(
          (widget) => widget is Badge && widget.key == null,
        ),
      );
      expect(
        find.descendant(of: privateBadge, matching: find.text('3')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: groupBadge, matching: find.text('99+')),
        findsOneWidget,
      );
      private.inbox = [
        {...conversationRow(last: 8), 'unread_count': 2},
      ];
      privateFeed.callback!();
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: privateBadge, matching: find.text('2')),
        findsOneWidget,
      );
      expect(groupBadge, findsOneWidget);
      source.inbox = [
        {...source.groupRow(103), 'unread_count': 6},
      ];
      groupFeed.callback!();
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: groupBadge, matching: find.text('6')),
        findsOneWidget,
      );
      final privateReads = private.reads;
      source.inbox = [];
      chatReadInvalidationsFor(workforce: true).value++;
      await tester.pumpAndSettle();
      expect(groupBadge, findsNothing);
      expect(private.reads, privateReads);
      expect(tester.widget<Badge>(sidebarBadge).isLabelVisible, true);
      private.changeAccount(null);
      await tester.pumpAndSettle();
      expect(privateBadge, findsNothing);
      expect(tester.widget<Badge>(sidebarBadge).isLabelVisible, false);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('roster access denial also clears the thread behind the dialog', (
    tester,
  ) async {
    pageOwnsController = true;
    await tester.pumpWidget(
      MaterialApp(
        home: ChatPage(
          controller: ui,
          workforce: true,
          employer: true,
          conversationId: chatConversation,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(ui.messages, isNotEmpty);
    await tester.tap(find.byTooltip('Manage group members'));
    await tester.pumpAndSettle();
    expect(find.text('Current members'), findsOneWidget);
    source.rosterDenied = true;
    await tester.pump(const Duration(seconds: 15));
    await tester.pumpAndSettle();
    expect(find.text('Current members'), findsNothing);
    expect(ui.messages, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'default-off application inbox keeps the existing private controls',
    (tester) async {
      final private = ChatFixtureSource();
      addTearDown(private.accounts.close);
      final controller = fixtureChatUi(source: private);
      await tester.pumpWidget(
        MaterialApp(home: ChatPage(controller: controller)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Example company'), findsWidgets);
      expect(find.text('New group'), findsNothing);
      expect(
        find.text('Groups'),
        workforceGroupChatEnabled ? findsOneWidget : findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'group retry storage is isolated from old private-inbox records',
    () async {
      final private = LocalChatPendingStore(
        storage: storage,
        projectUrl: 'https://test.invalid',
      );
      final group = LocalChatPendingStore(
        storage: storage,
        projectUrl: 'https://test.invalid',
        workforce: true,
      );
      final old = PendingChatSend(
        actorId: chatActor,
        conversationId: chatConversation,
        requestId: chatId(60),
        body: 'Recruitment',
      );
      final current = PendingChatSend(
        actorId: chatActor,
        conversationId: chatConversation,
        requestId: chatId(61),
        body: 'Group',
        periodId: source.period,
      );
      await private.prepare(old);
      await group.prepare(current);
      expect((await private.load(chatActor)).single.body, 'Recruitment');
      expect((await group.load(chatActor)).single.periodId, source.period);
    },
  );
}

Future<void> _openDialog(
  WidgetTester tester,
  _GroupSource source, {
  String? groupId,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: JobMateTheme.light(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<WorkforceChatDialogResult>(
              context: context,
              builder: (_) =>
                  WorkforceChatMembersDialog(source: source, groupId: groupId),
            ),
            child: const Text('Open dialog'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open dialog'));
  await tester.pumpAndSettle();
}

class _GroupSource extends ChatFixtureSource
    implements
        WorkforceChatTransport,
        WorkforceChatManagement,
        WorkforceGroupSettings {
  _GroupSource() {
    inbox = [groupRow(2)];
  }

  String period = chatId(63);
  String? readPeriod, createdName, removedPeriod;
  List<String> added = [], createdWith = [];
  bool memberAdded = false;
  bool creatorSettings = false;
  bool rosterDenied = false;
  bool removeFailure = false;
  bool projectJobs = false;
  String? pickerQuery;
  Completer<void>? addHold;
  Completer<void>? removeHold;
  int addCalls = 0;
  String? savedPhotoId;
  bool groupInfoDenied = false;
  Uint8List? savedPhoto;
  final photoReads = <String>[];

  @override
  Future<WorkforceGroupInfo> groupInfo(String id) async {
    if (groupInfoDenied) {
      throw const PostgrestException(message: 'Denied', code: '42501');
    }
    return WorkforceGroupInfo.fromRow({
      'conversation_id': id,
      'group_name': 'Event crew',
      'company_name': 'Example company',
      'creator_name': 'Creator',
      'created_at': '2026-11-13T00:00:00Z',
      'description': null,
      'member_count': 2,
      'can_manage': creatorSettings,
      'archived': false,
      'settings_revision': 0,
      'photo_id': savedPhotoId,
    });
  }

  @override
  Future<Uint8List?> groupPhoto(String id, String photoId) async {
    photoReads.add(photoId);
    return photoId == savedPhotoId ? savedPhoto : null;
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
  }) async {}

  Map<String, dynamic> groupRow(int sequence) => {
    ...conversationRow(last: sequence),
    'group_name': 'Event crew',
    'membership_id': period,
  };

  @override
  Future<Object?> messagesForPeriod(
    String id,
    String periodId,
    int limit,
    int? beforeSequence,
  ) {
    expect(periodId, period);
    return messages(id, limit: limit, beforeSequence: beforeSequence);
  }

  @override
  Future<Object?> markReadForPeriod(
    String id,
    String periodId,
    String messageId,
  ) {
    readPeriod = periodId;
    return markRead(id, messageId);
  }

  @override
  Future<List<WorkforceChatWorker>> eligible({
    String? after,
    String? groupId,
    String? search,
    int limit = SupabaseWorkforceChatSource.eligiblePageSize,
  }) async {
    pickerQuery = search;
    return [_ada()];
  }

  @override
  Future<List<WorkforceChatWorker>> members(String id) async {
    if (rosterDenied) {
      throw const PostgrestException(message: 'Denied', code: '42501');
    }
    return [
      WorkforceChatWorker.fromRow({
        'user_id': chatActor,
        'display_name': 'Owner',
        'membership_id': period,
      }),
      if (memberAdded) _ada(chatId(64)),
    ];
  }

  WorkforceChatWorker _ada([String? period]) => WorkforceChatWorker.fromRow({
    'user_id': chatOther,
    'display_name': 'Worker Ada',
    'membership_id': period,
    if (projectJobs)
      'jobs': [
        {'title': 'Front desk', 'employment_type': 'full_time'},
        {'title': 'Stage crew', 'employment_type': 'part_time'},
        {'title': 'Stage crew', 'employment_type': 'part_time'},
      ],
  });

  @override
  Future<String> create(
    String name,
    List<String> workers,
    String requestId,
  ) async {
    createdName = name;
    createdWith = workers;
    return chatConversation;
  }

  @override
  Future<void> add(String id, List<String> workers, String requestId) async {
    addCalls++;
    await addHold?.future;
    added = workers;
    memberAdded = true;
  }

  @override
  Future<void> remove(String id, String periodId) async {
    if (removeFailure) throw StateError('Connection lost');
    await removeHold?.future;
    removedPeriod = periodId;
    memberAdded = false;
  }

  @override
  Future<Object?> send(PendingChatSend request) async {
    final result = await super.send(request);
    inbox = [groupRow(history.first['sequence'] as int)];
    return result;
  }
}
