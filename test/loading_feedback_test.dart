import 'package:flutter_test/flutter_test.dart';
import 'package:jobmate/shared/theme/jobmate_theme.dart';
import 'package:jobmate/shared/widgets/design_primitives.dart';
import 'package:jobmate/shared/widgets/loading_feedback.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final size in [const Size(320, 640), const Size(1440, 900)]) {
    testWidgets('initial loading centers within the destination at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final semantics = tester.ensureSemantics();
      try {
        final desktop = size.width >= 840;
        await tester.pumpWidget(
          MaterialApp(
            theme: JobMateTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: true,
                textScaler: const TextScaler.linear(2),
              ),
              child: child!,
            ),
            home: Scaffold(
              appBar: AppBar(title: const Text('Workspace')),
              bottomNavigationBar: desktop ? null : const SizedBox(height: 80),
              body: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (desktop) const SizedBox(width: 240),
                  const Expanded(child: PageLoading(label: 'Loading jobs')),
                ],
              ),
            ),
          ),
        );
        final page = tester.getRect(find.byType(PageLoading));
        final spinner = find.byType(CircularProgressIndicator);
        final message = find.text('Loading jobs...');
        final indicator = tester.widget<CircularProgressIndicator>(spinner);
        expect(page.left, desktop ? 240 : 0);
        expect(page.top, tester.getBottomLeft(find.byType(AppBar)).dy);
        expect(page.bottom, size.height - (desktop ? 0 : 80));
        expect(tester.getSize(spinner), const Size.square(28));
        expect(indicator.color, JobMateTheme.darkTeal);
        expect(indicator.strokeWidth, 3);
        expect(indicator.value, isNotNull);
        expect(tester.getCenter(spinner).dx, page.center.dx);
        expect(tester.getCenter(message).dx, page.center.dx);
        expect(
          tester.getTopLeft(message).dy - tester.getBottomLeft(spinner).dy,
          16,
        );
        expect(
          (tester.getTopLeft(spinner).dy + tester.getBottomLeft(message).dy) /
              2,
          closeTo(page.center.dy, .1),
        );
        expect(find.bySemanticsLabel('Loading jobs'), findsOneWidget);
      } finally {
        semantics.dispose();
      }
    });
  }

  testWidgets('loading messages announce once and respect reduced motion', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    for (final width in [320.0, 1440.0]) {
      tester.view.physicalSize = Size(width, 900);
      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              disableAnimations: true,
              textScaler: TextScaler.linear(2),
            ),
            child: Scaffold(
              body: Column(
                children: [
                  LoadingStatus(label: 'Checking company access'),
                  WorkspaceLoadingRows(label: 'Loading job postings'),
                  LoadingProgress(label: 'Refreshing application status'),
                  FilledButton(
                    onPressed: null,
                    child: ActionButtonLabel(
                      label: 'Submitting',
                      loading: true,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Checking company access'), findsOneWidget);
      expect(find.bySemanticsLabel('Checking company access'), findsOneWidget);
      expect(find.bySemanticsLabel('Loading job postings'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Refreshing application status'),
        findsOneWidget,
      );
      expect(find.text('Submitting'), findsOneWidget);
      final spinners = tester.widgetList<CircularProgressIndicator>(
        find.byType(CircularProgressIndicator),
      );
      expect(spinners.map((spinner) => spinner.strokeWidth), [3, 2]);
      expect(spinners.every((spinner) => spinner.value != null), isTrue);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      expect(tester.takeException(), isNull);
    }
    semantics.dispose();
  });
}
