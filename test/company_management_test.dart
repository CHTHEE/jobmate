import 'support/workspace_navigation_test_helper.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jobmate/features/admin/admin_activity_gateway.dart';
import 'package:jobmate/features/admin/company_management_gateway.dart';
import 'package:jobmate/features/admin/company_management_page.dart';
import 'package:jobmate/shared/widgets/operational_records.dart';

class _CompanyGateway implements CompanyManagementGateway {
  final calls = <(String, String, String)>[];
  final directoryCalls =
      <
        ({
          int limit,
          int offset,
          String? search,
          String? verificationStatus,
          String? restrictionStatus,
        })
      >[];
  String status = 'active';
  String? reason;
  bool fail = false;
  bool empty = false;
  bool detailsLoaded = false;
  bool managementDetailsLoaded = false;
  int permissionReads = 0;
  String description = 'A synthetic company profile.';
  bool historyLoaded = false;
  bool canManage = true;
  Completer<bool>? permissionCompleter;
  Completer<void>? detailsCompleter;
  Completer<void>? historyCompleter;
  bool failHistory = false;

  @override
  Future<bool> canManageRestrictions() {
    permissionReads++;
    return permissionCompleter?.future ?? Future.value(canManage);
  }

  @override
  Future<List<Map<String, dynamic>>> list({
    required int limit,
    required int offset,
    String? search,
    String? verificationStatus,
    String? restrictionStatus,
  }) async {
    directoryCalls.add((
      limit: limit,
      offset: offset,
      search: search,
      verificationStatus: verificationStatus,
      restrictionStatus: restrictionStatus,
    ));
    if (fail) throw StateError('Unavailable');
    return _directoryRows(
      search,
      verificationStatus,
      restrictionStatus,
    ).skip(offset).take(limit).toList();
  }

  List<Map<String, dynamic>> _directoryRows(
    String? search,
    String? verificationStatus,
    String? restrictionStatus,
  ) {
    if (empty) return [];
    final row = {
      'company_id': 'company-1',
      'company_name': 'Example Works',
      'verification_status': 'verified',
      'restriction_status': status,
      'member_count': 2,
    };
    if (search != null &&
        !row['company_name']!.toString().toLowerCase().contains(
          search.toLowerCase(),
        )) {
      return [];
    }
    if (verificationStatus != null &&
        row['verification_status'] != verificationStatus) {
      return [];
    }
    if (restrictionStatus != null &&
        row['restriction_status'] != restrictionStatus) {
      return [];
    }
    return [row];
  }

  @override
  Future<Map<String, dynamic>> details(String companyId) {
    detailsLoaded = true;
    return _details(companyId);
  }

