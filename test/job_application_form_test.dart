import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jobmate/features/applications/job_application_form.dart';
import 'package:jobmate/features/applications/module2_repository.dart';
import 'package:jobmate/features/applications/module2_widgets.dart';
import 'package:jobmate/features/profile/resume_repository.dart';
import 'package:jobmate/features/profile/resume_widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'fixtures/job_application_gateway.dart';
import 'fixtures/personal_resume_gateway.dart';

void main() {
  late Module2Repository repository;
  late TestApplicationGateway gateway;
  late BrowseJob job;
  String? destination;
  setUp(() {
    destination = null;
    repository = Module2Repository();
    gateway = TestApplicationGateway();
    job = BrowseJob.published({
      'job_id': 'real-job',
      'title': 'Cafe Crew',
      'company_name': 'ABC Company',
      'application_deadline': '2099-12-31',
    });
  });
  tearDown(() async {
    repository.dispose();
    await gateway.changes.close();
  });
  Future<void> open(
    WidgetTester tester, {
    ResumeGateway? resumes,
    Future<XFile?> Function()? pickResume,
    String? initialResumeId,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => moduleModal<String>(
                context,
                JobApplicationForm(
                  job: job,
                  repository: repository,
                  gateway: gateway,
                  resumeGateway: resumes,
                  pickResume: pickResume,
                  initialResumeId: initialResumeId,
                ),
              ).then((route) => destination = route),
              child: const Text('Open Apply'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Apply'));
    await tester.pumpAndSettle();
  }

  const resume = ResumeFile(
    id: 'resume-id',
    path: 'owner/document.pdf',
    name: 'My original CV.pdf',
    size: 42,
    bucket: 'jobmate-resumes',
    uploadedAt: null,
  );

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  const attachLabel = 'Attach this resume to my application';
  const attachedStatus = 'This resume will be included in your application.';
  const unattachedStatus =
      'This application will be submitted without a resume.';
  bool? attached(WidgetTester tester) =>
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value;

  testWidgets('Cancel selected PDF restores the empty state on a narrow screen', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 570);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final resumes = TestResumes();
    const name =
        'Resume with a long name and additional qualifications for this application.pdf';
    await open(tester, resumes: resumes, pickResume: () async => pdfFile(name));
    expect(find.byIcon(Icons.upload_outlined), findsOneWidget);
    expect(find.text('PDF only · Maximum 5 MB'), findsOneWidget);
    await tap(tester, 'Upload Resume');
    final card = find.byType(ResumeDocumentCard);
    expect(
      find.descendant(of: card, matching: find.text(name)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('${pdf().length} B')),
      findsOneWidget,
    );
    expect(find.text('Ready to upload'), findsOneWidget);
    expect(find.text('No resume uploaded'), findsNothing);
    expect(find.text('Visit My Resume'), findsNothing);
    expect(tester.takeException(), isNull);
    await tap(tester, 'Cancel selection');
    expect(find.text('No resume uploaded'), findsOneWidget);
    expect(find.text('Ready to upload'), findsNothing);
    expect(find.text(name), findsNothing);
    expect(resumes.uploads, 0);
    await tap(tester, 'Submit application');
    expect(gateway.sentResume, isNull);
  });

  testWidgets(
    'Cancel replacement restores the attachment and save shows the new PDF',
    (tester) async {
      final resumes = TestResumes()..versions.add(resume);
      gateway.load = resumes.list;
      await open(
        tester,
        resumes: resumes,
        pickResume: () async => pdfFile('replacement.pdf'),
        initialResumeId: resume.id,
      );
      await tap(tester, 'Replace Resume');
      expect(find.text('Ready to upload'), findsOneWidget);
      expect(find.text(resume.name), findsNothing);
      await tap(tester, 'Cancel selection');
      expect(attached(tester), isTrue);
      expect(find.text(resume.name), findsOneWidget);
      expect(resumes.uploads, 0);
      await tap(tester, 'Replace Resume');
      await tap(tester, 'Save and attach');
      expect(find.text('Ready to upload'), findsNothing);
      expect(find.text('View PDF'), findsOneWidget);
      expect(attached(tester), isTrue);
      expect(
        find.descendant(
          of: find.byType(ResumeDocumentCard),
          matching: find.text('replacement.pdf'),
        ),
        findsOneWidget,
      );
      expect(resumes.versions.last.id, resume.id);
      expect(gateway.submissions, 0);
      await tap(tester, 'Submit application');
      expect(gateway.sentResume, resumes.versions.first.id);
    },
  );

  testWidgets(
    'Upload cancellation and an invalid PDF allow applying without one',
    (tester) async {
      final resumes = TestResumes();
      var picks = 0;
      await open(
        tester,
        resumes: resumes,
        pickResume: () async {
          return picks++ == 0 ? null : pdfFile('resume.txt');
        },
      );
      expect(find.text('No resume uploaded'), findsOneWidget);
      await tap(tester, 'Upload Resume');
      expect(find.text('Save and attach'), findsNothing);
      await tap(tester, 'Upload Resume');
      expect(find.text('Choose a PDF resume.'), findsOneWidget);
      expect(resumes.uploads, 0);
      await tap(tester, 'Submit application');
      expect(gateway.sentResume, isNull);
      expect(gateway.submissions, 1);
      expect(find.text('Application submitted'), findsOneWidget);
    },
  );

  testWidgets(
    'Direct upload retries the same version and attaches it only on submit',
    (tester) async {
      final resumes = TestResumes()..loseFirstResponse = true;
      gateway.load = resumes.list;
      await open(
        tester,
        resumes: resumes,
        pickResume: () async => pdfFile('new.pdf'),
      );
      await tester.enterText(find.byType(TextField), 'Keep my note');
      await tap(tester, 'Upload Resume');
      await tap(tester, 'Save and attach');
      expect(find.text('Retry same resume'), findsOneWidget);
      expect(gateway.submissions, 0);
      expect(resumes.versions, hasLength(1));
      await tap(tester, 'Retry same resume');
      expect(resumes.uploads, 1);
      expect(resumes.saves, [
        resumes.versions.single.id,
        resumes.versions.single.id,
      ]);
      expect(
        find.text(
          'Resume saved to My Resume and selected for this application.',
        ),
        findsOneWidget,
      );
      expect(gateway.submissions, 0);
      expect(attached(tester), isTrue);
      await tap(tester, 'Submit application');
      expect(gateway.sentResume, resumes.versions.single.id);
      expect(gateway.sentNote, 'Keep my note');
    },
  );

  testWidgets(
    'A failed resume refresh retries the read without resaving the PDF',
    (tester) async {
      final resumes = TestResumes();
      gateway.load = resumes.list;
      await open(
        tester,
        resumes: resumes,
        pickResume: () async => pdfFile('saved.pdf'),
      );
      await tap(tester, 'Upload Resume');
      resumes.listError = StateError('Temporarily offline');
      await tap(tester, 'Save and attach');
      expect(find.textContaining('Temporarily offline'), findsOneWidget);
      expect(resumes.saves, hasLength(1));
      expect(gateway.submissions, 0);
      resumes.listError = null;
      await tap(tester, 'Retry resumes');
      expect(find.text(attachedStatus), findsOneWidget);
      await tap(tester, 'Submit application');
      expect(gateway.sentResume, resumes.versions.single.id);
      expect(resumes.saves, hasLength(1));
    },
  );

  testWidgets('Account switch while picking ignores the old file and note', (
    tester,
  ) async {
    final resumes = TestResumes();
    final picked = Completer<XFile?>();
    await open(tester, resumes: resumes, pickResume: () => picked.future);
    await tester.enterText(find.byType(TextField), 'Private note');
    await tester.ensureVisible(find.text('Upload Resume'));
    await tester.tap(find.text('Upload Resume'));
    await tester.pump();
    gateway.switchAccount('seeker-b');
    gateway.switchAccount('seeker-a');
    picked.complete(pdfFile('private.pdf'));
    await tester.pumpAndSettle();
    expect(find.text('Session changed'), findsOneWidget);
    expect(find.textContaining('private.pdf'), findsNothing);
    expect(find.text('Private note'), findsNothing);
    expect(resumes.uploads, 0);
  });

  testWidgets('Account switch during upload stops the metadata save', (
    tester,
  ) async {
    final pending = Completer<void>();
    final resumes = TestResumes()..uploadPending = pending;
    await open(
      tester,
      resumes: resumes,
      pickResume: () async => pdfFile('old.pdf'),
    );
    await tap(tester, 'Upload Resume');
    await tester.ensureVisible(find.text('Save and attach'));
    await tester.tap(find.text('Save and attach'));
    await tester.pump();
    expect(find.text('Saving resume'), findsOneWidget);
    gateway.switchAccount('seeker-b');
    pending.complete();
    await tester.pumpAndSettle();
    expect(resumes.saves, isEmpty);
    expect(find.text('Session changed'), findsOneWidget);
    expect(gateway.submissions, 0);
  });

  testWidgets(
    'Short Android viewport with keyboard keeps the note and actions accessible',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 570);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      await open(tester, resumes: TestResumes());
      await tester.ensureVisible(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'Note on a small phone');
      tester.view.viewInsets = const FakeViewPadding(bottom: 285);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Submit application'));
      expect(find.text('Submit application').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final width in [
    320.0,
    360.0,
    390.0,
    430.0,
    600.0,
    768.0,
    840.0,
    1024.0,
    1280.0,
    1440.0,
    1920.0,
  ]) {
    testWidgets('Resume selection and confirmed submission at $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      gateway.files = [resume];
      await open(tester);
      expect(attached(tester), isFalse);
      expect(find.text(unattachedStatus), findsOneWidget);
      expect(find.text(resume.name), findsOneWidget);
      expect(find.byType(DropdownButtonFormField<String>), findsNothing);
      expect(find.text('Choose a different resume'), findsNothing);
      await tap(tester, attachLabel);
      expect(attached(tester), isTrue);
      expect(find.text(attachedStatus), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'My cover note');
      final pending = Completer<String>();
      gateway.send = () => pending.future;
      await tester.ensureVisible(find.text('Submit application'));
      await tester.tap(find.text('Submit application'));
      await tester.pump();
      expect(gateway.submissions, 1);
      expect(gateway.sentJob, 'real-job');
      expect(gateway.sentResume, 'resume-id');
      expect(gateway.sentNote, 'My cover note');
      expect(find.text('Application submitted'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Submitting…'),
            )
            .onPressed,
        isNull,
      );
      pending.complete('returned-application-id');
      await tester.pumpAndSettle();
      expect(find.text('Application submitted'), findsOneWidget);
      expect(
        find.text('Application ID: returned-application-id'),
        findsNothing,
      );
      expect(find.text('My Applications'), findsOneWidget);
      expect(repository.applied('real-job'), isFalse);
      await tester.ensureVisible(find.text('My Applications'));
      await tester.tap(find.text('My Applications'));
      await tester.pumpAndSettle();
      expect(destination, '/applications');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Unchecking a saved resume sends a null attachment ID', (
    tester,
  ) async {
    gateway.files = [resume];
    await open(tester);
    await tap(tester, attachLabel);
    expect(attached(tester), isTrue);
    await tap(tester, attachLabel);
    expect(attached(tester), isFalse);
    expect(find.text(unattachedStatus), findsOneWidget);
    expect(find.text(resume.name), findsOneWidget);
    await tap(tester, 'Submit application');
    expect(gateway.submissions, 1);
    expect(gateway.sentResume, isNull);
  });

  testWidgets(
    'An older eligible resume can be selected and submitted by its own ID',
    (tester) async {
      final older = ResumeFile(
        id: 'older-id',
        path: 'owner/older/document.pdf',
        name: 'Earlier CV.pdf',
        size: 2048,
        bucket: 'jobmate-resumes',
        uploadedAt: DateTime(2026, 11, 4),
      );
      final resumes = TestResumes()..versions.addAll([resume, older]);
      gateway.load = resumes.list;
      await open(tester, resumes: resumes);
      expect(find.text(older.name), findsNothing);
      await tap(tester, 'Choose a different resume');
      await tap(tester, older.name);
      expect(attached(tester), isTrue);
      expect(find.text(older.name), findsOneWidget);
      expect(find.text('Uploaded 4 Nov 2026'), findsOneWidget);
      expect(find.text('2.0 KiB'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'View PDF'), findsOneWidget);
      expect(
        find.widgetWithText(OutlinedButton, 'Replace Resume'),
        findsOneWidget,
      );
      expect(find.text(resume.name), findsNothing);
      await tap(tester, 'Submit application');
      expect(gateway.submissions, 1);
      expect(gateway.sentResume, older.id);
    },
  );

  testWidgets('No resume is optional; server errors retain cover note', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('No resume uploaded'), findsOneWidget);
    expect(find.text('Visit My Resume'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Keep this note');
    gateway.send = () => Future.error(
      const PostgrestException(
        message: 'Application deadline has passed',
        code: 'P0001',
      ),
    );
    await tester.ensureVisible(find.text('Submit application'));
    await tester.tap(find.text('Submit application'));
    await tester.pumpAndSettle();
    expect(gateway.sentResume, isNull);
    expect(find.text('Application deadline has passed'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Keep this note',
    );
    gateway.send = () => Future.error(
      const PostgrestException(message: 'duplicate', code: '23505'),
    );
    await tester.tap(find.text('Submit application'));
    await tester.pumpAndSettle();
    expect(find.text('You have already applied for this job.'), findsOneWidget);
    expect(find.text('Application submitted'), findsNothing);
    expect(repository.applications.length, 7);
  });

  testWidgets('Resume errors offer retry and prevent accidental submission', (
    tester,
  ) async {
    gateway.load = () => Future.error(StateError('Resume service unavailable'));
    await open(tester);
    expect(find.textContaining('Resume service unavailable'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Submit application'),
          )
          .onPressed,
      isNull,
    );
    gateway.load = () async => [resume];
    await tester.tap(find.text('Retry resumes'));
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsOneWidget);
    expect(attached(tester), isFalse);
  });

  testWidgets('Visiting My Resume keeps the draft for reopening Apply', (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(
      find.byType(TextField),
      'Preserve for resume upload',
    );
    await tester.ensureVisible(find.text('Visit My Resume'));
    await tester.tap(find.text('Visit My Resume'));
    await tester.pumpAndSettle();
    expect(destination, '/document-submission');
    expect(
      repository.noteDraft('application:seeker-a:real-job'),
      'Preserve for resume upload',
    );
    await tester.tap(find.text('Open Apply'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Preserve for resume upload',
    );
  });

  testWidgets('Dirty cancel confirms and unexpected disposal retains note', (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), 'Draft');
    await tester.ensureVisible(find.text('Cancel'));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Discard application draft?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await open(tester);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Draft',
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(repository.noteDraft('application:seeker-a:real-job'), isEmpty);
  });

  testWidgets(
    'Account change ignores pending resume and submission responses',
    (tester) async {
      final pending = Completer<List<ResumeFile>>();
      gateway.load = () => pending.future;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: JobApplicationForm(
              job: job,
              repository: repository,
              gateway: gateway,
            ),
          ),
        ),
      );
      await tester.pump();
      gateway.switchAccount('seeker-b');
      pending.complete([resume]);
      await tester.pumpAndSettle();
      expect(find.text('Session changed'), findsOneWidget);
      expect(find.text(resume.name), findsNothing);
      expect(find.text('Submit application'), findsNothing);
      expect(gateway.submissions, 0);
    },
  );

  testWidgets(
    'Account switch during submission hides stale success and draft',
    (tester) async {
      await open(tester);
      await tester.enterText(find.byType(TextField), 'Private draft');
      final pending = Completer<String>();
      gateway.send = () => pending.future;
      await tester.ensureVisible(find.text('Submit application'));
      await tester.tap(find.text('Submit application'));
      await tester.pump();
      gateway.switchAccount(null);
      pending.complete('old-account-application');
      await tester.pumpAndSettle();
      expect(find.text('Session changed'), findsOneWidget);
      expect(find.textContaining('old-account-application'), findsNothing);
      expect(find.text('Private draft'), findsNothing);
      expect(repository.noteDraft('application:seeker-a:real-job'), isEmpty);
    },
  );
}
