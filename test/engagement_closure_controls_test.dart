import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jobmate/shared/widgets/loading_feedback.dart';
import 'package:jobmate/features/work_attendance/engagement_closure_controls.dart';

import 'work_assignment_creation_dialog_test.dart'
    show FakeEngagementClosureGateway;

class _CountingGateway extends FakeEngagementClosureGateway {
  int closes = 0;
  @override
  Future<DateTime> close(String applicationId, String reason) async {
    closes++;
    return DateTime.utc(2026, 11, 10);
  }
}

Widget controls(
  EngagementClosureGateway gateway, {
  int refresh = 0,
  String application = 'fixture-application',
}) => MaterialApp(
  home: Scaffold(
    body: EngagementClosureControls(
      applicationId: application,
      worker: false,
      gateway: gateway,
      refreshToken: refresh,
    ),
  ),
);

void main() {
  testWidgets('closure status timeout ends loading and permits a fresh retry', (
    tester,
  ) async {
    final pending = Completer<Map<String, dynamic>>();
    final gateway = FakeEngagementClosureGateway()
      ..statusHandler = (_) => pending.future;
    await tester.pumpWidget(controls(gateway));
    expect(find.byType(LoadingProgress), findsOneWidget);
    await tester.pump(const Duration(seconds: 20));
    expect(find.byType(LoadingProgress), findsNothing);
    gateway.statusHandler = (_) async => {
      'closure_status': 'closed',
      'eligible': false,
    };
    await tester.tap(find.text('Refresh engagement status'));
    await tester.pumpAndSettle();
    pending.complete({'closure_status': 'open', 'eligible': true});
    await tester.pumpAndSettle();
    expect(find.text('Engagement status: Closed'), findsOneWidget);
  });
  testWidgets(
    'closure eligibility is separate from the open engagement status',
    (tester) async {
      final gateway = FakeEngagementClosureGateway();
      await tester.pumpWidget(controls(gateway));
      await tester.pumpAndSettle();
      expect(find.text('Engagement status: Open'), findsOneWidget);
      expect(find.text('Eligible for closure'), findsOneWidget);
      expect(find.text('Engagement status: Closed'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('ineligible worker closure action only explains requirements', (
    tester,
  ) async {
    final gateway = FakeEngagementClosureGateway()
      ..statusHandler = (_) async => {
        'closure_status': 'ineligible',
        'eligible': false,
        'eligibility_reason': 'At least one verified Shift is required.',
      };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EngagementClosureControls(
            applicationId: 'fixture-application',
            worker: true,
            gateway: gateway,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Request closure'), findsNothing);
    expect(find.text('Engagement status: Open'), findsOneWidget);
    expect(find.text('Eligible for closure'), findsNothing);
    await tester.tap(find.text('View closure requirements'));
    await tester.pumpAndSettle();
    expect(find.text('Closure requirements'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('context change while reason dialog is open prevents closure', (
    tester,
  ) async {
    final gateway = _CountingGateway();
    await tester.pumpWidget(controls(gateway, application: 'old'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close Engagement'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Fixture reason');
    await tester.pumpWidget(controls(gateway, application: 'new'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Close engagement'));
    await tester.pumpAndSettle();
    expect(gateway.closes, 0);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'failed refresh removes stale closure action and offers read retry',
    (tester) async {
      final gateway = FakeEngagementClosureGateway();
      await tester.pumpWidget(controls(gateway));
      await tester.pumpAndSettle();
      expect(find.text('Close Engagement'), findsOneWidget);
      gateway.statusHandler = (_) async => throw StateError('offline');
      await tester.pumpWidget(controls(gateway, refresh: 1));
      await tester.pumpAndSettle();
      expect(find.text('Close Engagement'), findsNothing);
      expect(find.text('Refresh engagement status'), findsOneWidget);
      gateway.statusHandler = null;
      await tester.tap(find.text('Refresh engagement status'));
      await tester.pumpAndSettle();
      expect(find.text('Close Engagement'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'late old-application status cannot overwrite current closure state',
    (tester) async {
      final pending = Completer<Map<String, dynamic>>();
      final gateway = FakeEngagementClosureGateway();
      gateway.statusHandler = (id) => id == 'old'
          ? pending.future
          : Future.value({'closure_status': 'closed', 'eligible': true});
      await tester.pumpWidget(controls(gateway, application: 'old'));
      await tester.pump();
      await tester.pumpWidget(controls(gateway, application: 'new'));
      await tester.pumpAndSettle();
      pending.complete({'closure_status': 'open', 'eligible': true});
      await tester.pumpAndSettle();
      expect(find.text('Engagement status: Closed'), findsOneWidget);
      expect(find.text('Close Engagement'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('updated gateway supplies the new authoritative status', (
    tester,
  ) async {
    final first = FakeEngagementClosureGateway();
    final second = FakeEngagementClosureGateway()
      ..statusHandler = (_) async => {
        'closure_status': 'closed',
        'eligible': true,
      };
    await tester.pumpWidget(controls(first));
    await tester.pumpAndSettle();
    await tester.pumpWidget(controls(second));
    await tester.pumpAndSettle();
    expect(find.text('Engagement status: Closed'), findsOneWidget);
    expect(find.text('Close Engagement'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
