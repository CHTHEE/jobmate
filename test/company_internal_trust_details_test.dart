import 'package:flutter_test/flutter_test.dart';
import 'package:jobmate/features/admin/admin_trust_eligibility_gateway.dart';
import 'package:jobmate/features/admin/company_internal_trust_details.dart';
import 'package:material_ui/material_ui.dart';

const _formula = 'company-trust-m-d-v2-shadow';

Future<void> _showDetails(
  WidgetTester tester, {
  required String state,
  num? score,
  num? coverage,
  List<AdminCompanyTrustAssessment> history = const [],
  VoidCallback? onRefresh,
  double scale = 1,
}) => tester.pumpWidget(
  MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: Scaffold(
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: CompanyInternalTrustDetails(
          trust: AdminCompanyTrustScore(
            companyId: 'company',
            state: state,
            availability: score == null ? 'unavailable' : 'available',
            trustScore: score,
            assessmentId: history.firstOrNull?.assessmentId,
            assessedAt: history.firstOrNull?.assessedAt,
            formulaVersion: _formula,
            factorScores: {
              'moderation': {
                'coverage_percent': coverage,
                'minimum_coverage_percent': 80,
                'terminal_reviewed_count': 4,
                'population_count': 5,
              },
              'dispute': {
                'matured_engagement_count': 3,
                'minimum_matured_engagements': 3,
                'coverage_complete': score != null,
                'pending_count': score == null ? 1 : 0,
                'unattributable_count': score == null ? 2 : 0,
              },
            },
          ),
          history: history,
          onRefresh: onRefresh,
        ),
      ),
    ),
  ),
);

void main() {
  for (final (score, label) in <(num?, String)>[
    (49.99, 'Excluded from aggregates'),
    (50.00, 'Eligible for aggregates'),
    (50.01, 'Eligible for aggregates'),
    (null, 'Retained eligibility'),
  ]) {
    testWidgets('shows V2 Trust eligibility for $score at 320 pixels', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 850));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await _showDetails(
        tester,
        state: score == null ? 'invalidated' : 'valid',
        score: score,
        coverage: 80,
      );
      await tester.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
      if (score == null) {
        expect(find.text('Invalidated'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('shows actual score and readiness at the eligibility boundary', (
    tester,
  ) async {
    var refreshes = 0;
    await _showDetails(
      tester,
      state: 'valid',
      score: 50,
      coverage: 80,
      onRefresh: () => refreshes++,
      history: [
        AdminCompanyTrustAssessment(
          companyId: 'company',
          assessmentId: 'latest',
          trustScore: 50,
          availability: 'available',
          state: 'valid',
          factorScores: const {},
          formulaVersion: _formula,
          reason: '[JobMate system] Evidence reassessment v1',
          assessedAt: DateTime.utc(2026, 11, 30),
        ),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text('Company Internal Trust V2'), findsOneWidget);
    expect(find.text('50.00 / 100'), findsOneWidget);
    expect(
      tester
          .widget<CircularProgressIndicator>(
            find.byType(CircularProgressIndicator),
          )
          .value,
      .5,
    );
    expect(find.text('80% coverage · 80% required'), findsOneWidget);
    expect(find.text('4 of 5 eligible jobs reviewed'), findsOneWidget);
    expect(find.text('3 closed · 3 required'), findsOneWidget);
    expect(find.textContaining('Automatic · Recorded'), findsOneWidget);
    expect(find.text('Eligible for aggregates'), findsOneWidget);
    await tester.tap(find.byTooltip('Refresh assessment status'));
    expect(refreshes, 1);
    final history = find.text('Assessment history (1)');
    await tester.ensureVisible(history);
    await tester.tap(history);
    await tester.pumpAndSettle();
    expect(find.textContaining('Automatic assessment'), findsOneWidget);
  });

  testWidgets(
    'keeps unavailable evidence neutral at narrow width and large text',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await _showDetails(
        tester,
        state: 'insufficient_matured_engagements',
        scale: 2,
      );
      await tester.pumpAndSettle();
      expect(find.text('N/A'), findsOneWidget);
      expect(find.text('Insufficient evidence'), findsOneWidget);
      expect(find.text('Coverage unavailable · 80% required'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('1 unresolved'), findsOneWidget);
      expect(
        find.text('2 could not be linked to an engagement'),
        findsOneWidget,
      );
      expect(find.text('Retained eligibility'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'labels retained pending scores separately from invalidated assessments',
    (tester) async {
      await _showDetails(
        tester,
        state: 'reassessment_pending',
        score: 49.99,
        coverage: 80,
      );
      await tester.pumpAndSettle();
      expect(find.text('Reassessment pending'), findsOneWidget);
      expect(
        find.text('Evidence from the last usable assessment'),
        findsOneWidget,
      );
      expect(find.text('Excluded from aggregates'), findsOneWidget);

      await _showDetails(tester, state: 'invalidated', coverage: 80);
      await tester.pumpAndSettle();
      expect(find.text('Invalidated'), findsOneWidget);
      expect(find.text('N/A'), findsOneWidget);
      expect(find.text('Retained eligibility'), findsOneWidget);
      expect(find.text('Excluded from aggregates'), findsNothing);
    },
  );
}
