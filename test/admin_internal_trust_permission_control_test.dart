import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jobmate/features/admin/admin_internal_trust_permission_control.dart';
import 'package:jobmate/features/admin/admin_internal_trust_permission_gateway.dart';

Widget _harness({
  required bool enabled,
  required bool superadmin,
  required bool self,
  required bool active,
  required bool? value,
  required ValueChanged<bool> onChanged,
  bool busy = false,
}) => MaterialApp(
  home: Scaffold(
    body: AdminInternalTrustPermissionControl(
      featureEnabled: enabled,
      isAuthorizedSuperadmin: superadmin,
      isCurrentAdmin: self,
      isTargetActive: active,
      value: value,
      busy: busy,
      onChanged: onChanged,
    ),
  ),
);

Map<String, dynamic> _v10Row({bool canViewInternalTrustScores = false}) => {
  'user_id': 'target-admin-id',
  'name': 'Target Admin',
  'email': 'target@example.invalid',
  'profile_image_url': null,
  'account_status': 'active',
  'can_manage_admin_permissions': false,
  'can_invite_admins': false,
  'can_review_companies': true,
  'can_manage_user_accounts': false,
  'can_manage_disputes': null,
  'dispute_management_available': false,
  'can_manage_company_restrictions': false,
  'can_manage_user_reports': null,
  'user_reports_available': false,
  'can_manage_job_moderation': false,
  'can_view_internal_trust_scores': canViewInternalTrustScores,
};

void main() {
  testWidgets('authorized Superadmin can request a grant', (tester) async {
    bool? requested;
    await tester.pumpWidget(
      _harness(
        enabled: true,
        superadmin: true,
        self: false,
        active: true,
        value: false,
        onChanged: (value) => requested = value,
      ),
    );

    await tester.tap(find.byType(Switch));
    expect(requested, isTrue);
  });

  testWidgets('authorized Superadmin can request a revoke', (tester) async {
    bool? requested;
    await tester.pumpWidget(
      _harness(
        enabled: true,
        superadmin: true,
        self: false,
        active: true,
        value: true,
        onChanged: (value) => requested = value,
      ),
    );

    await tester.tap(find.byType(Switch));
    expect(requested, isFalse);
  });

  testWidgets('the value can refresh from the authoritative server response', (
    tester,
  ) async {
    bool? requested;
    await tester.pumpWidget(
      _harness(
        enabled: true,
        superadmin: true,
        self: false,
        active: true,
        value: false,
        onChanged: (value) => requested = value,
      ),
    );

    await tester.tap(find.byType(Switch));
    expect(requested, isTrue);

    // The enclosing page re-reads v10 after the setter; it does not retain an
    // optimistic local value while that read is pending.
    await tester.pumpWidget(
      _harness(
        enabled: true,
        superadmin: true,
        self: false,
        active: true,
        value: true,
        onChanged: (_) {},
      ),
    );
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isTrue,
    );
  });

  testWidgets('unauthorized Admin cannot see the control', (tester) async {
    await tester.pumpWidget(
      _harness(
        enabled: true,
        superadmin: false,
        self: false,
        active: true,
        value: false,
        onChanged: (_) {},
      ),
    );

    expect(find.text('View Internal Trust Scores'), findsNothing);
  });

  testWidgets('self-grant and inactive targets are disabled', (tester) async {
    await tester.pumpWidget(
      _harness(
        enabled: true,
        superadmin: true,
        self: true,
        active: true,
        value: false,
        onChanged: (_) {},
      ),
    );
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
      isNull,
    );
    expect(find.textContaining('cannot change your own'), findsOneWidget);

    await tester.pumpWidget(
      _harness(
        enabled: true,
        superadmin: true,
        self: false,
        active: false,
        value: false,
        onChanged: (_) {},
      ),
    );
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
      isNull,
    );
    expect(find.textContaining('Only active administrators'), findsOneWidget);
  });

  testWidgets('missing authorized read projection never guesses false', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(
        enabled: true,
        superadmin: true,
        self: false,
        active: true,
        value: null,
        onChanged: (_) {},
      ),
    );

    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
      isNull,
    );
    expect(
      find.textContaining('authorized Admin list projection'),
      findsOneWidget,
    );
  });

  testWidgets('feature gate off leaves no permission control', (tester) async {
    await tester.pumpWidget(
      _harness(
        enabled: false,
        superadmin: true,
        self: false,
        active: true,
        value: false,
        onChanged: (_) {},
      ),
    );

    expect(find.text('View Internal Trust Scores'), findsNothing);
  });

  testWidgets('switching targets cannot retain a prior target permission', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(
        enabled: true,
        superadmin: true,
        self: false,
        active: true,
        value: true,
        onChanged: (_) {},
      ),
    );
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isTrue,
    );

    await tester.pumpWidget(
      _harness(
        enabled: true,
        superadmin: true,
        self: false,
        active: true,
        value: false,
        onChanged: (_) {},
      ),
    );
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
  });

  test('v10 accepts the reviewed permission projection only', () {
    final rows = validateAdminPermissionListV10([
      _v10Row(canViewInternalTrustScores: true),
    ]);

    expect(rows, hasLength(1));
    expect(rows.single['can_view_internal_trust_scores'], isTrue);
  });

  test('v10 rejects a missing or malformed permission boolean', () {
    final missing = _v10Row()..remove('can_view_internal_trust_scores');
    final malformed = _v10Row()..['can_view_internal_trust_scores'] = 'false';

    expect(
      () => validateAdminPermissionListV10([missing]),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => validateAdminPermissionListV10([malformed]),
      throwsA(isA<FormatException>()),
    );
  });

  test('the feature gate chooses v10 only when Internal Trust is enabled', () {
    expect(
      adminPermissionListRpcVersions(includeInternalTrustProjection: true)
          .first,
      (name: 'list_admin_accounts_v10', schemaVersion: 10),
    );
    expect(
      adminPermissionListRpcVersions(includeInternalTrustProjection: false)
          .first,
      (name: 'list_admin_accounts_v9', schemaVersion: 9),
    );
  });

  test('permission failures use a safe message', () {
    expect(
      internalTrustPermissionFailureMessage(StateError('session changed')),
      'session changed',
    );
    expect(
      internalTrustPermissionFailureMessage(Exception('raw failure')),
      'Unable to update Internal Trust access. Reloading saved permissions.',
    );
  });
}
