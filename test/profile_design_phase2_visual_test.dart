import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jobmate/features/applications/module2_widgets.dart';
import 'package:jobmate/features/profile/job_seeker_profile_sections.dart';
import 'package:jobmate/features/profile/account_presentation.dart';
import 'package:jobmate/features/evaluations/soft_skill_evaluation_page.dart';
import 'package:jobmate/features/evaluations/soft_skill_evaluation_gateway.dart';
import 'package:jobmate/features/phase4/reputation_summary.dart';
import 'package:jobmate/features/phase4/reputation_gateway.dart';
import 'package:jobmate/features/company/company_profile_sections.dart';
import 'package:jobmate/shared/theme/jobmate_theme.dart';
import 'package:jobmate/shared/widgets/app_workspace.dart';
import 'package:jobmate/shared/widgets/design_primitives.dart';
import 'package:jobmate/shared/widgets/responsive_layout.dart';

import 'company_profile_sections_test.dart'
    show FakePublicCompanyProfileRepository;

class Phase2ProfileFixture implements JobSeekerProfileRepository {
  bool failSave = false;
  JobSeekerProfileData data = {
    'about': [
      {
        'headline': 'Customer service and retail operations',
        'bio': 'I help customers and keep a busy shop running smoothly.',
      },
    ],
    'skills': [
      {
        'skill_id': 'one',
        'skill_name': 'Customer service',
        'proficiency': 'advanced',
      },
    ],
    'education': [],
    'experience': [],
    'languages': [],
    'availability': [],
    'certifications': [],
  };
  @override
  Future<JobSeekerProfileData> load(String id) async => data;
  @override
  Future<void> saveAbout(String id, String headline, String bio) async {
    if (failSave) throw StateError('Fixture failure');
    data['about'] = [
      {'headline': headline, 'bio': bio},
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName}');
}

Map<String, dynamic> phase2Reputation({bool partial = false}) => {
  'core_average': 4.25,
  'rated_application_count': 8,
  'published_application_count': 9,
  'verified_completed_shift_count': 12,
  'criteria_averages': [
    {
      'skill_id': 'communication',
      'label': 'Communication',
      'average': 4.5,
      'sample_count': 8,
    },
    if (!partial) ...[
      {
        'skill_id': 'responsibility',
        'label': 'Responsibility',
        'average': 4.25,
        'sample_count': 8,
      },
      {
        'skill_id': 'professionalism',
        'label': 'Professionalism',
        'average': 4.0,
        'sample_count': 8,
      },
    ],
  ],
  'recent_evaluations': [
    {
      'job_title': 'Retail assistant',
      'company_label': 'Meranti Retail',
      'core_average': 4.25,
      'submitted_at': '2026-11-20T08:00:00Z',
    },
  ],
};

class Phase2EvaluationFixture implements SoftSkillEvaluationGateway {
  final candidate = <String, dynamic>{
    'application_id': 'fixture-application',
    'job_title': 'Retail Operations Assistant',
    'department': 'Customer service',
    'target_label': 'Meranti Retail',
    'direction': 'worker_to_company',
    'closed_at': '2026-11-20T08:00:00Z',
    'recommended_additional': [
      {
        'id': 'job_description_accuracy',
        'label': 'Job Description Accuracy',
        'explanation': 'The work matched the listing.',
      },
      {
        'id': 'work_organization',
        'label': 'Work Organization',
        'explanation': 'Shifts were organized clearly.',
      },
    ],
  };
  @override
  Future<List<Map<String, dynamic>>> candidates(String direction) async => [
    {...candidate, 'available_additional': candidate['recommended_additional']},
  ];
  @override
  Future<List<Map<String, dynamic>>> history() async => [
    {
      ...candidate,
      'given_by_me': false,
      'both_parties_submitted': true,
      'submitted_at': '2026-11-20T08:00:00Z',
      'core_average': 4.25,
      'core_valid_rating_count': 3,
      'ratings': [
        for (final (id, label, value) in [
          ('communication', 'Communication', 4),
          ('responsibility', 'Responsibility', 5),
          ('professionalism', 'Professionalism', 4),
          ('job_description_accuracy', 'Job Description Accuracy', 4),
          ('work_organization', 'Work Organization', 5),
        ])
          {
            'id': id,
            'label': label,
            'group':
                [
                  'communication',
                  'responsibility',
                  'professionalism',
                ].contains(id)
                ? 'core'
                : 'additional',
            'rating': value,
          },
      ],
    },
  ];
  @override
  Future<String> submit({
    required String applicationId,
    required String direction,
    required List<String> selectedAdditionalSkillIds,
    required Map<String, dynamic> ratings,
    required String? comment,
  }) async => 'fixture-evaluation';
}

class Phase2CompanyReputation implements CrossPartyReputationGateway {
  @override
  Future<Map<String, dynamic>> visibleCompanySummary(String id) async => {
    'company_id': id,
    'company_name': 'Meranti Retail',
    ...phase2Reputation(),
  };
  @override
  Future<Map<String, dynamic>> applicantSummary(String id) =>
      throw UnsupportedError('Not a worker profile');
}

// Production presentation components with synthetic data, not signed-in acceptance.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final entry in {
      'Outfit': 'Outfit-Variable.ttf',
      'DM Serif Display': 'DMSerifDisplay-Regular.ttf',
      'DM Mono': 'DMMono-Regular.ttf',
    }.entries) {
      await (FontLoader(
        entry.key,
      )..addFont(rootBundle.load('assets/fonts/${entry.value}'))).load();
    }
    var dir = File(Platform.resolvedExecutable).parent;
    for (var depth = 0; depth < 9; depth++) {
      final font = File(
        '${dir.path}/artifacts/material_fonts/materialicons-regular.otf',
      );
      if (await font.exists()) {
        await (FontLoader('MaterialIcons')..addFont(
              Future.value(ByteData.sublistView(await font.readAsBytes())),
            ))
            .load();
        break;
      }
      dir = dir.parent;
    }
  });
  for (final size in [
    const Size(1440, 1000),
    const Size(840, 900),
    const Size(390, 844),
    const Size(1024, 480),
    const Size(320, 720),
  ]) {
    for (final screen in [
      'account',
      'personal-profile',
      'profile-editor',
      'reputation-complete',
      'reputation-partial',
      'pending',
      'published',
      'evaluation-form',
      'evaluation-details',
      'company-profile',
    ]) {
      testWidgets('Phase 2 $screen $size', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final repo = Phase2ProfileFixture();
        final gateway = Phase2EvaluationFixture();
        Widget content;
        if ([
          'pending',
          'published',
          'evaluation-form',
          'evaluation-details',
        ].contains(screen)) {
          content = SoftSkillEvaluationsPage(
            employer: false,
            gateway: gateway,
            showReceived:
                screen == 'published' || screen == 'evaluation-details',
            applicationId: screen == 'evaluation-form'
                ? 'fixture-application'
                : null,
          );
        } else if (screen == 'company-profile') {
          content = Scaffold(
            body: Center(
              child: PublicCompanyProfileButton(
                companyId: 'fixture-company',
                repository: FakePublicCompanyProfileRepository(),
                reputationGateway: Phase2CompanyReputation(),
              ),
            ),
          );
        } else {
          content = AppWorkspace(
            title: 'My Account',
            path: '/profile',
            role: 'job_seeker',
            child: WorkspaceContent(
              widthPolicy: ContentWidth.fluid,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (screen == 'account') ...[
                    const PageHeading(title: 'My Account', description: ''),
                    const AccountIdentityHeader(
                      name: 'Aina Rahman',
                      email: 'aina@example.test',
                      role: 'Job Seeker',
                      status: 'Active',
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (screen.startsWith('reputation-'))
                    WorkerReputationSummary(
                      row: phase2Reputation(
                        partial: screen.endsWith('partial'),
                      ),
                    )
                  else ...[
                    CompactWorkerReputationSummary(row: phase2Reputation()),
                    const SizedBox(height: 16),
                    JobSeekerProfileSections(
                      userId: 'fixture-worker',
                      repository: repo,
                    ),
                  ],
                ],
              ),
            ),
          );
        }
        final boundary = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: MaterialApp(
              theme: JobMateTheme.light(),
              home: content,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(size.width == 320 ? 1.6 : 1),
                ),
                child: child!,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (screen == 'profile-editor') {
          await tester.ensureVisible(find.text('Edit').first);
          await tester.tap(find.text('Edit').first);
        }
        if (screen == 'evaluation-details') {
          await tester.ensureVisible(find.text('View Evaluation').first);
          await tester.pumpAndSettle();
          await tester.tap(find.text('View Evaluation').first);
        }
        if (screen == 'company-profile') {
          await tester.tap(find.text('View Company profile'));
        }
        await tester.pumpAndSettle();
        if ([
          'profile-editor',
          'evaluation-details',
          'company-profile',
        ].contains(screen)) {
          expect(find.byType(ModalBody), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
        await tester.runAsync(() async {
          final image =
              await (boundary.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage(pixelRatio: 1);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File(
            'build/phase2-design/current/$screen-${size.width.toInt()}x${size.height.toInt()}.png',
          );
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      });
    }
  }
}
