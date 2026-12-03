import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:http/http.dart' as http;
// ignore: depend_on_referenced_packages
import 'package:http/testing.dart';
import 'package:jobmate/features/applications/employer_applicants_page.dart';
import 'package:jobmate/features/applications/employer_applicants_repository.dart';
import 'package:jobmate/features/applications/my_applications_repository.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'fixtures/employer_applicants_source.dart';

const _application = 'offer-application';
const _posting = 'real-job-id';
const _denied = PostgrestException(message: 'Denied', code: '42501');

Map<String, dynamic> _offer({int version = 2, String status = 'offered'}) => {
  'response_status': status,
  'compensation': status == 'offered'
      ? {
          'offer_version': version,
          'salary_min_sen': '1750',
          'salary_max_sen': '2250',
          'currency': 'MYR',
          'salary_period': 'hourly',
          'issued_at': '2026-11-04T10:11:37Z',
        }
      : null,
};

void main() {
  test(
    'the employer RPC sends only the application ID using the session JWT',
    () async {
      final calls = <http.Request>[];
      final client = SupabaseClient(
        'https://supabase.example.test',
        'test-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
          calls.add(request);
          if (calls.length == 1) {
            return http.Response(
              jsonEncode(_offer()),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          return http.Response(
            jsonEncode({'message': 'Denied', 'code': '42501'}),
            403,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      addTearDown(client.dispose);
      await client.auth.setInitialSession(
        jsonEncode({
          'access_token': 'mock-session-token',
          'token_type': 'bearer',
          'user': {'id': 'employer-a'},
        }),
      );
      final source = SupabaseEmployerApplicantsSource(client);
      final offer = await source.viewOffer(_application);
      expect(offer.terms?.version, 2);
      expect(offer.terms?.minimumSen, BigInt.from(1750));
      await expectLater(
        source.viewOffer('foreign'),
        throwsA(isA<PostgrestException>()),
      );
      expect(calls.map((request) => jsonDecode(request.body)), [
        {'p_application_id': _application},
        {'p_application_id': 'foreign'},
      ]);
      for (final call in calls) {
        expect(
          call.url.path,
          '/rest/v1/rpc/get_employer_application_compensation_offer_v1',
        );
        expect(call.headers['authorization'], 'Bearer mock-session-token');
      }
    },
  );

  late TestEmployerApplicantsSource source;
  setUp(() {
    source = TestEmployerApplicantsSource()
      ..rows = [applicantRow(_application, status: 'offered')];
  });
  tearDown(() => source.changes.close());

  test(
    'repository rejects foreign selections and same-ID account round trips',
    () async {
      final repo = EmployerApplicantsRepository(source, _posting);
      addTearDown(repo.dispose);
      await repo.load();
      await expectLater(
        repo.viewOffer(
          JobApplicant(applicantRow('foreign', status: 'offered')),
        ),
        throwsStateError,
      );
      expect(source.offerReads, isEmpty);
      final pending = Completer<EmployerOfferSnapshot>();
      source.fetchOffer = (_) => pending.future;
      final read = repo.viewOffer(repo.applicants.single);
      final stale = expectLater(read, throwsStateError);
      source.switchAccount('employer-b');
      source.switchAccount('employer-a');
      await repo.load();
      pending.complete(EmployerOfferSnapshot.fromJson(_offer()));
      await stale;
    },
  );

  test('repository exposes a newer revision and authoritative response without guessing terms', () async {
    final repo = EmployerApplicantsRepository(source, _posting);
    addTearDown(repo.dispose);
    await repo.load();
    var row = _offer(version: 1);
    source.fetchOffer = (_) async => EmployerOfferSnapshot.fromJson(row);
    final applicant = repo.applicants.single;
    expect((await repo.viewOffer(applicant))?.terms?.version, 1);
    row = _offer(version: 2);
    expect((await repo.viewOffer(applicant))?.terms?.version, 2);
    row = _offer(status: 'hired');
    final answered = await repo.viewOffer(applicant);
    expect(answered?.status, MyApplicationStatus.hired);
    expect(answered?.terms, isNull);
  });

  Future<void> showOffer(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: EmployerApplicantsPage(source: source, jobId: _posting),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('View Offer'));
    await tester.tap(find.text('View Offer'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets(
    'View Offer loads, retries and shows precisely the issued terms',
    (tester) async {
      final pending = Completer<EmployerOfferSnapshot>();
      source.fetchOffer = (_) => pending.future;
      await showOffer(tester);
      expect(
        find.bySemanticsLabel('Loading issued compensation'),
        findsOneWidget,
      );
      expect(find.text('Version 2'), findsNothing);
      pending.completeError(StateError('Temporary failure'));
      await tester.pumpAndSettle();
      expect(
        find.text('Could not load the issued compensation.'),
        findsOneWidget,
      );
      source.fetchOffer = (_) async => EmployerOfferSnapshot.fromJson(_offer());
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(source.offerReads, [_application, _application]);
      expect(find.text('RM 17.50 – 22.50'), findsOneWidget);
      expect(find.text('Version 2'), findsNothing);
      expect(find.text('Issued on'), findsOneWidget);
      expect(find.text('Per hour'), findsOneWidget);
      expect(find.text('Awaiting the applicant’s response.'), findsOneWidget);
    },
  );

  testWidgets('server denial removes offer details and blocks revision', (
    tester,
  ) async {
    source.fetchOffer = (_) async => throw _denied;
    await showOffer(tester);
    await tester.pumpAndSettle();
    expect(find.text('This offer is no longer available.'), findsOneWidget);
    expect(find.text('Awaiting the applicant’s response.'), findsNothing);
    expect(find.text('Revise Offer'), findsNothing);
    expect(find.text('Retry'), findsNothing);
    expect(find.text('Close'), findsOneWidget);
  });

  testWidgets(
    'late results cannot populate the dialog after account replacement',
    (tester) async {
      final pending = Completer<EmployerOfferSnapshot>();
      source.fetchOffer = (_) => pending.future;
      await showOffer(tester);
      source.switchAccount('employer-b');
      pending.complete(EmployerOfferSnapshot.fromJson(_offer()));
      await tester.pumpAndSettle();
      expect(find.text('This offer is no longer available.'), findsOneWidget);
      expect(find.text('Version 2'), findsNothing);
      expect(find.text('Revise Offer'), findsNothing);
    },
  );

  testWidgets('a closed dialog cannot populate a different application', (
    tester,
  ) async {
    const other = 'second-offer';
    source.rows = [
      applicantRow(_application, status: 'offered'),
      {
        ...applicantRow(other, status: 'offered'),
        'applicant_name': 'Other applicant',
      },
    ];
    final pending = Completer<EmployerOfferSnapshot>();
    source.fetchOffer = (id) => id == _application
        ? pending.future
        : Future.value(EmployerOfferSnapshot.fromJson(_offer(status: 'hired')));
    await tester.pumpWidget(
      MaterialApp(
        home: EmployerApplicantsPage(source: source, jobId: _posting),
      ),
    );
    await tester.pumpAndSettle();
    Finder viewOffer(String id) => find.descendant(
      of: find.byKey(ValueKey(id)),
      matching: find.text('View Offer'),
    );
    await tester.ensureVisible(viewOffer(_application));
    await tester.tap(viewOffer(_application));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(viewOffer(other));
    await tester.tap(viewOffer(other));
    await tester.pumpAndSettle();
    pending.complete(EmployerOfferSnapshot.fromJson(_offer(version: 9)));
    await tester.pumpAndSettle();
    expect(source.offerReads, [_application, other]);
    expect(find.text('Hired'), findsOneWidget);
    expect(find.text('Version 9'), findsNothing);
    expect(find.text('Revise Offer'), findsNothing);
  });
}
