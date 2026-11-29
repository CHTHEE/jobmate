import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jobmate/features/applications/job_application_form.dart';
import 'package:jobmate/features/applications/module2_repository.dart';
import 'package:jobmate/features/applications/module2_widgets.dart';
import 'package:jobmate/shared/theme/jobmate_theme.dart';
import 'package:jobmate/shared/widgets/app_workspace.dart';
import 'package:jobmate/shared/widgets/responsive_layout.dart';

import 'fixtures/job_application_gateway.dart';

void main() {
  testWidgets(
    'card variants keep natural height unless the grid opts into equal rows',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: JobMateTheme.light(),
          home: const Scaffold(
            body: ResponsiveGrid(
              minItemWidth: 280,
              maxColumns: 2,
              children: [
                WorkspaceCard(
                  key: ValueKey('short-card'),
                  variant: WorkspaceCardVariant.summary,
                  child: SizedBox(height: 40),
                ),
                WorkspaceCard(
                  key: ValueKey('tall-card'),
                  variant: WorkspaceCardVariant.detail,
                  child: SizedBox(height: 120),
                ),
              ],
            ),
          ),
        ),
      );
      expect(
        tester.getSize(find.byKey(const ValueKey('short-card'))).height,
        lessThan(
          tester.getSize(find.byKey(const ValueKey('tall-card'))).height,
        ),
      );
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'essential text and action pairs meet the project contrast requirement',
    () {
      double contrast(Color a, Color b) {
        final first = a.computeLuminance(), second = b.computeLuminance();
        return first > second
            ? (first + .05) / (second + .05)
            : (second + .05) / (first + .05);
      }

      for (final pair in [
        (JobMateTheme.heading, JobMateTheme.surface),
        (JobMateTheme.secondary, JobMateTheme.surface),
        (JobMateTheme.body, JobMateTheme.background),
        (JobMateTheme.darkTeal, JobMateTheme.surface),
        (JobMateTheme.surface, JobMateTheme.teal800),
      ]) {
        expect(contrast(pair.$1, pair.$2), greaterThanOrEqualTo(4.5));
      }
    },
  );

  for (final width in [
    320.0,
    390.0,
    600.0,
    768.0,
    840.0,
    1024.0,
    1440.0,
    1920.0,
  ]) {
    testWidgets(
      'fluid and focused widths use workspace constraints at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        for (final policy in ContentWidth.values) {
          await tester.pumpWidget(
            MaterialApp(
              theme: JobMateTheme.light(),
              home: AppWorkspace(
                title: 'Fixture',
                path: '/job-postings',
                role: 'employer',
                showAccountMenu: false,
                child: WorkspaceContent(
                  widthPolicy: policy,
                  child: const SizedBox(
                    key: ValueKey('measured-content'),
                    height: 80,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final workspaceWidth =
              width - (kIsWeb && width >= 840 ? JobMateTheme.sidebarWidth : 0);
          final gutter = workspaceWidth < 600 ? 16 : 24;
          final available = workspaceWidth - 2 * gutter;
          expect(
            tester
                .getSize(find.byKey(const ValueKey('measured-content')))
                .width,
            closeTo(
              available < policy.maxWidth ? available : policy.maxWidth,
              .1,
            ),
          );
          expect(tester.takeException(), isNull);
        }
      },
    );
  }

  for (final scenario in [
    (const Size(1440, 900), 1.0, 0.0),
    (const Size(1024, 480), 1.0, 0.0),
    (const Size(390, 844), 1.6, 280.0),
    (const Size(568, 320), 1.6, 0.0),
  ]) {
    testWidgets('modal title and actions stay reachable at $scenario', (
      tester,
    ) async {
      tester.view.physicalSize = scenario.$1;
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = FakeViewPadding(bottom: scenario.$3);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      var applied = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: JobMateTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scenario.$2)),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => moduleModal<void>(
                  context,
                  ModalBody(
                    title: 'Review your application',
                    onClose: () => Navigator.of(context).pop(),
                    actions: [
                      FilledButton(
                        onPressed: () => applied = true,
                        child: const Text('Confirm application'),
                      ),
                    ],
                    children: [
                      for (var index = 0; index < 40; index++)
                        Text('Review detail $index'),
                    ],
                  ),
                ),
                child: const Text('Open fixture'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open fixture'));
      await tester.pumpAndSettle();
      final action = find.text('Confirm application');
      if (scenario.$1.height >= 480 && scenario.$3 == 0) {
        expect(action.hitTestable(), findsOneWidget);
        // Scroll the body: the footer and title must stay in place.
        final before = tester.getTopLeft(action);
        await tester.drag(find.text('Review detail 0'), const Offset(0, -200));
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(action), before);
        expect(
          find.text('Review your application').hitTestable(),
          findsOneWidget,
        );
      } else {
        await tester.ensureVisible(action);
        await tester.pumpAndSettle();
      }
      await tester.tap(action);
      expect(applied, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'new close control preserves the existing application dirty guard',
    (tester) async {
      final repository = Module2Repository();
      final gateway = TestApplicationGateway();
      addTearDown(repository.dispose);
      addTearDown(gateway.changes.close);
      await tester.pumpWidget(
        MaterialApp(
          theme: JobMateTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => moduleModal<void>(
                  context,
                  JobApplicationForm(
                    job: BrowseJob.published({
                      'job_id': 'fixture',
                      'title': 'Cafe crew',
                      'company_name': 'Fixture company',
                      'application_deadline': '2099-12-31',
                    }),
                    repository: repository,
                    gateway: gateway,
                  ),
                ),
                child: const Text('Open fixture'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open fixture'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField),
        'Keep this application note',
      );
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Discard application draft?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.text('Keep this application note'), findsOneWidget);
      expect(gateway.submissions, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
