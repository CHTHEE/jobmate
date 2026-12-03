import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jobmate/features/company/company_profile_sections.dart';
import 'package:jobmate/features/applications/module2_widgets.dart';
import 'package:jobmate/features/phase4/reputation_gateway.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class FakeCompanyProfileRepository implements CompanyProfileRepository {
  CompanyProfileData data = {'specialties': [], 'certifications': []};
  final List<String> loadedCompanyIds = [];
  bool failNextSave = false;
  bool failNextUpdateNoRow = false;
  bool failNextDeleteNoRow = false;
  bool denyNextDelete = false;
  String? uploadedPath;

  @override
  Future<CompanyProfileData> load(String companyId) async {
    loadedCompanyIds.add(companyId);
    return {
      'specialties': List<Map<String, dynamic>>.from(data['specialties']!),
      'certifications': List<Map<String, dynamic>>.from(
        data['certifications']!,
      ),
    };
  }

  @override
  Future<void> saveSpecialty(
    String companyId,
    String? specialtyId,
    String name,
  ) async {
    if (failNextSave) {
      failNextSave = false;
      throw StateError('failed');
    }
    if (specialtyId != null && failNextUpdateNoRow) {
      failNextUpdateNoRow = false;
      throw StateError(
        'This specialty is no longer available or you do not have access. Refresh and retry.',
      );
    }
    final rows = data['specialties']!;
    if (specialtyId == null) {
      rows.add({'specialty_id': 's${rows.length}', 'specialty': name});
    } else {
      rows.firstWhere(
        (row) => row['specialty_id'] == specialtyId,
      )['specialty'] = name;
    }
  }

  @override
  Future<void> deleteSpecialty(String companyId, String specialtyId) async {
    if (denyNextDelete) {
      denyNextDelete = false;
      throw const PostgrestException(
        message: 'permission denied',
        code: '42501',
      );
    }
    if (failNextDeleteNoRow) {
      failNextDeleteNoRow = false;
      throw StateError(
        'This specialty is no longer available or you do not have access. Refresh and retry.',
      );
    }
    data['specialties']!.removeWhere(
      (row) => row['specialty_id'] == specialtyId,
    );
  }

  @override
  Future<void> saveCertification(
    String companyId,
    Map<String, dynamic> values,
  ) async {
    final rows = data['certifications']!;
    rows.removeWhere(
      (row) => row['certification_id'] == values['certification_id'],
    );
    rows.add(Map<String, dynamic>.from(values));
  }

  @override
  Future<void> deleteCertification(
    String companyId,
    String certificationId,
  ) async {
    data['certifications']!.removeWhere(
      (row) => row['certification_id'] == certificationId,
    );
  }

  @override
  Future<String> uploadCertificate(
    String companyId,
    String certificationId,
    XFile file,
  ) async {
    uploadedPath = '$companyId/$certificationId/document.pdf';
    return uploadedPath!;
  }

  @override
  Future<String> certificateUrl(String path) async =>
      'https://signed.invalid/$path';
}

class FakePublicCompanyProfileRepository
    implements PublicCompanyProfileRepository {
  Object? loadError;
  Completer<String?>? pendingLogo;

  @override
  Future<Map<String, dynamic>> load(String companyId) async {
    if (loadError != null) throw loadError!;
    return {
      'company_name': 'Verified Company',
      'company_description': 'Public description',
      'industry': 'Technology',
      'location': 'Kuala Lumpur',
      'logo_storage_path': 'approved/logo.png',
      'specialties': ['Testing'],
      'certifications': [
        {
          'certification_name': 'ISO',
          'issuer': 'Issuer',
          'independently_verified': false,
          'document_storage_path': 'private/company/certificate.pdf',
        },
      ],
    };
  }

  @override
  Future<String?> logoUrl(String? storagePath) async {
    if (storagePath == null) return null;
    if (pendingLogo case final logo?) return logo.future;
    return 'https://signed.invalid/logo';
  }
}

class _CompanyReputationGateway implements CrossPartyReputationGateway {
  final companyIds = <String>[];
  Object? loadError;

  @override
  Future<Map<String, dynamic>> applicantSummary(String applicationId) =>
      throw UnsupportedError('Company profile must not request an applicant.');

  @override
  Future<Map<String, dynamic>> visibleCompanySummary(String companyId) async {
    companyIds.add(companyId);
    if (loadError != null) throw loadError!;
    return {
      'company_id': companyId,
      'company_name': 'Verified Company',
      'core_average': 4.0,
      'published_application_count': 2,
      'rated_application_count': 2,
      'criteria_averages': [
        {
          'skill_id': 'communication',
          'label': 'Communication',
          'average': 4.5,
          'sample_count': 2,
        },
      ],
    };
  }
}

