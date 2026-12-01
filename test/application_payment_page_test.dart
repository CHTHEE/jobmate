import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jobmate/features/payments/application_payment_page.dart';
import 'package:jobmate/features/payments/application_payment_repository.dart';
import 'package:jobmate/features/payments/payment_feature_gate.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'fixtures/application_payment_fixture.dart';

class _Source implements ApplicationPaymentSource {
  String? actor = 'test-account';
  final changes = StreamController<String?>.broadcast();
  Map<String, dynamic> row = {...paymentRow};
  int reads = 0;
  int writes = 0;
  int? amount;
  bool? accepted;
  Object? failure;
  Completer<void>? pending;
  Future<List<ApplicationPaymentSummary>> Function()? onList;

  @override
  String? get userId => actor;
  @override
  Stream<String?> get accountChanges => changes.stream;
  @override
  Future<List<ApplicationPaymentSummary>> list() async {
    reads++;
    return onList != null
        ? await onList!()
        : [ApplicationPaymentSummary.fromJson(row)];
  }

  Future<void> write() async {
    writes++;
    if (failure != null) throw failure!;
    await pending?.future;
  }

  @override
  Future<void> propose(ApplicationPaymentSummary summary, int amountSen) async {
    amount = amountSen;
    await write();
    row.addAll(_proposal);
  }

  @override
  Future<void> respond(
    ApplicationPaymentSummary summary, {
    required bool accept,
  }) async {
    accepted = accept;
    await write();
    row['proposal_status'] = accept ? 'confirmed' : 'declined';
    row['confirmed_base_sen'] = accept ? 8000 : null;
  }

  @override
  Future<void> recordDemoPayment(
    ApplicationPaymentSummary summary,
    int bonusSen,
  ) async {
    amount = bonusSen;
    await write();
    row.addAll({
      'payment_id': '11111111-1111-4111-8111-111111111111',
      'payment_status': 'demo_recorded',
      'bonus_sen': bonusSen,
      'recorded_at': '2026-11-23T10:00:00Z',
    });
  }
}

const _proposal = {
  'proposal_id': '22222222-2222-4222-8222-222222222222',
  'proposal_version': 1,
  'proposed_base_sen': 8000,
  'proposal_status': 'pending',
};

