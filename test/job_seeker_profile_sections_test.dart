import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:file_selector/file_selector.dart';
import 'package:jobmate/features/profile/job_seeker_profile_sections.dart';

void main() {
  testWidgets('empty profile sections show useful empty states', (
    tester,
  ) async {
    final repository = _MemoryProfileRepository();
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();

    expect(find.text('About me'), findsOneWidget);
    expect(find.text('Skills'), findsOneWidget);
    expect(find.text('Certificates'), findsOneWidget);
    expect(find.text('No entries yet. Use + to add one.'), findsNWidgets(6));
    expect(find.text('Add a professional headline'), findsOneWidget);
  });

  testWidgets('account context change reloads data for the new profile owner', (
    tester,
  ) async {
    final repository = _MemoryProfileRepository();
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();
    await tester.pumpWidget(_app(repository, userId: 'job-seeker-2'));
    await tester.pumpAndSettle();

    expect(repository.loadedUserIds, ['job-seeker-1', 'job-seeker-2']);
    expect(find.byTooltip('Add Skills'), findsOneWidget);
  });

  testWidgets('read-only state disables profile mutation controls', (
    tester,
  ) async {
    final repository = _MemoryProfileRepository();
    await tester.pumpWidget(_app(repository, canEdit: false));
    await tester.pumpAndSettle();

    final addSkill = tester.widget<IconButton>(
      find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == 'Add Skills',
      ),
    );
    expect(addSkill.onPressed, isNull);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Edit'))
          .onPressed,
      isNull,
    );
  });

  testWidgets('skill can be added and displayed from the saved batch', (
    tester,
  ) async {
    final repository = _MemoryProfileRepository();
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add Skills'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Dart');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(repository.data['skills'], hasLength(1));
    expect(find.text('Dart'), findsOneWidget);
  });

  testWidgets('skill can be updated and removed', (tester) async {
    final repository = _MemoryProfileRepository()
      ..data['skills'] = [
        {
          'skill_id': 'skill-1',
          'skill_name': 'Dart',
          'proficiency': 'beginner',
        },
      ];
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Dart'));
    await tester.tap(find.byTooltip('Edit').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Flutter');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Flutter'), findsOneWidget);

    await tester.ensureVisible(find.text('Flutter'));
    await tester.tap(find.byTooltip('Remove').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(repository.data['skills'], isEmpty);
    expect(find.text('Flutter'), findsNothing);
  });

  testWidgets('About me can be edited and saved', (tester) async {
    final repository = _MemoryProfileRepository();
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    final headline = find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.labelText == 'Headline',
    );
    final bio = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == 'Bio',
    );
    await tester.enterText(headline, 'QA engineer');
    await tester.enterText(bio, 'I test reliable software.');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(repository.data['about']!.single['headline'], 'QA engineer');
    expect(find.text('I test reliable software.'), findsOneWidget);
  });

  testWidgets('language entries can be added', (tester) async {
    final repository = _MemoryProfileRepository();
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();
    final addLanguage = find.byTooltip('Add Languages');
    await tester.ensureVisible(addLanguage);
    await tester.pumpAndSettle();
    await tester.tap(addLanguage);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Malay');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(repository.data['languages'], hasLength(1));
    expect(find.text('Malay'), findsOneWidget);
  });

  testWidgets('availability stores weekday slots in Kuala Lumpur time', (
    tester,
  ) async {
    final repository = _MemoryProfileRepository();
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();
    final addAvailability = find.byTooltip('Add Weekly availability');
    await tester.ensureVisible(addAvailability);
    await tester.pumpAndSettle();
    await tester.tap(addAvailability);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(repository.data['availability'], hasLength(1));
    expect(repository.data['availability']!.single['iso_weekday'], 1);
    expect(
      repository.data['availability']!.single['timezone_name'],
      'Asia/Kuala_Lumpur',
    );
  });

  testWidgets('load errors show retry without removing the profile page', (
    tester,
  ) async {
    final repository = _MemoryProfileRepository()..failFirstLoad = true;
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();

    expect(find.text('Extended profile unavailable'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('About me'), findsOneWidget);
    expect(find.text('Extended profile unavailable'), findsNothing);
  });

  testWidgets('failed About save leaves typed content in the editor', (
    tester,
  ) async {
    final repository = _MemoryProfileRepository()..failAbout = true;
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == 'Headline',
      ),
      'QA engineer',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('About me'), findsNWidgets(2));
    expect(find.text('QA engineer'), findsOneWidget);
  });

  testWidgets('certificate is clearly labelled self-declared, never verified', (
    tester,
  ) async {
    final repository = _MemoryProfileRepository()
      ..data['certifications'] = [
        {
          'certification_id': 'cert-1',
          'certification_name': 'First Aid',
          'issuer': 'Training Centre',
          'issued_on': '2025-01-01',
          'expires_on': null,
          'document_storage_path': null,
        },
      ];
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();

    expect(find.text('First Aid'), findsOneWidget);
    expect(find.textContaining('Self-declared, not verified'), findsOneWidget);
    final documentButton = tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip('View private document'),
        matching: find.byType(IconButton),
      ),
    );
    expect(documentButton.onPressed, isNull);
  });

  testWidgets('education and work experience support multiple records', (
    tester,
  ) async {
    final repository = _MemoryProfileRepository()
      ..data['education'] = [
        {'education_id': 'edu-1', 'institution': 'College A'},
        {'education_id': 'edu-2', 'institution': 'College B'},
      ]
      ..data['experience'] = [
        {
          'experience_id': 'work-1',
          'employer_name': 'Company A',
          'job_title': 'Tester',
        },
        {
          'experience_id': 'work-2',
          'employer_name': 'Company B',
          'job_title': 'Developer',
        },
      ];
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();

    expect(find.text('College A'), findsOneWidget);
    expect(find.text('College B'), findsOneWidget);
    expect(find.text('Tester'), findsOneWidget);
    expect(find.text('Developer'), findsOneWidget);
  });

  testWidgets('Education current-study status is editable and displayed', (
    tester,
  ) async {
    final repository = _MemoryProfileRepository()
      ..data['education'] = [
        {
          'education_id': 'edu-current',
          'institution': 'Example University',
          'qualification': 'Degree',
          'is_current': false,
        },
      ];
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();

    expect(find.text('Example University'), findsOneWidget);
    final editEducation = find.byTooltip('Edit').first;
    await tester.ensureVisible(editEducation);
    await tester.pumpAndSettle();
    await tester.tap(editEducation);
    await tester.pumpAndSettle();
    final studying = find.widgetWithText(SwitchListTile, 'Currently studying');
    expect(tester.widget<SwitchListTile>(studying).value, isFalse);
    await tester.ensureVisible(studying);
    await tester.pumpAndSettle();
    await tester.tap(studying);
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(repository.data['education']!.single['is_current'], isTrue);
    expect(find.textContaining('Currently studying'), findsOneWidget);
  });

  group('weekly availability validation', () {
    const existing = [
      {
        'slot_id': 'first',
        'iso_weekday': 1,
        'start_time': '09:00:00',
        'end_time': '12:00:00',
      },
    ];

    test('rejects overlaps and overnight intervals', () {
      expect(
        validateWeeklyAvailabilitySlot(
          weekday: 1,
          start: const TimeOfDay(hour: 11, minute: 0),
          end: const TimeOfDay(hour: 13, minute: 0),
          existing: existing,
        ),
        contains('overlaps'),
      );
      expect(
        validateWeeklyAvailabilitySlot(
          weekday: 1,
          start: const TimeOfDay(hour: 22, minute: 0),
          end: const TimeOfDay(hour: 2, minute: 0),
          existing: existing,
        ),
        contains('Overnight'),
      );
    });

    test('accepts adjacent slots and the same time on another weekday', () {
      expect(
        validateWeeklyAvailabilitySlot(
          weekday: 1,
          start: const TimeOfDay(hour: 12, minute: 0),
          end: const TimeOfDay(hour: 13, minute: 0),
          existing: existing,
        ),
        isNull,
      );
      expect(
        validateWeeklyAvailabilitySlot(
          weekday: 2,
          start: const TimeOfDay(hour: 9, minute: 0),
          end: const TimeOfDay(hour: 12, minute: 0),
          existing: existing,
        ),
        isNull,
      );
    });
  });
}

