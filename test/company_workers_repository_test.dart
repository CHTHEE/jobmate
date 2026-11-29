import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jobmate/features/jobs/job_postings_repository.dart';
import 'package:jobmate/features/work_attendance/company_workers_repository.dart';
import 'package:jobmate/features/work_attendance/work_assignment_creation_repository.dart';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'work_assignment_creation_repository_test.dart'
    show CandidateSource, complete, uid;
import 'work_attendance_repository_test.dart' show assignment;

Map<String, dynamic> hired(int application, int worker, String name) => {
  'application_id': uid(application),
  'applicant_id': uid(worker),
  'applicant_name': name,
  'status': 'hired',
};

Map<String, dynamic> workerShift(
  int number,
  int app,
  int worker,
  int job, {
  bool verified = false,
}) => assignment(company: true)
  ..['assignment_id'] = uid(number)
  ..['application_id'] = uid(app)
  ..['worker_id'] = uid(worker)
  ..['job_id'] = uid(job)
  ..['assignment_status'] = verified ? 'completed' : 'scheduled'
  ..['verification_status'] = verified ? 'verified' : 'not_submitted';

void main() {
  late CandidateSource source;
  late CompanyWorkersRepository repository;
  setUp(() {
    source = CandidateSource();
    repository = CompanyWorkersRepository(source);
  });
  tearDown(() async {
    repository.dispose();
    await source.changes.close();
  });

  test('groups real hired application projections by worker and includes zero shifts', () async {
    source.jobs = (_) async => complete([
      {'job_id': uid(3), 'company_id': source.company, 'title': 'First job'},
      {'job_id': uid(8), 'company_id': source.company, 'title': 'Second job'},
    ]);
    source.applicants = (job) async => complete(
      job == uid(3)
          ? [
              hired(4, 5, 'Alex'),
              hired(6, 7, 'Blair'),
              hired(9, 10, 'Not hired')..['status'] = 'offered',
            ]
          : [hired(11, 5, 'Alex')],
    );
    source.assignments = (_) async => complete([
      workerShift(20, 4, 5, 3, verified: true),
      workerShift(21, 11, 5, 8),
      workerShift(
        22,
        12,
        13,
        3,
        verified: true,
      ), // Not a listed hired application.
    ]);
    await repository.load();
    expect(repository.error, isNull);
    expect(repository.workers.map((w) => w.name), ['Alex', 'Blair']);
    expect(repository.workers.first.jobs.values, ['First job', 'Second job']);
    expect(repository.workers.first.assignedShifts, 2);
    expect(repository.workers.first.verifiedShifts, 1);
    expect(repository.workers.last.assignedShifts, 0);
    expect(repository.workers.last.verifiedShifts, 0);
    expect(
      source.calls
          .where((c) => c.$1 == 'jobs' || c.$1 == 'assignments')
          .every((c) => c.$2 == source.company),
      isTrue,
    );
    expect(source.creates, 0);
    expect(source.reservations, 0);
  });

  test('denied access never queries company records', () async {
    source.access = () async => const JobAccess(null, 'Denied');
    await repository.load();
    expect(repository.workers, isEmpty);
    expect(repository.error, isNotNull);
    expect(source.calls, [('access', null)]);
  });

  test(
    'foreign company jobs and contradictory applicants fail closed',
    () async {
      source.jobs = (_) async => complete([
        {'job_id': uid(3), 'company_id': uid(99), 'title': 'Foreign job'},
      ]);
      await repository.load();
      expect(repository.workers, isEmpty);
      expect(repository.error, isNotNull);
      expect(source.calls.where((c) => c.$1 == 'applicants'), isEmpty);
      source.jobs = (_) async => complete([
        {'job_id': uid(3), 'company_id': source.company, 'title': 'Own job'},
      ]);
      source.applicants = (_) async =>
          complete([hired(4, 5, 'Foreign worker')..['company_id'] = uid(99)]);
      await repository.load();
      expect(repository.workers, isEmpty);
      expect(repository.error, isNotNull);
    },
  );

  test(
    'incomplete lists fail closed; unavailable counts are omitted, never zero',
    () async {
      source.jobs = (_) async => WorkAssignmentCandidateRead([], total: 1);
      await repository.load();
      expect(repository.error, isNotNull);
      expect(repository.workers, isEmpty);
      source.jobs = (_) async => complete([
        {'job_id': uid(3), 'company_id': source.company, 'title': 'Own job'},
      ]);
      source.assignments = (_) async =>
          WorkAssignmentCandidateRead([], total: 1);
      await repository.load();
      expect(repository.error, isNull);
      expect(repository.workers.single.assignedShifts, isNull);
      expect(repository.workers.single.verifiedShifts, isNull);
      expect(repository.countsAvailable, isFalse);
    },
  );

  test(
    'wrong-company or mismatched shift identities cannot become counts',
    () async {
      source.assignments = (_) async =>
          complete([workerShift(20, 4, 5, 3)..['company_id'] = uid(99)]);
      await repository.load();
      expect(repository.workers.single.assignedShifts, isNull);
      source.assignments = (_) async => complete([workerShift(20, 4, 99, 3)]);
      await repository.load();
      expect(repository.workers.single.assignedShifts, isNull);
    },
  );

  test(
    'membership context change during reads discards the directory',
    () async {
      var calls = 0;
      source.access = () async => JobAccess({
        'company_id': ++calls == 1 ? source.company : uid(99),
        'company_name': 'Company',
      }, null);
      await repository.load();
      expect(repository.workers, isEmpty);
      expect(repository.error, isNotNull);
    },
  );

  test(
    'account switch clears records and ignores the old pending request',
    () async {
      final old = Completer<WorkAssignmentCandidateRead>();
      source.applicants = (_) => old.future;
      final load = repository.load();
      await Future<void>.delayed(Duration.zero);
      source.account(null);
      expect(repository.workers, isEmpty);
      old.complete(complete([hired(4, 5, 'Old worker')]));
      await load;
      await Future<void>.delayed(Duration.zero);
      expect(repository.workers, isEmpty);
      expect(repository.error, contains('Sign in'));
    },
  );

  test('coalesces loads and limits applicant concurrency to four', () async {
    final gates = List.generate(
      7,
      (_) => Completer<WorkAssignmentCandidateRead>(),
    );
    source.jobs = (_) async => complete([
      for (var i = 0; i < gates.length; i++)
        {
          'job_id': uid(40 + i),
          'company_id': source.company,
          'title': 'Job $i',
        },
    ]);
    source.applicants = (id) =>
        gates[List.generate(gates.length, (i) => uid(40 + i)).indexOf(id)]
            .future;

    final load = repository.load();
    expect(repository.load(), same(load));
    await Future<void>.delayed(Duration.zero);
    expect(source.calls.where((c) => c.$1 == 'applicants'), hasLength(4));
    for (final gate in gates.take(4)) {
      gate.complete(complete([]));
    }
    await Future<void>.delayed(Duration.zero);
    expect(source.calls.where((c) => c.$1 == 'applicants'), hasLength(7));
    for (final gate in gates.skip(4)) {
      gate.complete(complete([]));
    }
    await load;
    expect(source.calls.where((c) => c.$1 == 'access'), hasLength(2));
    expect(source.calls.where((c) => c.$1 == 'jobs'), hasLength(1));
    expect(source.calls.where((c) => c.$1 == 'assignments'), isEmpty);
    expect(repository.workers, isEmpty);
  });

  test(
    'refresh retains prior roster only after confirming the same company',
    () async {
      await repository.load();
      expect(repository.workers, hasLength(1));
      final access = Completer<JobAccess>();
      final jobRead = Completer<WorkAssignmentCandidateRead>();
      final finalAccess = Completer<JobAccess>();
      var checks = 0;
      source.access = () => (++checks == 1 ? access : finalAccess).future;
      source.jobs = (_) => jobRead.future;
      final refresh = repository.load();
      expect(repository.workers, isEmpty);
      access.complete(
        JobAccess({
          'company_id': source.company,
          'company_name': 'Authorized company',
        }, null),
      );
      await Future<void>.delayed(Duration.zero);
      expect(repository.loading, isTrue);
      expect(repository.workers.single.name, 'Synthetic worker');
      jobRead.complete(complete([]));
      finalAccess.complete(const JobAccess(null, 'Membership revoked'));
      await refresh;
      expect(repository.companyName, isNull);
      expect(repository.workers, isEmpty);
      expect(repository.error, contains('Company access changed'));
    },
  );

  test(
    'worker access checks retain membership reads without downloading a logo',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final requests = <String>[];
      server.listen((request) async {
        final path = request.uri.path;
        requests.add(path);
        final result = switch (path) {
          '/rest/v1/users' => {'role': 'employer', 'status': 'active'},
          '/rest/v1/company_memberships' => {
            'company_id': uid(2),
            'member_role': 'owner',
          },
          '/rest/v1/companies' => {
            'company_id': uid(2),
            'company_name': 'Theme fixture',
            'verification_status': 'verified',
            'logo_storage_path': 'fixture/company.png',
          },
          _ => null,
        };
        if (path.startsWith('/storage/')) {
          request.response
            ..headers.contentType = ContentType.binary
            ..add([1, 2, 3]);
        } else {
          request.response
            ..statusCode = result == null ? 404 : 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(result));
        }
        await request.response.close();
      });
      final client = SupabaseClient(
        'http://127.0.0.1:${server.port}',
        'offline-fixture',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );
      addTearDown(() async {
        await client.dispose();
        await server.close(force: true);
      });
      await client.auth.setInitialSession(
        jsonEncode({
          'access_token': 'fixture-token',
          'token_type': 'bearer',
          'user': {'id': uid(1)},
        }),
      );
      final withoutLogo = SupabaseWorkAssignmentCreationSource(
        client,
        includeCompanyLogo: false,
      );
      for (var i = 0; i < 2; i++) {
        final access = await withoutLogo.loadAccess();
        expect(access.allowed, isTrue);
        expect(access.logo, isNull);
      }
      expect(requests, [
        for (var i = 0; i < 2; i++) ...[
          '/rest/v1/users',
          '/rest/v1/company_memberships',
          '/rest/v1/companies',
        ],
      ]);
      final defaultAccess = await SupabaseWorkAssignmentCreationSource(client)
          .loadAccess();
      expect(defaultAccess.logo, [1, 2, 3]);
      expect(
        requests.where((url) => url.startsWith('/storage/')),
        hasLength(1),
      );
    },
  );

  test('empty and failed reads are distinct and retryable', () async {
    source.jobs = (_) async => complete([]);
    await repository.load();
    expect(repository.workers, isEmpty);
    expect(repository.error, isNull);
    source.jobs = (_) async => throw Exception('offline');
    await repository.load();
    expect(repository.error, isNotNull);
    expect(repository.workers, isEmpty);
    source.jobs = (_) async => complete([]);
    await repository.load();
    expect(repository.error, isNull);
  });
}