  Future<Map<String, dynamic>> _details(String companyId) async {
    final requestedDescription = description;
    await detailsCompleter?.future;
    return {
      'company_id': companyId,
      'company_name': 'Example Works',
      'verification_status': 'verified',
      'restriction_status': status,
      'restriction_reason': reason,
      'company_description': requestedDescription,
      'industry': 'Services',
      'location': 'Kuala Lumpur',
      'created_at': '2026-11-06T00:00:00Z',
      'members': [
        {'name': 'Synthetic Owner', 'member_role': 'owner'},
        {'name': 'Synthetic Employer', 'member_role': 'employer'},
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> managementDetails(String companyId) {
    managementDetailsLoaded = true;
    return _details(companyId);
  }

  @override
  Future<List<Map<String, dynamic>>> history(String companyId) async {
    historyLoaded = true;
    await historyCompleter?.future;
    if (failHistory) throw TimeoutException('History unavailable');
    return calls
        .map(
          (call) => {
            'action': call.$2 == 'restrict' ? 'restricted' : 'restored',
            'reason': call.$3,
            'actor_name': 'Synthetic Admin',
            'performed_at': '2026-11-06T00:00:00Z',
          },
        )
        .toList();
  }

  @override
  Future<void> setRestriction(
    String companyId,
    String action,
    String reason,
  ) async {
    calls.add((companyId, action, reason));
    status = action == 'restrict' ? 'restricted' : 'active';
    this.reason = status == 'restricted' ? reason : null;
  }
}

class _CompanyActivityProbe implements AdminActivityGateway {
  int reads = 0;

  @override
  Future<AdminCompanyActivity> companyActivity(String companyId) async {
    reads++;
    throw StateError('Activity unavailable in this fixture');
  }

  @override
  Future<AdminUserActivity> userActivity(String targetUserId) async =>
      throw UnsupportedError('Only company activity is expected');
}

void main() {
  testWidgets('starts details and history together after permission resolves', (
    tester,
  ) async {
    final gateway = _CompanyGateway()..permissionCompleter = Completer<bool>();
    await tester.pumpWidget(
      MaterialApp(home: CompanyManagementPage(gateway: gateway)),
    );
    await tester.pumpAndSettle();
    expect(gateway.directoryCalls, hasLength(1));
    expect(gateway.detailsLoaded, isTrue);
    expect(gateway.permissionReads, 0);
    expect(gateway.managementDetailsLoaded, isFalse);
    expect(gateway.historyLoaded, isFalse);
    expect(find.text('company-1'), findsOneWidget);

    final details = find.widgetWithText(FilledButton, 'View company details');
    gateway.detailsCompleter = Completer<void>();
    await tester.ensureVisible(details);
    await tester.tap(details);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    final dialog = find.byType(AlertDialog);
    final loading = find.descendant(
      of: dialog,
      matching: find.byType(CircularProgressIndicator),
    );
    expect(dialog, findsOneWidget);
    expect(loading, findsOneWidget);
    expect(gateway.permissionReads, 1);
    expect(gateway.managementDetailsLoaded, isFalse);
    expect(gateway.historyLoaded, isFalse);

    gateway.permissionCompleter!.complete(true);
    await tester.pump();
    expect(gateway.managementDetailsLoaded, isTrue);
    expect(gateway.historyLoaded, isTrue);
    expect(loading, findsOneWidget);
    expect(find.text('A synthetic company profile.'), findsNothing);

    gateway.detailsCompleter!.complete();
    await tester.pumpAndSettle();
    expect(loading, findsNothing);
    expect(find.text('A synthetic company profile.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'company directory finishes before details and defers private reads',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final activity = _CompanyActivityProbe();
      final gateway = _CompanyGateway()
        ..permissionCompleter = Completer<bool>()
        ..detailsCompleter = Completer<void>();
      await tester.pumpWidget(
        MaterialApp(
          home: CompanyManagementPage(
            gateway: gateway,
            activityGateway: activity,
            scoringEnabledForTesting: true,
          ),
        ),
      );
      await tester.pump();
      expect(gateway.directoryCalls, hasLength(1));
      expect(gateway.detailsLoaded, isTrue);
      expect(gateway.historyLoaded, isFalse);
      expect(activity.reads, 0);
      expect(find.text('Example Works'), findsWidgets);
      expect(find.byTooltip('Refresh companies'), findsNothing);
      gateway.detailsCompleter!.complete();
      await tester.pumpAndSettle();
      expect(gateway.historyLoaded, isFalse);

      gateway.detailsCompleter = Completer<void>();
      await tester.tap(find.text('View company details'));
      await tester.pump();
      expect(gateway.historyLoaded, isFalse);
      gateway.permissionCompleter!.complete(true);
      await tester.pump();
      expect(gateway.historyLoaded, isTrue);
      expect(activity.reads, 0);

      gateway.detailsCompleter!.complete();
      await tester.pumpAndSettle();
      expect(activity.reads, 1);
    },
  );

  testWidgets(
    'slow and failed history does not hide confirmed company details',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final pending = Completer<void>();
      final gateway = _CompanyGateway()
        ..historyCompleter = pending
        ..failHistory = true;
      await tester.pumpWidget(
        MaterialApp(
          home: CompanyManagementPage(companyId: 'company-1', gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Example Works'), findsOneWidget);
      expect(gateway.managementDetailsLoaded, isTrue);
      expect(gateway.historyLoaded, isTrue);
      expect(find.text('A synthetic company profile.'), findsOneWidget);
      expect(pending.isCompleted, isFalse);

      pending.complete();
      await tester.pumpAndSettle();
      expect(find.text('Example Works'), findsOneWidget);
      final warning = find.text(
        'Restriction history is unavailable. Please retry.',
      );
      final scrollable = find
          .descendant(
            of: find.byKey(const ValueKey('company-details-scroll')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(warning, 250, scrollable: scrollable);
      expect(warning, findsOneWidget);
      gateway
        ..failHistory = false
        ..description = 'Updated company profile';
      final retry = find.widgetWithText(TextButton, 'Retry');
      await tester.ensureVisible(retry);
      await tester.pumpAndSettle();
      expect(retry.hitTestable(), findsOneWidget);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(warning, findsNothing);
      expect(
        find.text('No restriction actions have been recorded.'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('Updated company profile'),
        -250,
        scrollable: scrollable,
      );
      expect(find.text('Updated company profile'), findsOneWidget);
      expect(find.text('A synthetic company profile.'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'directory shows operational and verification states separately',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: CompanyManagementPage(
            gateway: _CompanyGateway()..status = 'restricted',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Example Works'), findsNWidgets(2));
      final directoryRow = find.widgetWithText(OperationalRow, 'Example Works');
      expect(directoryRow, findsOneWidget);
      expect(
        find.descendant(
          of: directoryRow,
          matching: find.text('Verified · 2 members'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: directoryRow,
          matching: find.widgetWithText(OperationalStatus, 'Restricted'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('company search and inline filters reach paged directory query', (
    tester,
  ) async {
    final gateway = _CompanyGateway();
    await tester.pumpWidget(
      MaterialApp(home: CompanyManagementPage(gateway: gateway)),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'example');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(gateway.directoryCalls.last.search, 'example');
    expect(gateway.directoryCalls.last.offset, 0);

    await toggleWorkspaceFilters(tester);
    final verification = find.byKey(
      const ValueKey('company-verification-filter'),
    );
    await tester.ensureVisible(verification);
    await tester.tap(verification);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Verified').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Apply'));
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    expect(gateway.directoryCalls.last.verificationStatus, 'verified');
    expect(gateway.directoryCalls.last.search, 'example');
    expect(gateway.directoryCalls.last.offset, 0);

    final clear = find.text('Clear filters');
    await tester.ensureVisible(clear);
    await tester.pumpAndSettle();
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(gateway.directoryCalls.last.verificationStatus, isNull);
    expect(gateway.directoryCalls.last.search, 'example');
    await tester.ensureVisible(verification);
    await tester.pumpAndSettle();
    await tester.tap(verification);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Verified').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(clear);
    await tester.pumpAndSettle();
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(tester.state<FormFieldState<String>>(verification).value, 'all');
    expect(tester.takeException(), isNull);
  });

  testWidgets('directory data is not blocked by a slow permission lookup', (
    tester,
  ) async {
    final gateway = _CompanyGateway()..permissionCompleter = Completer<bool>();
    await tester.pumpWidget(
      MaterialApp(home: CompanyManagementPage(gateway: gateway)),
    );
    await tester.pumpAndSettle();
    expect(gateway.directoryCalls, hasLength(1));
    expect(gateway.detailsLoaded, isTrue);
    expect(gateway.permissionReads, 0);
    final details = find.widgetWithText(FilledButton, 'View company details');
    expect(details, findsOneWidget);
    expect(tester.widget<FilledButton>(details).onPressed, isNotNull);
    await tester.ensureVisible(details);
    await tester.tap(details);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(gateway.permissionReads, 1);
    expect(gateway.managementDetailsLoaded, isFalse);
    expect(gateway.historyLoaded, isFalse);
    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(
        of: dialog,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );

    gateway.permissionCompleter!.complete(false);
    await tester.pumpAndSettle();
    expect(gateway.managementDetailsLoaded, isFalse);
    expect(gateway.historyLoaded, isFalse);
    expect(find.text('A synthetic company profile.'), findsOneWidget);
  });

  testWidgets('directory empty and failure states are explicit', (
    tester,
  ) async {
    final gateway = _CompanyGateway()..empty = true;
    await tester.pumpWidget(
      MaterialApp(home: CompanyManagementPage(gateway: gateway)),
    );
    await tester.pumpAndSettle();
    expect(find.text('No companies found.'), findsOneWidget);
    gateway.empty = false;
    gateway.fail = true;
    await tester.enterText(find.byType(TextField).first, 'Synthetic');
    await tester.pumpAndSettle();
    expect(
      find.textContaining('We could not load company information.'),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'read-only Admin can view Company details without restriction actions',
    (tester) async {
      final gateway = _CompanyGateway()..canManage = false;
      await tester.pumpWidget(
        MaterialApp(
          home: CompanyManagementPage(companyId: 'company-1', gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();
      expect(gateway.detailsLoaded, isTrue);
      expect(gateway.historyLoaded, isFalse);
      final detailScroll = find
          .descendant(
            of: find.byKey(const ValueKey('company-details-scroll')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('A synthetic company profile.'),
        160,
        scrollable: detailScroll,
      );
      expect(find.text('A synthetic company profile.'), findsOneWidget);
      final detailsScrollables = find.descendant(
        of: find.byKey(const ValueKey('company-details-scroll')),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down &&
              widget.physics is AlwaysScrollableScrollPhysics,
          description: 'the vertical Company Details ListView Scrollable',
        ),
      );
      expect(detailsScrollables, findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Synthetic Owner'),
        250,
        scrollable: detailsScrollables,
      );
      await tester.pumpAndSettle();
      expect(find.text('Synthetic Owner'), findsOneWidget);
      expect(find.text('Restrict company'), findsNothing);
      expect(find.text('Restore company'), findsNothing);
      expect(find.text('Restriction history and Admin audit'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'restriction requires a reason and refreshes membership and audit history',
    (tester) async {
      final gateway = _CompanyGateway();
      await tester.pumpWidget(
        MaterialApp(
          home: CompanyManagementPage(companyId: 'company-1', gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();
      expect(gateway.managementDetailsLoaded, isTrue);
      expect(gateway.detailsLoaded, isFalse);
      expect(gateway.historyLoaded, isTrue);
      final detailsList = find
          .descendant(
            of: find.byKey(const ValueKey('company-details-scroll')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('Verification status'),
        160,
        scrollable: detailsList,
      );
      expect(find.text('Verification status'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Synthetic Owner'),
        300,
        scrollable: detailsList,
      );
      await tester.pumpAndSettle();
      expect(find.text('Synthetic Owner'), findsOneWidget);
      expect(find.text('Synthetic Employer'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Restrict company'),
        200,
        scrollable: detailsList,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restrict company'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Restrict'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a reason.'), findsOneWidget);
      expect(gateway.calls, isEmpty);
      await tester.enterText(
        find.descendant(
          of: find.byType(Dialog).last,
          matching: find.byType(TextField),
        ),
        'Synthetic safety review',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Restrict'));
      await tester.pumpAndSettle();
      expect(gateway.calls, [
        ('company-1', 'restrict', 'Synthetic safety review'),
      ]);
      await tester.scrollUntilVisible(
        find.text('Restriction reason'),
        200,
        scrollable: detailsList,
      );
      expect(find.text('Restriction reason'), findsOneWidget);
      expect(find.textContaining('Synthetic safety review'), findsWidgets);
      await tester.scrollUntilVisible(
        find.textContaining('Synthetic Admin'),
        300,
        scrollable: detailsList,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Synthetic Admin'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Restore company'),
        -80,
        scrollable: detailsList,
      );
      await tester.pumpAndSettle();
      expect(find.text('Restore company'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
