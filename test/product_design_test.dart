import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:jobmate/features/auth/login_page.dart';
import 'package:jobmate/features/auth/sign_up_page.dart';
import 'package:jobmate/shared/navigation/app_routes.dart';
import 'package:jobmate/shared/theme/jobmate_theme.dart';
import 'package:jobmate/shared/widgets/app_workspace.dart';

double contrast(Color a, Color b) {
  final first = a.computeLuminance(), second = b.computeLuminance();
  return first > second
      ? (first + .05) / (second + .05)
      : (second + .05) / (first + .05);
}

void main() {
  test('working-day palette has readable essential text and action pairs', () {
    for (final pair in [
      (JobMateTheme.heading, JobMateTheme.surface),
      (JobMateTheme.secondary, JobMateTheme.surface),
      (JobMateTheme.body, JobMateTheme.surface),
      (JobMateTheme.onNavigation, JobMateTheme.navigation),
      (JobMateTheme.navigationMuted, JobMateTheme.navigation),
      (JobMateTheme.navigation, JobMateTheme.highlight),
      (Colors.white, JobMateTheme.darkTeal),
      (JobMateTheme.error, JobMateTheme.background),
      (JobMateTheme.warning, JobMateTheme.background),
      (JobMateTheme.information, JobMateTheme.background),
      (JobMateTheme.disabled, JobMateTheme.disabledSurface),
    ]) {
      expect(contrast(pair.$1, pair.$2), greaterThanOrEqualTo(4.5));
    }
    expect(
      contrast(JobMateTheme.border, JobMateTheme.surface),
      greaterThanOrEqualTo(3),
    );
  });

  for (final scale in [1.6, 2.0]) {
    testWidgets(
      '320px navigation retains an Applications action at ${scale}x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        String? destination;
        await tester.pumpWidget(
          MaterialApp(
            theme: JobMateTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: AppWorkspace(
              title: 'Dashboard',
              path: AppRoutes.home,
              role: 'job_seeker',
              onNavigate: (path) => destination = path,
              child: const SizedBox(),
            ),
          ),
        );
        if (kIsWeb) {
          await tester.tap(find.byTooltip('Open navigation menu'));
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(ExpansionTile, 'Applications'));
          await tester.pumpAndSettle();
          final applications = find.widgetWithText(ListTile, 'My Applications');
          await tester.ensureVisible(applications);
          await tester.tap(applications);
        } else {
          final tab = find.byWidgetPredicate(
            (widget) =>
                widget is NavigationDestination &&
                widget.tooltip == 'Applications',
          );
          expect(tab, findsOneWidget);
          final label = tester.widget<NavigationDestination>(tab).label;
          final renderBox = tester.renderObject<RenderBox>(
            find.descendant(of: tab, matching: find.text(label)).first,
          );
          expect(renderBox.size.height, lessThan(20 * scale));
          await tester.tap(tab);
        }
        await tester.pumpAndSettle();
        expect(destination, AppRoutes.applications);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('public entry keeps registration and password recovery routes', (
    tester,
  ) async {
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const LoginPage()),
        GoRoute(path: AppRoutes.signUp, builder: (_, _) => const SignUpPage()),
        GoRoute(
          path: AppRoutes.forgotPassword,
          builder: (_, _) => const Scaffold(body: Text('Recovery route')),
        ),
        GoRoute(
          path: AppRoutes.terms,
          builder: (_, _) => const Scaffold(body: Text('Terms route')),
        ),
        GoRoute(
          path: AppRoutes.privacy,
          builder: (_, _) => const Scaffold(body: Text('Privacy route')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(theme: JobMateTheme.light(), routerConfig: router),
    );
    await tester.pumpAndSettle();
    final signUp = find.text("Don't have an account? Sign up");
    await tester.ensureVisible(signUp);
    await tester.tap(signUp);
    await tester.pumpAndSettle();
    expect(find.text('Create your account'), findsOneWidget);
    expect(find.text('Job Seeker'), findsOneWidget);
    expect(find.text('Employer'), findsOneWidget);
    router.go('/');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Forgot Password?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Forgot Password?'));
    await tester.pumpAndSettle();
    expect(find.text('Recovery route'), findsOneWidget);
  });

  testWidgets('sign-in draft survives resizing; validation remains usable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(theme: JobMateTheme.light(), home: const LoginPage()),
    );
    await tester.enterText(
      find.byType(TextField).first,
      'aina@example.invalid',
    );
    tester.view.physicalSize = const Size(320, 720);
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      'aina@example.invalid',
    );
    final signIn = find.widgetWithText(FilledButton, 'Sign In');
    await tester.ensureVisible(signIn);
    await tester.pumpAndSettle();
    await tester.tap(signIn);
    await tester.pumpAndSettle();
    expect(find.text('Please enter both email and password.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sign-in fields precede the product intro at 320px and 1.6x', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(theme: JobMateTheme.light(), home: const LoginPage()),
    );

    final field = find.byType(TextField).first;
    final intro = find.text('Good work starts\nwith the right people.');
    expect(field.hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(field).dy, lessThan(tester.getTopLeft(intro).dy));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'dark grouped navigation keeps existing destinations and readable text',
    (tester) async {
      String? selected;
      await tester.pumpWidget(
        MaterialApp(
          theme: JobMateTheme.light(),
          home: AppWorkspace(
            title: 'Dashboard',
            path: '/',
            role: 'job_seeker',
            onNavigate: (path) => selected = path,
            navigationGroups: const {
              'Workspace': [('/', 'Home', Icons.home_outlined)],
              'Work': [('/work-attendance', 'My Work Shifts', Icons.schedule)],
            },
            child: const SizedBox.shrink(),
          ),
        ),
      );
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Work'));
      await tester.pumpAndSettle();
      final tile = find.widgetWithText(ListTile, 'My Work Shifts');
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      expect(
        tester.widget<ListTile>(tile).textColor,
        JobMateTheme.onNavigation,
      );
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(selected, '/work-attendance');
    },
  );
}
