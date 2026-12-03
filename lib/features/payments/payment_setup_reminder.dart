import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/navigation/workspace_memory.dart';
import '../../shared/navigation/workspace_session.dart';
import 'application_payment_repository.dart';
import 'payment_feature_gate.dart';
import 'payment_recipient_settings.dart';
import 'payment_simulation_gateway.dart';

enum PaymentSetupStage { application, offer }

// The settlement calculator also checks hiring, closure and verified attendance.
bool hasSettlementPaymentTerms({
  required Object? employmentType,
  required Object? salaryPeriod,
  required bool hasSalaryBounds,
}) =>
    paymentRecipientSimulationEnabled &&
    hourlySettlementEmploymentTypes.contains(employmentType) &&
    salaryPeriod == 'hourly' &&
    hasSalaryBounds;

class PaymentSetupReminder {
  const PaymentSetupReminder(this._memory, this._gateway);

  factory PaymentSetupReminder.forClient(SupabaseClient client) =>
      PaymentSetupReminder(
        workspaceSession(client),
        SupabasePaymentSimulationGateway(client),
      );

  final WorkspaceMemory _memory;
  final PaymentSimulationGateway _gateway;

  /// Returns true when the user leaves the reminder without choosing to proceed.
  Future<bool> pauseForSetupIfNeeded(
    BuildContext context, {
    required PaymentSetupStage stage,
    required String? actor,
    required bool Function() isCurrent,
    required VoidCallback onReminderShown,
  }) async {
    if (actor == null || _memory.actorId != actor || _gateway.actor != actor) {
      return false;
    }
    final view = _memory.view('payment-setup-${stage.name}');
    if (view == null || view.fields == true) return false;
    final revision = _memory.revision;
    bool canShow() =>
        context.mounted &&
        _memory.actorId == actor &&
        _gateway.actor == actor &&
        _memory.revision == revision &&
        (ModalRoute.of(context)?.isCurrent ?? true) &&
        isCurrent();

    if (!canShow()) return false;
    final bool hasMethod;
    try {
      hasMethod = await _memory
          .read(
            ('job_seeker', 'payment-method-readiness'),
            () async => (await _gateway.recipients(actor)).isNotEmpty,
            storeResult: false,
          )
          .timeout(const Duration(seconds: 4));
    } catch (_) {
      // An unverified result must not imply a missing method or block applying.
      return false;
    }
    if (!context.mounted || hasMethod || !canShow() || view.fields == true) {
      return false;
    }
    view.fields = true;
    onReminderShown();

    final openSettings = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        constraints: const BoxConstraints(maxWidth: 440),
        icon: Icon(
          Icons.account_balance_wallet_outlined,
          color: Theme.of(dialogContext).colorScheme.primary,
        ),
        title: const Text('Set up your payment method'),
        content: const Text(
          'If you’re hired, your employer may need Bank Transfer or Touch ’n Go '
          'eWallet details to record your salary settlement. JobMate payments '
          'are simulated and no money is transferred.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Set up later'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Set up now'),
          ),
        ],
      ),
    );
    if (openSettings == true && context.mounted && canShow()) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          scrollable: true,
          constraints: const BoxConstraints(maxWidth: 520),
          content: PaymentRecipientSettings(
            gateway: _gateway,
            initialRecipients: (actor: actor, rows: const []),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Done'),
            ),
          ],
        ),
      );
    }
    return openSettings != false;
  }
}