void main() {
  Future<void> pumpSections(
    WidgetTester tester,
    FakeCompanyProfileRepository repository, {
    String companyId = 'company-a',
    bool canEdit = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CompanyProfileSections(
              companyId: companyId,
              canEdit: canEdit,
              repository: repository,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('loads empty sections and scopes reads to selected Company', (
    tester,
  ) async {
    final repo = FakeCompanyProfileRepository();
    await pumpSections(tester, repo, companyId: 'company-b');
    expect(find.text('No specialties added.'), findsOneWidget);
    expect(find.text('No certifications added.'), findsOneWidget);
    expect(repo.loadedCompanyIds, contains('company-b'));
  });

  testWidgets('adds, edits, rejects duplicate, and removes specialties', (
    tester,
  ) async {
    final repo = FakeCompanyProfileRepository();
    await pumpSections(tester, repo);
    await tester.tap(find.text('Add specialty'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'Security testing');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('Security testing'), findsOneWidget);

    await tester.tap(find.text('Add specialty'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).last,
      ' SECURITY TESTING ',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('This specialty already exists.'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Edit Security testing'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).last,
      'Application security',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('Application security'), findsOneWidget);

    await tester.tap(find.byTooltip('Remove Application security'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(find.text('No specialties added.'), findsOneWidget);
  });

  testWidgets('specialty save failure keeps typed value available to retry', (
    tester,
  ) async {
    final repo = FakeCompanyProfileRepository()..failNextSave = true;
    await pumpSections(tester, repo);
    await tester.tap(find.text('Add specialty'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'Data privacy');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('Data privacy'), findsOneWidget);
    expect(find.textContaining('Your text is still here'), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      tester
          .widget<TextFormField>(find.byType(TextFormField).last)
          .controller!
          .text,
      'Data privacy',
    );
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
          .onPressed,
      isNotNull,
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Data privacy'), findsOneWidget);
  });

  testWidgets('stale specialty update is not reported as a successful save', (
    tester,
  ) async {
    final repo = FakeCompanyProfileRepository()
      ..data['specialties']!.add({
        'specialty_id': 's1',
        'specialty': 'Data privacy',
      })
      ..failNextUpdateNoRow = true;
    await pumpSections(tester, repo);
    await tester.tap(find.byTooltip('Edit Data privacy'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'Security');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(repo.data['specialties']!.single['specialty'], 'Data privacy');
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('no longer available'), findsOneWidget);
  });

  testWidgets('stale specialty deletion is not reported as successful', (
    tester,
  ) async {
    final repo = FakeCompanyProfileRepository()
      ..data['specialties']!.add({
        'specialty_id': 's1',
        'specialty': 'Data privacy',
      })
      ..failNextDeleteNoRow = true;
    await pumpSections(tester, repo);
    await tester.tap(find.byTooltip('Remove Data privacy'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();

    expect(find.text('Data privacy'), findsOneWidget);
    expect(find.textContaining('no longer available'), findsOneWidget);
  });

  testWidgets('specialty permission failure reports denial without success', (
    tester,
  ) async {
    final repo = FakeCompanyProfileRepository()
      ..data['specialties']!.add({
        'specialty_id': 's1',
        'specialty': 'Data privacy',
      })
      ..denyNextDelete = true;
    await pumpSections(tester, repo);
    await tester.tap(find.byTooltip('Remove Data privacy'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();

    expect(find.text('Data privacy'), findsOneWidget);
    expect(
      find.text('Your Company membership no longer permits this change.'),
      findsOneWidget,
    );
  });

  testWidgets('Company context change reloads only the selected Company data', (
    tester,
  ) async {
    final repo = FakeCompanyProfileRepository();
    await pumpSections(tester, repo, companyId: 'company-a');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CompanyProfileSections(
              companyId: 'company-b',
              canEdit: true,
              repository: repo,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(repo.loadedCompanyIds.last, 'company-b');
  });

  testWidgets('adds Company certification metadata with unverified labeling', (
    tester,
  ) async {
    final repo = FakeCompanyProfileRepository();
    await pumpSections(tester, repo);
    await tester.tap(find.text('Add certification'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), 'ISO 9001');
    await tester.enterText(find.byType(TextFormField).at(1), 'Example issuer');
    await tester.enterText(find.byType(TextFormField).at(2), '2025-01-01');
    await tester.enterText(find.byType(TextFormField).at(3), '2027-01-01');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('ISO 9001'), findsOneWidget);
    expect(find.text('Example issuer'), findsOneWidget);
    expect(find.text('Self-submitted · Unverified'), findsOneWidget);
    expect(repo.data['certifications']!.single['issued_on'], '2025-01-01');
    expect(repo.data['certifications']!.single['expires_on'], '2027-01-01');
  });

  testWidgets(
    'renders certifications as self-submitted and never as verified',
    (tester) async {
      final repo = FakeCompanyProfileRepository()
        ..data['certifications']!.add({
          'certification_id': 'cert-1',
          'certification_name': 'ISO 9001',
          'issuer': 'Example body',
          'issued_on': '2025-01-01',
          'expires_on': '2027-01-01',
        });
      await pumpSections(tester, repo, canEdit: false);
      expect(find.text('ISO 9001'), findsOneWidget);
      expect(find.text('2025-01-01 – 2027-01-01'), findsOneWidget);
      expect(find.text('Self-submitted · Unverified'), findsOneWidget);
      expect(find.text('Verified'), findsNothing);
      expect(find.text('Add certification'), findsNothing);
    },
  );

  testWidgets(
    'removing certification metadata calls the scoped repository action',
    (tester) async {
      final repo = FakeCompanyProfileRepository()
        ..data['certifications']!.add({
          'certification_id': 'cert-1',
          'certification_name': 'ISO 9001',
        });
      await pumpSections(tester, repo);
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();
      expect(find.text('No certifications added.'), findsOneWidget);
    },
  );

  testWidgets(
    'performance: company profile remains usable while its logo fails',
    (tester) async {
      final logo = Completer<String?>();
      final repository = FakePublicCompanyProfileRepository()
        ..pendingLogo = logo;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PublicCompanyProfileButton(
              companyId: 'company-a',
              repository: repository,
              reputationGateway: _CompanyReputationGateway(),
            ),
          ),
        ),
      );
      await tester.tap(find.text('View Company profile'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Public description'), findsOneWidget);
      expect(logo.isCompleted, isFalse);
      logo.completeError(StateError('Storage unavailable'));
      await tester.pumpAndSettle();
      expect(find.text('Public description'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('public Company details use the verified-profile projection', (
    tester,
  ) async {
    final reputation = _CompanyReputationGateway();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PublicCompanyProfileButton(
            companyId: 'company-a',
            repository: FakePublicCompanyProfileRepository(),
            reputationGateway: reputation,
          ),
        ),
      ),
    );
    await tester.tap(find.text('View Company profile'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ModalBody>(find.byType(ModalBody)).title,
      'Verified Company',
    );
    expect(find.text('Public description'), findsOneWidget);
    expect(find.text('Industry: Technology'), findsOneWidget);
    expect(find.text('Location: Kuala Lumpur'), findsOneWidget);
    expect(
      find.text('ISO · Issuer · Self-submitted, unverified'),
      findsOneWidget,
    );
    expect(find.textContaining('document_storage_path'), findsNothing);
    expect(
      find.textContaining('private/company/certificate.pdf'),
      findsNothing,
    );
    expect(reputation.companyIds, ['company-a']);
    expect(find.text('4.00 / 5'), findsOneWidget);
    await tester.ensureVisible(find.text('View rating breakdown'));
    await tester.tap(find.text('View rating breakdown'));
    await tester.pumpAndSettle();
    expect(find.text('Communication (2 applications)'), findsOneWidget);
    expect(find.text('4.50 / 5'), findsOneWidget);
    expect(find.textContaining('Trust Score'), findsNothing);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('View Company profile'), findsOneWidget);
  });

  testWidgets('inaccessible Company profile does not request Reputation', (
    tester,
  ) async {
    final reputation = _CompanyReputationGateway();
    final repository = FakePublicCompanyProfileRepository()
      ..loadError = const PostgrestException(
        message: 'Company profile is unavailable.',
        code: '42501',
      );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PublicCompanyProfileButton(
            companyId: 'inaccessible-company',
            repository: repository,
            reputationGateway: reputation,
          ),
        ),
      ),
    );
    await tester.tap(find.text('View Company profile'));
    await tester.pumpAndSettle();
    expect(
      find.text('Company profile details are unavailable.'),
      findsOneWidget,
    );
    expect(reputation.companyIds, isEmpty);
    expect(find.text('4.00 / 5'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('Company Reputation failure preserves public details', (
    tester,
  ) async {
    final reputation = _CompanyReputationGateway()
      ..loadError = const PostgrestException(
        message: 'Company reputation is unavailable.',
        code: '42501',
      );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PublicCompanyProfileButton(
            companyId: 'company-a',
            repository: FakePublicCompanyProfileRepository(),
            reputationGateway: reputation,
          ),
        ),
      ),
    );
    await tester.tap(find.text('View Company profile'));
    await tester.pumpAndSettle();
    expect(reputation.companyIds, ['company-a']);
    expect(find.text('Public description'), findsOneWidget);
    expect(find.textContaining('Reputation unavailable'), findsOneWidget);
    expect(find.text('4.00 / 5'), findsNothing);
    expect(find.text('0.00 / 5'), findsNothing);
  });
}
