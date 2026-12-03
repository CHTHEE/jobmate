import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'dispute_gateway.dart';
import 'dispute_page.dart';
import 'dispute_submission_context.dart';
import 'dispute_submit_dialog.dart';

class DisputeContextAction extends StatelessWidget {
  const DisputeContextAction({
    super.key,
    required this.contextData,
    required this.role,
    this.enabled = true,
    this.gateway,
    this.onSubmitted,
    this.additionalAction,
  });

  final DisputeSubmissionContext contextData;
  final String role;
  final bool enabled;
  final DisputeGateway? gateway;
  final Future<void> Function()? onSubmitted;
  final PopupMenuItem<String>? additionalAction;

  Future<void> _report(BuildContext context) async {
    final activeGateway =
        gateway ?? SupabaseDisputeGateway(Supabase.instance.client);
    final client = activeGateway is SupabaseDisputeGateway
        ? activeGateway.client
        : null;
    final actor = client?.auth.currentUser?.id;
    final id = await showDisputeSubmitDialog(
      context,
      gateway: activeGateway,
      submissionContext: contextData,
    );
    if (!context.mounted ||
        id == null ||
        client?.auth.currentUser?.id != actor) {
      return;
    }
    await Future.wait<void>([
      showDisputeSubmissionSuccess(
        context,
        disputeId: id,
        gateway: activeGateway,
        role: role,
      ),
      if (onSubmitted case final refresh?) refresh(),
    ]);
  }

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
    tooltip: 'More actions',
    enabled: enabled,
    onSelected: (value) {
      if (value == 'report') _report(context);
    },
    itemBuilder: (_) => [
      const PopupMenuItem(
        value: 'report',
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.flag_outlined),
          title: Text('Report a dispute'),
        ),
      ),
      ?additionalAction,
    ],
  );
}
