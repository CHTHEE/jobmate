import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:jobmate/features/applications/browse_job_card.dart';
import 'package:jobmate/features/applications/module2_repository.dart';
import 'package:jobmate/features/location/nearby_job_results.dart';
import 'package:jobmate/features/location/nearby_jobs_page.dart';
import 'package:jobmate/features/location/nearby_map_geometry.dart';
import 'package:jobmate/shared/navigation/app_routes.dart';
import 'package:jobmate/shared/theme/jobmate_theme.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures/my_applications_source.dart';
import 'fixtures/published_jobs_source.dart';
import 'nearby_jobs_list_test.dart' show origin, posting;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await (FontLoader(
      'Outfit',
    )..addFont(rootBundle.load('assets/fonts/Outfit-Variable.ttf'))).load();
    var directory = File(Platform.resolvedExecutable).parent;
    for (var depth = 0; depth < 9; depth++) {
      final font = File(
        '${directory.path}/artifacts/material_fonts/materialicons-regular.otf',
      );
      if (await font.exists()) {
        await (FontLoader('MaterialIcons')..addFont(
              Future.value(ByteData.sublistView(await font.readAsBytes())),
            ))
            .load();
        break;
      }
      directory = directory.parent;
    }
  });

  for (final (label, size, scale) in [
    ('desktop', const Size(1440, 1000), 1.0),
    ('mobile', const Size(390, 844), 1.0),
    ('tablet-large-text', const Size(840, 900), 2.0),
    ('short-desktop', const Size(1180, 460), 1.0),
    ('short-mobile', const Size(320, 390), 2.0),
  ]) {
    testWidgets('Nearby preview stays visible in a $label viewport', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final source = TestPublishedJobsSource()
        ..rows = [
          {
            ...posting(
              'Regional customer support and retail operations coordinator',
              3.151,
            ),
            'company_name': 'Meranti Retail and Community Services',
            'location':
                'Mid Valley and surrounding neighbourhoods, Kuala Lumpur',
            'salary_visible': true,
            'salary_min': 3100,
            'salary_max': 4200,
            'salary_period': 'monthly',
            'application_deadline': '2099-12-31',
            'vacancies': 3,
          },
          {
            ...posting('Inventory assistant', 3.16, type: 'part_time'),
            'company_name': 'Taman Retail',
            'location': 'Bangsar',
            'application_deadline': '2099-12-31',
            'vacancies': 2,
          },
          {
            ...posting('Community event assistant', 3.17, type: 'temporary'),
            'company_name': 'Kota Events',
            'location': 'Brickfields',
            'application_deadline': '2099-12-31',
          },
        ];
      final applications = TestMyApplicationsSource();
      final repo = Module2Repository(
        publishedSource: source,
        myApplicationsSource: applications,
      );
      addTearDown(source.changes.close);
      addTearDown(applications.changes.close);
      addTearDown(repo.dispose);
      final router = GoRouter(
        initialLocation: AppRoutes.nearbyJobs,
        routes: nearbyJobsRoutes(
          page: NearbyJobsListPage(
            repository: repo.browse,
            checkAccess: () async => true,
            searchPlaces: (_) async => [
              (
                name: 'Mid Valley',
                address: 'Kuala Lumpur',
                coordinates: origin,
              ),
            ],
            mapBuilder: (_, _, _, results, select, list) =>
                _MapFixture(results: results, onSelect: select, onList: list),
          ),
        ),
      );
      addTearDown(router.dispose);
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp.router(
            routerConfig: router,
            debugShowCheckedModeBanner: false,
            theme: JobMateTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Future<void> capture(String screen) async {
        await tester.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 1);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File(
            'tmp/jobmate-nearby-refinement/screenshots/$screen.png',
          );
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      await tap(find.text('Choose a location'));
      await tester.enterText(find.byType(TextField), 'Mid Valley');
      await tap(find.text('Search'));
      await tap(find.widgetWithText(ListTile, 'Mid Valley'));
      if (label == 'desktop') {
        final cards = find.byType(BrowseJobCard);
        expect(
          tester.getSize(cards.at(0)).height,
          tester.getSize(cards.at(1)).height,
        );
        for (final finder in [
          find.byType(Divider),
          find.text('View Details'),
        ]) {
          final a = find.descendant(of: cards.at(0), matching: finder);
          final b = find.descendant(of: cards.at(1), matching: finder);
          expect(tester.getTopLeft(a).dy, tester.getTopLeft(b).dy);
        }
        await capture('desktop-list');
      }
      await tap(find.text('Map'));
      await tap(find.byKey(const ValueKey('fixture-marker-0')));
      final dock = find.byKey(
        const ValueKey(
          'nearby-preview-Regional customer support and retail operations coordinator',
        ),
      );
      expect(dock, findsOneWidget);
      expect(tester.getRect(dock).bottom, lessThan(size.height));
      expect(
        find.descendant(of: dock, matching: find.text('View Details')),
        findsOneWidget,
      );
      expect(find.textContaining('0.1 km'), findsOneWidget);
      expect(tester.takeException(), isNull);
      if (label.startsWith('short-')) {
        final details = find.descendant(
          of: dock,
          matching: find.text('View Details'),
        );
        expect(details.hitTestable(), findsOneWidget);
        expect(
          find.byTooltip('Dismiss job preview').hitTestable(),
          findsOneWidget,
        );
        final company = find.descendant(
          of: dock,
          matching: find.text('Meranti Retail and Community Services'),
        );
        final content = find.descendant(
          of: dock,
          matching: find.byType(Scrollable),
        );
        final bookmark = find.byTooltip('Save job (this session)');
        final dismiss = find.byTooltip('Dismiss job preview');
        final bounds = tester.getRect(dock);
        expect(bookmark.hitTestable(), findsOneWidget);
        if (label == 'short-mobile') {
          final position = tester.state<ScrollableState>(content).position;
          final before = position.pixels;
          await tester.drag(content, const Offset(0, -70));
          await tester.pumpAndSettle();
          expect(position.pixels, greaterThan(before));
        }
        await tester.ensureVisible(company);
        await tester.pumpAndSettle();
        expect(company.hitTestable(), findsOneWidget);
        expect(tester.getRect(dock), bounds);
        final viewport = tester.getRect(content);
        final name = tester.getRect(company);
        expect(name.top, greaterThanOrEqualTo(viewport.top));
        expect(name.bottom, lessThanOrEqualTo(viewport.bottom));
        for (final label in [
          find.textContaining('0.1 km'),
          find.textContaining('RM 3,100'),
        ]) {
          final fact = find.descendant(of: dock, matching: label);
          await tester.ensureVisible(fact);
          await tester.pumpAndSettle();
          expect(fact.hitTestable(), findsOneWidget);
        }
        expect(tester.getRect(dock), bounds);
        for (final action in [details, bookmark, dismiss]) {
          expect(action.hitTestable(), findsOneWidget);
        }
        await tester.tap(bookmark);
        await tester.pumpAndSettle();
        expect(
          find.byTooltip('Unsave job (this session)').hitTestable(),
          findsOneWidget,
        );
        await tester.tap(dismiss);
        await tester.pumpAndSettle();
        expect(dock, findsNothing);
        expect(tester.takeException(), isNull);
      } else {
        await capture('$label-map-selected');
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}

class _MapFixture extends StatefulWidget {
  const _MapFixture({
    required this.results,
    required this.onSelect,
    required this.onList,
  });

  final List<NearbyJobResult> results;
  final ValueChanged<String> onSelect;
  final VoidCallback onList;

  @override
  State<_MapFixture> createState() => _MapFixtureState();
}

class _MapFixtureState extends State<_MapFixture> {
  String? selected;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        SizedBox(
          height: MediaQuery.sizeOf(context).width < 500 ? 280 : 400,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const CustomPaint(painter: _FixtureRoads()),
              const Align(
                alignment: Alignment(.03, .14),
                child: Icon(
                  Icons.radio_button_unchecked,
                  color: JobMateTheme.primary,
                  size: 34,
                ),
              ),
              for (final (index, result) in widget.results.indexed)
                Align(
                  alignment: [
                    const Alignment(-.45, -.15),
                    const Alignment(.48, -.44),
                    const Alignment(.55, .60),
                  ][index],
                  child: Builder(
                    builder: (context) {
                      final style = nearbyMarkerStyle(
                        result.job.text('employment_type'),
                      );
                      final color = Color(
                        int.parse(
                          style.color.replaceFirst('#', 'ff'),
                          radix: 16,
                        ),
                      );
                      return FilledButton(
                        key: ValueKey('fixture-marker-$index'),
                        style: FilledButton.styleFrom(
                          backgroundColor: color,
                          foregroundColor: Colors.white,
                          shape: const CircleBorder(),
                          side: BorderSide(
                            color: selected == result.job.id
                                ? JobMateTheme.navigation
                                : Colors.white,
                            width: selected == result.job.id ? 4 : 2,
                          ),
                        ),
                        onPressed: () {
                          setState(() => selected = result.job.id);
                          widget.onSelect(result.job.id);
                        },
                        child: Text(style.code),
                      );
                    },
                  ),
                ),
              const Positioned(
                left: 8,
                top: 8,
                child: Chip(label: Text('Synthetic map fixture')),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(8),
          child: Wrap(
            spacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final type in ['full_time', 'part_time', 'temporary'])
                Text(
                  '${nearbyMarkerStyle(type).code}: ${nearbyMarkerStyle(type).label}',
                ),
              TextButton(
                onPressed: widget.onList,
                child: const Text('View list'),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _FixtureRoads extends CustomPainter {
  const _FixtureRoads();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(const Color(0xFFECEBE1), BlendMode.src);
    final park = Paint()..color = const Color(0xFFD8E7D5);
    canvas.drawOval(
      Rect.fromLTWH(
        size.width * .04,
        size.height * .17,
        size.width * .19,
        size.height * .37,
      ),
      park,
    );
    canvas.drawOval(
      Rect.fromLTWH(
        size.width * .72,
        size.height * .54,
        size.width * .25,
        size.height * .38,
      ),
      park,
    );
    final road = Paint()
      ..color = Colors.white
      ..strokeWidth = 5;
    for (var i = -2; i < 8; i++) {
      final x = size.width * i / 6;
      canvas.drawLine(
        Offset(x, 0),
        Offset(x + size.width * .38, size.height),
        road,
      );
    }
    for (var i = 1; i < 6; i++) {
      final y = size.height * i / 6;
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y - size.height * .11),
        road,
      );
    }
    final river = Path()
      ..moveTo(-20, size.height * .66)
      ..cubicTo(
        size.width * .26,
        size.height * .66,
        size.width * .22,
        size.height * .27,
        size.width * .56,
        size.height * .38,
      )
      ..cubicTo(
        size.width * .74,
        size.height * .46,
        size.width * .85,
        size.height * .13,
        size.width + 20,
        size.height * .12,
      );
    canvas.drawPath(
      river,
      Paint()
        ..color = const Color(0xFFAAD3DC)
        ..strokeWidth = 12
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_FixtureRoads oldDelegate) => false;
}
