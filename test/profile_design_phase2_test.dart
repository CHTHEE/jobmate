import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jobmate/features/applications/module2_widgets.dart';
import 'package:jobmate/features/evaluations/radar_chart.dart';
import 'package:jobmate/features/profile/account_presentation.dart';
import 'package:jobmate/features/profile/profile_editor_dialog.dart';
import 'package:jobmate/shared/theme/jobmate_theme.dart';

Future<TextEditingController> openEditor(
  WidgetTester tester, {
  Future<bool> Function()? save,
  bool Function()? isDirty,
}) async {
  final controller = TextEditingController(text: 'Original');
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: JobMateTheme.light(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => moduleModal<bool>(
              context,
              ProfileEditorDialog(
                title: 'Edit profile',
                controllers: [controller],
                isDirty: isDirty,
                save: save ?? () async => true,
                fields: [TextField(controller: controller, autofocus: true)],
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  testWidgets('active account section controls height and keeps other drafts', (
    tester,
  ) async {
    var index = 0;
    late StateSetter change;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, setState) {
                change = setState;
                return AccountSectionStack(
                  index: index,
                  children: const [
                    SizedBox(height: 120, child: TextField()),
                    SizedBox(height: 700, child: Text('Long section')),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(AccountSectionStack)).height, 120);
    await tester.enterText(find.byType(TextField), 'Draft retained');
    change(() => index = 1);
    await tester.pump();
    expect(tester.getSize(find.byType(AccountSectionStack)).height, 700);
    expect(find.byType(TextField), findsNothing);
    change(() => index = 0);
    await tester.pump();
    expect(find.text('Draft retained'), findsOneWidget);
    expect(tester.getSize(find.byType(AccountSectionStack)).height, 120);
  });

  for (final exit in ['Cancel', 'Close', 'Escape', 'Back']) {
    testWidgets(
      '$exit protects dirty profile input and permits explicit discard',
      (tester) async {
        final controller = await openEditor(tester);
        await tester.enterText(find.byType(TextField), 'Changed');
        Future<void> leave() async {
          if (exit == 'Escape') {
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          } else if (exit == 'Back') {
            await tester.binding.handlePopRoute();
          } else if (exit == 'Close') {
            await tester.tap(find.byTooltip('Close'));
          } else {
            await tester.tap(find.text('Cancel'));
          }
          await tester.pumpAndSettle();
        }

        await leave();
        expect(find.text('Discard profile changes?'), findsOneWidget);
        await tester.tap(find.text('Keep editing'));
        await tester.pumpAndSettle();
        expect(controller.text, 'Changed');
        await leave();
        await tester.tap(find.text('Discard'));
        await tester.pumpAndSettle();
        expect(find.text('Edit profile'), findsNothing);
      },
    );
  }

  testWidgets('unchanged editor closes without a discard warning', (
    tester,
  ) async {
    await openEditor(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Discard profile changes?'), findsNothing);
    expect(find.text('Edit profile'), findsNothing);
  });

  testWidgets('selection or attachment changes participate in the guard', (
    tester,
  ) async {
    var selectionChanged = false;
    await openEditor(tester, isDirty: () => selectionChanged);
    selectionChanged = true;
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Discard profile changes?'), findsOneWidget);
  });

  testWidgets(
    'failed save retains input; in-flight save blocks repeats and exits',
    (tester) async {
      var saves = 0;
      var pending = Completer<bool>();
      final controller = await openEditor(
        tester,
        save: () {
          saves++;
          return pending.future;
        },
      );
      await tester.enterText(find.byType(TextField), 'Keep this draft');
      await tester.tap(find.text('Save'));
      await tester.pump();
      expect(saves, 1);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Cancel'))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (widget) => widget is IconButton && widget.tooltip == 'Close',
              ),
            )
            .onPressed,
        isNull,
      );
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.text('Discard profile changes?'), findsNothing);
      pending.complete(false);
      await tester.pumpAndSettle();
      expect(controller.text, 'Keep this draft');
      expect(
        find.textContaining('Your changes have not been saved'),
        findsOneWidget,
      );
      pending = Completer<bool>();
      await tester.tap(find.text('Save'));
      await tester.pump();
      expect(saves, 2);
      pending.complete(true);
      await tester.pumpAndSettle();
      expect(find.text('Edit profile'), findsNothing);
    },
  );

  testWidgets('save exception keeps editor open with error and draft', (
    tester,
  ) async {
    final controller = await openEditor(
      tester,
      save: () async => throw StateError('Offline'),
    );
    await tester.enterText(find.byType(TextField), 'Offline draft');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      find.text('Unable to save your changes. Your input is still here.'),
      findsOneWidget,
    );
    expect(controller.text, 'Offline draft');
  });

  for (final role in ['Job Seeker', 'Employer', 'Admin']) {
    testWidgets(
      '$role identity header works with large text on a narrow screen',
      (tester) async {
        tester.view.physicalSize = const Size(320, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            theme: JobMateTheme.light(),
            home: Scaffold(
              body: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(1.8)),
                child: SingleChildScrollView(
                  child: AccountIdentityHeader(
                    name: 'Aina Rahman',
                    email: 'aina@example.test',
                    role: role,
                    status: 'Active',
                  ),
                ),
              ),
            ),
          ),
        );
        expect(find.text(role), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'partial radar preserves missing values and full accessible names',
    (tester) async {
      const criteria = [
        RadarChartCriterion(
          id: 'communication',
          label: 'Communication',
          score: 4,
        ),
        RadarChartCriterion(
          id: 'responsibility',
          label: 'Responsibility',
          score: null,
          notObserved: true,
        ),
        RadarChartCriterion(
          id: 'professionalism',
          label: 'Professionalism',
          score: null,
        ),
      ];
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          theme: JobMateTheme.light(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 280,
                child: MediaQuery(
                  data: const MediaQueryData(
                    textScaler: TextScaler.linear(1.8),
                  ),
                  child: const SingleChildScrollView(
                    child: EvaluationRadarChart(criteria: criteria),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('radar-chart-3-regular')),
        findsOneWidget,
      );
      expect(find.text('2. Responsibility · Not Observed'), findsOneWidget);
      expect(find.text('3. Professionalism · Not rated'), findsOneWidget);
      expect(find.bySemanticsLabel('Soft skill radar chart'), findsOneWidget);
      expect(radarObservedEdges(criteria), isEmpty);
      expect(criteria.map((criterion) => criterion.score), [4, null, null]);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    },
  );
}
