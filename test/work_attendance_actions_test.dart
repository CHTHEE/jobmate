import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jobmate/features/disputes/dispute_gateway.dart';
import 'package:jobmate/features/disputes/dispute_page.dart';
import 'package:jobmate/features/disputes/dispute_presentation.dart';
import 'package:jobmate/features/disputes/dispute_submission_context.dart';
import 'package:jobmate/features/disputes/dispute_submit_dialog.dart';
import 'package:jobmate/features/work_attendance/work_attendance_pages.dart';
import 'package:jobmate/features/work_attendance/work_attendance_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:jobmate/features/work_attendance/work_attendance_models.dart';

import 'work_attendance_repository_test.dart'
    show FakeSource, assignment, id, other;

// Widget binding blocks HTTP by default. Only this local-server contract test
// uses a real client, pointed exclusively at its ephemeral loopback mock.
class _LocalHttpOverrides extends HttpOverrides {}

void main() {
  group('contextual work dispute presentation', () {
    testWidgets('mobile details refresh to the recorded rejected outcome', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = _DisputeSubmitGateway();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDisputeDetailsModal(
                  context,
                  disputeId: id,
                  gateway: gateway,
                  role: 'employer',
                ),
                child: const Text('View case'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('View case'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('dispute-progress-submitted-current')),
        findsOneWidget,
      );
      expect(find.text('No evidence submitted.'), findsOneWidget);
      gateway.attachments = [
        {
          'original_name': 'attendance.pdf',
          'mime_type': 'application/pdf',
          'size_bytes': 100,
          'storage_path': 'private/internal-path',
          'submitted_at': '2026-11-26T10:35:00Z',
        },
      ];
      gateway.caseHistory = [
        {
          'action': 'reject',
          'new_status': 'rejected',
          'note': 'Reviewed the attendance record.',
          'created_at': '2026-11-26T10:35:00Z',
        },
      ];
      gateway.status = 'rejected';
      await tester.pump(const Duration(seconds: 20));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('dispute-progress-rejected-rejected')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('dispute-progress-under-review-pending')),
        findsOneWidget,
      );
      expect(find.text('attendance.pdf'), findsOneWidget);
      expect(find.textContaining('private/internal-path'), findsNothing);
      await tester.scrollUntilVisible(find.text('Dispute rejected'), 200);
      expect(find.text('Reviewed the attendance record.'), findsOneWidget);
      expect(find.text('Dispute rejected - Rejected'), findsNothing);
      await tester.tap(find.byTooltip('Close dispute details'));
      await tester.pumpAndSettle();
      expect(find.text('Case progress'), findsNothing);
    });

    test('formats server timestamps in Malaysia time', () {
      expect(
        disputeDateTime('2026-11-26T10:35:00Z'),
        '26 Nov 2026, 6:35 PM MYT',
      );
    });

    testWidgets('partial progress does not invent an under-review event', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: DisputeProgress(
              status: 'resolved',
              history: [
                {'action': 'submitted'},
                {'action': 'resolve'},
              ],
            ),
          ),
        ),
      );
      expect(find.text('Submitted'), findsOneWidget);
      expect(find.text('Under review'), findsOneWidget);
      expect(find.text('Resolved'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('dispute-progress-under-review-pending')),
        findsOneWidget,
      );
    });

    testWidgets('context is fixed and repeated submit taps send once', (
      tester,
    ) async {
      final gateway = _DisputeSubmitGateway();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () => showDisputeSubmitDialog(
                  context,
                  gateway: gateway,
                  submissionContext: const DisputeSubmissionContext(
                    category: 'work',
                    relatedId: id,
                    jobTitle: 'Cafe assistant',
                    companyName: 'JobMate Cafe',
                    recordLabel: '26 Nov 2026, 6:35 PM MYT',
                  ),
                ),
                child: const Text('Report'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Report'));
      await tester.pumpAndSettle();
      expect(find.text('Cafe assistant'), findsOneWidget);
      expect(find.text('JobMate Cafe'), findsOneWidget);
      expect(find.text('Dispute type'), findsNothing);
      expect(find.text('Work assignment'), findsNothing);
      await tester.enterText(
        find.byType(TextField),
        'The recorded attendance does not match this shift.',
      );
      final submit = find.widgetWithText(FilledButton, 'Submit dispute');
      await tester.tap(submit);
      await tester.tap(submit, warnIfMissed: false);
      await tester.pump();
      expect(gateway.submitCalls, 1);
      expect(gateway.eligibleCalls, 0);
      expect(gateway.category, 'work');
      expect(gateway.relatedId, id);
      gateway.pending.complete('dispute-id');
      await tester.pumpAndSettle();
      expect(find.text('Submit dispute'), findsNothing);
    });
  });

  test(
    'RPC contract uses unavailable and explicit null coordinates; timestamp must be server UTC',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final requests = <(String, dynamic)>[];
      Object result = '2026-11-05T09:00:00+08:00';
      server.listen((request) async {
        requests.add((
          request.uri.path,
          jsonDecode(await utf8.decoder.bind(request).join()),
        ));
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(result));
        await request.response.close();
      });
      final client = SupabaseClient(
        'http://127.0.0.1:${server.port}',
        'test-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );
      addTearDown(() async {
        await client.dispose();
        await server.close(force: true);
      });
      final source = SupabaseWorkAttendanceSource(client);
      await expectLater(source.checkIn(id), throwsA(isA<AuthException>()));
      expect(requests, isEmpty);
      await client.auth.setInitialSession(
        jsonEncode({
          'access_token': 'test-token',
          'token_type': 'bearer',
          'user': {'id': id},
        }),
      );
      expect(await source.checkIn(id), DateTime.utc(2026, 11, 5, 1));
      expect(await source.checkOut(id), DateTime.utc(2026, 11, 5, 1));
      expect(requests.map((r) => r.$1), [
        '/rest/v1/rpc/check_in_work_assignment',
        '/rest/v1/rpc/check_out_work_assignment',
      ]);
      for (final request in requests) {
        expect(request.$2, {
          'p_assignment_id': id,
          'p_location_status': 'unavailable',
          'p_latitude': null,
          'p_longitude': null,
        });
      }
      for (final invalid in [true, 'not a timestamp', '2026-11-05T09:00:00']) {
        result = invalid;
        await expectLater(source.checkIn(id), throwsFormatException);
      }
    }, _LocalHttpOverrides()),
  );

  group('repository attendance actions', () {
    late FakeSource source;
    late WorkAttendanceRepository repo;
    setUp(() {
      source = FakeSource();
      repo = WorkAttendanceRepository(source);
    });
    tearDown(() async {
      repo.dispose();
      await source.changes.close();
    });

    test('success blocks duplicate taps and waits for authoritative refresh without optimism', () async {
      await repo.loadWorkerAssignments();
      final pending = Completer<DateTime>();
      source.onCheckIn = (assignmentId) {
        expect(assignmentId, id);
        return pending.future;
      };
      final operation = repo.checkIn(id);
      await repo.checkIn(id);
      await repo.checkOut(id);
      expect(source.checkIns, 1);
      expect(source.checkOuts, 0);
      expect(repo.acting, isTrue);
      expect(repo.worker.rows.single.checkInAt, isNull);
      final refreshed = Completer<List<Map<String, dynamic>>>();
      source.workerRead = () => refreshed.future;
      pending.complete(DateTime.utc(2026, 11, 5, 1));
      await Future<void>.delayed(Duration.zero);
      expect(repo.acting, isTrue);
      expect(repo.actionMessage, isNull);
      refreshed.complete([
        assignment()
          ..['assignment_status'] = 'active'
          ..['check_in_at'] = '2026-11-05T02:00:00Z',
      ]);
      await operation;
      expect(repo.acting, isFalse);
      expect(repo.worker.rows.single.checkInAt, DateTime.utc(2026, 11, 5, 2));
      expect(repo.actionMessage, 'You’re checked in!');
      source.workerRead = () async => [
        assignment()
          ..['assignment_status'] = 'awaiting_verification'
          ..['check_in_at'] = '2026-11-05T02:00:00Z'
          ..['check_out_at'] = '2026-11-05T09:00:00Z',
      ];
      await repo.checkOut(id);
      expect(source.checkOuts, 1);
      expect(repo.worker.rows.single.checkOutAt, DateTime.utc(2026, 11, 5, 9));
      expect(repo.actionMessage, 'You’re checked out!');
    });

    test('server rejection, auth expiry and network uncertainty reconcile without resubmitting', () async {
      for (final (failure, message) in <(Object, String)>[
        (
          const PostgrestException(
            message: 'Check-in is outside the allowed shift window.',
            code: 'P0001',
          ),
          'Check-in is outside the allowed shift window.',
        ),
        (
          const PostgrestException(
            message: 'You must be signed in.',
            code: 'P0001',
          ),
          'Your session has expired.',
        ),
        (const AuthException('expired'), 'Your session has expired.'),
        (const SocketException('offline'), 'Could not confirm'),
      ]) {
        source.onCheckIn = (_) async => throw failure;
        final before = source.calls;
        await repo.checkIn(id);
        expect(source.calls, before + 1);
        expect(repo.actionFailed, isTrue);
        expect(repo.actionMessage, contains(message));
        expect(repo.acting, isFalse);
        expect(repo.worker.rows.single.checkInAt, isNull);
      }
    });

    test(
      'success with failed refresh reports uncertainty without invented state',
      () async {
        source.workerRead = () async => throw const SocketException('offline');
        await repo.checkIn(id);
        expect(repo.actionFailed, isTrue);
        expect(repo.actionMessage, contains('list could not be refreshed'));
        expect(repo.worker.rows, isEmpty);
      },
    );

    for (final fail in [false, true]) {
      test(
        'account switch suppresses old action completion/error ($fail)',
        () async {
          final pending = Completer<DateTime>();
          source.onCheckIn = (_) => pending.future;
          final operation = repo.checkIn(id);
          source.switchAccount(other);
          await repo.loadWorkerAssignments();
          if (fail) {
            pending.completeError(const SocketException('old'));
          } else {
            pending.complete(DateTime.utc(2026));
          }
          await operation;
          expect(repo.actionMessage, isNull);
          expect(repo.acting, isFalse);
          expect(source.calls, 1);
          source.switchAccount(null);
          await repo.checkOut(id);
          expect(source.checkOuts, 0);
        },
      );
    }

    test('new authoritative refresh supersedes older list', () async {
      final older = Completer<List<Map<String, dynamic>>>();
      source.workerRead = () => older.future;
      final load = repo.loadWorkerAssignments();
      source.workerRead = () async => [
        assignment()..['check_in_at'] = '2026-11-05T01:00:00Z',
      ];
      await repo.checkIn(id);
      older.complete([assignment()]);
      await load;
      expect(repo.worker.rows.single.checkInAt, isNotNull);
    });
  });

  group('worker action widgets', () {
    late FakeSource source;
    late WorkAttendanceRepository repo;
    setUp(() {
      source = FakeSource();
      repo = WorkAttendanceRepository(source);
    });
    tearDown(() async {
      repo.dispose();
      await source.changes.close();
    });
    Future<void> tapAction(WidgetTester tester, String text) async {
      await tester.ensureVisible(find.text(text));
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    Future<void> show(
      WidgetTester tester, {
      WorkAttendanceLocation? location,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: WorkAttendancePage(
            repository: repo,
            captureLocation: () async =>
                location ?? const WorkAttendanceLocation.unavailable(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tapAction(tester, 'Show application shifts');
    }

    testWidgets('GPS fallback and cancellation never submit attendance', (
      tester,
    ) async {
      await show(tester);
      await tapAction(tester, 'Check in');
      expect(
        find.textContaining('Your device location is unavailable.'),
        findsOneWidget,
      );
      expect(find.text('Retry GPS'), findsOneWidget);
      expect(find.text('Continue without GPS'), findsOneWidget);
      expect(source.checkIns, 0);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(source.checkIns, 0);
    });

    testWidgets('checkout is red and cancellation stops before GPS capture', (
      tester,
    ) async {
      source.workerRead = () async => [
        assignment()
          ..['assignment_status'] = 'active'
          ..['check_in_at'] = '2026-11-05T02:10:00Z',
      ];
      await show(tester);
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Check out'),
      );
      final context = tester.element(
        find.widgetWithText(FilledButton, 'Check out'),
      );
      expect(
        button.style!.backgroundColor!.resolve({}),
        Theme.of(context).colorScheme.error,
      );
      await tapAction(tester, 'Check out');
      expect(find.text('Confirm Check-Out?'), findsOneWidget);
      expect(
        find.text(
          'Once you check out, you cannot check in again for this shift.',
        ),
        findsOneWidget,
      );
      await tapAction(tester, 'Cancel');
      expect(find.text('Continue without GPS'), findsNothing);
      expect(source.checkOuts, 0);
    });

    testWidgets(
      'confirmed action locks duplicates and displays only refreshed server timestamps',
      (tester) async {
        await show(tester);
        final pending = Completer<DateTime>();
        source.onCheckIn = (_) => pending.future;
        await tapAction(tester, 'Check in');
        await tester.tap(
          find.widgetWithText(FilledButton, 'Continue without GPS'),
        );
        await tester.pump();
        expect(source.checkIns, 1);
        expect(find.text('Device-recorded · MYT'), findsNothing);
        final button = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Check in'),
        );
        expect(button.onPressed, isNull);
        source.workerRead = () async => [
          assignment()
            ..['assignment_status'] = 'active'
            ..['check_in_at'] = '2026-11-05T02:10:00Z',
        ];
        pending.complete(DateTime.utc(2026, 11, 5, 1));
        await tester.pumpAndSettle();
        expect(find.text('10:10 AM'), findsOneWidget);
        expect(find.text('Checked in successfully!'), findsOneWidget);
        await tapAction(tester, 'Check out');
        await tapAction(tester, 'Confirm Check-Out');
        source.workerRead = () async => [
          assignment()
            ..['assignment_status'] = 'awaiting_verification'
            ..['check_in_at'] = '2026-11-05T02:10:00Z'
            ..['check_out_at'] = '2026-11-05T09:00:00Z',
        ];
        await tester.tap(
          find.widgetWithText(FilledButton, 'Continue without GPS'),
        );
        await tester.pumpAndSettle();
        expect(source.checkOuts, 1);
        expect(find.text('5:00 PM'), findsOneWidget);
      },
    );

    testWidgets(
      'rejection is shown without a success timestamp or local time-window gate',
      (tester) async {
        source.workerRead = () async => [
          assignment()
            ..['scheduled_start'] = '2099-01-01T00:00:00Z'
            ..['scheduled_end'] = '2099-01-01T08:00:00Z',
        ];
        source.onCheckIn = (_) async => throw const PostgrestException(
          message: 'Check-in is outside the allowed shift window.',
          code: 'P0001',
        );
        await show(tester);
        await tapAction(tester, 'Check in');
        await tester.tap(
          find.widgetWithText(FilledButton, 'Continue without GPS'),
        );
        await tester.pumpAndSettle();
        expect(source.checkIns, 1);
        expect(
          find.text('Check-in is outside the allowed shift window.'),
          findsOneWidget,
        );
        expect(find.text('Device-recorded · MYT'), findsNothing);
        expect(find.text('Check-in unavailable'), findsOneWidget);
        expect(find.textContaining('not available yet'), findsNothing);
        expect(find.byType(AlertDialog), findsOneWidget);
        await tapAction(tester, 'Close');
        expect(find.byType(AlertDialog), findsNothing);
        expect(
          find.textContaining('Thu, 1 Jan 2099 · 8:00 AM'),
          findsOneWidget,
        );
      },
    );

    for (final (failure, title) in <(Object, String)>[
      (const AuthException('expired'), 'Sign in required'),
      (
        const PostgrestException(message: 'Denied', code: '42501'),
        'Attendance access denied',
      ),
      (
        const PostgrestException(message: 'private SQL details', code: 'P0001'),
        'Check-in not available',
      ),
      (const SocketException('offline'), 'Unable to confirm check-in'),
    ]) {
      testWidgets(
        'attendance failure $failure has one accessible dialog and no automatic retry',
        (tester) async {
          source.onCheckIn = (_) async => throw failure;
          await show(tester);
          await tapAction(tester, 'Check in');
          await tester.tap(
            find.widgetWithText(FilledButton, 'Continue without GPS'),
          );
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsOneWidget);
          expect(find.text(title), findsOneWidget);
          expect(find.textContaining('private SQL details'), findsNothing);
          expect(repo.actionFailure, same(failure));
          expect(source.checkIns, 1);
          await tapAction(tester, 'Close');
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsNothing);
          expect(source.checkIns, 1);
          source.switchAccount(other);
          expect(repo.actionFailure, isNull);
        },
      );
    }

    testWidgets(
      'GPS captured before outside-window rejection still shows actual schedule without a success',
      (tester) async {
        source.onCheckIn = (_) async => throw const PostgrestException(
          message: 'Check-in is outside the allowed shift window.',
          code: 'P0001',
        );
        await show(
          tester,
          location: WorkAttendanceLocation.granted(
            latitude: 3.139,
            longitude: 101.687,
          ),
        );
        await tapAction(tester, 'Check in');
        // The location confirmation remains the only point that dispatches.
        final confirm = find.widgetWithText(FilledButton, 'Confirm check-in');
        await tester.tap(confirm);
        await tester.pumpAndSettle();
        expect(find.text('Check-in unavailable'), findsOneWidget);
        await tapAction(tester, 'Close');
        expect(
          find.textContaining('Thu, 5 Nov 2026 · 9:00 AM'),
          findsOneWidget,
        );
        expect(find.text('Checked in successfully!'), findsNothing);
        expect(source.checkIns, 1);
      },
    );

    testWidgets(
      'accepted attendance with failed refresh requests review rather than another submission',
      (tester) async {
        source.onCheckIn = (_) async {
          source.workerRead = () async =>
              throw const SocketException('offline');
          return DateTime.utc(2026, 11, 5, 1);
        };
        await show(tester);
        await tapAction(tester, 'Check in');
        await tester.tap(
          find.widgetWithText(FilledButton, 'Continue without GPS'),
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining(
            'request was accepted, but the list could not refresh',
          ),
          findsOneWidget,
        );
        expect(find.text('Checked in successfully!'), findsNothing);
        expect(source.checkIns, 1);
      },
    );

    testWidgets(
      'account switch during confirmation cannot submit for another account',
      (tester) async {
        await show(tester);
        await tapAction(tester, 'Check in');
        source.switchAccount(other);
        await tester.pumpAndSettle();
        expect(find.textContaining('Your account changed.'), findsOneWidget);
        expect(
          find.widgetWithText(FilledButton, 'Continue without GPS'),
          findsNothing,
        );
        expect(find.widgetWithText(TextButton, 'Retry GPS'), findsNothing);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(source.checkIns, 0);
      },
    );

    testWidgets('account switch during request suppresses stale feedback', (
      tester,
    ) async {
      await show(tester);
      final pending = Completer<DateTime>();
      source.onCheckIn = (_) => pending.future;
      await tapAction(tester, 'Check in');
      await tester.tap(
        find.widgetWithText(FilledButton, 'Continue without GPS'),
      );
      await tester.pump();
      source.workerRead = () async => [];
      source.switchAccount(other);
      pending.completeError(const SocketException('old account'));
      await tester.pumpAndSettle();
      expect(find.text('No work shifts scheduled yet'), findsOneWidget);
      expect(find.textContaining('Could not confirm'), findsNothing);
      expect(find.textContaining('recorded by the server'), findsNothing);
    });
  });
}

class _DisputeSubmitGateway implements DisputeGateway {
  final pending = Completer<String>();
  int submitCalls = 0;
  int eligibleCalls = 0;
  String? category, relatedId;
  String status = 'open';
  List<Map<String, dynamic>> attachments = [];
  List<Map<String, dynamic>> caseHistory = [];

  @override
  Future<Map<String, dynamic>> details(String id, bool admin) async => {
    'dispute_id': id,
    'category': 'work',
    'status': status,
    'description': 'Attendance dispute.',
    'created_at': '2026-11-26T10:35:00Z',
  };

  @override
  Future<List<Map<String, dynamic>>> history(String id, bool admin) async =>
      caseHistory;

  @override
  Future<List<Map<String, dynamic>>> evidence(String id, bool admin) async =>
      attachments;

  @override
  Future<List<Map<String, dynamic>>> evidenceHistory(
    String id,
    bool admin,
  ) async => [];

  @override
  Future<List<Map<String, dynamic>>> eligible(
    String category, {
    required int limit,
    required int offset,
  }) async {
    eligibleCalls++;
    return const [];
  }

  @override
  Future<String> submit(String category, String relatedId, String description) {
    submitCalls++;
    this.category = category;
    this.relatedId = relatedId;
    return pending.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
