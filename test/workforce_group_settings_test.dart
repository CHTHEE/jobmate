import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:jobmate/features/chat/workforce_group_info_dialog.dart';
import 'package:jobmate/features/chat/workforce_group_photo.dart';
import 'package:jobmate/features/chat/workforce_group_settings.dart';
import 'package:jobmate/shared/theme/jobmate_theme.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures/chat_ui.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
);

void main() {
  late _Settings source;
  var denials = 0;
  setUp(() {
    source = _Settings();
    denials = 0;
  });
  tearDown(() => source.actorChanges.close());

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: JobMateTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.4)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<String>(
                context: context,
                barrierDismissible: false,
                builder: (_) => WorkforceGroupInfoDialog(
                  id: chatConversation,
                  source: source,
                  pickPhoto: () async => _png,
                  onAccessDenied: () => denials++,
                ),
              ),
              child: const Text('Group details'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Group details'));
    await tester.pumpAndSettle();
  }

  testWidgets('member reads group details and an account change purges them', (
    tester,
  ) async {
    source.creator = false;
    await open(tester);
    expect(find.text('Crew briefing'), findsOneWidget);
    expect(find.text('Company · Same company'), findsOneWidget);
    expect(find.textContaining('Created by Creator'), findsOneWidget);
    expect(find.text('2 current members'), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('Edit settings'), findsNothing);
    expect(find.text('Archive group'), findsNothing);
    source.actor = chatOther;
    source.actorChanges.add(chatOther);
    await tester.pumpAndSettle();
    expect(find.text('Crew briefing'), findsNothing);
    expect(find.textContaining('unavailable to this account'), findsOneWidget);
    expect(denials, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'creator retries one edit and can archive then restore on a narrow layout',
    (tester) async {
      tester.view.physicalSize = const Size(320, 830);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await open(tester);
      await tester.tap(find.text('Edit settings'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Group name'),
        'Evening crew',
      );
      await tester.enterText(find.widgetWithText(TextField, 'Description'), '');
      await tester.ensureVisible(find.text('Choose photo'));
      await tester.tap(find.text('Choose photo'));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      source.fail = true;
      await tester.tap(find.text('Save settings'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('change could not be confirmed'),
        findsOneWidget,
      );
      source.fail = false;
      await tester.tap(find.text('Save settings'));
      await tester.pumpAndSettle();
      expect(source.requests[0], source.requests[1]);
      expect(source.name, 'Evening crew');
      expect(source.description, isNull);
      expect(source.photo, _png);
      expect(find.byType(WorkforceGroupInfoDialog), findsNothing);
      await open(tester);
      await tester.tap(find.text('Archive group'));
      await tester.pumpAndSettle();
      expect(find.text('Archive group?'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Archive group'),
            )
            .style!
            .backgroundColor!
            .resolve({}),
        JobMateTheme.error,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(source.archived, false);
      await tester.tap(find.text('Archive group'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Archive group'));
      await tester.pumpAndSettle();
      expect(source.archived, true);
      await open(tester);
      expect(find.text('Archived · Read-only'), findsOneWidget);
      expect(find.text('Edit settings'), findsNothing);
      await tester.tap(find.text('Restore group'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restore group'));
      await tester.pumpAndSettle();
      expect(source.archived, false);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'photo preparation decodes bounded content and rejects a spoofed format',
    (tester) async {
      await tester.runAsync(() async {
        final photo = image.Image(width: 320, height: 160);
        for (final pixel in photo) {
          pixel.setRgb(pixel.x % 255, pixel.y % 255, 128);
        }
        final jpeg = image.encodeJpg(photo, quality: 85);
        expect(jpeg.length, lessThan(24 * 1024));
        final webp = base64Decode(
          'UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA',
        );
        for (final input in [jpeg, _png, webp]) {
          final prepared = await normalizeWorkforceGroupPhoto(input);
          expect(prepared.take(8), _png.take(8));
          expect(prepared[24], 8);
          expect(prepared[25], isIn([2, 6]));
          expect(
            prepared.length,
            lessThanOrEqualTo(workforceGroupPhotoMaxBytes),
          );
          final decoded = image.decodePng(prepared);
          expect(decoded, isNotNull);
          expect(decoded!.width, input == jpeg ? 256 : 1);
          expect(decoded.height, input == jpeg ? 128 : 1);
        }
        await expectLater(
          normalizeWorkforceGroupPhoto(Uint8List(40)),
          throwsFormatException,
        );
      });
    },
  );
}

class _Settings implements WorkforceGroupSettings {
  final actorChanges = StreamController<String?>.broadcast();
  final requests = <String>[];
  String? actor = chatActor;
  bool creator = true, archived = false, fail = false;
  int revision = 0;
  String name = 'Morning crew';
  String? description = 'Crew briefing';
  Uint8List? photo;

  @override
  String? get userId => actor;
  @override
  Stream<String?> get accountChanges => actorChanges.stream;
  @override
  Future<WorkforceGroupInfo> groupInfo(String id) async =>
      WorkforceGroupInfo.fromRow({
        'conversation_id': id,
        'group_name': name,
        'description': description,
        'company_name': 'Same company',
        'creator_name': 'Creator',
        'created_at': '2026-12-02T00:00:00Z',
        'member_count': 2,
        'archived': archived,
        'can_manage': creator,
        'settings_revision': revision,
        'photo_id': photo == null ? null : chatId(519),
      });
  @override
  Future<Uint8List?> groupPhoto(String id, String photoId) async => photo;
  @override
  Future<void> updateGroup(
    String id, {
    required String requestId,
    required int revision,
    String? name,
    String? description,
    Uint8List? photo,
    bool removePhoto = false,
    bool? archived,
  }) async {
    requests.add(requestId);
    if (fail) throw TimeoutException('fixture reply missing');
    expect(revision, this.revision);
    this.revision++;
    if (archived != null) {
      this.archived = archived;
    } else {
      this.name = name!;
      this.description = description?.isEmpty == true ? null : description;
      if (photo != null || removePhoto) this.photo = photo;
    }
  }
}