Widget _app(
  _MemoryProfileRepository repository, {
  String userId = 'job-seeker-1',
  bool canEdit = true,
}) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      child: JobSeekerProfileSections(
        userId: userId,
        canEdit: canEdit,
        repository: repository,
      ),
    ),
  ),
);

class _MemoryProfileRepository implements JobSeekerProfileRepository {
  final JobSeekerProfileData data = {
    'about': <Map<String, dynamic>>[],
    'skills': <Map<String, dynamic>>[],
    'certifications': <Map<String, dynamic>>[],
    'education': <Map<String, dynamic>>[],
    'experience': <Map<String, dynamic>>[],
    'languages': <Map<String, dynamic>>[],
    'availability': <Map<String, dynamic>>[],
  };
  bool failAbout = false;
  bool failFirstLoad = false;
  int loadCalls = 0;
  final loadedUserIds = <String>[];

  @override
  Future<JobSeekerProfileData> load(String userId) async {
    loadCalls++;
    loadedUserIds.add(userId);
    if (failFirstLoad && loadCalls == 1) {
      throw StateError('Synthetic network failure');
    }
    return {
      for (final entry in data.entries)
        entry.key: entry.value
            .map((row) => Map<String, dynamic>.of(row))
            .toList(),
    };
  }

  @override
  Future<void> saveAbout(String userId, String headline, String bio) async {
    if (failAbout) throw StateError('Simulated save failure');
    data['about'] = [
      {'headline': headline, 'bio': bio},
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> addSkills(
    String userId,
    List<JobSeekerSkillDraft> skills,
  ) async {
    final stored = data['skills']!;
    final rows = [
      for (final (index, skill) in skills.indexed)
        <String, dynamic>{
          'skill_id': 'skill-${stored.length + index + 1}',
          'skill_name': skill.name,
          'proficiency': skill.proficiency,
        },
    ];
    stored.addAll(rows);
    return rows;
  }

  @override
  Future<void> saveRecord(
    String userId,
    String section,
    Map<String, dynamic> values,
  ) async {
    final idColumn = const {
      'skills': 'skill_id',
      'certifications': 'certification_id',
      'education': 'education_id',
      'experience': 'experience_id',
      'languages': 'language_id',
      'availability': 'slot_id',
    }[section]!;
    final id = values[idColumn];
    final index = data[section]!.indexWhere((row) => row[idColumn] == id);
    if (id != null && index >= 0) {
      data[section]![index] = {...values};
    } else {
      data[section]!.add({...values});
    }
  }

  @override
  Future<void> deleteRecord(String userId, String section, String id) async {
    final idColumn = const {
      'skills': 'skill_id',
      'certifications': 'certification_id',
      'education': 'education_id',
      'experience': 'experience_id',
      'languages': 'language_id',
      'availability': 'slot_id',
    }[section]!;
    data[section]!.removeWhere((row) => row[idColumn] == id);
  }

  @override
  Future<String> uploadCertificate(
    String userId,
    String recordId,
    XFile file,
  ) async => 'private/$recordId/document.pdf';

  @override
  Future<void> saveCertificate(
    String userId,
    Map<String, dynamic> values,
  ) async {}

  @override
  Future<String> certificateUrl(String userId, String path) async =>
      'https://example.invalid/private';
}
