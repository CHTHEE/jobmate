import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:jobmate/features/applications/applications_page.dart';
import 'package:jobmate/features/applications/module2_repository.dart';
import 'package:jobmate/features/applications/my_application_details_page.dart';
import 'package:jobmate/features/applications/my_applications_repository.dart';
import 'package:jobmate/features/chat/chat_application_button.dart';
import 'package:jobmate/shared/theme/jobmate_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'fixtures/my_applications_source.dart';

Finder _button<T extends ButtonStyleButton>(String label) => find.ancestor(
  of: find.text(label),
  matching: find.byWidgetPredicate((widget) => widget is T),
);

void main() {
  test('performance: owned application publishes while Offer and history are pending', () async {
    final source = TestMyApplicationsSource();
    final repo = MyApplicationDetailsRepository(source, 'selected');
    addTearDown(() async {
      repo.dispose();
      await source.changes.close();
    });
    final primary = Completer<List<Map<String, dynamic>>>();
    final offer = Completer<Map<String, dynamic>?>();
    final history = Completer<List<Map<String, dynamic>>>();
    source.fetch = () => primary.future;
    source.fetchOffer = (_) => offer.future;
    source.fetchHistory = (_) => history.future;
    final first = repo.load();
    final overlap = repo.load(quietly: true);
    expect(source.calls, 1);
    expect(source.offerReads, isEmpty);
    expect(source.historyCalls, isEmpty);
    primary.complete([applicationRow('selected', status: 'offered')]);
    await Future<void>.delayed(Duration.zero);
    expect(repo.application?.id, 'selected');
    expect(repo.loading, isFalse);
    expect(repo.canAcceptOffer, isFalse);
    expect(source.offerReads, ['selected']);
    expect(source.historyCalls, ['selected']);
    history.complete([historyRow('status-event')]);
    await Future<void>.delayed(Duration.zero);
    expect(repo.events, isEmpty);
    expect(repo.offerLoading, isTrue);
    offer.complete(null);
    await Future.wait([first, overlap]);
    expect(repo.events, hasLength(1));
    expect(repo.offerLoading, isFalse);
  });
  _polishedDetailsTests();
  const id = 'bc697799-463f-4251-b6be-8888551c3712';
  late TestMyApplicationsSource source;
  setUp(() {
    source = TestMyApplicationsSource()
      ..rows = [applicationRow(id)]
      ..historyRows = [historyRow('initial')];
  });
  tearDown(() => source.changes.close());
  final back = kIsWeb
      ? find.text('Back to Applications')
      : find.byTooltip('Back to Applications');

  test('Maps all seven history fields and all statuses distinctly', () {
    final initial = ApplicationHistoryEvent(historyRow('initial'));
    expect(initial.id, 'initial');
    expect(initial.previousStatus, isNull);
    expect(initial.newStatus, MyApplicationStatus.submitted);
    expect(initial.changedBy, 'seeker-a');
    expect(initial.changedByName, 'Applicant');
    expect(initial.note, isNull);
    expect(initial.changedAt, DateTime.parse('2026-11-04T10:11:37.58546Z'));
    for (final status in MyApplicationStatus.values) {
      final event = ApplicationHistoryEvent({
        ...historyRow('event', status: status.name),
        'previous_status': 'submitted',
        'note': 'Actual note',
      });
      expect(event.newStatus, status);
      expect(event.previousStatus, MyApplicationStatus.submitted);
      expect(event.note, 'Actual note');
    }
  });
  test(
    'Unknown applications never request history; no inferred events',
    () async {
      final repo = MyApplicationDetailsRepository(source, 'unowned');
      addTearDown(repo.dispose);
      await repo.load();
      expect(repo.application, isNull);
      expect(source.historyCalls, isEmpty);
      expect(repo.events, isEmpty);
    },
  );
  test('Account switch ignores previous account history and verifies new ownership', () async {
    final pending = Completer<List<Map<String, dynamic>>>();
    source.fetchHistory = (_) => pending.future;
    final repo = MyApplicationDetailsRepository(source, id);
    addTearDown(repo.dispose);
    final request = repo.load();
    await Future<void>.delayed(Duration.zero);
    expect(source.historyCalls, [id]);
    source.rows = [];
    source.switchAccount('seeker-b');
    pending.complete([historyRow('previous-account')]);
    await request;
    await Future<void>.delayed(Duration.zero);
    expect(repo.application, isNull);
    expect(repo.events, isEmpty);
    expect(source.historyCalls.length, 1);
  });
  test('Late responses after disposal cannot update detail state', () async {
    final pending = Completer<List<Map<String, dynamic>>>();
    source.fetchHistory = (_) => pending.future;
    final repo = MyApplicationDetailsRepository(source, id);
    final request = repo.load();
    await Future<void>.delayed(Duration.zero);
    repo.dispose();
    pending.complete([historyRow('late')]);
    await request;
    expect(repo.events, isEmpty);
  });

  Future<void> open(WidgetTester tester, {double scale = 1}) =>
      tester.pumpWidget(
        MaterialApp(
          theme: JobMateTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: MyApplicationDetailsPage(applicationId: id, source: source),
        ),
      );

  testWidgets('offer actions align in pairs and stack on small screens', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    source.rows = [applicationRow(id, status: 'offered')];
    tester.view.physicalSize = const Size(1440, 1050);
    await open(tester);
    await tester.pumpAndSettle();
    final accept = _button<FilledButton>('Accept Offer');
    final decline = _button<OutlinedButton>('Decline Offer');
    final job = _button<OutlinedButton>('View Job');
    final message = _button<OutlinedButton>('Message Employer');
    final withdraw = _button<OutlinedButton>('Withdraw Application');
    Rect rect(Finder button) => tester.getRect(button);
    expect(rect(accept).size, rect(decline).size);
    expect(rect(accept).size, rect(job).size);
    expect(rect(job).size, rect(message).size);
    expect(rect(accept).top, rect(decline).top);
    expect(rect(job).top, rect(message).top);
    expect(rect(accept).left, rect(job).left);
    expect(rect(decline).left, rect(message).left);
    expect(rect(withdraw).left, rect(job).left);
    expect(rect(withdraw).right, rect(message).right);
    expect(rect(withdraw).top, greaterThan(rect(job).bottom));
    tester.view.physicalSize = const Size(320, 1050);
    await open(tester, scale: 1.6);
    await tester.pumpAndSettle();
    expect(rect(decline).top, greaterThan(rect(accept).top));
    expect(rect(message).top, greaterThan(rect(job).top));
    expect(rect(withdraw).width, rect(job).width);
    expect(tester.takeException(), isNull);
  });

  testWidgets('foreground polling keeps the timeline and scroll position', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    source.historyRows = [for (var i = 0; i < 14; i++) historyRow('event-$i')];
    await open(tester);
    await tester.pumpAndSettle();
    final event = find.byKey(const ValueKey('event-7'));
    await tester.ensureVisible(event);
    await tester.pumpAndSettle();
    final position = tester.getTopLeft(event);
    final pending = Completer<List<Map<String, dynamic>>>();
    source.fetchHistory = (_) => pending.future;

    await tester.pump(const Duration(seconds: 15));
    expect(source.calls, 2);
    expect(source.historyCalls, [id, id]);
    expect(find.text('Loading status history…'), findsNothing);
    expect(tester.getTopLeft(event), position);
    await tester.pump(const Duration(seconds: 30));
    expect(source.calls, 2);
    expect(tester.getTopLeft(event), position);
    pending.complete(source.historyRows);
    await tester.pump();
    expect(tester.getTopLeft(event), position);

    source.fetchHistory = null;
    source.rows = [applicationRow(id, status: 'shortlisted')];
    source.historyRows = [
      ...source.historyRows,
      historyRow('changed', status: 'shortlisted'),
    ];
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(find.byKey(const ValueKey('changed')), findsOneWidget);
    expect(find.text('Shortlisted'), findsNWidgets(2));
    expect(tester.getTopLeft(event), position);
  });

  testWidgets(
    'polling pauses in the background and resumes with one schedule',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await open(tester);
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump(const Duration(seconds: 45));
      expect(source.calls, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(source.calls, 2);
      await tester.pump(const Duration(seconds: 15));
      expect(source.calls, 3);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
      expect(source.calls, 3);
    },
  );

  test(
    'quiet refresh retains transient failures and clears denied data',
    () async {
      final repo = MyApplicationDetailsRepository(source, id);
      addTearDown(repo.dispose);
      await repo.load();
      var notifications = 0;
      repo.addListener(() => notifications++);
      await repo.load(quietly: true);
      expect(notifications, 0);
      source.fetchHistory = (_) async => throw Exception('offline');
      await repo.load(quietly: true);
      expect(repo.events.single.id, 'initial');
      expect(repo.historyError, isNull);
      expect(notifications, 0);

      source.fetchHistory = (_) async => throw const PostgrestException(
        message: 'History access revoked',
        code: '42501',
      );
      await repo.load(quietly: true);
      expect(repo.events, isEmpty);
      expect(repo.historyError, isNotNull);
      expect(repo.application?.id, id);
      source.fetch = () async => throw const PostgrestException(
        message: 'Application access revoked',
        code: '42501',
      );
      await repo.load(quietly: true);
      expect(repo.application, isNull);
      expect(repo.error, isNotNull);
      expect(repo.events, isEmpty);
    },
  );

  test(
    'a pending revision never submits consent for a different offer',
    () async {
      const firstOfferId = '00000000-0000-4000-8000-000000000001';
      const revisedOfferId = '00000000-0000-4000-8000-000000000002';
      source.rows = [applicationRow(id, status: 'offered')];
      source.offer = {
        'offer_id': firstOfferId,
        'application_id': id,
        'offer_version': 1,
        'employment_type': 'part_time',
        'salary_period': 'hourly',
        'salary_min_sen': '1200',
        'salary_max_sen': '1400',
        'currency': 'MYR',
        'issued_by': '00000000-0000-4000-8000-000000000003',
        'issued_at': '2026-11-04T10:11:37.58546Z',
        'payment_basis_supported': true,
        'is_current': true,
        'is_accepted': false,
      };
      final repo = MyApplicationDetailsRepository(source, id);
      addTearDown(repo.dispose);
      await repo.load();
      final pending = Completer<Map<String, dynamic>?>();
      source.fetchOffer = (_) => pending.future;
      final poll = repo.load(quietly: true);
      await Future<void>.delayed(Duration.zero);
      expect(repo.compensationOffer?.offerId, firstOfferId);
      expect(repo.offerLoading, isFalse);
      final respond = repo.respond(repo.application!, 'accept_offer');
      expect(repo.responding, isTrue);
      expect(source.offerAcceptances, isEmpty);
      final revised = {
        ...source.offer!,
        'offer_id': revisedOfferId,
        'offer_version': 2,
        'salary_max_sen': '1600',
      };
      pending.complete(revised);
      await poll;
      await respond;
      expect(source.offerAcceptances, isEmpty);
      expect(source.responses, isEmpty);
      expect(repo.responseError, contains('offer changed'));
      expect(repo.compensationOffer?.version, 2);
      expect(repo.compensationOffer?.maximumSen, BigInt.from(1600));
      expect(source.offerReads, [id, id]);

      source.fetchOffer = null;
      source.offer = revised;
      source.sendOfferAcceptance = (_, _, _) async {
        source.rows = [applicationRow(id, status: 'hired')];
        source.offer = {...revised, 'is_accepted': true};
      };
      await repo.respond(repo.application!, 'accept_offer');
      expect(source.offerAcceptances, [(id, revisedOfferId, 2)]);
      expect(repo.application?.status, MyApplicationStatus.hired);
      expect(repo.compensationOffer?.isAccepted, isTrue);
    },
  );
  for (final width in [
    320.0,
    360.0,
    390.0,
    430.0,
    568.0,
    600.0,
    768.0,
    840.0,
    1024.0,
    1280.0,
    1440.0,
    1920.0,
  ]) {
    testWidgets('Real details show exactly the initial event at $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      source.rows = [
        {
          ...applicationRow(id),
          'cover_note': 'My submitted note',
          'resume_id': 'resume-id',
        },
      ];
      await open(tester, scale: width == 320 ? 1.6 : 1);
      await tester.pumpAndSettle();
      expect(find.text('Part-Time Cafe Crew'), findsOneWidget);
      expect(find.text('ABC Company'), findsOneWidget);
      expect(find.text('Resume attached'), findsOneWidget);
      expect(find.text('My submitted note'), findsOneWidget);
      final initialEvent = find.byKey(const ValueKey('initial'));
      expect(initialEvent, findsOneWidget);
      expect(
        find.descendant(of: initialEvent, matching: find.text('Applied')),
        findsOneWidget,
      );
      expect(find.text('Applied'), findsNWidgets(2));
      expect(find.text('Applicant'), findsOneWidget);
      expect(find.text('Interview'), findsNothing);
      expect(find.text('Withdraw'), findsNothing);
      expect(find.text('DEMO / PREVIEW'), findsNothing);
      expect(find.textContaining(id), findsNothing);
      expect(
        find.textContaining('application reference', findRichText: true),
        findsNothing,
      );
      expect(find.textContaining('Application ID'), findsNothing);
      expect(source.historyCalls, [id]);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('History loading, error/retry and empty states retain details', (
    tester,
  ) async {
    final pending = Completer<List<Map<String, dynamic>>>();
    source.fetchHistory = (_) => pending.future;
    await open(tester);
    await tester.pump();
    await tester.pump();
    expect(find.text('Loading status history…'), findsOneWidget);
    pending.completeError(StateError('Network failure'));
    await tester.pumpAndSettle();
    expect(find.text('Unable to load status history'), findsOneWidget);
    expect(find.text('Part-Time Cafe Crew'), findsOneWidget);
    source.fetchHistory = (_) async => [];
    await tester.ensureVisible(find.text('Retry history'));
    await tester.tap(find.text('Retry history'));
    await tester.pumpAndSettle();
    expect(find.text('No status history available.'), findsOneWidget);
    expect(find.text('No resume attached'), findsOneWidget);
    expect(find.text('Cover note'), findsNothing);
  });

  for (final (min, max, period, amount, periodLabel) in [
    ('1200', '1800', 'hourly', 'RM 12.00 – 18.00', 'Per hour'),
    (
      '9223372036854775807',
      '9223372036854775807',
      'daily',
      'RM 92233720368547758.07',
      'Per day',
    ),
    (null, '20000', 'daily', 'Up to RM 200.00', 'Per day'),
    ('1200', null, 'hourly', 'From RM 12.00', 'Per hour'),
  ]) {
    testWidgets('Shows recorded offer $amount and prioritizes actions', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      source.rows = [applicationRow(id, status: 'offered')];
      source.offer = {
        'offer_id': '00000000-0000-4000-8000-000000000001',
        'application_id': id,
        'offer_version': 3,
        'employment_type': 'part_time',
        'salary_period': period,
        'salary_min_sen': min,
        'salary_max_sen': max,
        'currency': 'MYR',
        'issued_by': '00000000-0000-4000-8000-000000000003',
        'issued_at': '2026-11-04T10:11:37.58546Z',
        'payment_basis_supported': true,
        'is_current': true,
        'is_accepted': false,
      };
      const actor = 'Northern Regional Hospitality Recruitment Coordinator';
      source.historyRows = [
        historyRow('initial'),
        historyRow('earlier', status: 'offered'),
        {...historyRow('latest', status: 'offered'), 'changed_by_name': actor},
      ];
      await open(tester, scale: 2);
      await tester.pumpAndSettle();
      for (final label in [amount, periodLabel, 'Issued on', actor]) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.textContaining('58546'), findsNothing);
      expect(find.text('Version 3'), findsNothing);
      final latest = find.byKey(const ValueKey('latest'));
      expect(
        find.descendant(of: latest, matching: find.text('Latest')),
        findsOneWidget,
      );
      expect(find.text('Latest'), findsOneWidget);
      final accept = _button<FilledButton>('Accept Offer');
      expect(tester.widget<FilledButton>(accept).onPressed, isNotNull);
      expect(_button<OutlinedButton>('Decline Offer'), findsOneWidget);
      expect(
        tester.getTopLeft(accept).dy,
        lessThan(tester.getTopLeft(find.text('Application timeline')).dy),
      );
      expect(tester.takeException(), isNull);
      if (period == 'hourly' && max != null) {
        source.sendOfferAcceptance = (_, _, _) async {
          source.rows = [applicationRow(id, status: 'hired')];
        };
        await tester.ensureVisible(accept);
        await tester.tap(accept);
        await tester.pumpAndSettle();
        expect(source.offerAcceptances, isEmpty);
        await tester.tap(find.text('Confirm Accept Offer'));
        await tester.pumpAndSettle();
        expect(source.offerAcceptances, [
          (id, '00000000-0000-4000-8000-000000000001', 3),
        ]);
        expect(find.text("You've been hired!"), findsOneWidget);
      }
    });
  }

  testWidgets('Hired details prioritize messaging and explain restrictions', (
    tester,
  ) async {
    source.rows = [applicationRow(id, status: 'hired')];
    await open(tester);
    await tester.pumpAndSettle();
    expect(find.text("You've been hired!"), findsOneWidget);
    expect(find.textContaining('any assigned shifts'), findsOneWidget);
    expect(
      find.textContaining('request engagement closure when eligible'),
      findsOneWidget,
    );
    expect(find.textContaining('legacy offer'), findsOneWidget);
    expect(find.text('Compensation offer'), findsNothing);
    final message = find.widgetWithText(FilledButton, 'Message Employer');
    final job = find.widgetWithText(OutlinedButton, 'View Job');
    expect(tester.getSize(message).width, tester.getSize(job).width);
    expect(tester.getTopLeft(message).dy, lessThan(tester.getTopLeft(job).dy));
    expect(
      tester
          .widget<ChatApplicationButton>(find.byType(ChatApplicationButton))
          .applicationId,
      id,
    );
    for (final action in ApplicationResponseAction.values) {
      expect(find.text(action.label), findsNothing);
    }
  });

  testWidgets(
    'Application details show loading, retry and unavailable states',
    (tester) async {
      final pending = Completer<List<Map<String, dynamic>>>();
      source.fetch = () => pending.future;
      await open(tester);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Application unavailable'), findsNothing);
      pending.completeError(StateError('Unavailable'));
      await tester.pumpAndSettle();
      expect(find.text('Unable to load application'), findsOneWidget);
      source.fetch = () async => [];
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Application unavailable'), findsOneWidget);
      expect(source.historyCalls, isEmpty);
    },
  );
  testWidgets(
    'List-to-details, View Job return refresh and Back work with real IDs',
    (tester) async {
      final module = Module2Repository(myApplicationsSource: source);
      addTearDown(module.dispose);
      String? openedJob;
      final router = GoRouter(
        initialLocation: '/applications',
        routes: [
          GoRoute(
            path: '/applications',
            builder: (_, _) => ApplicationsPage(repository: module),
          ),
          GoRoute(
            path: '/applications/:id',
            builder: (_, state) => ApplicationDetailsPage(
              applicationId: state.pathParameters['id']!,
              repository: module,
            ),
          ),
          GoRoute(
            path: '/jobs/:id',
            builder: (context, state) {
              openedJob = state.pathParameters['id'];
              return Scaffold(
                body: TextButton(
                  onPressed: () => context.pop(),
                  child: const Text('Return from job'),
                ),
              );
            },
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('View Application'));
      await tester.tap(find.text('View Application'));
      await tester.pumpAndSettle();
      expect(
        GoRouterState.of(tester.element(find.byType(MyApplicationDetailsPage)))
            .pathParameters['id'],
        id,
      );
      await tester.ensureVisible(find.text('View Job').last);
      await tester.tap(find.text('View Job').last);
      await tester.pumpAndSettle();
      expect(openedJob, 'real-job-id');
      source.historyRows = [
        historyRow('initial'),
        {
          ...historyRow('review', status: 'shortlisted'),
          'previous_status': 'submitted',
          'changed_by_name': 'Recruiter',
          'note': 'Review complete',
          'changed_at': '2026-11-05T01:00:00Z',
        },
      ];
      source.rows = [applicationRow(id, status: 'shortlisted')];
      await tester.tap(find.text('Return from job'));
      await tester.pumpAndSettle();
      expect(find.text('Review complete'), findsOneWidget);
      expect(find.text('Recruiter'), findsOneWidget);
      expect(source.historyCalls.length, 2);
      await tester.ensureVisible(back);
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/applications');
    },
  );
  testWidgets(
    'Direct route has safe return and logout clears visible details',
    (tester) async {
      final module = Module2Repository(myApplicationsSource: source);
      addTearDown(module.dispose);
      final router = GoRouter(
        initialLocation: '/applications/$id',
        routes: [
          GoRoute(
            path: '/applications',
            builder: (_, _) => ApplicationsPage(repository: module),
          ),
          GoRoute(
            path: '/applications/:id',
            builder: (_, state) => ApplicationDetailsPage(
              applicationId: state.pathParameters['id']!,
              repository: module,
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      source.switchAccount(null);
      await tester.pumpAndSettle();
      expect(find.text('Part-Time Cafe Crew'), findsNothing);
      expect(find.text('Applicant'), findsNothing);
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/applications');
    },
  );
}

const applicationId = '12345678-abcd-0123-abcd-123456789abc';

void _polishedDetailsTests() {
  for (final width in [320.0, 768.0, 1200.0]) {
    testWidgets('offered summary and history fit at $width', (tester) async {
      tester.view.physicalSize = Size(width, 1050);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final source = TestMyApplicationsSource()
        ..rows = [
          {
            ...applicationRow(applicationId, status: 'offered'),
            'job_title':
                'Senior Customer Service and Front of House Coordinator',
            'resume_id': 'resume',
          },
        ]
        ..historyRows = [
          historyRow('applied'),
          historyRow('shortlisted', status: 'shortlisted'),
          {
            ...historyRow('offered', status: 'offered'),
            'changed_by_name': 'Hiring Manager',
            'note': 'Please review the offer.',
          },
        ];
      addTearDown(source.changes.close);
      await tester.pumpWidget(
        MaterialApp(
          home: MyApplicationDetailsPage(
            applicationId: applicationId,
            source: source,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(_button<FilledButton>('Accept Offer'), findsOneWidget);
      expect(_button<OutlinedButton>('Decline Offer'), findsOneWidget);
      expect(
        find.ancestor(
          of: find.text('Withdraw Application'),
          matching: find.byWidgetPredicate(
            (widget) => widget is OutlinedButton,
          ),
        ),
        findsOneWidget,
      );
      expect(find.byType(ChatApplicationButton), findsOneWidget);
      expect(find.text('Resume attached'), findsOneWidget);
      expect(
        find.textContaining("You've received a job offer!"),
        findsOneWidget,
      );
      final first = find.byKey(const ValueKey('applied'));
      final last = find.byKey(const ValueKey('offered'));
      expect(tester.getTopLeft(first).dy, lessThan(tester.getTopLeft(last).dy));
      expect(find.text('Hiring Manager'), findsOneWidget);
      expect(find.text('Please review the offer.'), findsOneWidget);
      expect(find.textContaining(applicationId), findsNothing);
      expect(find.text('Application reference'), findsNothing);
      expect(find.textContaining('Application ID:'), findsNothing);
      expect(find.text('Copy ID'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'View Job returns to application and acceptance uses existing transition',
    (tester) async {
      final source = TestMyApplicationsSource()
        ..rows = [applicationRow(applicationId, status: 'offered')];
      source.sendResponse = (_, _) async {
        source.rows = [applicationRow(applicationId, status: 'hired')];
        return 'hired';
      };
      addTearDown(source.changes.close);
      final router = GoRouter(
        initialLocation: '/applications/$applicationId',
        routes: [
          GoRoute(
            path: '/applications',
            builder: (_, _) => const Text('Applications destination'),
          ),
          GoRoute(
            path: '/applications/:id',
            builder: (_, _) => MyApplicationDetailsPage(
              applicationId: applicationId,
              source: source,
            ),
          ),
          GoRoute(
            path: '/jobs/:jobId',
            builder: (_, state) =>
                Scaffold(body: Text('Job ${state.pathParameters['jobId']}')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('View Job'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('View Job'));
      await tester.pumpAndSettle();
      expect(find.text('Job real-job-id'), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Accept Offer'));
      await tester.pumpAndSettle();
      expect(source.responses, isEmpty);
      await tester.tap(find.text('Confirm Accept Offer'));
      await tester.pumpAndSettle();
      expect(source.responses.single, (applicationId, 'accept_offer'));
      expect(find.text('Hired'), findsOneWidget);
      for (final label in [
        'Accept Offer',
        'Decline Offer',
        'Withdraw Application',
      ]) {
        expect(find.text(label), findsNothing);
      }
      await tester.tap(
        (kIsWeb
            ? find.text('Back to Applications')
            : find.byTooltip('Back to Applications')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Applications destination'), findsOneWidget);
    },
  );
}
