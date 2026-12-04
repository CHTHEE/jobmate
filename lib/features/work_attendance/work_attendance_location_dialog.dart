import 'package:material_ui/material_ui.dart';

import '../../shared/theme/jobmate_theme.dart';
import '../../shared/widgets/loading_feedback.dart';

import 'work_attendance_location_service.dart';
import 'work_attendance_models.dart';

/// Returns the selected location only when the worker confirms attendance.
/// Returns null when the worker cancels.
class WorkAttendanceLocationDialog extends StatefulWidget {
  const WorkAttendanceLocationDialog({
    super.key,
    required this.jobTitle,
    this.workplace,
    required this.checkingIn,
    required this.canContinue,
    this.captureLocation,
  });

  final String jobTitle;
  final String? workplace;
  final bool checkingIn;
  final bool Function() canContinue;

  /// Optional override for tests; production uses the device GPS service.
  final Future<WorkAttendanceLocation> Function()? captureLocation;

  @override
  State<WorkAttendanceLocationDialog> createState() =>
      _WorkAttendanceLocationDialogState();
}

class _WorkAttendanceLocationDialogState
    extends State<WorkAttendanceLocationDialog> {
  final _locationService = WorkAttendanceLocationService();

  WorkAttendanceLocation? _location;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _capture();
  }

  Future<void> _capture() async {
    if (_loading || !widget.canContinue()) return;

    setState(() {
      _loading = true;
      _location = null;
    });

    final result =
        await (widget.captureLocation?.call() ?? _locationService.capture());

    if (!mounted) return;

    setState(() {
      _location = result;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final location = _location;
    final granted = location?.status == 'granted';
    final action = widget.checkingIn ? 'check-in' : 'check-out';

    return AttendanceConfirmationDialog(
      checkingIn: widget.checkingIn,
      title: 'Confirm $action',
      jobTitle: widget.jobTitle,
      workplace: widget.workplace,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!widget.canContinue())
            const Text(
              'Your account changed. Close this dialog and reopen attendance.',
            )
          else if (_loading) ...[
            const LoadingStatus(label: 'Getting your location'),
            const SizedBox(height: 4),
            const Text('This may take up to 15 seconds.'),
          ] else if (location != null) ...[
            _LocationStatus(status: location.status, onRetry: _capture),
            if (granted)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                shape: const Border(),
                collapsedShape: const Border(),
                expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                childrenPadding: const EdgeInsets.only(bottom: 8),
                dense: true,
                title: const Text('Location details'),
                children: [
                  SelectableText(
                    'Latitude: ${location.latitude?.toStringAsFixed(6)}\n'
                    'Longitude: ${location.longitude?.toStringAsFixed(6)}',
                    textAlign: TextAlign.start,
                  ),
                ],
              )
            else ...[
              const SizedBox(height: 4),
              const Text(
                'You can continue without GPS. Your record will show that location was unavailable.',
              ),
            ],
          ],
          if (widget.canContinue()) ...[
            const SizedBox(height: 8),
            const Text(
              'Your attendance time and eligibility are confirmed when you submit.',
            ),
          ],
        ],
      ),
      actions: !widget.canContinue()
          ? TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            )
          : AttendanceDialogActions(
              onCancel: () => Navigator.pop(context),
              onConfirm: !_loading && location != null && widget.canContinue()
                  ? () => Navigator.pop(context, location)
                  : null,
              confirmLabel: granted || location == null
                  ? 'Confirm $action'
                  : 'Continue without GPS',
            ),
    );
  }
}

class _LocationStatus extends StatelessWidget {
  const _LocationStatus({required this.status, required this.onRetry});

  final String status;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final granted = status == 'granted';
    final message = Row(
      children: [
        if (granted) ...[
          const Icon(Icons.check_circle, color: JobMateTheme.success, size: 20),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Text(switch (status) {
            'granted' => 'Location captured successfully.',
            'denied' => 'Location permission was denied.',
            _ => 'Your device location is unavailable.',
          }, style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
      ],
    );
    final retry = TextButton(
      onPressed: onRetry,
      child: const Text('Retry GPS'),
    );
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final maxDialogWidth = (MediaQuery.sizeOf(context).width - 32).clamp(
      0,
      AttendanceConfirmationDialog.maxWidth,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: granted ? JobMateTheme.success.withValues(alpha: .08) : null,
        borderRadius: BorderRadius.circular(JobMateTheme.controlRadius),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: maxDialogWidth - 60 >= 300 * scale
            ? Row(
                spacing: 8,
                children: [
                  Expanded(child: message),
                  retry,
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [message, retry],
              ),
      ),
    );
  }
}

class AttendanceConfirmationDialog extends StatelessWidget {
  const AttendanceConfirmationDialog({
    super.key,
    required this.checkingIn,
    required this.title,
    required this.jobTitle,
    required this.workplace,
    required this.content,
    required this.actions,
  });

  final bool checkingIn;
  final String title;
  final String jobTitle;
  final String? workplace;
  final Widget content;
  final Widget actions;
  static const maxWidth = 460.0;

  @override
  Widget build(BuildContext context) => AlertDialog(
    constraints: const BoxConstraints(maxWidth: maxWidth),
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
    scrollable: true,
    icon: Icon(checkingIn ? Icons.login : Icons.logout),
    iconPadding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
    titlePadding: const EdgeInsets.symmetric(horizontal: 20),
    title: Text(title, textAlign: TextAlign.center),
    contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
    actionsPadding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(jobTitle, style: Theme.of(context).textTheme.titleMedium),
          if (workplace case final String name when name.isNotEmpty) Text(name),
          const SizedBox(height: 10),
          content,
        ],
      ),
    ),
    actions: [actions],
  );
}

class AttendanceDialogActions extends StatelessWidget {
  const AttendanceDialogActions({
    super.key,
    required this.onCancel,
    required this.onConfirm,
    required this.confirmLabel,
  });

  final VoidCallback onCancel;
  final VoidCallback? onConfirm;
  final String confirmLabel;

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: OutlinedButton(
            onPressed: onCancel,
            child: const Text('Cancel'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FilledButton(
            onPressed: onConfirm,
            child: Text(confirmLabel, textAlign: TextAlign.center),
          ),
        ),
      ],
    ),
  );
}