Future<ApplicationPaymentRepository> _mount(
  WidgetTester tester,
  _Source source, {
  String role = 'employer',
  double width = 900,
}) async {
  tester.view.physicalSize = Size(width, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final repository = ApplicationPaymentRepository(source);
  addTearDown(repository.dispose);
  addTearDown(source.changes.close);
  await tester.pumpWidget(
    MaterialApp(
      home: ApplicationPaymentPage(
        role: role,
        applicationId: paymentRow['application_id'] as String,
        repository: repository,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repository;
}

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label));
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'overview summarizes settlements without exposing raw identifiers',
    (tester) async {
      final source = _Source();
      final repository = ApplicationPaymentRepository(source);
      addTearDown(repository.dispose);
      addTearDown(source.changes.close);
      await tester.pumpWidget(
        MaterialApp(
          home: ApplicationPaymentPage(
            role: 'employer',
            repository: repository,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Payment Overview'), findsOneWidget);
      expect(find.text('View Settlement'), findsOneWidget);
      expect(find.text('Ready for salary proposal'), findsOneWidget);
      expect(find.text(paymentRow['application_id'] as String), findsNothing);
      expect(find.text(paymentRow['offer_id'] as String), findsNothing);
      expect(find.text('About payment records'), findsNothing);
      expect(find.text('Developer details'), findsNothing);
    },
  );

  testWidgets('positive server hours remain payable with confirmed absence', (
    tester,
  ) async {
    final source = _Source()
      ..row.addAll({
        'payable_hours': 4,
        'calculated_min_sen': 8000,
        'calculated_max_sen': 10000,
      });
    await _mount(tester, source);
    expect(find.text('4 hours'), findsOneWidget);
    expect(find.text('MYR 80.00–MYR 100.00'), findsOneWidget);
    expect(find.text('Propose Final Base Salary'), findsOneWidget);
    expect(find.textContaining('Action unavailable:'), findsNothing);
    expect(source.writes, 0);
  });

  testWidgets('payable work uses a human-friendly duration', (tester) async {
    final source = _Source()
      ..row.addAll({
        'payable_hours': 1.333333,
        'calculated_min_sen': 8000,
        'calculated_max_sen': 10000,
      });
    await _mount(tester, source);
    expect(find.text('1 hour 20 minutes'), findsOneWidget);
    expect(find.textContaining('1.333333 hours'), findsNothing);
  });

  for (final width in [900.0, 1200.0]) {
    testWidgets('desktop progress is continuous at $width pixels', (
      tester,
    ) async {
      await _mount(tester, _Source(), width: width);
      const states = [
        'completed',
        'completed',
        'completed',
        'current',
        'pending',
        'pending',
      ];
      const labels = [
        'Offer Accepted',
        'Work Verified',
        'Engagement Closed',
        'Salary Proposed',
        'Worker Confirmed',
        'Payment Completed',
      ];
      for (var index = 0; index < states.length; index++) {
        final marker = find.byKey(
          ValueKey('payment-step-$index-${states[index]}'),
        );
        expect(marker, findsOneWidget);
        final markerRect = tester.getRect(marker);
        final labelRect = tester.getRect(find.text(labels[index]));
        expect(markerRect.width, closeTo(30, .000001));
        expect(markerRect.height, closeTo(30, .000001));
        expect(labelRect.center.dx, closeTo(markerRect.center.dx, .01));
      }
      for (var segment = 0; segment < 5; segment++) {
        final start = tester.getRect(
          find.byKey(ValueKey('payment-connector-$segment-start')),
        );
        final end = tester.getRect(
          find.byKey(ValueKey('payment-connector-$segment-end')),
        );
        final firstMarker = tester.getRect(
          find.byKey(ValueKey('payment-step-$segment-${states[segment]}')),
        );
        final nextMarker = tester.getRect(
          find.byKey(
            ValueKey('payment-step-${segment + 1}-${states[segment + 1]}'),
          ),
        );
        expect(start.left, closeTo(firstMarker.right, .01));
        expect(start.right, closeTo(end.left, .01));
        expect(end.right, closeTo(nextMarker.left, .01));
        expect(start.center.dy, closeTo(firstMarker.center.dy, .01));
        expect(end.center.dy, closeTo(nextMarker.center.dy, .01));
      }
      expect(
        find.byKey(const ValueKey('payment-connector-5-start')),
        findsNothing,
      );
    });
  }

  testWidgets('rejected proposal remains current instead of completed', (
    tester,
  ) async {
    final source = _Source()
      ..row.addAll({..._proposal, 'proposal_status': 'declined'});
    await _mount(tester, source, width: 1200);
    expect(
      find.byKey(const ValueKey('payment-step-3-current')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('payment-step-3-completed')),
      findsNothing,
    );
  });

  testWidgets('narrow progress retains the vertical timeline', (tester) async {
    await _mount(tester, _Source(), width: 500);
    expect(
      find.byKey(const ValueKey('payment-vertical-connector-0')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('payment-connector-0-start')),
      findsNothing,
    );
  });

  testWidgets('settlement refreshes silently without a manual control', (
    tester,
  ) async {
    final source = _Source();
    await _mount(tester, source);
    expect(find.text('Refresh settlement'), findsNothing);
    expect(source.reads, 1);
    source.row['job_title'] = 'Updated Job Title';
    await tester.pump(const Duration(seconds: 15));
    await tester.pumpAndSettle();
    expect(source.reads, 2);
    expect(find.text('Updated Job Title'), findsWidgets);
  });

  for (final reason in [
    'A completed verified Shift has no positive scheduled Attendance overlap. Review Attendance before settlement.',
    'Verified Attendance does not overlap the scheduled Shift time.',
  ]) {
    testWidgets('server blocks invalid or all-zero work: $reason', (
      tester,
    ) async {
      final source = _Source()
        ..row.addAll({
          'payable_hours': null,
          'calculated_min_sen': null,
          'calculated_max_sen': null,
          'blocking_reason': reason,
        });
      await _mount(tester, source);
      expect(find.text('Action unavailable: $reason'), findsOneWidget);
      expect(find.text('Propose Final Base Salary'), findsNothing);
      expect(find.text('Confirm exact MYR 80.00'), findsNothing);
      expect(find.text('Save Demo Payment — Simulated'), findsNothing);
      expect(source.writes, 0);
    });
  }

  testWidgets(
    'blocked evidence prevents confirmation but permits exact rejection',
    (tester) async {
      final source = _Source()
        ..row.addAll({
          ..._proposal,
          'blocking_reason': 'Related Dispute is unresolved.',
        });
      await _mount(tester, source, role: 'job_seeker');
      expect(find.text('Confirm exact MYR 80.00'), findsNothing);
      await _tap(tester, 'Reject proposal');
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(FilledButton, 'Reject proposal'),
        ),
      );
      await tester.pumpAndSettle();
      expect(source.accepted, isFalse);
      expect(source.writes, 1);
      expect(
        find.text('Rejected by Job Seeker; Employer may propose again'),
        findsOneWidget,
      );
      expect(find.text('Job Seeker confirmed base'), findsNothing);
      expect(find.text('Save Demo Payment — Simulated'), findsNothing);
    },
  );

  testWidgets(
    'server rejects stale confirmation without displaying confirmed state',
    (tester) async {
      final source = _Source()
        ..row.addAll(_proposal)
        ..failure = const PostgrestException(
          message: 'Stale proposal',
          code: '40001',
        );
      await _mount(tester, source, role: 'job_seeker');
      await _tap(tester, 'Confirm exact MYR 80.00');
      await _tap(tester, 'Confirm exact amount');
      expect(source.writes, 1);
      expect(find.text('Final Base Salary confirmed.'), findsNothing);
      expect(find.text('Job Seeker confirmed base'), findsNothing);
      expect(find.text('Retry'), findsOneWidget);
    },
  );

  testWidgets('pending write disables repeated actions until refreshed', (
    tester,
  ) async {
    final source = _Source()..pending = Completer<void>();
    await _mount(tester, source);
    await _tap(tester, 'Propose Final Base Salary');
    await tester.tap(find.text('Continue'));
    await tester.pump(const Duration(seconds: 1));
    expect(source.writes, 1);
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Propose Final Base Salary'),
    );
    expect(button.onPressed, isNull);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    source.pending!.complete();
    await tester.pumpAndSettle();
    expect(source.writes, 1);
    expect(find.text('Awaiting Job Seeker response'), findsOneWidget);
  });

  testWidgets('write succeeds but refresh fails shows a saved-state warning', (
    tester,
  ) async {
    final source = _Source();
    await _mount(tester, source);
    await _tap(tester, 'Propose Final Base Salary');
    source.onList = () => Future.error(Exception('offline'));
    await _tap(tester, 'Continue');
    expect(source.writes, 1);
    expect(find.textContaining('The change was saved, but'), findsOneWidget);
    expect(find.text('Final Base Salary proposal saved.'), findsNothing);
    expect(find.text('Propose Final Base Salary'), findsNothing);
    source.onList = null;
    await _tap(tester, 'Retry');
    expect(find.text('Awaiting Job Seeker response'), findsOneWidget);
    expect(source.writes, 1);
  });

  testWidgets('salary range validation stays inline and sends exact sen once', (
    tester,
  ) async {
    final source = _Source();
    await _mount(tester, source, width: 360);
    expect(find.text('Version 1 · Part-time · Hourly'), findsOneWidget);
    expect(find.text('3 hours 30 minutes'), findsOneWidget);
    await _tap(tester, 'Propose Final Base Salary');
    await tester.enterText(find.byType(TextField), '69.99');
    await _tap(tester, 'Continue');
    expect(
      find.text('Enter an amount within the allowed salary range.'),
      findsOneWidget,
    );
    expect(source.writes, 0);
    await tester.enterText(find.byType(TextField), '80.00');
    await _tap(tester, 'Continue');
    expect(source.amount, 8000);
    expect(source.writes, 1);
    expect(find.text('Awaiting Job Seeker response'), findsOneWidget);
    expect(find.text('Propose Final Base Salary'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'account switch clears an open salary dialog and prevents writes',
    (tester) async {
      final source = _Source();
      await _mount(tester, source);
      await _tap(tester, 'Propose Final Base Salary');
      source.actor = 'different-account';
      source.changes.add(source.actor);
      await tester.pumpAndSettle();
      expect(find.text('Session changed'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Continue'), findsNothing);
      await _tap(tester, 'Close');
      expect(source.writes, 0);
      expect(tester.takeException(), isNull);
    },
  );

  for (final accept in [true, false]) {
    testWidgets(
      'worker ${accept ? 'confirms' : 'rejects'} exact proposal and reloads',
      (tester) async {
        final source = _Source()..row.addAll(_proposal);
        await _mount(tester, source, role: 'job_seeker');
        expect(find.text('Propose Final Base Salary'), findsNothing);
        await _tap(
          tester,
          accept ? 'Confirm exact MYR 80.00' : 'Reject proposal',
        );
        expect(source.writes, 0);
        final confirmButton = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(
            FilledButton,
            accept ? 'Confirm exact amount' : 'Reject proposal',
          ),
        );
        await tester.tap(confirmButton);
        await tester.pumpAndSettle();
        expect(source.accepted, accept);
        expect(source.writes, 1);
        expect(
          find.text(
            accept
                ? 'Job Seeker confirmed base'
                : 'Rejected by Job Seeker; Employer may propose again',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'confirmed settlement uses the configured simulation entry point',
    (tester) async {
      final source = _Source()
        ..row.addAll({
          ..._proposal,
          'proposal_status': 'confirmed',
          'confirmed_base_sen': 8000,
        });
      await _mount(tester, source);
      if (paymentRecipientSimulationEnabled) {
        expect(find.text('Continue to payment'), findsOneWidget);
        expect(find.text('Record payment'), findsNothing);
        expect(source.writes, 0);
        return;
      }
      await _tap(tester, 'Record payment');
      await tester.enterText(find.byType(TextField), '5.50');
      await _tap(tester, 'Continue');
      expect(
        find.textContaining(
          'Confirmed base: MYR 80.00\nVoluntary bonus: MYR 5.50\nTotal: MYR 85.50',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          'No Billplz request, wage transfer or payout will occur.',
        ),
        findsOneWidget,
      );
      await _tap(tester, 'Record payment');
      expect(source.amount, 550);
      expect(source.writes, 1);
      expect(find.text('MYR 85.50'), findsOneWidget);
      expect(find.text('Completed'), findsOneWidget);
      expect(find.text('Record payment'), findsNothing);
      expect(find.textContaining('(local time)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('blocked evidence has a reason and no mutation buttons', (
    tester,
  ) async {
    final source = _Source()
      ..row['blocking_reason'] =
          'Close the Engagement after eligible work is complete.';
    await _mount(tester, source);
    expect(
      find.text(
        'Action unavailable: Close the Engagement after eligible work is complete.',
      ),
      findsOneWidget,
    );
    expect(find.text('Propose Final Base Salary'), findsNothing);
    expect(source.writes, 0);
  });

  testWidgets(
    'permission failure gives an authorization error and no success',
    (tester) async {
      final source = _Source()
        ..failure = const PostgrestException(
          message: 'private database detail',
          code: '42501',
        );
      await _mount(tester, source);
      await _tap(tester, 'Propose Final Base Salary');
      await _tap(tester, 'Continue');
      expect(
        find.text('This account is not authorized for that payment action.'),
        findsOneWidget,
      );
      expect(find.text('Final Base Salary proposal saved.'), findsNothing);
      expect(find.textContaining('private database detail'), findsNothing);
    },
  );

  testWidgets('loading error retry and empty state use the actual projection', (
    tester,
  ) async {
    final source = _Source();
    final pending = Completer<List<ApplicationPaymentSummary>>();
    source.onList = () => pending.future;
    tester.view.physicalSize = const Size(900, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = ApplicationPaymentRepository(source);
    addTearDown(repository.dispose);
    addTearDown(source.changes.close);
    await tester.pumpWidget(
      MaterialApp(
        home: ApplicationPaymentPage(role: 'employer', repository: repository),
      ),
    );
    expect(find.text('Loading payments...'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    pending.completeError(Exception('offline'));
    await tester.pumpAndSettle();
    expect(
      find.text('Unable to load Payment Handling. Please retry.'),
      findsOneWidget,
    );
    source.onList = () async => [];
    await _tap(tester, 'Retry');
    expect(
      find.textContaining('No hired Payment-supported Applications'),
      findsOneWidget,
    );
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });
}
